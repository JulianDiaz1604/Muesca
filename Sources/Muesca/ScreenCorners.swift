import AppKit
import Combine

/// Redondea las esquinas inferiores de las pantallas con notch, que arriba ya vienen redondeadas.
final class ScreenCorners {
    static let radius: CGFloat = 12
    private var windows: [CGDirectDisplayID: [NSWindow]] = [:]
    private var bag = Set<AnyCancellable>()

    /// Las dos esquinas inferiores, en las coordenadas de la pantalla.
    static func frames(in screen: CGRect) -> [CGRect] {
        [screen.minX, screen.maxX - radius].map { CGRect(x: $0, y: screen.minY, width: radius, height: radius) }
    }

    /// Lo que queda afuera de la curva, con el origen abajo a la izquierda.
    static func shape(left: Bool) -> CGPath {
        let path = CGMutablePath()
        let x: CGFloat = left ? 0 : radius
        path.move(to: CGPoint(x: x, y: radius))
        path.addQuadCurve(to: CGPoint(x: radius - x, y: 0), control: CGPoint(x: x, y: 0))
        path.addLine(to: CGPoint(x: x, y: 0))
        path.closeSubpath()
        return path
    }

    func start(_ settings: Prefs) {
        let workspace = NSWorkspace.shared.notificationCenter
        let moved = workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.didActivateApplicationNotification),
                   NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .map { _ in }
        settings.$roundCorners.removeDuplicates()
            .map { on -> AnyPublisher<Bool, Never> in
                guard on else { return Just(false).eraseToAnyPublisher() }
                // La animacion de pantalla completa tarda un momento, asi que se revisa tambien al final.
                return moved.merge(with: moved.delay(for: .seconds(0.6), scheduler: DispatchQueue.main))
                    .map { true }.prepend(true).eraseToAnyPublisher()
            }
            .switchToLatest()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update($0) }
            .store(in: &bag)
    }

    private func update(_ on: Bool) {
        let screens = on ? NSScreen.screens.filter { $0.notch != nil } : []
        for (id, old) in windows where !screens.contains(where: { $0.displayID == id }) {
            old.forEach { $0.orderOut(nil) }
            windows[id] = nil
        }
        for screen in screens {
            let pair = windows[screen.displayID] ?? [corner(left: true), corner(left: false)]
            windows[screen.displayID] = pair
            let full = Fullscreen.active(on: screen)
            for (window, frame) in zip(pair, Self.frames(in: screen.frame)) {
                window.setFrame(frame, display: true)
                if full { window.orderOut(nil) } else { window.orderFrontRegardless() }
            }
        }
    }

    private func corner(left: Bool) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.radius, height: Self.radius), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        // Por encima del Dock.
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone, .ignoresCycle]
        // En una captura serian dos manchas negras.
        w.sharingType = .none
        let layer = CAShapeLayer()
        layer.path = Self.shape(left: left)
        layer.fillColor = .black
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        w.contentView = view
        return w
    }
}
