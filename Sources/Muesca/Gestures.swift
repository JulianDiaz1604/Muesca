import AppKit
import IOKit

/// Direccion en la que se movieron los dedos.
enum SwipeAction: Equatable {
    case up, down, left, right
}

/// Convierte eventos de scroll en un solo gesto de dos dedos.
struct SwipeRecognizer {
    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var used = false

    mutating func feed(dx: CGFloat, dy: CGFloat, inverted: Bool,
                       phase: NSEvent.Phase, momentum: NSEvent.Phase) -> SwipeAction? {
        // La rueda de un mouse no tiene fases: no cuenta como gesto.
        guard momentum == [], phase != [] else { return nil }
        if phase == .began || phase == .ended || phase == .cancelled { self = SwipeRecognizer() }
        if phase == .ended || phase == .cancelled { return nil }
        guard !used else { return nil }

        // Positivo = dedos hacia abajo / derecha, sin importar el scroll natural.
        let sign: CGFloat = inverted ? 1 : -1
        x += dx * sign
        y += dy * sign

        if abs(y) > 30 && abs(y) > abs(x) {
            used = true
            return y > 0 ? .down : .up
        }
        if abs(x) > 40 {
            used = true
            return x < 0 ? .left : .right
        }
        return nil
    }
}

/// Convierte la rueda de un mouse en un gesto. La rueda no tiene fases: un giro termina cuando
/// pasa un momento sin eventos, y cada giro cuenta una sola vez.
struct WheelRecognizer {
    /// Pausa que separa un giro del siguiente.
    static let pause: TimeInterval = 0.3

    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var used = false
    private var last = -TimeInterval.infinity

    /// `precise` es falso en las ruedas con muescas, que miden en lineas y no en puntos.
    mutating func feed(dx: CGFloat, dy: CGFloat, precise: Bool, inverted: Bool, time: TimeInterval) -> SwipeAction? {
        if time - last > Self.pause { self = WheelRecognizer() }
        last = time
        guard !used else { return nil }

        // Positivo = rueda hacia abajo / derecha, como los dedos en el trackpad.
        let scale: CGFloat = (inverted ? 1 : -1) * (precise ? 1 : 10)
        x += dx * scale
        y += dy * scale

        if abs(y) >= 10 && abs(y) >= abs(x) {
            used = true
            return y > 0 ? .down : .up
        }
        if abs(x) >= 10 {
            used = true
            return x < 0 ? .left : .right
        }
        return nil
    }
}

/// Convierte un arrastre con el boton apretado en un gesto. Si no llega a serlo, fue un clic.
struct DragRecognizer {
    private var start: CGPoint?
    private var used = false

    mutating func begin(at point: CGPoint) {
        start = point
        used = false
    }

    /// Puntos de la pantalla, con la y hacia arriba.
    mutating func move(to point: CGPoint) -> SwipeAction? {
        guard let start = start, !used else { return nil }
        let x = point.x - start.x
        let y = start.y - point.y
        if abs(y) > 30 && abs(y) > abs(x) {
            used = true
            return y > 0 ? .down : .up
        }
        if abs(x) > 40 {
            used = true
            return x < 0 ? .left : .right
        }
        return nil
    }

    /// Verdadero si se solto sin hacer un gesto, es decir, si fue un clic.
    mutating func end() -> Bool {
        defer { start = nil }
        return start != nil && !used
    }
}

/// Con que mueve la persona el puntero. Cambia los textos del recorrido.
enum Pointer: Equatable {
    case trackpad, mouse

    /// Lo deduce del scroll: el trackpad y el Magic Mouse tienen fases; la rueda de un mouse no.
    init(phase: NSEvent.Phase, momentum: NSEvent.Phase) {
        self = phase == [] && momentum == [] ? .mouse : .trackpad
    }

    /// Antes de usar nada: mouse si hay uno conectado, si no, el trackpad de la Mac.
    static func guess() -> Pointer { externalMouse() ? .mouse : .trackpad }

    /// Busca en el registro de IOKit un mouse que no sea el trackpad integrado.
    private static func externalMouse() -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        var found = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func value(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            let product = value("Product") as? String ?? ""
            if isMouse(page: value("PrimaryUsagePage") as? Int, usage: value("PrimaryUsage") as? Int,
                       builtIn: value("Built-In") as? Bool ?? false, product: product) {
                found = true
            }
        }
        return found
    }

    static func isMouse(page: Int?, usage: Int?, builtIn: Bool, product: String) -> Bool {
        page == 1 && usage == 2 && !builtIn && !product.localizedCaseInsensitiveContains("trackpad")
    }
}
