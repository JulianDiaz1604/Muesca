import Foundation

/// De que lado de la llamada viene la voz.
enum Speaker: CaseIterable {
    case me, others

    var label: String { self == .me ? "Tú" : "Los demás" }
}

/// Lo que dijo alguien, con la hora en que lo dijo.
struct SpokenLine: Equatable {
    let speaker: Speaker
    let start: Date
    let end: Date
    let text: String

    fileprivate var words: [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}

/// Lineas de una llamada, en el orden en que se dijeron aunque lleguen desordenadas.
struct TranscriptLog {
    private(set) var lines: [SpokenLine] = []
    /// Lo que se esta diciendo: todavia puede cambiar.
    private(set) var partial: [Speaker: SpokenLine] = [:]

    var isEmpty: Bool { lines.isEmpty }

    /// Responde si hay algo nuevo para guardar.
    @discardableResult
    mutating func add(_ line: SpokenLine, isFinal: Bool) -> Bool {
        let text = line.text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        let line = SpokenLine(speaker: line.speaker, start: line.start, end: line.end, text: text)
        guard isFinal else {
            partial[line.speaker] = text.isEmpty ? nil : line
            return false
        }
        partial[line.speaker] = nil
        guard !text.isEmpty else { return false }
        let index = lines.firstIndex { $0.start > line.start } ?? lines.count
        lines.insert(line, at: index)
        return true
    }

    /// Al terminar, lo que quedo a medias vale como dicho.
    mutating func closePartials() {
        for line in Speaker.allCases.compactMap({ partial[$0] }) { add(line, isFinal: true) }
    }

    /// Sin audifonos el microfono tambien oye a los demas: esas lineas no son tuyas.
    var spoken: [SpokenLine] {
        let others = lines.filter { $0.speaker == .others }
        return lines.filter { line in
            guard line.speaker == .me else { return true }
            let words = line.words
            // Con pocas palabras puede ser casualidad, como dos "si" a la vez.
            guard words.count >= 4 else { return true }
            var heard: [String: Int] = [:]
            for other in others where other.start < line.end.addingTimeInterval(1.5) && other.end > line.start.addingTimeInterval(-1.5) {
                other.words.forEach { heard[$0, default: 0] += 1 }
            }
            var same = 0
            for word in words where heard[word, default: 0] > 0 {
                heard[word]! -= 1
                same += 1
            }
            return Double(same) < Double(words.count) * 0.8
        }
    }
}

/// Pasa del tiempo del audio entregado a la hora real. El audio tiene cortes, como al cambiar de microfono.
struct AudioClock {
    /// Un corte menor es solo variacion en la entrega.
    static let slack = 0.5
    private var anchors: [(audio: Double, date: Date)] = []
    private(set) var length = 0.0

    /// Hubo un corte antes de lo que empieza a esa hora.
    func isGap(_ date: Date) -> Bool {
        guard let last = anchors.last else { return false }
        return abs(date.timeIntervalSince(last.date) - (length - last.audio)) > Self.slack
    }

    mutating func add(_ seconds: Double, at date: Date) {
        if anchors.isEmpty || isGap(date) { anchors.append((length, date)) }
        length += seconds
    }

    /// Silencio que se agrega al audio, y que no paso de verdad.
    mutating func pad(_ seconds: Double) { length += seconds }

    func date(_ time: Double) -> Date? {
        guard let anchor = anchors.last(where: { $0.audio <= time + 0.001 }) ?? anchors.first else { return nil }
        return anchor.date.addingTimeInterval(max(time - anchor.audio, 0))
    }
}

/// Un tramo de sonido, en un canal.
struct AudioChunk: Equatable {
    var samples: [Float]
    let rate: Double
    /// Cuando empezo.
    let date: Date

