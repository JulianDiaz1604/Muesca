import AVFoundation
import AppKit
import CoreImage
import SwiftUI

/// Busca la caratula animada en las paginas publicas de Apple Music.
enum MotionSearch {
    struct Song: Decodable {
        var trackName: String?
        var artistName: String?
        var trackTimeMillis: Double?
        var collectionId: Int?
        var collectionViewUrl: String?
        var trackExplicitness: String?
    }

    struct Album: Equatable {
        var id: Int
        /// Nombre del disco en la direccion. Sin el, Apple responde con una redireccion mas.
        var name: String

        func page(in country: String) -> URL? { URL(string: "https://music.apple.com/\(country)/album/\(name)/\(id)") }
    }

    /// Discos de las canciones que coinciden en titulo, artista y duracion, sin repetir.
    static func albums(for title: String, artist: String, duration: Double, in songs: [Song]) -> [Album] {
        var found: [Album] = []
        for song in songs {
            guard let id = song.collectionId, matches(song, title: title, artist: artist, duration: duration),
                  !found.contains(where: { $0.id == id }) else { continue }
            let slug = song.collectionViewUrl?.firstMatch(of: #/\/album\/([^\/?]+)\/\d+/#).map { String($0.1) }
            found.append(Album(id: id, name: slug ?? "x"))
        }
        return found
    }

    static func matches(_ song: Song, title: String, artist: String, duration: Double) -> Bool {
        guard let name = song.trackName, let by = song.artistName, let millis = song.trackTimeMillis else { return false }
        return key(plain(name, by: by)) == key(plain(title, by: by)) && abs(millis / 1000 - duration) < 4
            && (key(by).contains(key(artist)) || key(artist).contains(key(by)))
    }

    /// Titulo sin los artistas. Spotify a veces los pone entre parentesis sin "feat": "Cancion (Uno & Otro)".
    static func plain(_ title: String, by artists: String) -> String {
        let simple = LyricsParser.simpleTitle(title)
        let names = Set(artists.split(whereSeparator: { ",&".contains($0) }).map { key(String($0)) }.filter { !$0.isEmpty })
        let bare = simple.replacing(#/\s*[\(\[]([^\)\]]*)[\)\]]/#) { group -> String in
            let inside = group.1.split(whereSeparator: { ",&".contains($0) }).map { key(String($0)) }
            return inside.contains(where: names.contains) ? "" : String(group.0)
        }.trimmingCharacters(in: .whitespaces)
        return bare.isEmpty ? simple : bare
    }

    /// El catalogo suele mostrar la edicion censurada, que solo existe si la original es explicita.
    static func isExplicit(_ title: String, artist: String, duration: Double, in songs: [Song]) -> Bool {
        songs.contains {
            ["explicit", "cleaned"].contains($0.trackExplicitness) && matches($0, title: title, artist: artist, duration: duration)
        }
    }

    static var country: String {
        let region = Locale.autoupdatingCurrent.region?.identifier.lowercased() ?? "us"
        return region.count == 2 ? region : "us"
    }

    private struct Answer: Decodable { var results: [Song] }

    /// Canciones parecidas en el catalogo publico. Apple recibe el titulo y el artista.
    static func songs(for track: Track, _ session: URLSession) async throws -> [Song] {
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [URLQueryItem(name: "term", value: "\(track.artist) \(plain(track.title, by: track.artist))"),
                            URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "limit", value: "25"),
                            URLQueryItem(name: "country", value: country)]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return try JSONDecoder().decode(Answer.self, from: try await get(parts.url!, session)).results
    }

