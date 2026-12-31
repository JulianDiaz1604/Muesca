import AppKit
import QuickLookUI
import SwiftUI

/// Medidas de la pagina del estante.
enum ShelfLayout {
    static let tile = CGSize(width: 64, height: 82)
    static let thumbnail = CGSize(width: 52, height: 52)
    static let spacing: CGFloat = 8
    /// Boton de quitar, en la esquina de la miniatura.
    static let remove: CGFloat = 17

    private static var step: CGFloat { tile.width + spacing }

    static func width(count: Int) -> CGFloat { count == 0 ? 0 : CGFloat(count) * step - spacing }

    /// Cuanto queda afuera de la fila.
    static func overflow(count: Int, width: CGFloat) -> CGFloat { max(0, self.width(count: count) - width) }

    static func x(_ index: Int, offset: CGFloat) -> CGFloat { CGFloat(index) * step - offset }

    /// Archivo bajo ese punto de la fila, o nulo entre dos o al final.
    static func tile(at x: CGFloat, count: Int, offset: CGFloat) -> Int? {
        let place = x + offset
        guard place >= 0 else { return nil }
        let index = Int(place / step)
        return index < count && place - CGFloat(index) * step <= tile.width ? index : nil
    }

    /// Lugar mas cercano a ese punto, para reordenar.
    static func slot(at x: CGFloat, count: Int, offset: CGFloat) -> Int {
        min(max(Int(((x + offset) / step).rounded(.down)), 0), max(count - 1, 0))
    }

    static func removeRect(_ index: Int, offset: CGFloat) -> CGRect {
        CGRect(x: x(index, offset: offset) - 1, y: 0, width: remove + 4, height: remove + 4)
    }
}

/// Como se ve la fila en esta isla: por donde va, y que archivo esta elegido o bajo el mouse.
final class ShelfStrip: ObservableObject {
    @Published private(set) var offset: CGFloat = 0
    @Published var hovered: UUID?
    @Published var selected: UUID?
    /// El que se esta arrastrando.
    @Published var dragged: UUID?
    var width: CGFloat = 0
    weak var view: ShelfMouseView?
    /// Durante un arrastre propio no llegan eventos del mouse: avisa a la ventana.
    var moved: () -> Void = {}

    func scroll(_ delta: CGFloat, count: Int) {
        let next = min(max(offset + delta, 0), ShelfLayout.overflow(count: count, width: width))
        if next != offset { offset = next }
    }

    func fit(count: Int) { scroll(0, count: count) }

    /// Desplaza lo justo para que se vea completo.
    func reveal(_ index: Int, count: Int) {
        let x = ShelfLayout.x(index, offset: offset)
        if x < 0 { scroll(x, count: count) }
        let hidden = x + ShelfLayout.tile.width - width
        if hidden > 0 { scroll(hidden, count: count) }
    }
}

/// Pagina del estante, con la isla abierta.
struct ShelfView: View {
    @ObservedObject var shelf: FileShelf
    @ObservedObject var strip: ShelfStrip
    @ObservedObject var model: IslandModel
    let width: CGFloat

