import Foundation

/// Sigue el registro del sistema mientras esta encendido. El filtro deja pasar solo lo que interesa.
/// Requiere una cuenta de administrador, que es la que puede leer el registro.
final class LogStream {
    private let name: String
    private let predicate: String
    /// Se llama en el hilo principal. Responde si el mensaje servia.
    var onMessage: ((String) -> Bool)?

    init(name: String, predicate: String) {
        self.name = name
        self.predicate = predicate
    }

    /// `log` no termina solo si Muesca se cierra. Este guion lo termina cuando se cierra su entrada.
    private static let script = """
    /usr/bin/log stream --style ndjson --predicate "$0" & pid=$!
    exec >/dev/null; cat; kill $pid
    """

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var failures = 0

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            failures = 0
            if enabled { start() } else { try? input?.close() }
        }
    }

    private func start() {
        guard enabled, process == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", Self.script, predicate]
        let output = Pipe(), control = Pipe()
        p.standardOutput = output
        p.standardInput = control
        p.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard data.isEmpty else {
                DispatchQueue.main.async { self?.receive(data) }
                return
            }
            // `log` termino: cerrar la entrada hace terminar el guion.
            handle.readabilityHandler = nil
            DispatchQueue.main.async { if self?.process === p { try? self?.input?.close() } }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.ended() } }
        do { try p.run() } catch {
            Log.app.error("registro de \(self.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return
        }
        process = p
        input = control.fileHandleForWriting
    }

    private func ended() {
        process = nil
        input = nil
        buffer = Data()
        guard enabled else { return }
        failures += 1
        Log.app.error("registro de \(self.name, privacy: .public): termino, intento \(self.failures)")
        guard failures < 5 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(failures) * 2) { [weak self] in self?.start() }
    }

    private func receive(_ data: Data) {
        guard enabled else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffer = Data(buffer[(end + 1)...])
            if let message = Self.message(line), onMessage?(message) == true { failures = 0 }
        }
    }

    private struct Line: Decodable { var eventMessage: String }

    static func message(_ line: Data) -> String? { try? JSONDecoder().decode(Line.self, from: line).eventMessage }
}