    static func get(_ url: URL, _ session: URLSession) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private static func key(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber })
    }

    /// Video cuadrado del disco. Solo se aceptan direcciones de Apple.
    static func video(in page: String) -> URL? {
        guard let block = page.range(of: "\"motionDetailSquare\":{"),
              let match = page[block.upperBound...].prefix(4000).firstMatch(of: #/"video":"(https:[^"]+\.m3u8)"/#),
              let url = URL(string: String(match.1)), apple(url) else { return nil }
        return url
    }

    /// Archivo de video de la lista de calidades: el mejor que no pase de 1080 puntos ni pese de mas.
    static func variant(in master: String, limit: Int = 3_500_000) -> URL? {
        let lines = master.components(separatedBy: .newlines)
        let found = zip(lines, lines.dropFirst()).compactMap { info, address -> (rate: Int, side: Int, modern: Bool, url: URL)? in
            guard info.hasPrefix("#EXT-X-STREAM-INF"), let rate = info.firstMatch(of: #/AVERAGE-BANDWIDTH=(\d+)/#).flatMap({ Int($0.1) }),
                  let side = info.firstMatch(of: #/RESOLUTION=(\d+)x/#).flatMap({ Int($0.1) }), side <= 1080, rate <= limit,
                  let url = URL(string: address), apple(url) else { return nil }
            return (rate, side, info.contains("hvc1"), url)
        }
        return found.max { ($0.side, $0.modern ? 1 : 0, $0.rate) < ($1.side, $1.modern ? 1 : 0, $1.rate) }?.url
    }

    /// La lista de partes de Apple apunta siempre a un solo archivo, que se puede bajar entero.
    static func file(in playlist: String, at url: URL) -> URL? {
        let names = Set(playlist.components(separatedBy: .newlines).filter { !$0.isEmpty && !$0.hasPrefix("#") })
        guard names.count == 1, let name = names.first, let file = URL(string: name, relativeTo: url)?.absoluteURL, apple(file) else { return nil }
        return file
    }

    private static func apple(_ url: URL) -> Bool { url.scheme == "https" && url.host?.hasSuffix(".itunes.apple.com") == true }

    /// Otras ediciones del mismo disco, que a veces son las unicas con animacion.
    static func editions(in page: String, of id: Int) -> [Album] {
        let links = page.matches(of: #/\/album\/([^\/"?]+)\/(\d+)/#).map { (String($0.1), Int($0.2) ?? 0) }
        guard let name = links.first(where: { $0.1 == id })?.0 else { return [] }
        var found: [Album] = []
        for link in links where link.0 == name && link.1 != id && !found.contains(where: { $0.id == link.1 }) { found.append(Album(id: link.1, name: name)) }
        return found
    }
}

/// Caratula animada de la cancion actual. La comparten las islas abiertas y la pantalla de bloqueo,
/// y solo trabaja mientras alguna la muestra.
final class MotionArtwork: ObservableObject {
    let player = AVPlayer()
    /// Ya hay una imagen para mostrar en lugar de la caratula fija.
    @Published private(set) var ready = false
    let frames = MotionFrames()

    private var song: String?
    private var cache: [String: URL?] = [:]
    private(set) var active = false
    /// La pantalla de bloqueo usa tambien las copias desenfocadas de cada cuadro.
    private var usesSides = true
    private var viewers = Set<ObjectIdentifier>()
    private var loop: NSObjectProtocol?
    private var task: Task<Void, Never>?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    init() {
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        frames.onFirst = { [weak self] in
            guard let self = self else { return }
            self.ready = true
            if !self.usesSides { self.frames.run(false) }
        }
    }

    /// Una isla abierta muestra la cancion, o deja de mostrarla si es nula.
    func watch(_ viewer: ObjectIdentifier, _ track: Track?) {
        if let track = track {
            viewers.insert(viewer)
            load(track)
            show(true, sides: false)
        } else if viewers.remove(viewer) != nil, viewers.isEmpty {
            show(false)
        }
    }

    func load(_ track: Track?) {
        guard let track = track, !track.title.isEmpty, !track.artist.isEmpty, track.duration > 0 else { return clear() }
        guard song != track.id else { return }
        clear()
        song = track.id
        if let known = cache[track.id], known.map({ FileManager.default.fileExists(atPath: $0.path) }) ?? true { return set(known) }
        task = Task { [weak self, session] in
            let result = await Self.find(track, session)
            await MainActor.run { [weak self] in
                guard let self = self, self.song == track.id else { return }
                switch result {
                case .success(let url):
                    Log.app.notice("caratula animada: \(url == nil ? "no hay" : "encontrada", privacy: .public)")
                    self.cache[track.id] = .some(url)
                    self.set(url)
                case .failure(let error):
                    // Un fallo de red no se guarda, asi se vuelve a intentar en el proximo bloqueo.
                    if !(error is CancellationError) { Log.app.error("caratula animada: \(error.localizedDescription, privacy: .public)") }
                }
            }
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        song = nil
        loop.map(NotificationCenter.default.removeObserver)
        loop = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        frames.detach()
        if ready { ready = false }
    }

    /// Se reproduce solo mientras se ve. Al cerrarla queda en pausa, lista para volver enseguida.
    func show(_ on: Bool, sides: Bool = true) {
        guard on != active || (on && sides != usesSides) else { return }
        active = on
        usesSides = sides
        runFrames()
        if on { player.play() } else { player.pause() }
    }

    /// Para la isla alcanza con el primer cuadro, que avisa que el video ya se ve.
    private func runFrames() { frames.run(active && (usesSides || !ready)) }

    /// El video esta en el disco, asi que se repite sin volver a la red.
    private func set(_ url: URL?) {
        guard let url = url else { return }
        let round = song
        Task { [weak self] in
            let item = await Self.looped(url)
            await MainActor.run { [weak self] in
                guard let self = self, self.song == round else { return }
                guard let item = item else { return Log.app.error("caratula animada: no se pudo abrir el video") }
                self.frames.attach(to: item)
                self.loop = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                    self?.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                }
                self.player.replaceCurrentItem(with: item)
                if self.active { self.player.play() }
                self.runFrames()
            }
        }
    }

    /// El mismo video muchas veces seguidas, para que no haya corte entre una vuelta y otra.
    static func looped(_ url: URL, seconds: Double = 1800) async -> AVPlayerItem? {
        let asset = AVURLAsset(url: url)
        guard let source = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await source.load(.timeRange), range.duration.seconds > 0.5 else { return nil }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        for _ in 0..<max(1, Int(seconds / range.duration.seconds)) {
            guard (try? track.insertTimeRange(range, of: source, at: composition.duration)) != nil else { return nil }
        }
        return AVPlayerItem(asset: composition)
    }

    /// Baja el video entero, unos pocos MB, a la carpeta temporal.
    private static func download(_ master: URL, _ session: URLSession) async throws -> URL? {
        let list = String(decoding: try await MotionSearch.get(master, session), as: UTF8.self)
        guard let variant = MotionSearch.variant(in: list),
              let file = MotionSearch.file(in: String(decoding: try await MotionSearch.get(variant, session), as: UTF8.self), at: variant) else { return nil }
        let data = try await MotionSearch.get(file, session)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let local = folder.appendingPathComponent(UUID().uuidString + ".mp4")
        try data.write(to: local)
        return local
    }

    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MuescaCaratulas")

    /// Borra los videos de la vez anterior.
    static func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    private static func find(_ track: Track, _ session: URLSession) async -> Result<URL?, Error> {
        do {
            let country = MotionSearch.country
            let songs = try await MotionSearch.songs(for: track, session)
            var pending = Array(MotionSearch.albums(for: track.title, artist: track.artist, duration: track.duration, in: songs).prefix(2))
            var seen = Set(pending.map(\.id))
            // Pocas paginas por cancion, para no abusar del servicio.
            for _ in 0..<4 where !pending.isEmpty {
                let album = pending.removeFirst()
                guard let address = album.page(in: country) else { continue }
                let page = String(decoding: try await MotionSearch.get(address, session), as: UTF8.self)
                if let video = MotionSearch.video(in: page) { return .success(try await download(video, session)) }
                for other in MotionSearch.editions(in: page, of: album.id) where seen.insert(other.id).inserted { pending.append(other) }
            }
            return .success(nil)
        } catch { return .failure(Task.isCancelled ? CancellationError() : error) }
    }
}

/// Copias chicas y desenfocadas de cada cuadro, para los lados de la pantalla y los numeros del reloj.
final class MotionFrames: ObservableObject {
    @Published private(set) var sides: CGImage?
    var onFirst: (() -> Void)?
    var aspect: CGFloat = 1.6
    private var output: AVPlayerItemVideoOutput?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "muesca.motion", qos: .userInitiated)
    private var busy = false
    private var round = 0

    func attach(to item: AVPlayerItem) {
        detach()
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                                                     kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 640])
        item.add(output)
        self.output = output
    }

    /// Lee cuadros solo mientras el video se ve.
    func run(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on, output != nil else { return }
        let timer = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] _ in self?.read() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func detach() {
        timer?.invalidate()
        timer = nil
        output = nil
        round += 1
        busy = false
        if sides != nil { sides = nil }
    }

    private func read() {
        guard !busy, let output = output else { return }
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time), let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
        busy = true
        let round = self.round
        let aspect = self.aspect
        queue.async { [weak self] in
            let image = ArtworkLayers.sides(CIImage(cvPixelBuffer: buffer), aspect: aspect)
            DispatchQueue.main.async {
                guard let self = self, self.round == round else { return }
                self.busy = false
                let first = self.sides == nil
                self.sides = image
                if first, image != nil {
                    Log.app.notice("caratula animada: a la vista")
                    self.onFirst?()
                }
            }
        }
    }
}

