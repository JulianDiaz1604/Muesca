import AppKit
import UniformTypeIdentifiers

/// Saca una transcripcion del estante: a un archivo o a Notas. La original se queda.
enum TranscriptExport {
    enum Format: Int, CaseIterable {
        case markdown, text

        var title: String { self == .markdown ? "Markdown" : "Texto sin formato" }
        var type: UTType { self == .markdown ? UTType(filenameExtension: "md") ?? .plainText : .plainText }
    }

    static func write(_ source: URL, to target: URL, as format: Format) throws {
        let text = try String(contentsOf: source, encoding: .utf8)
        try (format == .markdown ? text : TranscriptText.plain(text)).write(to: target, atomically: true, encoding: .utf8)
    }

    /// Cambia la extension del panel con el formato.
    private final class FormatPicker: NSObject {
        let menu = NSPopUpButton()
        weak var panel: NSSavePanel?

        init(_ panel: NSSavePanel) {
            self.panel = panel
            super.init()
            menu.addItems(withTitles: Format.allCases.map(\.title))
            menu.target = self
            menu.action = #selector(changed)
        }

        var format: Format { Format(rawValue: menu.indexOfSelectedItem) ?? .markdown }

        @objc func changed() { panel?.allowedContentTypes = [format.type] }
    }

    static func save(_ source: URL) {
        let panel = NSSavePanel()
        let picker = FormatPicker(panel)
        let row = NSStackView(views: [NSTextField(labelWithString: "Formato:"), picker.menu])
        row.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        row.frame.size = row.fittingSize
        panel.accessoryView = row
        panel.title = "Exportar la transcripción"
        panel.nameFieldStringValue = source.deletingPathExtension().lastPathComponent
        panel.canCreateDirectories = true
        picker.changed()
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { answer in
            // El panel retiene al menu, no a quien lo maneja.
            withExtendedLifetime(picker) {
                guard answer == .OK, let target = panel.url else { return }
                do {
                    try write(source, to: target, as: picker.format)
                } catch {
                    warn("No se pudo exportar la transcripción", error.localizedDescription)
                }
            }
        }
    }

    static func warn(_ title: String, _ message: String, settings: String? = nil) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Listo")
        if settings != nil { alert.addButton(withTitle: "Abrir Ajustes del Sistema") }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn, let pane = settings.flatMap(URL.init(string:)) { NSWorkspace.shared.open(pane) }
    }

    // MARK: Notas

    enum NoteResult: Equatable {
        case saved, denied, failed
    }

    /// El titulo llega como argumento y el texto en un archivo: nunca dentro del script.
    static let script = """
    on run argv
        set theBody to read (POSIX file (item 2 of argv)) as «class utf8»
        tell application "Notes" to make new note with properties {name:(item 1 of argv), body:theBody}
        return "ok"
    end run
    """

    /// macOS pregunta la primera vez si Muesca puede usar Notas.
    static func sendToNotes(_ source: URL, saved: @escaping () -> Void) {
        guard let text = try? String(contentsOf: source, encoding: .utf8) else {
            return warn("No se pudo guardar en Notas", "No se pudo leer la transcripción.")
        }
        let note = TranscriptText.note(text)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = run(script, title: note.title, body: note.body)
            DispatchQueue.main.async {
                switch result {
                case .saved: saved()
                case .denied:
                    warn("Muesca no tiene permiso para usar Notas", "Actívalo en Privacidad y seguridad, Automatización, y prueba otra vez.",
                         settings: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
                case .failed: warn("No se pudo guardar en Notas", "Notas no respondió. La transcripción sigue en el portapapeles.")
                }
            }
        }
    }

    /// Fuera del hilo principal: espera la respuesta. `output` recibe lo que devuelve el script, para las pruebas.
    static func run(_ script: String, title: String, body: String, output: (String) -> Void = { _ in }) -> NoteResult {
        let manager = FileManager.default
        let file = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard manager.createFile(atPath: file.path, contents: Data(body.utf8), attributes: [.posixPermissions: 0o600]) else { return .failed }
        defer { try? manager.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, title, file.path]
        let answer = Pipe(), errors = Pipe()
        process.standardOutput = answer
        process.standardError = errors
        do { try process.run() } catch { return .failed }
        let data = answer.fileHandleForReading.readDataToEndOfFile()
        let failure = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        if process.terminationStatus == 0 {
            output(String(data: data, encoding: .utf8) ?? "")
            return .saved
        }
        // Solo el resultado: el error podria traer parte del texto.
        return result(failure)
    }

    static func result(_ failure: String) -> NoteResult { failure.contains("-1743") ? .denied : .failed }
}
