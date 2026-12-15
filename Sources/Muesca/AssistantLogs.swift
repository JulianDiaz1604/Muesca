import Foundation

/// Lo que pregunta un asistente mientras espera.
struct AssistantQuestion: Equatable {
    var text: String
    var options: [String] = []

    /// Primera pregunta de AskUserQuestion, o la aprobacion de un plan.
    static func parse(_ block: [String: Any]) -> AssistantQuestion? {
        let input = block["input"] as? [String: Any] ?? [:]
        switch block["name"] as? String {
        case "AskUserQuestion":
            guard let first = (input["questions"] as? [[String: Any]])?.first, let text = first["question"] as? String else { return nil }
            let options = (first["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
            return AssistantQuestion(text: text, options: options)
        case "ExitPlanMode":
            return AssistantQuestion(text: "¿Apruebas el plan?")
        default:
            return nil
        }
    }
}

/// Un turno de un asistente de codigo: desde el pedido hasta la respuesta.
struct AssistantTurn: Equatable {
    enum Kind: CaseIterable {
        /// Claude Code en la terminal o en un editor, y las sesiones de la app de escritorio.
        /// Grok Build (antes Cursor): los agentes del editor y de su ventana de agentes.
        case code, desktop, codex, grok

        var isClaude: Bool { self == .code || self == .desktop }
        /// Claude Code y Claude Desktop son el mismo agente.
        var family: Kind { isClaude ? .code : self }
    }

    /// Sesion a la que pertenece.
    var id: String
    var kind: Kind
    var start: Date
    var tokens = 0
    var end: Date?
    /// Hizo una pregunta o pidio un permiso, y no sigue hasta que le respondan.
    var waiting = false
    /// Lo que pregunta, si se sabe. Un permiso pendiente no lo anota.
    var question: AssistantQuestion?
    /// App donde corre, si se conoce: la terminal, el editor o Claude Desktop.
    var app: String?

    var isDone: Bool { end != nil }

    /// El que acaba de terminar, el que espera una respuesta, o el que empezo ultimo.
    static func pick(_ turns: [AssistantTurn]) -> AssistantTurn? {
        turns.filter(\.isDone).max { $0.end! < $1.end! }
            ?? turns.filter(\.waiting).max { $0.start < $1.start }
            ?? turns.max { $0.start < $1.start }
    }

    /// Al costado del notch entran 5 caracteres: el resto queda tapado.
    static func short(tokens: Int) -> String {
        switch tokens {
        case ..<1000: return "\(tokens)"
        case ..<99_950: return String(format: "%.1fk", locale: Locale(identifier: "en_US_POSIX"), Double(tokens) / 1000)
        case ..<999_500: return "\(Int((Double(tokens) / 1000).rounded()))k"
        default: return String(format: "%.1fM", locale: Locale(identifier: "en_US_POSIX"), Double(tokens) / 1_000_000)
        }
    }

    static func short(seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60):" + String(format: "%02d", total % 60) }
        return "\(total / 3600)h\(total % 3600 / 60)m"
    }
}

private enum LogDate {
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func parse(_ text: Any?) -> Date? { (text as? String).flatMap(formatter.date(from:)) }
}

/// Lo que Claude Code anota de cada sesion abierta: si trabaja, espera o esta libre.
struct ClaudeSession: Equatable {
    var id: String
    var pid: Int32
    var status: String
    /// Que espera. Un menu abierto por la persona no es una pregunta.
    var waitingFor: String?
    var desktop = false
    var changed: Date

    var asks: Bool { status == "waiting" && waitingFor != "dialog open" }

