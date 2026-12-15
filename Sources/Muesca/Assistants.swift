import AppKit
import Combine
import CoreServices

/// Avisa cuando cambia algo dentro de unas carpetas, sin revisarlas cada tanto.
private final class FolderWatch {
    private var stream: FSEventStreamRef?
    private let onChange: ([String]) -> Void

    init?(_ folders: [URL], queue: DispatchQueue, onChange: @escaping ([String]) -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, { _, info, _, paths, _, _ in
            guard let info = info, let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
            Unmanaged<FolderWatch>.fromOpaque(info).takeUnretainedValue().onChange(paths)
        }, &context, folders.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, flags)
        guard let stream = stream else { return nil }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    func stop() {
        guard let stream = stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

/// Que hacen Claude Code, Codex y Grok Build, segun los archivos que cada uno guarda en la Mac.
/// Solo se leen: no se cambia su configuracion y nada sale de la Mac.
final class Assistants: ObservableObject {
    @Published private(set) var current: AssistantTurn?
    /// Todos los turnos, para elegir otro cuando el principal no se debe mostrar.
    @Published private(set) var turns: [AssistantTurn] = []

    private struct ClaudeTurn {
        var turn: AssistantTurn
        var log: ClaudeLog
        var tail: LogTail?
    }

    private let home: URL
    private let alive: (Int32) -> Bool
    private let queue = DispatchQueue(label: "muesca.assistants", qos: .utility)
    private var watch: FolderWatch?
    /// Las pruebas lo apagan para comprobar que Grok Build se lee igual sin avisos de macOS.
    private let watchesFiles: Bool
    private var timer: DispatchSourceTimer?
    private var timerEvery: TimeInterval?
    private static let busyEvery: TimeInterval = 0.5, idleEvery: TimeInterval = 2
    private var enabled: Set<AssistantTurn.Kind> = []
    private var claudeOn: Bool { enabled.contains(.code) || enabled.contains(.desktop) }
    private var codexOn: Bool { enabled.contains(.codex) }
    private var grokOn: Bool { enabled.contains(.grok) }
    /// Por archivo de sesion.
    private var claude: [String: ClaudeTurn] = [:]
    private var codex: [String: (log: CodexLog, tail: LogTail, touched: Date)] = [:]
    private var grok: (log: GrokLog, tail: LogTail)?
    /// Cuanto se ve la marca al terminar.
    private let doneLinger: TimeInterval

    private var sessions: URL { home.appendingPathComponent(".claude/sessions") }
    private var codexSessions: URL { home.appendingPathComponent(".codex/sessions") }
    /// Programa que corre los agentes de Grok Build, del editor y de la ventana de agentes.
    private var grokDaemon: URL { home.appendingPathComponent(".grok/agent-host-daemon") }
    /// El editor de Grok Build todavia se llama Cursor por dentro.
    static let grokApp = "com.todesktop.230313mzl4w4u92"

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         doneLinger: TimeInterval = 3,
         alive: @escaping (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM },
         watchesFiles: Bool = true) {
        self.home = home
        self.watchesFiles = watchesFiles
        self.doneLinger = doneLinger
        self.alive = alive
    }

    /// Para las imagenes de las pruebas.
    convenience init(preview: AssistantTurn, _ others: AssistantTurn...) {
        self.init()
        turns = [preview] + others
        current = AssistantTurn.pick(turns)
    }

    func isInstalled(_ kind: AssistantTurn.Kind) -> Bool {
        switch kind {
        case .code: return FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude").path)
        case .desktop: return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
        case .codex: return FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex").path)
        case .grok: return FileManager.default.fileExists(atPath: grokDaemon.path)
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.grokApp) != nil
        }
    }

    func configure(_ kinds: Set<AssistantTurn.Kind>) {
        queue.async { [self] in
            guard kinds != enabled else { return }
            enabled = kinds
            watch?.stop()
            let folders = (claudeOn ? [sessions] : []) + (codexOn ? [codexSessions] : []) + (grokOn ? [grokDaemon] : [])
            watch = folders.isEmpty || !watchesFiles ? nil : FolderWatch(folders, queue: queue) { [weak self] in self?.changed($0) }
            claude = claude.filter { kinds.contains($0.value.turn.kind) }
            if !codexOn { codex = [:] }
            if !grokOn { grok = nil } else if grok == nil { startGrok() }
            scan()
            publish()
        }
    }

    // MARK: Lectura, siempre en `queue`

    private func changed(_ paths: [String]) {
        if claudeOn, paths.contains(where: { $0.contains("/.claude/") }) { scan() }
        for path in Set(paths) where codexOn && path.contains("/.codex/") && path.hasSuffix(".jsonl") { readCodex(path) }
        if grokOn, paths.contains(where: { $0.hasSuffix("/agent-host-daemon/daemon.log") }) { readGrok() }
        if grokOn, paths.contains(where: { $0.hasSuffix("/lifecycle/last-memory.json") }) { readGrok(); checkGrok() }
        publish()
    }

