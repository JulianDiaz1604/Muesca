import AppKit

struct Track: Equatable {
    var app: String
    var title: String
    var artist: String
    var duration: Double
    var position: Double
    var playing: Bool
    var shuffle: Bool
    var repeating: Bool
    /// Nulo si la app no permite leerlo.
    var favorite: Bool? = nil
    var artworkURL: String
    var fetchedAt: Date

    var id: String { app + title + artist }

    /// Music y Spotify se manejan por AppleScript; el resto, por el reproductor del sistema.
    var scripted: Bool { NowPlaying.players[app] != nil }
    /// El sistema nombra a las apps por su identificador.
    var scriptedBundle: Bool { NowPlaying.players.values.contains(app) }
}

/// Lee Music y Spotify con AppleScript (via osascript, fuera del hilo principal) y el
/// resto de las apps, como los navegadores, con `SystemPlayer`.
final class NowPlaying: ObservableObject {
    @Published var track: Track?
    @Published var artwork: NSImage?
    /// Al pausar, la actividad se queda unos segundos antes de ocultarse.
    @Published var recentlyPaused = false
    /// Color promedio de la caratula, para la barra de avance.
    @Published var artworkColor: NSColor?
    /// Colores de la caratula para las ondas.
    @Published var waves: NSImage?
    /// Segundos que la actividad se queda al pausar. Lo fija Ajustes.
    var pauseLinger = 3.0
    /// De donde se lee la musica. Nulo apaga el reproductor.
    var source: MusicSource? = .auto {
        didSet { if source != oldValue { refresh() } }
    }
    /// Apps cuya reproduccion no se muestra. Las elige Ajustes.
    var hidden: [String] = [] {
        didSet { if hidden != oldValue { choose() } }
    }
    private var sources: [String] { source?.players ?? [] }

    private let system = SystemPlayer()
    private var scriptedTrack: Track?
    private var systemTrack: Track?
    private var systemArtwork: Data?
    /// Lo que suena segun el sistema, aunque sea de Music o Spotify.
    private var systemSong: Track?
    /// La app no dio la caratula y se usa la del sistema, que puede llegar despues.
    private var borrowsCover = false

    private var pauseWork: DispatchWorkItem?
    private var chosenFavorite: Favorite?

    private let queue = DispatchQueue(label: "muesca.nowplaying")
    private var timer: Timer?
    private var artworkID = ""
    /// Cancion cuya caratula todavia no llega.
    private var pending = ""
    static let players = ["Spotify": "com.spotify.client", "Music": "com.apple.Music"]