    static func parse(_ data: Data) -> ClaudeSession? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["sessionId"] as? String, let pid = object["pid"] as? Int else { return nil }
        let changed = (object["statusUpdatedAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return ClaudeSession(id: id, pid: Int32(truncatingIfNeeded: pid), status: object["status"] as? String ?? "",
                             waitingFor: object["waitingFor"] as? String,
                             desktop: (object["entrypoint"] as? String)?.hasPrefix("claude-desktop") == true,
                             changed: changed ?? Date())
    }
}

/// Tokens de un turno de Claude Code, sumados de la conversacion que guarda en la Mac.
struct ClaudeLog {
    let start: Date
    /// Cada respuesta se anota varias veces, una por bloque, con el mismo total.
    private var messages: [String: Int] = [:]
    private(set) var interrupted = false
    /// Preguntas con opciones que todavia no tienen respuesta.
    private var questions: [String: AssistantQuestion] = [:]
    private var order: [String] = []

    init(start: Date) { self.start = start }

    var asks: Bool { !questions.isEmpty }
    /// La ultima pregunta sin respuesta.
    var question: AssistantQuestion? { order.last { questions[$0] != nil }.flatMap { questions[$0] } }

    var tokens: Int { messages.values.reduce(0, +) }
    var answered: Bool { !messages.isEmpty }

    mutating func read(_ line: Data) {
        // Casi todas las lineas son de otra cosa, y algunas son muy grandes.
        let usage = line.range(of: Data("\"output_tokens\"".utf8)) != nil
        guard usage || !questions.isEmpty || line.range(of: Data("[Request interrupted".utf8)) != nil,
              let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              entry["isSidechain"] as? Bool != true,
              let date = LogDate.parse(entry["timestamp"]), date >= start.addingTimeInterval(-1),
              let message = entry["message"] as? [String: Any] else { return }
        let blocks = message["content"] as? [[String: Any]] ?? []
        for block in blocks {
            if ["AskUserQuestion", "ExitPlanMode"].contains(block["name"] as? String), let id = block["id"] as? String {
                questions[id] = AssistantQuestion.parse(block) ?? AssistantQuestion(text: "")
                order.append(id)
            }
            if let id = block["tool_use_id"] as? String { questions[id] = nil }
        }
        if entry["type"] as? String == "assistant", let id = message["id"] as? String,
           let count = (message["usage"] as? [String: Any])?["output_tokens"] as? Int {
            messages[id] = max(messages[id] ?? 0, count)
        } else if entry["type"] as? String == "user" {
            let texts = blocks.compactMap { $0["text"] as? String } + [message["content"] as? String].compactMap { $0 }
            if texts.contains(where: { $0.hasPrefix("[Request interrupted") }) { interrupted = true }
        }
    }
}

/// Turnos de Codex, segun el registro de cada sesion.
struct CodexLog {
    let id: String
    private(set) var turn: AssistantTurn?
    private var total = 0
    private var base = 0

    init(id: String) { self.id = id }

    mutating func read(_ line: Data) {
        guard line.range(of: Data("\"event_msg\"".utf8)) != nil,
              let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              entry["type"] as? String == "event_msg", let date = LogDate.parse(entry["timestamp"]),
              let event = entry["payload"] as? [String: Any] else { return }
        switch event["type"] as? String {
        case "task_started", "turn_started":
            base = total
            turn = AssistantTurn(id: id, kind: .codex, start: date)
        case "token_count":
            let usage = (event["info"] as? [String: Any])?["total_token_usage"] as? [String: Any]
            guard let count = usage?["output_tokens"] as? Int else { return }
            total = count
            if turn?.isDone == false { turn?.tokens = max(0, total - base) }
        case "task_complete", "turn_complete":
            if turn?.isDone == false { turn?.end = date }
        case "turn_aborted":
            turn = nil
        default:
            break
        }
    }
}

/// Turnos de Grok Build (antes Cursor), segun el registro del programa que corre sus agentes
/// (`~/.grok/agent-host-daemon/daemon.log`). El editor y la ventana de agentes usan el mismo.
struct GrokLog {
    /// Por conversacion.
    private(set) var turns: [String: AssistantTurn] = [:]
    /// Pedido en marcha de cada conversacion: el turno termina con el suyo, no con otro que se relee.
    private var requests: [String: String] = [:]
    /// Permisos y preguntas sin responder: de cada herramienta, la conversacion que espera.
    private var asking: [String: String] = [:]
    /// Las lineas con hora la traen al principio; las otras toman la ultima vista.
    private var last: Date?
    /// Primera anotacion seguida del programa que dijo que no corria ningun turno.
    private var idleSince: Date?
    /// App donde se ven, para abrirla con un clic.
    var app: String?

