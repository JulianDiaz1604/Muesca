import Combine
import Foundation

/// Transcripcion de una llamada (experimental). Solo empieza cuando la persona la pide, en cada llamada.
/// El audio se reconoce en la Mac y se descarta: lo unico que se guarda es el texto.
final class Transcriber: ObservableObject {
    enum State: Equatable {
        case off
        /// Antes de empezar, recuerda avisar a los demas.
        case reminding
        case preparing
        /// Falta el modelo del idioma. Se descarga en Ajustes, al elegirlo.
        case needsModel
        case running
        /// Termina de reconocer lo ultimo.
        case finishing
        case failed(String)
    }

    @Published private(set) var state = State.off
    /// Algo que conviene saber mientras se transcribe.
    @Published private(set) var warning: String?
    /// El idioma de esta transcripcion.
    @Published private(set) var language: String?
    @Published private(set) var micMuted = false

    var isRunning: Bool { state == .running }

    // Lo fijan los ajustes.
    var enabled = false { didSet { if !enabled { leave() } } }
    var hasShelf = true
    /// Vacio usa el idioma del sistema.
    var choice = ""
    /// La transcripcion quedo guardada.
    var onSaved: (URL) -> Void = { _ in }
    /// Termino por un problema, y la pagina de la llamada quiza ya no esta para contarlo.
    var onProblem: (String) -> Void = { _ in }
    /// Abre Ajustes en Llamadas, donde se descarga el idioma.
    var onSettings: () -> Void = {}
    /// Lee ahora si la app tiene el microfono silenciado, y avisa cuando ya se sabe.
    var reread: (@escaping () -> Void) -> Void = { _ in }

    static let nothing = "No se entendió ninguna palabra, así que no se guardó ningún archivo."
    static let needsSystem = "La transcripción necesita macOS 26 o posterior."
    static let needsShelf = "Las transcripciones se guardan en el portapapeles de Muesca. Enciéndelo en Ajustes, Portapapeles."
    /// Cuanto puede pasar sin sonido antes de avisar.
    static let patience = 20.0
    /// Cuanto se espera lo ultimo que se dijo.
    private static let closing: UInt64 = 6_000_000_000
    /// Cuanto se espera a saber si la app esta silenciada antes de transcribir lo ultimo.
    private static let rereading: UInt64 = 1_500_000_000
    private static let pause = 1.0

    /// Una transcripcion, con su archivo.
    private final class Session {
        let call: Call
        let started: Date
        var ended: Date?
        var log = TranscriptLog()
        var streams: [Speaker: SpeechStream] = [:]
        var clocks: [Speaker: AudioClock] = [:]
        var gate = MicGate()
        var service: String
        var url: URL?
        /// Ultima vez que llego sonido de verdad.
        var heard: [Speaker: Date] = [:]
        var isClosed = false

        init(call: Call, started: Date) {
            self.call = call
            self.started = started
            service = call.name
        }
    }

    private let engine: SpeechEngine
    private let audio: CallAudio
    let store: TranscriptStore
    private let clock: () -> Date
    private let log: (String) -> Void
    private var call: Call?
    /// La llamada en la que ya se mostro el recordatorio.
    private var reminded: Date?
    private var session: Session?
    /// Cambia con cada intento: lo que responde tarde no cuenta.
    private var turn = 0
    private var opening: [SpeechStream] = []
    /// Lo ultimo que mostro la app sobre su microfono. Si deja de verse, vale lo ultimo.
    private var appMuted = false
    private var systemMuted = false
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    init(engine: SpeechEngine = SystemSpeech(), audio: CallAudio = SystemCallAudio(), store: TranscriptStore = TranscriptStore(),
         clock: @escaping () -> Date = { Date() }, log: @escaping (String) -> Void = { Log.app.notice("transcripcion: \($0, privacy: .public)") }) {
        self.engine = engine
        self.audio = audio
        self.store = store
        self.clock = clock
        self.log = log
        audio.onChunk = { [weak self] in self?.took($0, $1) }
        audio.onProblem = { [weak self] in self?.stop($0) }
    }