    var seconds: Double { Double(samples.count) / rate }
    var isSilent: Bool { !samples.contains { $0 != 0 } }
    var silenced: AudioChunk { AudioChunk(samples: [Float](repeating: 0, count: samples.count), rate: rate, date: date) }
}

/// Retiene un momento lo que oye el microfono. El silencio de la app se sabe un rato despues de pulsarlo:
/// lo que se dijo mientras tanto se borra antes de transcribirlo.
struct MicGate {
    /// Mas de lo que tarda en leerse el boton de la app.
    static let delay = 3.0
    private var held: [AudioChunk] = []

    mutating func pass(_ chunk: AudioChunk, muted: Bool) -> [AudioChunk] {
        if muted { hush() }
        held.append(muted ? chunk.silenced : chunk)
        // Por duracion y no por hora: el reloj de la Mac puede corregirse.
        var extra = held.reduce(0) { $0 + $1.seconds } - Self.delay
        var ready: [AudioChunk] = []
        while let first = held.first, extra >= first.seconds - 0.001 {
            extra -= first.seconds
            ready.append(held.removeFirst())
        }
        return ready
    }

    /// Entrega lo retenido, al terminar.
    mutating func flush() -> [AudioChunk] {
        defer { held = [] }
        return held
    }

    mutating func hush() { held = held.map(\.silenced) }
}

/// Lo que se escribe en el archivo.
enum TranscriptText {
    private static func formatter(_ format: String, _ zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: format.contains("MMMM") ? "es" : "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter
    }

    static func markdown(_ lines: [SpokenLine], service: String, started: Date, ended: Date, note: String? = nil, zone: TimeZone = .current) -> String {
        let hour = formatter("HH:mm", zone), second = formatter("HH:mm:ss", zone)
        var text = "# Transcripción de \(escape(service))\n\n"
        text += "- Fecha: \(formatter("d 'de' MMMM 'de' yyyy", zone).string(from: started))\n"
        text += "- Hora: \(hour.string(from: started)) a \(hour.string(from: ended))\n"
        text += "- Hecha en esta Mac con Muesca. Es experimental y puede tener errores.\n"
        if let note = note { text += "- \(note)\n" }
        for line in lines { text += "\n**\(second.string(from: line.start)) · \(line.speaker.label):** \(escape(line.text))\n" }
        return text
    }