    /// Revisa las sesiones abiertas. Es publica para las pruebas.
    func scan(now: Date = Date()) {
        guard claudeOn else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: sessions, includingPropertiesForKeys: nil)) ?? []
        let open = files.filter { $0.pathExtension == "json" }
        for key in claude.keys where !open.contains(where: { $0.lastPathComponent == key }) { claude[key] = nil }
        for file in open {
            let key = file.lastPathComponent
            // A medio escribir: se vuelve a leer con el proximo aviso.
            guard let data = try? Data(contentsOf: file), let session = ClaudeSession.parse(data) else { continue }
            let kind: AssistantTurn.Kind = session.desktop ? .desktop : .code
            guard enabled.contains(kind), alive(session.pid) else { claude[key] = nil; continue }
            let working = claude[key]?.turn.isDone == false
            // Mientras espera un permiso, el turno sigue. Sin turno, es solo un menu abierto.
            if session.status == "busy" || (session.status == "waiting" && working) {
                if !working || claude[key]?.turn.id != session.id {
                    claude[key] = ClaudeTurn(turn: AssistantTurn(id: session.id, kind: kind, start: session.changed, app: FrontApp.owner(of: session.pid)),
                                             log: ClaudeLog(start: session.changed), tail: conversation(session.id).map(LogTail.init))
                }
                readClaude(key)
                // La sesion lo dice enseguida; si no, la pregunta queda anotada en la conversacion.
                if let item = claude[key] {
                    claude[key]?.turn.waiting = session.asks || item.log.asks
                    claude[key]?.turn.question = item.log.question.flatMap { $0.text.isEmpty ? nil : $0 }
                }
            } else if working {
                finish(key, at: session.changed)
            }
        }
    }

    private func conversation(_ id: String) -> URL? {
        let projects = home.appendingPathComponent(".claude/projects")
        let folders = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        return folders.map { $0.appendingPathComponent("\(id).jsonl") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func readClaude(_ key: String) {
        guard var item = claude[key] else { return }
        // La conversacion de una sesion nueva se crea con el primer mensaje.
        if item.tail == nil { item.tail = conversation(item.turn.id).map(LogTail.init) }
        for line in item.tail?.lines() ?? [] { item.log.read(line) }
        item.turn.tokens = item.log.tokens
        claude[key] = item
    }

    private func finish(_ key: String, at end: Date) {
        readClaude(key)
        guard let item = claude[key] else { return }
        // Si se interrumpio, o no hubo respuesta, no hay nada que avisar.
        if item.log.interrupted || !item.log.answered {
            claude[key] = nil
        } else {
            claude[key]?.turn.end = end
            claude[key]?.turn.waiting = false
            claude[key]?.turn.question = nil
        }
    }

    private func readCodex(_ path: String, now: Date = Date()) {
        var item = codex[path] ?? (CodexLog(id: path), LogTail(url: URL(fileURLWithPath: path)), now)
        for line in item.tail.lines() { item.log.read(line) }
        item.touched = now
        codex[path] = item
    }

    /// Lee el registro entero la primera vez, para saber si algo ya estaba en marcha.
    private func startGrok() {
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.grokApp) != nil ? Self.grokApp : nil
        grok = (GrokLog(app: app), LogTail(url: grokDaemon.appendingPathComponent("daemon.log")))
        readGrok()
        checkGrok()
    }

    private func readGrok(now: Date = Date()) {
        guard var item = grok else { return }
        for line in item.tail.lines() { item.log.read(line, now: now) }
        item.log.forget(before: now.addingTimeInterval(-60))
        grok = item
    }

    /// Cuantos turnos dice el programa que corren. Si ninguno, se quitan los que quedaron abiertos.
    private func checkGrok() {
        let file = grokDaemon.appendingPathComponent("lifecycle/last-memory.json")
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let running = object["turnRunningSessions"] as? Int, let saved = object["savedAtMs"] as? Double else { return }
        grok?.log.running(running, at: Date(timeIntervalSince1970: saved / 1000))
    }

    /// Mientras hay un turno en marcha se leen los tokens nuevos y se ve si el programa sigue abierto.
    /// Sin turnos solo se lee lo nuevo de Grok Build.
    private func tick() {
        if timerEvery == Self.busyEvery {
            scan()
            // Codex no avisa si se cierra a la mitad.
            for (path, item) in codex where item.log.turn?.isDone == false && Date().timeIntervalSince(item.touched) > 600 { codex[path] = nil }
        }
        // El aviso de cambios del registro de Grok Build no siempre llega: se lee lo nuevo, que es poco.
        if grokOn { readGrok(); checkGrok() }
        publish()
    }

    private func publish() {
        let now = Date()
        let turns = (claude.values.map(\.turn) + codex.values.compactMap(\.log.turn) + (grok.map { Array($0.log.turns.values) } ?? []))
            .filter { $0.end.map { now.timeIntervalSince($0) < doneLinger } ?? true }
        let next = AssistantTurn.pick(turns)
        if let end = next?.end {
            queue.asyncAfter(deadline: .now() + end.timeIntervalSince(now) + doneLinger + 0.02) { [weak self] in self?.publish() }
        }
        // Con un turno en marcha se revisa todo cada medio segundo. Sin ninguno, el registro de Grok Build
        // igual se lee cada 2 s: queda abierto mientras crece y macOS no siempre avisa del cambio.
        let every: TimeInterval? = turns.contains(where: { !$0.isDone }) ? Self.busyEvery : grokOn ? Self.idleEvery : nil
        if every != timerEvery {
            timer?.cancel()
            timer = nil
            timerEvery = every
            if let every = every {
                let source = DispatchSource.makeTimerSource(queue: queue)
                source.schedule(deadline: .now() + every, repeating: every, leeway: .milliseconds(100))
                source.setEventHandler { [weak self] in self?.tick() }
                source.resume()
                timer = source
            }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.turns != turns { self.turns = turns }
            guard self.current != next else { return }
            if self.current?.isDone != next?.isDone || self.current?.waiting != next?.waiting || self.current?.id != next?.id {
                Log.app.notice("asistente: \(next.map { $0.isDone ? "termino" : $0.waiting ? "espera" : "trabaja" } ?? "nada", privacy: .public)")
            }
            self.current = next
        }
    }
}