    /// Para las imagenes de las pruebas.
    func preview(_ state: State, language: String? = "es-MX", warning: String? = nil) {
        self.state = state
        self.language = language
        self.warning = warning
    }

    /// Sigue la llamada en curso y los ajustes.
    func follow(_ calls: Calls, _ settings: Prefs) {
        calls.$call.sink { [weak self] in self?.follow($0) }.store(in: &bag)
        calls.muteChanges.sink { [weak self] in self?.mute(app: $0.app, system: $0.system) }.store(in: &bag)
        reread = { [weak calls] done in calls?.look(done) }
        settings.$calls.combineLatest(settings.$callTranscribe).map { $0 && $1 }.removeDuplicates()
            .sink { [weak self] in self?.enabled = $0 }.store(in: &bag)
        settings.$shelf.sink { [weak self] in self?.hasShelf = $0 }.store(in: &bag)
        settings.$transcriptLanguage.sink { [weak self] in self?.choice = $0 }.store(in: &bag)
        // Mientras se transcribe, los botones de la app se leen seguido: hay que saber enseguida si se silencio.
        $state.map { [.preparing, .running].contains($0) }.removeDuplicates().dropFirst()
            .sink { [weak self, weak calls] on in
                guard let self = self else { return }
                calls?.watch(ObjectIdentifier(self), on)
            }
            .store(in: &bag)
    }

    // MARK: Que pasa afuera

    func follow(_ next: Call?) {
        let next = next?.stage == .active ? next : nil
        let isSame = next != nil && next?.started == call?.started
        call = next
        if isSame {
            // El servicio web se sabe un rato despues de empezar.
            if let name = next?.name { session?.service = name }
            return
        }
        leave()
        mute(app: false, system: systemMuted)
    }

    func mute(app: Bool?, system: Bool) {
        if let app = app { appMuted = app }
        systemMuted = system
        let muted = appMuted || systemMuted
        if muted { session?.gate.hush() }
        if micMuted != muted { micMuted = muted }
    }

    /// Se termino la llamada, se apago el ajuste o se oculto la isla.
    func leave() {
        switch state {
        case .running: stop()
        case .finishing, .off: break
        default: cancel()
        }
    }

    // MARK: Lo que pide la persona

    /// El boton de la llamada.
    func press() {
        switch state {
        case .off, .failed: request()
        case .running: stop()
        case .reminding, .preparing, .needsModel: cancel()
        case .finishing: break
        }
    }

    private func request() {
        guard enabled, let call = call else { return }
        guard hasShelf else { return state = .failed(Self.needsShelf) }
        if reminded == call.started { begin() } else { state = .reminding }
    }

    /// Empezar, o ir a descargar el idioma.
    func accept() {
        switch state {
        case .reminding:
            reminded = call?.started
            begin()
        case .needsModel:
            cancel()
            onSettings()
        default: break
        }
    }

    /// Deja de prepararse, o cierra el mensaje.
    func cancel() {
        guard state != .running, state != .finishing else { return }
        turn += 1
        dropOpening()
        if state != .off { state = .off }
    }

    private func dropOpening() {
        opening.forEach { $0.cancel() }
        opening = []
    }

    // MARK: Empezar