/// Video de la caratula. Varias vistas pueden mostrar el mismo reproductor.
struct MotionPlayer: NSViewRepresentable {
    let player: AVPlayer
    /// Desvanece los costados, para que se unan con las copias en espejo.
    var fades = true

    func makeNSView(context: Context) -> PlayerView { PlayerView(player: player, fades: fades) }
    func updateNSView(_ view: PlayerView, context: Context) {}

    final class PlayerView: NSView {
        private let video: AVPlayerLayer
        private let fade = CAGradientLayer()

        init(player: AVPlayer, fades: Bool) {
            video = AVPlayerLayer(player: player)
            super.init(frame: .zero)
            wantsLayer = true
            video.videoGravity = .resizeAspectFill
            layer?.masksToBounds = true
            layer?.addSublayer(video)
            guard fades else { return }
            fade.startPoint = CGPoint(x: 0, y: 0.5)
            fade.endPoint = CGPoint(x: 1, y: 0.5)
            fade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
            fade.locations = [0, 0.04, 0.96, 1]
            video.mask = fade
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video.frame = bounds
            fade.frame = bounds
            CATransaction.commit()
        }
    }
}

/// Caratula chica que se anima si el disco tiene video.
struct MotionCover: View {
    @ObservedObject var motion: MotionArtwork
    let image: NSImage?
    let size: CGFloat
    let on: Bool

    var body: some View {
        Artwork(image: image, size: size)
            .overlay {
                if on, motion.ready {
                    MotionPlayer(player: motion.player, fades: false)
                        .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: motion.ready)
    }
}

/// Los lados en espejo, con el cuadro actual del video.
struct MotionSides: View {
    @ObservedObject var frames: MotionFrames

    var body: some View {
        if let image = frames.sides { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
    }
}