    var body: some View {
        VStack(spacing: model.hasNotch ? 7 : 12) {
            Group { if model.removing.isEmpty { header } else { question } }.padding(.horizontal, model.hasNotch ? 2 : 8)
            if shelf.isEmpty { empty } else { row }
        }
        .frame(width: width)
        .onAppear {
            strip.width = width
            shelf.refresh()
            strip.fit(count: shelf.items.count)
        }
        .onChange(of: shelf.items.count) { old, count in
            // Los que llegan quedan a la vista.
            if count > old { strip.reveal(count - 1, count: count) } else { strip.fit(count: count) }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Portapapeles").font(.system(size: 13, weight: .semibold))
            if !shelf.isEmpty {
                Text("\(shelf.items.count)").font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.5))
            }
            if shelf.receiving > 0 && !model.still {
                ProgressView().controlSize(.mini).accessibilityLabel("Recibiendo archivos")
            }
            Spacer(minLength: 0)
            if !shelf.isEmpty {
                ShelfButton(symbol: "square.and.arrow.up", label: "Compartir todo") { model.shareFiles(shelf.files) }
                ShelfButton(symbol: "trash", label: "Vaciar el portapapeles") { model.removeFiles(shelf.items.map(\.id)) }
            }
        }
        .frame(height: 22)
    }

    /// Las transcripciones no tienen original en otro lado: quitarlas las borra.
    private var question: some View {
        let count = model.removing.filter(shelf.isTranscript).count
        return HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                Text(count == 1 ? "¿Borrar la transcripción?" : "¿Borrar \(count) transcripciones?")
                Text(count == 1 ? "¿Borrar texto?" : "¿Borrar \(count)?")
            }
            .font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(count == 1 ? "¿Borrar la transcripción? No se puede deshacer." : "¿Borrar \(count) transcripciones? No se puede deshacer.")
            Spacer(minLength: 0)
            TranscriptButton("Cancelar", height: 22) { model.confirmRemoval(false) }
            TranscriptButton("Borrar", color: CallLayout.red, height: 22) { model.confirmRemoval(true) }
        }
        .frame(height: 22)
    }

    private var empty: some View {
        VStack(spacing: 5) {
            Image(systemName: model.filesNear ? "tray.and.arrow.down.fill" : "tray.fill").font(.system(size: 19, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
            Text(model.filesNear ? "Suelta aquí" : "Arrastra archivos hasta aquí").font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.white.opacity(model.filesNear ? 1 : 0.5))
        .frame(maxWidth: .infinity)
        .frame(height: ShelfLayout.tile.height)
        .background { DropBorder(active: model.filesNear, rest: 0.18) }
        .animation(.easeOut(duration: 0.15), value: model.filesNear)
        .accessibilityElement(children: .combine)
    }

    private var row: some View {
        let overflow = ShelfLayout.overflow(count: shelf.items.count, width: width)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(shelf.items.enumerated()), id: \.element.id) { index, item in
                ShelfTile(item: item, image: shelf.images[item.id], hovered: strip.hovered == item.id && strip.dragged == nil,
                          selected: strip.selected == item.id, isTranscript: shelf.isTranscript(item),
                          daysLeft: shelf.daysLeft(item, days: model.settings.transcriptDays))
                    .opacity(strip.dragged == item.id ? 0.3 : 1)
                    .offset(x: ShelfLayout.x(index, offset: strip.offset))
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    .accessibilityAction { model.previewFile(item.id) }
                    .accessibilityAction(named: "Abrir") { model.openFile(item.id) }
                    .accessibilityAction(named: "Quitar") { model.removeFiles([item.id]) }
            }
        }
        .frame(width: width, height: ShelfLayout.tile.height, alignment: .topLeading)
        .animation(IslandView.notice, value: shelf.items)
        .mask {
            // Los bordes se funden solo del lado donde hay mas archivos.
            LinearGradient(stops: [.init(color: .black.opacity(strip.offset > 0 ? 0 : 1), location: 0), .init(color: .black, location: 0.06),
                                   .init(color: .black, location: 0.94), .init(color: .black.opacity(strip.offset < overflow ? 0 : 1), location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .background { DropBorder(active: model.filesNear, rest: 0).padding(.horizontal, -8).padding(.vertical, -3) }
        .overlay { if !model.still { ShelfMouse(shelf: shelf, strip: strip, model: model).accessibilityHidden(true) } }
        .animation(.easeOut(duration: 0.15), value: model.filesNear)
    }
}

/// Borde punteado de donde se sueltan los archivos.
private struct DropBorder: View {
    let active: Bool
    /// Cuanto se ve sin un arrastre cerca.
    let rest: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        shape.fill(.white.opacity(active ? 0.1 : 0))
            .overlay { shape.strokeBorder(.white.opacity(active ? 0.6 : rest), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])) }
    }
}

private struct ShelfButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @StateObject private var hover = Hover()

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(hover.inside ? 1 : 0.6))
                .frame(width: 26, height: 22)
                .background(.white.opacity(hover.inside ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .onHover { hover.inside = $0 }
        .animation(.easeOut(duration: 0.15), value: hover.inside)
    }
}

private struct ShelfTile: View {
    let item: ShelfItem
    let image: NSImage?
    let hovered: Bool
    let selected: Bool
    var isTranscript = false
    var daysLeft: Int?

