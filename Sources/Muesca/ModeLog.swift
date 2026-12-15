import Foundation

/// Modo de concentracion activo, con el icono y los colores que macOS le da.
struct FocusMode: Equatable {
    var id: String
    var symbol: String
    /// Nombre del color en AppKit, por ejemplo "systemIndigoColor".
    var color: String
}

/// Modo de escucha de los audifonos, con los numeros que usa macOS.
enum ListeningMode: Int {
    case off = 1, cancellation, transparency, adaptive
}

/// Se entera de los cambios de concentracion y de modo de escucha por el registro del sistema.
/// macOS no ofrece una API para esto. El filtro deja pasar solo esos dos mensajes.
/// Requiere una cuenta de administrador, que es la que puede leer el registro.
final class ModeLog {
    enum Event: Equatable {
        /// Nulo al apagar la concentracion.
        case focus(FocusMode?)
        case listening(ListeningMode)
    }

    /// Se llama en el hilo principal.
    var onEvent: ((Event) -> Void)?

    private static let focusStart = "Did receive state update"
    private static let listeningStart = "Set ListeningMode device setting"
    private static let predicate = """
    (process == "donotdisturbd" AND subsystem == "com.apple.donotdisturb" AND category == "ServiceProvider" \
    AND eventMessage BEGINSWITH "\(focusStart)") OR \
    (process == "bluetoothd" AND subsystem == "com.apple.bluetooth" AND category == "Server.AACP" \
    AND eventMessage BEGINSWITH "\(listeningStart)")
    """
    private let stream = LogStream(name: "modos", predicate: ModeLog.predicate)

    init() {
        stream.onMessage = { [weak self] in
            guard let event = Self.parse(message: $0) else { return false }
            self?.onEvent?(event)
            return true
        }
    }

    var enabled: Bool {
        get { stream.enabled }
        set { stream.enabled = newValue }
    }

    static func parse(_ data: Data) -> Event? { LogStream.message(data).flatMap(parse(message:)) }

    private static func parse(message: String) -> Event? {
        if message.hasPrefix(listeningStart) {
            return message.split(separator: " ").last.flatMap { Int($0) }.flatMap(ListeningMode.init).map(Event.listening)
        }
        guard message.hasPrefix(focusStart) else { return nil }
        // El mensaje trae tambien el estado anterior, que no interesa.
        let state = message.components(separatedBy: "previousState").first ?? message
        if state.contains("activeModeConfiguration: (null)") { return .focus(nil) }
        guard let id = field("modeIdentifier", in: state), let symbol = field("symbolImageName", in: state) else { return nil }
        // Los modos de Apple Intelligence traen el icono y los colores aparte.
        if let names = state.range(of: "tintColorNames: ("),
           let first = state[names.upperBound...].split(whereSeparator: { ", \n\t);".contains($0) }).first {
            return .focus(FocusMode(id: id, symbol: "apple.intelligence", color: String(first)))
        }
        return .focus(FocusMode(id: id, symbol: symbol, color: field("tintColorName", in: state) ?? ""))
    }

    private static func field(_ name: String, in text: String) -> String? {
        guard let start = text.range(of: " \(name): ") else { return nil }
        return text[start.upperBound...].split(separator: ";", maxSplits: 1).first.map(String.init)
    }
}