    private func begin() {
        guard enabled, let call = call, let source = call.source else { return cancel() }
        turn += 1
        let turn = self.turn
        state = .preparing
        warning = nil
        let choice = self.choice
        Task { @MainActor [weak self, engine, audio] in
            guard let language = await engine.resolve(choice) else {
                guard #available(macOS 26, *) else { self?.fail(Self.needsSystem, turn); return }
                self?.fail("No hay reconocimiento de voz en esta Mac para \(choice.isEmpty ? "el idioma del sistema" : SpeechLanguage.name(choice)). Elige otro en Ajustes, Llamadas.", turn)
                return
            }
            guard self?.turn == turn else { return }
            self?.language = language
            switch await engine.readiness(language) {
            case .ready: break
            case .unsupported:
                self?.fail("Esta Mac no puede reconocer \(SpeechLanguage.name(language)) sin conexión, así que no se transcribe. Elige otro idioma en Ajustes, Llamadas.", turn)
                return
            case .needsModel:
                guard self?.turn == turn else { return }
                self?.state = .needsModel
                return
            }
            guard self?.turn == turn else { return }
            guard await audio.permission() else {
                self?.fail(SystemCallAudio.denied, turn)
                return
            }
            guard self?.turn == turn else { return }
            guard let self = self, self.turn == turn else { return }
            let session = Session(call: call, started: self.clock())
            do {
                for speaker in Speaker.allCases {
                    let stream = try await engine.open(language, heard: { [weak self, weak session] result in
                        if let session = session { self?.heard(result, speaker, session) }
                    }, failed: { [weak self, weak session] in
                        guard let session = session, self?.session === session else { return }
                        self?.stop("El reconocimiento de voz se detuvo. Lo transcrito quedó guardado.")
                    })
                    guard self.turn == turn else { return stream.cancel() }
                    session.streams[speaker] = stream
                    self.opening.append(stream)
                }
            } catch {
                self.fail("No se pudo iniciar el reconocimiento de voz.", turn)
                return
            }
            if let problem = audio.start(source) {
                self.fail(problem, turn)
                return
            }
            self.run(session)
        }
    }

    private func fail(_ message: String, _ turn: Int) {
        guard self.turn == turn else { return }
        dropOpening()
        log("no se pudo empezar")
        state = .failed(message)
    }

