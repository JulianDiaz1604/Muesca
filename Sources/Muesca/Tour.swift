import SwiftUI

/// Recorrido inicial. No tiene un orden fijo: segun como este la isla, pide un gesto que
/// funcione en ese momento y que la persona todavia no haya hecho.
struct Tour: Equatable {
    enum Gesture { case move, open, page }

    struct Hint: Equatable {
        let symbol: String
        let text: String
    }

    private static let key = "tourSeen"

    /// Ya se mostro en esta Mac.
    static var seen: Bool {
        get { Prefs.store.bool(forKey: key) }
        set { Prefs.store.set(newValue, forKey: key) }
    }

    private(set) var pending: Set<Gesture>

    /// Con una sola pagina no hay nada que deslizar con la isla abierta.
    init(pages: Bool) { pending = pages ? [.move, .open, .page] : [.move, .open] }

    var isDone: Bool { pending.isEmpty }

    mutating func did(_ gesture: Gesture) { pending.remove(gesture) }

    /// Con mouse se arrastra y se gira la rueda; con trackpad se desliza con dos dedos.
    func hint(expanded: Bool, page: IslandPage, pointer: Pointer = .trackpad) -> Hint {
        let mouse = pointer == .mouse
        if isDone { return Hint(symbol: "checkmark", text: "¡Listo! Ya conoces los gestos") }
        if expanded {
            guard pending.contains(.page) else {
                return Hint(symbol: "cursorarrow.motionlines", text: "Aleja \(mouse ? "el mouse" : "el puntero") para cerrar la isla")
            }
            let other = page == .music ? "el clima" : "la música"
            return mouse ? Hint(symbol: "computermouse.fill", text: "Gira la rueda para ver \(other)")
                : Hint(symbol: "hand.draw.fill", text: "Desliza dos dedos para ver \(other)")
        }
        if pending.contains(.move) {
            return Hint(symbol: "arrow.left.arrow.right", text: mouse ? "Arrastra la isla a un lado para mover la actividad"
                : "Desliza dos dedos a un lado para mover la actividad")
        }
        return Hint(symbol: "cursorarrow.click", text: "Haz clic aquí para abrir la isla")
    }
}

/// Medidas del recorrido, que se suma abajo de la isla.
enum TourLayout {
    static let width: CGFloat = 400
    static let height: CGFloat = 40
    /// Zona de "Omitir", desde la esquina de abajo a la derecha.
    static let skip = CGSize(width: 78, height: 40)
}

/// Indicacion del paso actual y boton para saltar el recorrido.
struct TourHint: View {
    let hint: Tour.Hint
    let done: Bool
    let skip: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: hint.symbol).font(.system(size: 13, weight: .semibold)).frame(width: 18)
            Text(hint.text).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if !done {
                // El clic lo recibe la isla; la accion queda para VoiceOver.
                Button("Omitir", action: skip).buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: TourLayout.height)
        .id(hint.text)
        .transition(.blurReplace)
    }
}