    /// De una transcripcion alcanza con el servicio y la fecha.
    private var title: String {
        guard isTranscript else { return item.name }
        let name = (item.name as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        return name.hasPrefix(TranscriptStore.prefix) ? String(name.dropFirst(TranscriptStore.prefix.count)) : name
    }

    private var label: String {
        guard isTranscript else { return item.name }
        return "\(item.name)\(daysLeft.map { $0 == 1 ? ", se borra en un día" : ", se borra en \($0) días" } ?? "")"
    }

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if isTranscript {
                    TranscriptIcon(daysLeft: daysLeft)
                } else {
                    Image(nsImage: image ?? NSImage()).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .frame(width: ShelfLayout.thumbnail.width, height: ShelfLayout.thumbnail.height)
            Text(title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).truncationMode(isTranscript ? .tail : .middle)
                .foregroundStyle(.white.opacity(hovered || selected ? 1 : 0.7))
                .padding(.horizontal, 4)
        }
        .padding(.top, 5)
        .frame(width: ShelfLayout.tile.width, height: ShelfLayout.tile.height, alignment: .top)
        .background(.white.opacity(selected ? 0.18 : hovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topLeading) {
            if hovered {
                // El clic lo recibe la fila.
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    .frame(width: ShelfLayout.remove, height: ShelfLayout.remove)
                    .background(Color(white: 0.32), in: Circle())
                    .padding(1)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Recibe el mouse y el teclado de la fila. SwiftUI no permite saber donde termina un arrastre,
/// y de eso depende que el archivo salga del estante o se quede.
private struct ShelfMouse: NSViewRepresentable {
    let shelf: FileShelf
    let strip: ShelfStrip
    let model: IslandModel

    func makeNSView(context: Context) -> ShelfMouseView {
        let view = ShelfMouseView(shelf: shelf, strip: strip, model: model)
        strip.view = view
        return view
    }

    func updateNSView(_ view: ShelfMouseView, context: Context) {}

    static func dismantleNSView(_ view: ShelfMouseView, coordinator: ()) {
        view.strip.hovered = nil
        view.strip.selected = nil
    }
}

final class ShelfMouseView: NSView, NSDraggingSource {
    private let shelf: FileShelf
    let strip: ShelfStrip
    private let model: IslandModel
    /// Lo que se pulso, hasta soltarlo.
    private var pressed: (point: NSPoint, id: UUID, remove: Bool)?
    /// Se solto sobre una isla: el archivo se queda.
    var cameHome = false

    init(shelf: FileShelf, strip: ShelfStrip, model: IslandModel) {
        self.shelf = shelf
        self.strip = strip
        self.model = model
        super.init(frame: .zero)
        focusRingType = .none
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func point(_ event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

    /// Punto de la pantalla, en la fila.
    private func local(_ screenPoint: NSPoint) -> NSPoint? {
        window.map { convert($0.convertPoint(fromScreen: screenPoint), from: nil) }
    }

    /// La fila tiene mas archivos de los que entran, y ese punto de la pantalla esta sobre ella.
    func scrolls(at screenPoint: NSPoint) -> Bool {
        guard ShelfLayout.overflow(count: shelf.items.count, width: strip.width) > 0, let point = local(screenPoint) else { return false }
        return bounds.contains(point)
    }

    private func index(at point: NSPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        return ShelfLayout.tile(at: point.x, count: shelf.items.count, offset: strip.offset)
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hover(point(event)) }
    override func mouseEntered(with event: NSEvent) { hover(point(event)) }
    override func mouseExited(with event: NSEvent) { hover(nil) }

    private func hover(_ point: NSPoint?) {
        let item = point.flatMap(index(at:)).map { shelf.items[$0] }
        if strip.hovered != item?.id { strip.hovered = item?.id }
        if toolTip != item?.name { toolTip = item?.name }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        let point = point(event)
        guard let index = index(at: point) else {
            strip.selected = nil
            return
        }
        let id = shelf.items[index].id
        let remove = ShelfLayout.removeRect(index, offset: strip.offset).contains(point)
        pressed = (point, id, remove)
        guard !remove else { return }
        strip.selected = id
        if event.clickCount == 2 {
            pressed = nil
            model.previewFile(id)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, !start.remove, hypot(point(event).x - start.point.x, point(event).y - start.point.y) > 4 else { return }
        pressed = nil
        drag(start.id, event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = pressed else { return }
        pressed = nil
        guard start.remove, let index = index(at: point(event)), shelf.items[index].id == start.id,
              ShelfLayout.removeRect(index, offset: strip.offset).contains(point(event)) else { return }
        model.removeFiles([start.id])
        DispatchQueue.main.async { [weak self] in self.map { $0.hover($0.local(NSEvent.mouseLocation)) } }
    }

    override func scrollWheel(with event: NSEvent) {
        // Una rueda comun gira en vertical y mide en lineas; el trackpad usa solo su eje horizontal.
        let mouse = Pointer(phase: event.phase, momentum: event.momentumPhase) == .mouse
        let delta = mouse && abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        strip.scroll(-delta * (event.hasPreciseScrollingDeltas ? 1 : 12), count: shelf.items.count)
        hover(point(event))
    }

    // MARK: Teclado

    override func keyDown(with event: NSEvent) {
        guard let current = shelf.items.firstIndex(where: { $0.id == strip.selected }) else { return super.keyDown(with: event) }
        let id = shelf.items[current].id
        switch event.keyCode {
        case 49: model.previewFile(id)
        case 51, 117:
            model.removeFiles([id])
            // Una transcripcion sigue ahi hasta que se confirme.
            guard model.removing.isEmpty else { return }
            strip.selected = shelf.isEmpty ? nil : shelf.items[min(current, shelf.items.count - 1)].id
        case 123, 124:
            let next = min(max(current + (event.keyCode == 124 ? 1 : -1), 0), shelf.items.count - 1)
            strip.selected = shelf.items[next].id
            strip.reveal(next, count: shelf.items.count)
        default: super.keyDown(with: event)
        }
    }

    // MARK: Menu

    override func rightMouseDown(with event: NSEvent) {
        guard let index = index(at: point(event)) else { return }
        let id = shelf.items[index].id
        strip.selected = id
        let menu = NSMenu()
        let extra: [(String, () -> Void)] = !shelf.isTranscript(id) ? [] : [("", {}), ("Exportar…", { [model] in model.exportTranscript(id) }),
                                                                              ("Guardar en Notas", { [model] in model.sendToNotes(id) })]
        for (title, action) in [("Vista previa", { [model] in model.previewFile(id) }),
                                ("Abrir", { [model] in model.openFile(id) }),
                                ("Mostrar en Finder", { [model] in model.revealFile(id) }),
                                ("Compartir…", { [model, shelf] in model.shareFiles(shelf.file(id).map { [$0] } ?? []) })] + extra + [("", {}), ("Quitar del portapapeles", { [model] in model.removeFiles([id]) })] as [(String, () -> Void)] {
            menu.addItem(title.isEmpty ? .separator() : ActionItem(title: title, run: action))
        }
        // Debajo de la isla: su ventana esta por encima de todo y taparia el menu.
        model.hold(.menu, true)
        menu.popUp(positioning: nil, at: NSPoint(x: point(event).x, y: below), in: self)
        model.hold(.menu, false)
    }

    /// Borde de abajo de la isla, en la fila.
    private var below: CGFloat {
        guard let window = window else { return bounds.maxY }
        let edge = window.frame.height - model.topGap - model.islandSize.height
        return convert(NSPoint(x: 0, y: edge), from: nil).y + 4
    }

    func share(_ files: [URL]) {
        guard !files.isEmpty else { return }
        ShelfShare.shared.show(files, below: NSRect(x: bounds.midX - 1, y: below - 2, width: 2, height: 1), of: self, model: model)
    }

    // MARK: Arrastre

    private func drag(_ id: UUID, _ event: NSEvent) {
        guard let url = shelf.file(id), let index = shelf.items.firstIndex(where: { $0.id == id }) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let image = shelf.images[id] ?? NSWorkspace.shared.icon(forFile: url.path)
        let box = ShelfLayout.thumbnail
        let ratio = min(box.width / max(image.size.width, 1), box.height / max(image.size.height, 1))
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let x = ShelfLayout.x(index, offset: strip.offset) + (ShelfLayout.tile.width - size.width) / 2
        item.setDraggingFrame(NSRect(x: x, y: 5 + (box.height - size.height) / 2, width: size.width, height: size.height), contents: image)
        cameHome = false
        strip.dragged = id
        model.hold(.drag, true)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Fuera de Muesca una transcripcion solo se copia: el original espera aqui hasta que venza.
        if context == .outsideApplication, let id = strip.dragged, shelf.isTranscript(id) { return .copy }
        return [.copy, .move, .link, .generic]
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { false }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        strip.moved()
        guard let id = strip.dragged, let point = local(NSEvent.mouseLocation), bounds.insetBy(dx: -12, dy: -12).contains(point) else { return }
        // Cerca de un borde la fila avanza, para llegar a los que no se ven.
        if point.x < 18 { strip.scroll(-7, count: shelf.items.count) }
        if point.x > bounds.width - 18 { strip.scroll(7, count: shelf.items.count) }
        shelf.move(id, to: ShelfLayout.slot(at: point.x, count: shelf.items.count, offset: strip.offset))
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let id = strip.dragged
        strip.dragged = nil
        // Una app lo recibio: ya no hace falta en el estante. Cancelado, se queda.
        if let id = id, !cameHome, operation != [], !shelf.isTranscript(id) { shelf.remove(id) }
        model.hold(.drag, false)
    }

    // MARK: Vista previa

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { ShelfPreview.shared.control(panel) }
    /// Al cerrarse la isla la vista previa sigue abierta.
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}
}

private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}

/// Menu de compartir de macOS. La isla no se cierra mientras esta abierto.
final class ShelfShare: NSObject, NSSharingServicePickerDelegate {
    static let shared = ShelfShare()
    private var picker: NSSharingServicePicker?
    private weak var model: IslandModel?

    func show(_ files: [URL], below rect: NSRect, of view: NSView, model: IslandModel) {
        finish()
        let picker = NSSharingServicePicker(items: files)
        picker.delegate = self
        self.picker = picker
        self.model = model
        model.hold(.share, true)
        picker.show(relativeTo: rect, of: view, preferredEdge: .maxY)
    }

    /// Con nulo se cerro sin elegir nada.
    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service != nil { NSApp.activate(ignoringOtherApps: true) }
        finish()
    }

    private func finish() {
        model?.hold(.share, false)
        model = nil
    }
}

/// Quick Look. No depende de la isla, que se cierra al alejar el mouse.
final class ShelfPreview: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = ShelfPreview()
    private var files: [URL] = []
    private var first = 0
    /// App que tenia el teclado, para devolverselo.
    private var before: NSRunningApplication?
    private var closing: NSObjectProtocol?

    /// Muestra ese archivo; las flechas pasan a los demas. Si ya esta abierta, la cierra.
    func toggle(_ files: [URL], at index: Int) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible, self.files == files, panel.currentPreviewItemIndex == index { return panel.close() }
        self.files = files
        first = index
        if !panel.isVisible {
            let front = NSWorkspace.shared.frontmostApplication
            before = front == .current ? nil : front
        }
        NSApp.activate(ignoringOtherApps: true)
        control(panel)
        panel.reloadData()
        panel.currentPreviewItemIndex = index
        panel.makeKeyAndOrderFront(nil)
        if let closing = closing { NotificationCenter.default.removeObserver(closing) }
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.closing.map(NotificationCenter.default.removeObserver)
            self.closing = nil
            if NSApp.isActive { self.before?.activate() }
            self.before = nil
        }
    }

    func control(_ panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { files.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        files.indices.contains(index) ? files[index] as NSURL : nil
    }
}

/// La vista de la isla, que ademas recibe archivos. Se hace en AppKit porque SwiftUI no deja
/// rechazar lo que cae fuera de la isla, ni distinguir un archivo del propio estante.
final class IslandHostingView: FirstClickHostingView<IslandView> {
    /// La isla acepta archivos en ese punto de la pantalla.
    var accepts: (NSPoint) -> Bool = { _ in false }
    var receive: (NSPasteboard) -> Bool = { _ in false }
    /// El arrastre se movio, salio o termino.
    var changed: (_ ended: Bool) -> Void = { _ in }

    // SwiftUI registra y quita sus propios tipos: los del estante quedan siempre.
    override func registerForDraggedTypes(_ types: [NSPasteboard.PasteboardType]) {
        super.registerForDraggedTypes(types + ShelfDrop.types)
    }

    override func unregisterDraggedTypes() { super.registerForDraggedTypes(ShelfDrop.types) }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        changed(false)
        guard let window = window, accepts(window.convertPoint(toScreen: sender.draggingLocation)) else { return [] }
        if sender.draggingSource is ShelfMouseView { return .generic }
        return ShelfDrop.operation(sender.draggingSourceOperationMask)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { changed(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { changed(true) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        // Un archivo del estante que vuelve: ya quedo en su lugar.
        if let own = sender.draggingSource as? ShelfMouseView {
            own.cameHome = true
            sender.animatesToDestination = false
            return true
        }
        return receive(sender.draggingPasteboard)
    }
}

/// Bandeja con la cantidad de archivos, al costado de la isla.
struct ShelfCount: View {
    let count: Int

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "tray.fill").font(.system(size: 11, weight: .semibold))
            Text(count > 99 ? "99" : "\(count)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count == 1 ? "Un archivo en el portapapeles" : "\(count) archivos en el portapapeles")
    }
}
