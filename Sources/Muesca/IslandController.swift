import AppKit
import Combine
import SwiftUI

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Permite que la ventana quede pegada al borde superior, sobre la barra de menu.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class IslandController {
    private let model: IslandModel
    private var panel: IslandPanel?
    private let space: FixedSpace?
    /// Pantalla de esta isla. Nulo si se desconecto.
    private let screen: () -> NSScreen?
    private var observers: [NSObjectProtocol] = []
    private var monitors: [Any] = []
    private let panelSize = CGSize(width: 700, height: 240)

    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var swipes = SwipeRecognizer()
    private var wheels = WheelRecognizer()
    private var drags = DragRecognizer()
    /// Lo que se pulso con el boton, mientras no se suelte: la isla o un circulo.
    private var pressed: BallSide??
    private var fullscreenTimer: Timer?
    private var insideTimer: Timer?
    private var fileDrag = FileDragWatch()
    private var bag = Set<AnyCancellable>()

    init(model: IslandModel, space: FixedSpace?, screen: @escaping () -> NSScreen?) {
        self.model = model
        self.space = space
        self.screen = screen
    }

    func start() {
        let panel = IslandPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.isMovable = false
        // La ventana es mucho mas grande que la isla: solo recibe clics con el mouse sobre ella.
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = IslandHostingView(rootView: IslandView(model: model, media: model.media))
        host.registerForDraggedTypes([])
        host.accepts = { [weak self] in self?.takesFiles(at: $0) == true }
        host.receive = { [weak self] in self?.receive($0) == true }
        host.changed = { [weak self] ended in
            if ended { self?.fileDrag.released() }
            self?.mouseMoved()
        }
        panel.contentView = host
        self.panel = panel

        place()
        panel.orderFrontRegardless()
        // Sin esto la isla se desliza junto con el escritorio al cambiar de uno a otro.
        space?.add(panel)

        model.$locked
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkFullscreen() }
            .store(in: &bag)
        model.$hidden
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkFullscreen() }
            .store(in: &bag)
        model.settings.$hideFromCapture
            .sink { [weak panel] in panel?.sharingType = $0 ? .none : .readOnly }
            .store(in: &bag)
        // Al cerrarse despues de escribir una respuesta, el teclado vuelve a la app de adelante.
        model.$expanded
            .filter { !$0 }
            .sink { [weak panel] _ in
                guard panel?.isKeyWindow == true else { return }
                panel?.resignKey()
                NSWorkspace.shared.frontmostApplication?.activate()
            }
            .store(in: &bag)
        // Al soltar un archivo propio o cerrar un menu, el mouse puede haber quedado lejos.
        model.$holds
            .dropFirst()
            .filter(\.isEmpty)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.mouseMoved() }
            .store(in: &bag)
        model.strip.moved = { [weak self] in self?.mouseMoved() }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // La animacion de pantalla completa tarda un momento.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.checkFullscreen() }
            })
        }
        fullscreenTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkFullscreen()
        }

        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel, .leftMouseDown, .leftMouseUp], handler: { [weak self] event in
            self?.notePointer(event)
            self?.noteDrag(event)
            if event.type == .leftMouseDown { self?.closeNow() }
            if [.mouseMoved, .leftMouseDragged, .leftMouseUp].contains(event.type) { self?.mouseMoved() }
        }) { monitors.append(m) }

        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: { [weak self] event in
            self?.handle(event)
            return event
        }) { monitors.append(m) }
    }

    /// Quita la isla de una pantalla que ya no la muestra.
    func stop() {
        model.close()
        bag.removeAll()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        monitors.forEach(NSEvent.removeMonitor)
        observers = []
        monitors = []
        [fullscreenTimer, insideTimer].forEach { $0?.invalidate() }
        [openWork, closeWork].forEach { $0?.cancel() }
        guard let panel = panel else { return }
        space?.remove(panel)
        panel.orderOut(nil)
        self.panel = nil
    }

    func place() {
        guard let screen = screen(), let panel = panel else { return }

        model.hasNotch = screen.notch != nil
        let height = PillLayout.height(menuBar: screen.frame.maxY - screen.visibleFrame.maxY)
        model.notchSize = screen.notch ?? CGSize(width: PillLayout.width(.idle), height: height)

        panel.setFrame(NSRect(
            x: screen.frame.midX - panelSize.width / 2,
            y: screen.frame.maxY - panelSize.height,
            width: panelSize.width,
            height: panelSize.height
        ), display: true)
    }

    private var islandRect: NSRect {
        guard let panel = panel, model.visible else { return .zero }
        let size = model.islandSize.applying(CGAffineTransform(scaleX: model.scale, y: model.scale))
        let topGap = model.topGap
        return NSRect(
            x: panel.frame.midX - size.width / 2,
            y: panel.frame.maxY - topGap - size.height,
            width: size.width,
            height: size.height + topGap + 2
        )
    }

    /// El circulo y el espacio hasta la isla, para no salir al pasar de una al otro.
    private func ballRect(_ side: BallSide) -> NSRect {
        guard let item = model.ball(side) else { return .zero }
        let island = islandRect
        guard !island.isEmpty else { return .zero }
        let width = (model.ballGap + item.width) * model.unit * model.scale
        let height = model.notchSize.height * model.scale
        return NSRect(x: side == .right ? island.maxX : island.minX - width, y: island.maxY - height, width: width, height: height)
    }

    /// Donde estaba el circulo al pulsarlo. La vista previa no llega hasta ahi, y el mouse tampoco la cierra.
    private var noticeSpot = NSRect.zero

    private var ballUnderMouse: BallSide? {
        [BallSide.right, .left].first { ballRect($0).contains(NSEvent.mouseLocation) }
    }

    /// Sigue los arrastres que empiezan en otra app.
    private func noteDrag(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: fileDrag.pressed(count: NSPasteboard(name: .drag).changeCount)
        case .leftMouseUp: fileDrag.released()
        case .leftMouseDragged where model.acceptsFiles:
            let pasteboard = NSPasteboard(name: .drag)
            _ = fileDrag.dragged(count: pasteboard.changeCount) { pasteboard.types ?? [] }
        default: break
        }
    }

    /// Un arrastre de archivos cerca de la isla abre el estante.
    private func trackFiles(visible: Bool) {
        // Al terminar el arrastre no siempre llega el aviso de soltar.
        if fileDrag.active, NSEvent.pressedMouseButtons & 1 == 0 { fileDrag.released() }
        let near = visible && fileDrag.active && model.acceptsFiles && !model.held && dropArea.contains(NSEvent.mouseLocation)
        if model.filesNear != near { model.filesNear = near }
        if near { model.openForDrop() }
    }

    private var dropArea: NSRect {
        guard let screen = screen() else { return .zero }
        return ShelfDrop.area(island: islandRect, screen: screen.frame, menuBar: model.notchSize.height)
    }

    private func takesFiles(at point: NSPoint) -> Bool {
        model.acceptsFiles && !model.replying && (panel?.alphaValue ?? 0) > 0 && islandRect.contains(point)
    }

    private func receive(_ pasteboard: NSPasteboard) -> Bool {
        guard model.shelf.receive(pasteboard) else { return false }
        model.openForDrop()
        model.haptic()
        return true
    }

    private func mouseMoved() {
        // Oculta no responde al mouse.
        let visible = (panel?.alphaValue ?? 0) > 0
        trackFiles(visible: visible)
        let ball = visible ? ballUnderMouse : nil
        let inside = visible && islandRect.contains(NSEvent.mouseLocation) || ball != nil
            || model.expanded && [.notice, .question, .shelf].contains(model.visiblePage) && noticeSpot.contains(NSEvent.mouseLocation)
            || model.expanded && model.visiblePage == .meeting && noticeSpot.contains(NSEvent.mouseLocation)
        captureMouse(inside)
        model.pointerInside = inside
        let hovering = inside && ball == nil && !model.expanded
        if model.hovering != hovering { model.hovering = hovering }
        if model.hoveredBall != ball { model.hoveredBall = ball }
        // Cerca con archivos no se cierra, aunque el mouse todavia no este sobre ella.
        if inside || model.filesNear {
            closeWork?.cancel()
            closeWork = nil
            guard !model.expanded, model.settings.expandOnHover, model.hud == nil, ball == nil, openWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.openWork = nil
                self?.model.open()
            }
            openWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + model.settings.hoverDelay, execute: work)
        } else {
            openWork?.cancel()
            openWork = nil
            guard model.expanded, !model.replying, !model.autoPreviewing, !model.held, closeWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.closeWork = nil
                guard self?.model.held == false else { return }
                self?.model.close()
            }
            closeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + model.settings.closeDelay, execute: work)
        }
    }

    /// Un clic en otro lado es seguir con otra cosa: si ya esperaba para cerrarse, se cierra sin esperar mas.
    private func closeNow() {
        guard let work = closeWork else { return }
        work.perform()
        work.cancel()
    }

    /// Fuera de la isla, los clics pasan a lo que haya debajo: la barra de menu y las ventanas.
    private func captureMouse(_ inside: Bool) {
        guard let panel = panel else { return }
        let capture = inside && panel.alphaValue > 0
        guard panel.ignoresMouseEvents == capture else { return }
        panel.ignoresMouseEvents = !capture
        insideTimer?.invalidate()
        // La isla puede achicarse con el mouse quieto, y ahi no llega ningun evento.
        insideTimer = !capture ? nil : Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard NSEvent.pressedMouseButtons == 0 else { return }
            self?.mouseMoved()
        }
    }

    private func handle(_ event: NSEvent) {
        notePointer(event)
        if event.type == .mouseMoved {
            mouseMoved()
            return
        }
        switch event.type {
        case .leftMouseDragged: return drag()
        case .leftMouseUp: return release()
        default: break
        }
        guard event.window === panel else { return }
        if event.type == .leftMouseDown, let side = ballUnderMouse {
            return press(side)
        }
        if event.type == .scrollWheel, let side = ballUnderMouse {
            guard let action = feed(event) else { return }
            return model.pull(side, action)
        }
        guard islandRect.contains(NSEvent.mouseLocation) else { return }

        switch event.type {
        case .leftMouseDown:
            if tourSkip.contains(NSEvent.mouseLocation) { return model.endTour() }
            // Abierta, la isla tiene botones y la barra de la cancion: ahi no se arrastra.
            if model.expanded { return model.click() }
            press(nil)
        case .scrollWheel:
            swipe(event)
        default:
            break
        }
    }

    /// Recuerda con que se movio el puntero, para el recorrido. Solo cambia con senales claras:
    /// el scroll, y la presion de los trackpads Force Touch al hacer clic.
    private func notePointer(_ event: NSEvent) {
        var pointer: Pointer?
        switch event.type {
        case .scrollWheel: pointer = Pointer(phase: event.phase, momentum: event.momentumPhase)
        case .leftMouseDown where event.associatedEventsMask.contains(.pressure): pointer = .trackpad
        default: break
        }
        if let pointer = pointer, pointer != model.pointer { model.pointer = pointer }
    }

    /// Boton apretado sobre la isla (nil) o sobre un circulo. Se decide al moverlo o al soltarlo.
    private func press(_ side: BallSide?) {
        pressed = .some(side)
        drags.begin(at: NSEvent.mouseLocation)
    }

    /// Arrastrar la isla con el mouse hace lo mismo que deslizar dos dedos sobre ella.
    private func drag() {
        guard let target = pressed, let action = drags.move(to: NSEvent.mouseLocation) else { return }
        Log.app.notice("arrastre \(String(describing: action), privacy: .public)")
        if let side = target { model.pull(side, action) } else { model.perform(action) }
    }

    private func release() {
        guard let target = pressed else { return }
        pressed = nil
        guard drags.end() else { return }
        if let side = target {
            noticeSpot = ballRect(side)
            model.openBallApp(side)
        } else if let mark = model.transcriptMark, mark.contains((NSEvent.mouseLocation.x - islandRect.minX) / model.scale) {
            model.stopTranscript()
        } else {
            model.click()
        }
        mouseMoved()
    }

    /// Boton de saltar el recorrido. Vacio si no se esta mostrando.
    private var tourSkip: NSRect {
        guard let tour = model.tour, !tour.isDone, [.tour, .expanded].contains(model.state) else { return .zero }
        let island = islandRect
        let size = TourLayout.skip
        // `islandRect` baja dos puntos menos que la isla por el margen de arriba.
        return NSRect(x: island.maxX - size.width, y: island.minY, width: size.width, height: size.height + 2)
    }

    private var scrollsShelf: Bool {
        model.expanded && model.visiblePage == .shelf && model.strip.view?.scrolls(at: NSEvent.mouseLocation) == true
    }

    private func feed(_ event: NSEvent) -> SwipeAction? {
        guard Pointer(phase: event.phase, momentum: event.momentumPhase) == .mouse else {
            return swipes.feed(
                dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                inverted: event.isDirectionInvertedFromDevice,
                phase: event.phase, momentum: event.momentumPhase
            )
        }
        return wheels.feed(
            dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
            precise: event.hasPreciseScrollingDeltas,
            inverted: event.isDirectionInvertedFromDevice, time: event.timestamp
        )
    }

    private func swipe(_ event: NSEvent) {
        guard let action = feed(event) else { return }
        // Sobre una fila que no entra completa, los lados y la rueda la desplazan.
        if scrollsShelf, action == .left || action == .right || Pointer(phase: event.phase, momentum: event.momentumPhase) == .mouse { return }
        let mouse = Pointer(phase: event.phase, momentum: event.momentumPhase) == .mouse
        Log.app.notice("\(mouse ? "rueda" : "gesto", privacy: .public) \(String(describing: action), privacy: .public)")
        if mouse { model.wheel(action) } else { model.perform(action) }
    }

    /// Oculta la isla cuando una app esta en pantalla completa en la pantalla del notch.
    private func checkFullscreen() {
        guard let panel = panel else { return }
        // Con la Mac bloqueada decide el ajuste de bloqueo: lo que haya debajo no se ve.
        let hide = model.hidden || (model.locked ? !model.settings.lockIsland
            // Una transcripcion en marcha siempre se ve.
            : model.settings.hideInFullscreen && !model.transcriber.isRunning && screen().map(Fullscreen.active(on:)) == true)
        let alpha: CGFloat = hide ? 0 : 1
        guard panel.alphaValue != alpha else { return }
        Log.app.notice("isla: \(hide ? "ocultar" : "mostrar", privacy: .public)")
        panel.alphaValue = alpha
        if hide { model.close() }
        captureMouse(islandRect.contains(NSEvent.mouseLocation) || ballUnderMouse != nil)
    }
}
