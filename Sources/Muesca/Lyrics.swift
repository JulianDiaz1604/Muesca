import Foundation

/// Una linea de la letra, con el momento de cada palabra si se conoce.
struct LyricLine: Equatable {
    struct Word: Equatable {
        var text: String
        var start: Double
    }

    var text: String
    var start: Double
    var end: Double?
    var words: [Word] = []

    /// Primera palabra de los coros, si la linea termina en un parentesis. Se dibujan mas chicos.
    var backing: Int? {
        guard words.last?.text.trimmingCharacters(in: .whitespaces).hasSuffix(")") == true,
              let index = words.lastIndex(where: { $0.text.hasPrefix("(") }), index > 0 else { return nil }
        return index
    }

    /// Cuanto se canto de cada palabra, de 0 a 1.
    func progress(of index: Int, at time: Double, lineEnd: Double) -> Double {
        let start = words[index].start
        let end = index + 1 < words.count ? words[index + 1].start : max(lineEnd, start + 0.2)
        return min(max((time - start) / max(end - start, 0.05), 0), 1)
    }
}

enum LyricsParser {
    /// Formato LRC: "[01:02.34] texto". Una linea puede llevar varias marcas.
    static func lrc(_ text: String) -> [LyricLine] {
        let mark = #/\[(\d+):(\d+(?:\.\d+)?)\]/#
        var lines: [LyricLine] = []
        for row in text.components(separatedBy: .newlines) {
            let words = row.replacing(mark, with: "").trimmingCharacters(in: .whitespaces)
            for match in row.matches(of: mark) {
                lines.append(LyricLine(text: words, start: (Double(match.1) ?? 0) * 60 + (Double(match.2) ?? 0)))
            }
        }
        return lines.sorted { $0.start < $1.start }
    }