    func start() {
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in self?.refresh() }
        }
        system.onUpdate = { [weak self] in self?.systemChanged($0) }
        system.start()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    func position(at date: Date) -> Double {
        guard let t = track else { return 0 }
        let extra = t.playing ? date.timeIntervalSince(t.fetchedAt) : 0
        return min(t.position + max(0, extra), t.duration)
    }

    /// Gana lo que esta sonando. En pausa se queda la app que ya se mostraba.
    static func choose(scripted: Track?, system: Track?, current: String?) -> Track? {
        if let system = system, system.playing { return system }
        if let scripted = scripted, scripted.playing { return scripted }
        if let system = system, system.app == current { return system }
        return scripted ?? system
    }

    /// Entre Music y Spotify gana la que suena. Con las dos en pausa se queda la que ya se mostraba.
    static func pick(_ tracks: [Track], current: String?) -> Track? {
        tracks.first(where: \.playing) ?? tracks.first { $0.app == current } ?? tracks.first
    }

    private func systemChanged(_ update: SystemPlayer.Update) {
        // Music y Spotify ya se leen aparte, con mas datos.
        systemSong = update.track
        systemTrack = update.track?.scriptedBundle == true ? nil : update.track
        systemArtwork = update.track == nil ? nil : (update.artwork ?? systemArtwork)
        if let app = update.track?.app { Players.note(app) }
        choose()
        if update.artwork != nil, let t = track, !t.scripted, t.id == systemTrack?.id { loadArtwork(for: t) }
        if update.artwork != nil, borrowsCover, let t = track, Self.same(t, systemSong) { show(systemCover) }
    }

    private var systemCover: NSImage? { systemArtwork.flatMap(NSImage.init(data:)) }

    /// La misma cancion leida de la app y del sistema, que nombra distinto a las apps.
    static func same(_ track: Track, _ system: Track?) -> Bool {
        guard let system = system else { return false }
        return players[track.app] == system.app && track.title == system.title
    }

    private func choose() {
        func shown(_ track: Track?) -> Track? { track.flatMap { Players.shows($0, hidden: hidden) ? $0 : nil } }
        apply(Self.choose(scripted: shown(scriptedTrack), system: source == .auto ? shown(systemTrack) : nil, current: track?.app))
    }

    static let browsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "company.thebrowser.dia",
        "com.microsoft.edgemac", "com.brave.Browser", "org.mozilla.firefox", "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi", "app.zen-browser.zen"
    ]

    /// Un video del navegador trae una miniatura ancha; la musica, una caratula cuadrada.
    /// El sistema no informa la pagina, asi que se deduce de la imagen.
    static func isVideo(app: String, artwork: CGSize?) -> Bool {
        guard browsers.contains(app), let size = artwork, size.height > 0 else { return false }
        return size.width / size.height > 1.5
    }

    var showsVideo: Bool { Self.isVideo(app: track?.app ?? "", artwork: artwork?.size) }

    static func skipped(from position: Double, by seconds: Double, duration: Double) -> Double {
        min(max(position + seconds, 0), max(duration, 0))
    }

    func skip(by seconds: Double) {
        guard let track = track else { return }
        seek(to: Self.skipped(from: position(at: Date()), by: seconds, duration: track.duration))
    }

    static func justPaused(old: Track?, new: Track?) -> Bool {
        old?.playing == true && new?.playing == false
    }

    /// Trae al frente la app que suena.
    func openPlayer() {
        guard let app = track?.app else { return }
        AppLauncher.open(Self.players[app] ?? app)
    }

    func playPause() { command("playpause", system: .playPause) }
    func toggleShuffle() {
        let property = track?.app == "Spotify" ? "shuffling" : "shuffle enabled"
        command("set \(property) to not \(property)")
    }
    func toggleRepeat() {
        if track?.app == "Spotify" {
            command("set repeating to not repeating")
        } else {
            command("if song repeat is off then\nset song repeat to all\nelse\nset song repeat to off\nend if")
        }
    }

    /// Lo que se eligio con la estrella. Vale unos segundos, porque una lectura que ya estaba
    /// en camino trae el valor anterior.
    struct Favorite {
        var song: String
        var value: Bool
        var until: Date

        func applied(to track: Track?, now: Date) -> Track? {
            guard var track = track, track.id == song, track.favorite != nil, now < until else { return track }
            track.favorite = value
            return track
        }
    }

    func toggleFavorite() {
        guard let favorite = track?.favorite else { return }
        track?.favorite = !favorite
        chosenFavorite = track.map { Favorite(song: $0.id, value: !favorite, until: Date() + 4) }
        command("set favorited of current track to \(!favorite)")
    }

    func next() { command("next track", system: .next) }
    func previous() { command("previous track", system: .previous) }

    func seek(to seconds: Double) {
        track?.position = seconds
        track?.fetchedAt = Date()
        if track?.scripted == false { system.seek(to: seconds) }
        command("set player position to \(Int(seconds))")
    }

    private func command(_ text: String, system action: SystemPlayer.Command? = nil) {
        guard let track = track else { return }
        guard track.scripted else {
            if let action = action { system.send(action) }
            return
        }
        let app = track.app
        queue.async { [weak self] in
            _ = NowPlaying.run("tell application \"\(app)\"\n\(text)\nend tell")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.refresh() }
        }
    }

    private func refresh() {
        // Solo consultar apps abiertas, para no lanzarlas sin querer.
        let open = Self.players.filter { sources.contains($0.key) && !NSRunningApplication.runningApplications(withBundleIdentifier: $0.value).isEmpty }
        let names = open.keys.sorted { $0 > $1 }

        queue.async { [weak self] in
            let read = names.compactMap(NowPlaying.read)
            DispatchQueue.main.async {
                let found = Self.pick(read, current: self?.scriptedTrack?.app)
                // La fuente pudo cambiar mientras se leia.
                guard let self = self, found.map({ self.sources.contains($0.app) }) ?? true else { return }
                self.scriptedTrack = found
                self.choose()
            }
        }
    }

    private func apply(_ read: Track?) {
        let new = chosenFavorite?.applied(to: read, now: Date()) ?? read
        if NowPlaying.justPaused(old: track, new: new) {
            recentlyPaused = true
            pauseWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.recentlyPaused = false }
            pauseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + pauseLinger, execute: work)
        } else if new == nil || new?.playing == true {
            pauseWork?.cancel()
            recentlyPaused = false
        }
        let sameApp = track?.app == new?.app && !showsVideo
        track = new
        guard let t = new else {
            show(nil)
            artworkID = ""
            return
        }
        guard t.id != artworkID else { return }
        Log.app.notice("cancion nueva de \(t.app, privacy: .public), duracion \(Int(t.duration))")
        artworkID = t.id
        borrowsCover = false
        pending = t.id
        if sameApp {
            // La anterior se queda hasta que llega la nueva, para que el color no pase por blanco.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                if self?.pending == t.id { self?.show(nil) }
            }
        } else {
            show(nil)
        }
        loadArtwork(for: t)
    }

    private func show(_ image: NSImage?) {
        artwork = image
        artworkColor = image.flatMap(ArtworkColor.average(of:)).map(ArtworkColor.readable)
        waves = image.flatMap { ArtworkColor.waves(of: $0) }
    }

    private static func read(_ app: String) -> Track? {
        let art = app == "Spotify" ? "artwork url of current track" : "\"\""
        let shuffle = app == "Spotify" ? "shuffling" : "shuffle enabled"
        let repeating = app == "Spotify" ? "repeating" : "song repeat"
        // Spotify no expone favoritos por AppleScript.
        let favorite = app == "Music" ? "try\nset fav to favorited of current track as text\nend try" : ""
        let script = """
        tell application "\(app)"
            set fav to ""
            if player state is stopped then return ""
            \(favorite)
            return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & ((duration of current track) as text) & linefeed & (player position as text) & linefeed & (\(shuffle) as text) & linefeed & (\(repeating) as text) & linefeed & \(art) & linefeed & fav
        end tell
        """
        guard let out = run(script) else { return nil }
        return parse(out, app: app, now: Date())
    }

    static func parse(_ out: String, app: String, now: Date) -> Track? {
        let parts = out.components(separatedBy: "\n")
        guard parts.count >= 7 else { return nil }

        // AppleScript puede usar coma decimal segun la region.
        func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }

        var duration = number(parts[3])
        if app == "Spotify" { duration /= 1000 }

        return Track(
            app: app, title: parts[1], artist: parts[2],
            duration: duration, position: number(parts[4]),
            playing: parts[0] == "playing",
            shuffle: parts[5] == "true",
            repeating: !["off", "false"].contains(parts[6]),
            favorite: parts.count > 8 ? Bool(parts[8]) : nil,
            artworkURL: parts.count > 7 ? parts[7] : "",
            fetchedAt: now
        )
    }

    private func loadArtwork(for t: Track) {
        let done: (NSImage?) -> Void = { [weak self] image in
            DispatchQueue.main.async {
                guard let self = self, self.artworkID == t.id else { return }
                self.pending = ""
                // Music no entrega la caratula de las canciones en streaming que no estan en la biblioteca.
                self.borrowsCover = image == nil && t.scripted
                let cover = image ?? (Self.same(t, self.systemSong) ? self.systemCover : nil)
                Log.app.notice("caratula \(cover == nil ? "no disponible" : image == nil ? "del sistema" : "cargada", privacy: .public)")
                self.show(cover)
            }
        }

        if !t.scripted {
            done(systemCover)
            return
        }
        if t.app == "Spotify", let url = URL(string: t.artworkURL), url.scheme == "https" {
            URLSession.shared.dataTask(with: url) { data, _, _ in
                done(data.flatMap { NSImage(data: $0) })
            }.resume()
            return
        }

        queue.async {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("muesca-artwork")
            try? FileManager.default.removeItem(at: file)
            let script = """
            tell application "Music" to set artData to raw data of artwork 1 of current track
            set f to open for access (POSIX file "\(file.path)") with write permission
            set eof f to 0
            write artData to f
            close access f
            """
            _ = NowPlaying.run(script)
            done(NSImage(contentsOf: file))
        }
    }

    /// Ultimo error registrado, para no repetirlo cada 3 segundos. Solo se usa en `queue`.
    private static var lastError = ""

    private static func run(_ script: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        let errors = Pipe()
        process.standardError = errors
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let failure = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: failure, encoding: .utf8) ?? ""
            if message != lastError {
                lastError = message
                Log.app.error("osascript: \(message, privacy: .public)")
            }
            return nil
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
    }
}