    private func run(_ session: Session) {
        opening = []
        session.service = call?.name ?? session.service
        self.session = session
        state = .running
        log("empezo")
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Mientras corre

    private func took(_ speaker: Speaker, _ chunk: AudioChunk) {
        guard state == .running, let session = session else { return }
        let muted = speaker == .me && micMuted
        if !chunk.isSilent, !muted { session.heard[speaker] = clock() }
        for chunk in speaker == .me ? session.gate.pass(chunk, muted: muted) : [chunk] { feed(chunk, speaker, session) }
        if warning != nil { check(session) }
    }

    private func feed(_ chunk: AudioChunk, _ speaker: Speaker, _ session: Session) {
        guard let stream = session.streams[speaker] else { return }
        var clock = session.clocks[speaker] ?? AudioClock()
        if clock.isGap(chunk.date) {
            // Un silencio separa lo de antes y lo de despues del corte.
            stream.feed(AudioChunk(samples: [Float](repeating: 0, count: Int(chunk.rate * Self.pause)), rate: chunk.rate, date: chunk.date))
            clock.pad(Self.pause)
        }
        clock.add(chunk.seconds, at: chunk.date)
        session.clocks[speaker] = clock
        stream.feed(chunk)
    }

    /// Avisa si una de las dos partes no se oye.
    func tick() {
        if let session = session, state == .running { check(session) }
    }

    private func check(_ session: Session) {
        let now = clock()
        guard now.timeIntervalSince(session.started) >= Self.patience else { return }
        var next: String?
        // Sin el permiso de audio macOS no avisa: entrega silencio.
        if session.heard[.others] == nil {
            next = "No se oye a los demás. Revisa el permiso de audio del sistema."
        } else if session.heard[.me] == nil, !micMuted {
            next = "Tu micrófono no entrega sonido."
        }
        if next != warning { warning = next }
    }

    private func heard(_ result: SpeechResult, _ speaker: Speaker, _ session: Session) {
        guard !session.isClosed, let clock = session.clocks[speaker], let start = clock.date(result.start), let end = clock.date(result.end) else { return }
        let line = SpokenLine(speaker: speaker, start: start, end: max(end, start), text: result.text)
        if session.log.add(line, isFinal: result.isFinal) { save(session) }
    }

    // MARK: Guardar

    /// Se escribe con cada frase: si Muesca se cierra de golpe se pierde poco.
    private func save(_ session: Session) {
        let lines = session.log.spoken
        guard !lines.isEmpty else { return }
        let url = session.url ?? store.place(TranscriptText.fileName(session.service, session.started))
        let note = session.heard[.others] == nil ? "No se pudo escuchar a los demás: solo está tu voz."
            : session.heard[.me] == nil ? "Tu micrófono no se escuchó o estuvo silenciado: solo están los demás." : nil
        let text = TranscriptText.markdown(lines, service: session.service, started: session.started, ended: session.ended ?? clock(), note: note)
        do {
            try store.write(text, to: url)
            session.url = url
        } catch {
            log("no se pudo guardar")
            if state == .running { stop("No se pudo guardar la transcripción en el disco.") }
        }
    }

    // MARK: Terminar

    /// Un clic la detiene. Con mensaje, termino por un problema.
    func stop(_ problem: String? = nil) {
        guard state == .running, let session = session else { return }
        state = .finishing
        warning = nil
        session.ended = clock()
        timer?.invalidate()
        timer = nil
        audio.stop()
        let byHand = problem == nil && call?.started == session.call.started
        Task { @MainActor [weak self] in
            if byHand { await self?.release(session) }
            let ends = session.streams.values.map { stream in Task { @MainActor in await stream.finish() } }
            let all = Task { for end in ends { await end.value } }
            // Si el reconocedor no responde, no se espera para siempre.
            await Self.wait(all, limit: Self.closing)
            self?.close(session, problem)
        }
    }

    /// Lo ultimo que oyo el microfono sigue retenido. Se transcribe solo si la app confirma que no estaba silenciada:
    /// si no contesta, o la llamada ya termino, se descarta.
    private func release(_ session: Session) async {
        let answer = Answer()
        reread { answer.came = true }
        let limit = Date().addingTimeInterval(Double(Self.rereading) / 1_000_000_000)
        while !answer.came, Date() < limit { try? await Task.sleep(nanoseconds: 30_000_000) }
        guard answer.came, !micMuted, !session.isClosed, enabled, call?.started == session.call.started else { return }
        for chunk in session.gate.flush() { feed(chunk, .me, session) }
    }

    private final class Answer { var came = false }

    /// Espera la tarea, pero no mas de ese tiempo.
    private static func wait(_ task: Task<Void, Never>, limit: UInt64) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let lock = NSLock()
            var waiting: CheckedContinuation<Void, Never>? = done
            func finish() {
                lock.lock()
                let next = waiting
                waiting = nil
                lock.unlock()
                next?.resume()
            }
            Task {
                await task.value
                finish()
            }
            Task {
                try? await Task.sleep(nanoseconds: limit)
                finish()
            }
        }
    }

    private func close(_ session: Session, _ problem: String?) {
        guard !session.isClosed else { return }
        session.log.closePartials()
        save(session)
        session.isClosed = true
        session.streams.values.forEach { $0.cancel() }
        session.streams = [:]
        if self.session === session { self.session = nil }
        let isOver = call?.started != session.call.started
        let message = problem ?? (session.url == nil ? Self.nothing : nil)
        state = isOver ? .off : message.map(State.failed) ?? .off
        log("termino con \(session.log.lines.count) lineas")
        if let url = session.url { onSaved(url) }
        if isOver || message == Self.nothing, let message = message { onProblem(message) }
    }

    /// Muesca se cierra: se guarda lo que haya, sin esperar.
    func quit() {
        guard let session = session, !session.isClosed else { return }
        timer?.invalidate()
        audio.stop()
        session.ended = session.ended ?? clock()
        close(session, nil)
    }
}