    /// Letra con tiempos por palabra de LRCLIB. Es YAML, pero siempre con la misma forma, asi que
    /// se lee solo esa parte.
    static func timed(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        var inside = false
        var word = false
        for row in text.components(separatedBy: "\n") {
            if let first = row.first, first != " ", first != "-" { inside = row.hasPrefix("lines:"); continue }
            guard inside else { continue }
            var entry = row.trimmingCharacters(in: .whitespaces)
            if entry == "words:" { continue }
            if entry.hasPrefix("- ") {
                entry.removeFirst(2)
                word = row.hasPrefix("  ")
                if !word { lines.append(LyricLine(text: "", start: 0)) } else if !lines.isEmpty {
                    lines[lines.count - 1].words.append(LyricLine.Word(text: "", start: 0))
                }
            }
            guard let last = lines.indices.last, let colon = entry.firstIndex(of: ":") else { continue }
            let key = entry[..<colon]
            let value = scalar(entry[entry.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            let seconds = (Double(value) ?? 0) / 1000
            if word, let index = lines[last].words.indices.last {
                if key == "text" { lines[last].words[index].text = value }
                if key == "start_ms" { lines[last].words[index].start = seconds }
            } else {
                if key == "text" { lines[last].text = value }
                if key == "start_ms" { lines[last].start = seconds }
                if key == "end_ms" { lines[last].end = seconds }
            }
        }
        return lines.sorted { $0.start < $1.start }
    }

    private static func scalar(_ value: String) -> String {
        guard value.count >= 2, let quote = value.first, quote == value.last, quote == "'" || quote == "\"" else { return value }
        let inner = String(value.dropFirst().dropLast())
        return quote == "'" ? inner.replacingOccurrences(of: "''", with: "'")
            : inner.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// Linea que se canta en ese momento. Nulo antes de la primera.
    static func index(at time: Double, in lines: [LyricLine]) -> Int? {
        lines.lastIndex { $0.start <= time }
    }

    /// Agrega una linea vacia en las pausas largas, donde van los tres puntos, y quita las vacias cortas.
    static func withPauses(_ lines: [LyricLine], minimum: Double = 5) -> [LyricLine] {
        var result: [LyricLine] = []
        var silence: Double? = 0
        for line in lines {
            if line.text.isEmpty {
                silence = silence ?? line.start
                continue
            }
            if let start = silence, line.start - start >= minimum {
                result.append(LyricLine(text: "", start: start, end: line.start))
            }
            result.append(line)
            silence = line.end
        }
        return result
    }

    /// "Cancion (feat. Alguien) - Remastered 2011" se busca como "Cancion".
    static func simpleTitle(_ title: String) -> String {
        let simple = title
            .replacing(#/\s*[\(\[][^\)\]]*(feat|ft\.|with|remaster|version|edit)[^\)\]]*[\)\]]/#.ignoresCase(), with: "")
            .replacing(#/\s+-\s+.*(remaster|version|edit|mono|stereo).*$/#.ignoresCase(), with: "")
            .trimmingCharacters(in: .whitespaces)
        return simple.isEmpty ? title : simple
    }
}

/// Letra sincronizada de LRCLIB, gratis y sin clave. Recibe el titulo, el artista y la duracion
/// de la cancion, y solo se consulta con la Mac bloqueada y la letra prendida en Ajustes.
final class LyricsService: ObservableObject {
    @Published private(set) var lines: [LyricLine] = []
    private var song: String?
    private var cache: [String: [LyricLine]] = [:]
    private let session = URLSession(configuration: .ephemeral)

    /// Para las imagenes de las pruebas, sin conexion.
    convenience init(preview: [LyricLine]) {
        self.init()
        lines = preview
    }

    func load(_ track: Track?) {
        guard let track = track, !track.title.isEmpty, !track.artist.isEmpty, track.duration > 0 else { return clear() }
        guard song != track.id else { return }
        song = track.id
        lines = cache[track.id] ?? []
        guard cache[track.id] == nil else { return }
        var titles = [LyricsParser.simpleTitle(track.title)]
        if titles[0] != track.title { titles.append(track.title) }
        fetch(track, titles: titles)
    }

    func clear() {
        song = nil
        if !lines.isEmpty { lines = [] }
    }

    private struct Answer: Decodable {
        var syncedLyrics: String?
        var lyricsfile: String?
        var duration: Double?
        var hasWordSync: Bool?

        var lines: [LyricLine] {
            let timed = lyricsfile.map(LyricsParser.timed) ?? []
            return LyricsParser.withPauses(timed.isEmpty ? syncedLyrics.map(LyricsParser.lrc) ?? [] : timed)
        }
    }

    private func fetch(_ track: Track, titles: [String]) {
        guard let title = titles.first else { return }
        var parts = URLComponents(string: "https://lrclib.net/api/get")!
        parts.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: track.artist),
                            URLQueryItem(name: "duration", value: String(Int(track.duration.rounded())))]
        // URLComponents deja el "+" tal cual, y el servidor lo lee como un espacio.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 15
        request.setValue("LyricsClient/1.0", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: request) { [weak self] data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode
            let found = status == 200 ? data.flatMap { try? JSONDecoder().decode(Answer.self, from: $0) }?.lines ?? [] : []
            DispatchQueue.main.async {
                guard let self = self, self.song == track.id else { return }
                if found.isEmpty, status == 404 || status == 200, titles.count > 1 {
                    return self.fetch(track, titles: Array(titles.dropFirst()))
                }
                if !found.contains(where: { !$0.words.isEmpty }), status == 200 || status == 404 {
                    return self.searchTimed(track, title: titles[0], fallback: found)
                }
                Log.app.notice("letra: \(found.count) lineas, respuesta \(status ?? 0)")
                // Un fallo de red no se guarda, asi se vuelve a intentar.
                if status == 200 || status == 404 { self.cache[track.id] = found } else { self.song = nil }
                self.lines = found
            }
        }.resume()
    }

    /// Otra version de la misma cancion puede tener los tiempos por palabra.
    private func searchTimed(_ track: Track, title: String, fallback: [LyricLine]) {
        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        parts.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: track.artist)]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 15
        request.setValue("LyricsClient/1.0", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: request) { [weak self] data, response, _ in
            let answers = data.flatMap { try? JSONDecoder().decode([Answer].self, from: $0) }
            let close = (answers ?? []).filter { abs(($0.duration ?? 0) - track.duration) <= 2 }
            let timed = close.first { $0.hasWordSync == true }?.lines ?? []
            let lines = !timed.isEmpty ? timed : !fallback.isEmpty ? fallback : close.map(\.lines).first { !$0.isEmpty } ?? []
            DispatchQueue.main.async {
                guard let self = self, self.song == track.id else { return }
                Log.app.notice("letra: \(lines.count) lineas, por palabra \(!timed.isEmpty)")
                if answers != nil { self.cache[track.id] = lines } else if lines.isEmpty { self.song = nil }
                self.lines = lines
            }
        }.resume()
    }
}