    init(app: String? = nil) { self.app = app }

    private static let ended = try! NSRegularExpression(pattern: #"agent_host\.([0-9A-Fa-f-]+)\.([0-9A-Fa-f-]+)/agent_host\.turn"#)
    private static let output = try! NSRegularExpression(pattern: #"outputTokens"?\s*[:=]\s*(\d+)"#)

    /// Valor de texto de una clave, escrita `"clave":"valor"` o `clave: "valor"`.
    static func field(_ name: String, in line: String) -> String? {
        guard let start = line.range(of: name) else { return nil }
        var rest = line[start.upperBound...].drop { $0 == "\"" || $0 == " " }
        guard rest.first == ":" || rest.first == "=" else { return nil }
        rest = rest.dropFirst().drop { $0 == " " }
        guard rest.first == "\"" else { return nil }
        return rest.dropFirst().prefix { $0 != "\"" }.isEmpty ? nil : String(rest.dropFirst().prefix { $0 != "\"" })
    }

    mutating func read(_ data: Data, now: Date = Date()) {
        // Casi todas las lineas son de otra cosa.
        let started = data.range(of: Data("Selected Agent Host turn runtime".utf8)) != nil
        let finished = data.range(of: Data("Turn terminal blob reads".utf8)) != nil
        let tokens = data.range(of: Data("Setting token details".utf8)) != nil
        // Pide permiso para un comando, o usa la herramienta de preguntar.
        let asks = ["requesting shell approval", "native approval requested"].contains { data.range(of: Data($0.utf8)) != nil }
            || (data.range(of: Data("nal.tool_call.start".utf8)) != nil && data.range(of: Data("AskQuestion".utf8)) != nil)
        // Le respondieron: se permitio, se rechazo o la herramienta termino.
        let answered = ["approval gate allowed", "skipped local approval", "denied", "rejected", "nal.tool_call.success", "nal.tool_call.failure"]
            .contains { data.range(of: Data($0.utf8)) != nil }
        // Por si la respuesta no se anoto: si vuelve a pensar, ya no espera. (Los tokens no sirven:
        // se anotan justo despues del pedido de permiso.)
        let resumed = ["RunInference attempt opened", "Running step"].contains { data.range(of: Data($0.utf8)) != nil }
        if resumed, !asking.isEmpty {
            for id in Set(asking.values) { turns[id]?.waiting = false }
            asking = [:]
        }
        if data.count > 24, data.first.map({ $0 >= 0x30 && $0 <= 0x39 }) == true,
           let date = LogDate.parse(String(decoding: data.prefix(24), as: UTF8.self)) {
            last = date
        }
        guard started || finished || tokens || asks || answered else { return }
        let line = String(decoding: data, as: UTF8.self)
        let range = NSRange(line.startIndex..., in: line)
        // El mismo evento sale con hora y `ctx=agent_host.<conversacion>.<pedido>/agent_host.turn meta={clave: "valor"}`,
        // o sin hora y con JSON (`{"clave":"valor"}`): se leen los dos.
        let context = Self.ended.firstMatch(in: line, range: range)
        func group(_ index: Int) -> String? {
            context.flatMap { Range($0.range(at: index), in: line) }.map { String(line[$0]) }
        }
        if started, let id = Self.field("conversationId", in: line) ?? group(1) {
            // Otro pedido mientras trabaja sigue el mismo turno.
            if turns[id]?.isDone != false {
                turns[id] = AssistantTurn(id: id, kind: .grok, start: last ?? now, app: app)
            }
            idleSince = nil
            requests[id] = Self.field("generationUUID", in: line) ?? group(2)
        } else if finished, let session = group(1) ?? Self.field("sessionId", in: line),
                  let request = group(2) ?? Self.field("turnId", in: line),
                  turns[session]?.isDone == false, requests[session].map({ $0 == request }) ?? true {
            turns[session]?.end = last ?? now
            turns[session]?.waiting = false
            requests[session] = nil
            asking = asking.filter { $0.value != session }
        } else if asks, let tool = Self.tool(in: line),
                  // Tampoco dice de que conversacion es: la ultima que empezo.
                  let id = turns.values.filter({ !$0.isDone }).max(by: { $0.start < $1.start })?.id {
            asking[tool] = id
            turns[id]?.waiting = true
        } else if answered, let tool = Self.tool(in: line), let id = asking.removeValue(forKey: tool) {
            if !asking.values.contains(id) { turns[id]?.waiting = false }
        } else if tokens, let match = Self.output.firstMatch(in: line, range: range),
                  let count = Range(match.range(at: 1), in: line).flatMap({ Int(line[$0]) }),
                  // La linea no dice de que conversacion es: va a la ultima que empezo.
                  let id = turns.values.filter({ !$0.isDone }).max(by: { $0.start < $1.start })?.id {
            turns[id]?.tokens += count
        }
    }

    /// Herramienta de la linea. El id sigue con `\n` y otra parte que no siempre se escribe igual: se usa la primera.
    private static func tool(in line: String) -> String? {
        guard let id = field("toolCallId", in: line) ?? field("toolId", in: line) else { return nil }
        return id.components(separatedBy: "\\").first
    }

    /// El programa anota cada minuto cuantos turnos corren. A veces anota cero con un turno en marcha,
    /// asi que un turno abierto solo se da por perdido si dos anotaciones seguidas dicen cero
    /// y el registro no escribio nada entre las dos.
    mutating func running(_ count: Int, at date: Date) {
        guard count == 0 else { idleSince = nil; return }
        guard let first = idleSince else { idleSince = date; return }
        // La misma anotacion se relee cada medio segundo.
        guard date > first else { return }
        if let last = last, last > first {
            idleSince = date
            return
        }
        idleSince = nil
        for (id, turn) in turns where !turn.isDone && turn.start < first.addingTimeInterval(-5) {
            turns[id] = nil
            requests[id] = nil
            asking = asking.filter { $0.value != id }
        }
    }

    /// Lo que ya termino hace rato no hace falta guardarlo.
    mutating func forget(before date: Date) {
        turns = turns.filter { $0.value.end.map { $0 >= date } ?? true }
    }
}

/// Lee lo nuevo de un archivo que solo crece, linea por linea.
struct LogTail {
    let url: URL
    private var offset: UInt64?
    private var rest = Data()
    /// La primera vez alcanza con el final: hay conversaciones de mas de 100 MB.
    private static let first: UInt64 = 20_000_000

    init(url: URL) { self.url = url }

    mutating func lines() -> [Data] {
        guard let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return [] }
        if offset.map({ $0 > size }) == true { offset = nil; rest = Data() }
        let from = offset ?? (size > Self.first ? size - Self.first : 0)
        guard size > from, (try? file.seek(toOffset: from)) != nil, let data = try? file.read(upToCount: Int(size - from)) else { return [] }
        offset = from + UInt64(data.count)
        rest.append(data)
        guard let last = rest.lastIndex(of: 10) else { return [] }
        let complete = rest[rest.startIndex..<last]
        rest = Data(rest[rest.index(after: last)...])
        return complete.split(separator: 10).map { Data($0) }
    }
}
