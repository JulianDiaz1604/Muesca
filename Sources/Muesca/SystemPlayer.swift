import Foundation

/// Lo que suena en cualquier app, segun el sistema. Habla con MediaHelper, que corre
/// en un proceso aparte porque macOS no deja leerlo desde Muesca.
final class SystemPlayer {
    enum Command: Int {
        case playPause = 2, next = 4, previous = 5
    }

    struct Update {
        var track: Track?
        /// Nulo si la caratula no cambio; vacio si la cancion no tiene.
        var artwork: Data?
    }

    var onUpdate: ((Update) -> Void)?

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var failures = 0

    private static let script = """
    use DynaLoader;
    my $lib = DynaLoader::dl_load_file($ARGV[0]) or die DynaLoader::dl_error();
    my $run = DynaLoader::dl_find_symbol($lib, "muesca_media_run") or die "sin funcion";
    DynaLoader::dl_install_xsub("main::run", $run);
    main::run();
    """

    func start() {
        guard process == nil,
              let library = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaHelper.dylib"),
              FileManager.default.fileExists(atPath: library.path) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", Self.script, library.path]
        let output = Pipe(), commands = Pipe()
        p.standardOutput = output
        p.standardInput = commands
        p.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receive(data) }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.ended() } }
        do { try p.run() } catch {
            Log.app.error("reproductor del sistema: \(error.localizedDescription, privacy: .public)")
            return
        }
        // Escribir en un proceso que ya termino no debe cerrar Muesca.
        _ = fcntl(commands.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process = p
        input = commands.fileHandleForWriting
    }

    func send(_ command: Command) { write("command \(command.rawValue)") }
    func seek(to seconds: Double) { write("seek \(seconds)") }

    private func write(_ line: String) {
        try? input?.write(contentsOf: Data((line + "\n").utf8))
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = buffer[buffer.startIndex..<end]
            if let update = Self.parse(Data(line), now: Date()) {
                failures = 0
                onUpdate?(update)
            }
            buffer = Data(buffer[(end + 1)...])
        }
    }

    private func ended() {
        process = nil
        input = nil
        buffer = Data()
        onUpdate?(Update(track: nil, artwork: nil))
        failures += 1
        Log.app.error("reproductor del sistema: termino, intento \(self.failures)")
        guard failures < 5 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(failures) * 2) { [weak self] in self?.start() }
    }

    private struct Line: Decodable {
        var app: String?
        var title: String?
        var artist: String?
        var duration: Double?
        var elapsed: Double?
        var timestamp: Double?
        var playing: Bool?
        var artwork: String?
    }

    static func parse(_ data: Data, now: Date) -> Update? {
        guard let line = try? JSONDecoder().decode(Line.self, from: data) else { return nil }
        guard let app = line.app, let title = line.title else { return Update(track: nil, artwork: nil) }
        let track = Track(
            app: app, title: title, artist: line.artist ?? "",
            duration: line.duration ?? 0, position: line.elapsed ?? 0,
            playing: line.playing ?? false, shuffle: false, repeating: false, artworkURL: "",
            // La posicion corresponde al momento en que la app la informo.
            fetchedAt: line.timestamp.map { Date(timeIntervalSince1970: $0) } ?? now
        )
        return Update(track: track, artwork: line.artwork.map { Data(base64Encoded: $0) ?? Data() })
    }
}