    /// Sin nombres de personas: el servicio y la fecha.
    static func fileName(_ service: String, _ date: Date, zone: TimeZone = .current) -> String {
        let clean = service.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)).joined(separator: " ")
        return "\(TranscriptStore.prefix)\(clean.prefix(40)) \(formatter("yyyy-MM-dd HH.mm", zone).string(from: date))"
    }

    private static let special = Set("\\`*_[]<>#")

    static func escape(_ text: String) -> String {
        text.reduce(into: "") { result, letter in
            if special.contains(letter) { result.append("\\") }
            result.append(letter)
        }
    }

    /// El mismo texto sin las marcas.
    static func plain(_ markdown: String) -> String {
        markdown.components(separatedBy: "\n").map { line in
            let line = line.hasPrefix("# ") ? String(line.dropFirst(2)) : line
            var result = "", escaped = false
            for letter in line {
                if escaped {
                    result.append(letter)
                    escaped = false
                } else if letter == "\\" {
                    escaped = true
                } else if letter != "*" {
                    result.append(letter)
                }
            }
            return result
        }
        .joined(separator: "\n")
    }

    /// Titulo y cuerpo para Notas, que recibe HTML.
    static func note(_ markdown: String) -> (title: String, body: String) {
        var lines = plain(markdown).components(separatedBy: "\n")
        let title = lines.isEmpty ? "" : lines.removeFirst()
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return (title, lines.map { "<div>\($0.isEmpty ? "<br>" : html($0))</div>" }.joined(separator: "\n"))
    }

    static func html(_ text: String) -> String {
        [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"), ("'", "&#39;")].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}

/// La carpeta de las transcripciones. Solo la puede leer su dueno, y solo se borra lo que Muesca escribio ahi.
final class TranscriptStore {
    static let standard = URL.applicationSupportDirectory.appendingPathComponent("Muesca/Transcripts")
    static let prefix = "Transcripción "
    /// Marca de los archivos propios: sigue aunque se les cambie el nombre.
    private static let mark = "local.muesca.transcript"

    let folder: URL
    private let clock: () -> Date

    init(folder: URL = TranscriptStore.standard, clock: @escaping () -> Date = { Date() }) {
        self.folder = folder
        self.clock = clock
    }

    /// No sigue enlaces.
    private static func type(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// Una carpeta de verdad. Un enlace podria llevar a archivos de otro lugar.
    private var isReal: Bool {
        Self.type(folder) == .typeDirectory && Self.type(folder.deletingLastPathComponent()) == .typeDirectory
    }

    /// Un nombre que no este en uso.
    func place(_ name: String) -> URL {
        var url = folder.appendingPathComponent(name + ".md"), number = 2
        while Self.type(url) != nil {
            url = folder.appendingPathComponent("\(name) \(number).md")
            number += 1
        }
        return url
    }

    /// Reemplaza el archivo entero: si algo falla, queda el anterior.
    func write(_ text: String, to url: URL) throws {
        let manager = FileManager.default
        if Self.type(folder) == nil {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        guard isReal, url.deletingLastPathComponent().path == folder.path else { throw CocoaError(.fileWriteNoPermission) }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let draft = folder.appendingPathComponent(".\(UUID().uuidString)")
        guard manager.createFile(atPath: draft.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let handle = try FileHandle(forWritingTo: draft)
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
            _ = setxattr(draft.path, Self.mark, "1", 1, 0, XATTR_NOFOLLOW)
            guard rename(draft.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            try? manager.removeItem(at: draft)
            throw error
        }
    }

    /// Es una transcripcion de Muesca, en su carpeta, y no un enlace.
    func owns(_ url: URL) -> Bool {
        guard isReal, Self.type(url) == .typeRegular,
              url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path else { return false }
        return getxattr(url.path, Self.mark, nil, 0, 0, XATTR_NOFOLLOW) >= 0
            || url.pathExtension == "md" && url.lastPathComponent.precomposedStringWithCanonicalMapping.hasPrefix(Self.prefix)
    }

    /// Las que hay, de la mas vieja a la mas nueva.
    var all: [URL] {
        guard isReal else { return [] }
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return found.filter(owns).sorted { (Self.date($0) ?? .distantPast) < (Self.date($1) ?? .distantPast) }
    }

    private static func date(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.creationDate] as? Date
    }

    /// Cuando se borra. Con cero dias, nunca.
    func expiry(_ url: URL, days: Int) -> Date? {
        guard days > 0, owns(url) else { return nil }
        return Self.date(url)?.addingTimeInterval(Double(days) * 86_400)
    }

    /// Dias que le quedan, contando el de hoy.
    func daysLeft(_ url: URL, days: Int) -> Int? {
        expiry(url, days: days).map { max(Int(($0.timeIntervalSince(clock()) / 86_400).rounded(.up)), 1) }
    }

    @discardableResult
    func delete(_ url: URL) -> Bool {
        guard owns(url) else { return false }
        return (try? FileManager.default.removeItem(at: url)) != nil
    }

    /// Borra las vencidas, y los borradores que quedaron si Muesca se cerro a mitad de una escritura.
    @discardableResult
    func expire(days: Int) -> [URL] {
        let now = clock()
        if isReal {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(".") {
                let draft = folder.appendingPathComponent(name)
                if UUID(uuidString: String(name.dropFirst())) != nil, Self.type(draft) == .typeRegular { try? FileManager.default.removeItem(at: draft) }
            }
        }
        return all.filter { url in expiry(url, days: days).map { $0 <= now } == true && delete(url) }
    }
}
