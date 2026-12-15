import AppKit
import Combine
import SwiftUI

/// Medidas del panel de la barra de menu, las mismas del Centro de control.
enum QuickLayout {
    static let width: CGFloat = 320
    static let side: CGFloat = 14
    static let gap: CGFloat = 12
    static let row: CGFloat = 64
    /// Ancho de los botones cuadrados de la derecha.
    static let square: CGFloat = 64
    static let radius: CGFloat = 32
    /// Distancia al borde derecho de la pantalla y a la barra de menu. Las tarjetas quedan a 14 del borde.
    static let inset = CGSize(width: 0, height: 7)
    static let shade = CGSize(width: 534, height: 80)
}

/// Salida de sonido, que cambia tambien desde afuera.
final class QuickOutput: ObservableObject {
    @Published private(set) var name = ""
    private var timer: Timer?

    func watch(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { return }
        update()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
    }

    private func update() {
        let now = Audio.deviceName
        if now != name { name = now }
    }
}

/// Controles mas usados, al hacer clic en el icono de la barra de menu.
struct QuickPanel: View {
    @ObservedObject var settings: Prefs
    @ObservedObject var media: NowPlaying
    @ObservedObject var model: IslandModel
    @ObservedObject var output: QuickOutput
    let openSettings: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: QuickLayout.gap) {
            header
            if settings.mediaPlayer {
                song
                source
            }
            HStack(spacing: QuickLayout.gap) {
                sound
                SquareTile(symbol: "square.on.square.fill", label: "Isla de vidrio", isOn: $settings.islandGlass)
            }
            HStack(spacing: QuickLayout.gap) {
                RowTile(symbol: "circle.grid.2x1.fill", title: "Actividades", detail: settings.activities ? "Activadas" : "Desactivadas",
                        isOn: $settings.activities)
                SquareTile(symbol: "lock.fill", label: "Reproductor en la pantalla de bloqueo", isOn: $settings.lockScreenWidgets)
            }
            RowTile(symbol: model.hidden ? "eye.slash.fill" : "eye.fill", title: "Ocultar la isla", detail: model.hidden ? "Oculta" : "Visible",
                    isOn: $model.hidden)
            HStack(spacing: 10) {
                SmallButton(title: "Ajustes", action: openSettings)
                SmallButton(title: "Salir") { NSApp.terminate(nil) }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, QuickLayout.side)
        .padding(.bottom, 20)
        .frame(width: QuickLayout.width)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "capsule.tophalf.filled").font(.system(size: 15, weight: .bold))
            Text("Muesca").font(.system(size: 21, weight: .bold))
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cerrar")
        }
        .shadow(color: .black.opacity(0.35), radius: 6)
        .padding(.leading, 4)
        .padding(.trailing, 11)
        .frame(height: 46)
        .padding(.bottom, QuickLayout.gap * -1 + 5)
    }

    private var song: some View {
        Button { media.openPlayer(); close() } label: {
            HStack(spacing: 13) {
                Artwork(image: media.artwork, size: 70)
                VStack(alignment: .leading, spacing: 2) {
                    Text(media.track?.title ?? "Nada en reproducción").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if let artist = media.track?.artist, !artist.isEmpty {
                        Text(artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13)
            .frame(height: 95.5)
            .background { PanelGlass(radius: QuickLayout.radius) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(media.track == nil)
        .accessibilityHint("Abre la app que suena")
    }

    private var source: some View {
        HStack {
            TileText(title: "Fuente", detail: name(settings.musicSource))
            Spacer()
            HStack(spacing: 0) {
                ForEach(MusicSource.allCases, id: \.self) { item in
                    let chosen = settings.musicSource == item
                    Button { settings.musicSource = item } label: {
                        icon(item)
                            .frame(width: 42, height: 32)
                            .background { Capsule().fill(.white.opacity(chosen ? 0.28 : 0)) }
                            .overlay { Capsule().strokeBorder(.white.opacity(chosen ? 0.25 : 0), lineWidth: 0.5) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name(item))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(2.5)
            .background(.black.opacity(0.25), in: Capsule())
        }
        .padding(.leading, 17.5)
        .padding(.trailing, 15)
        .frame(height: QuickLayout.row)
        .background { PanelGlass(radius: QuickLayout.radius) }
    }

    private var sound: some View {
        Button { OutputMenu.shared.show() } label: {
            HStack {
                TileText(title: output.name, detail: "Salida de sonido")
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.leading, 18.5)
            .padding(.trailing, 15)
            .frame(height: QuickLayout.row)
            .background { PanelGlass(radius: QuickLayout.radius) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func name(_ source: MusicSource) -> String {
        switch source {
        case .auto: return "Automática"
        case .spotify: return "Spotify"
        case .music: return "Music"
        }
    }

    /// El icono de cada app sale de la que esta instalada.
    @ViewBuilder
    private func icon(_ source: MusicSource) -> some View {
        if let bundle = source.players.count == 1 ? source.players.first.flatMap({ NowPlaying.players[$0] }) : nil,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 23, height: 23)
        } else {
            Image(systemName: source == .auto ? "wand.and.stars" : "music.note").font(.system(size: 13, weight: .semibold))
        }
    }
}

private struct TileText: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
        }
        .lineLimit(1)
    }
}

/// Circulo blanco con el dibujo azul cuando esta encendido.
private struct Dot: View {
    let symbol: String
    let isOn: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isOn ? SettingsStyle.blue : .white)
            .frame(width: 32, height: 32)
            .background(isOn ? Color.white : .white.opacity(0.2), in: Circle())
            .animation(.easeOut(duration: 0.15), value: isOn)
    }
}

private struct RowTile: View {
    let symbol: String
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 10) {
                Dot(symbol: symbol, isOn: isOn)
                TileText(title: title, detail: detail)
                Spacer(minLength: 0)
            }
            .padding(.leading, 15.5)
            .frame(height: QuickLayout.row)
            .background { PanelGlass(radius: QuickLayout.radius) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SquareTile: View {
    let symbol: String
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(isOn ? SettingsStyle.blue : .white)
                .frame(width: QuickLayout.square, height: QuickLayout.row)
                .background {
                    // Encendido se llena de blanco, como los botones redondos de macOS.
                    if isOn { Circle().fill(.white) } else { PanelGlass(radius: QuickLayout.radius) }
                }
                .contentShape(Circle())
                .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SmallButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 16)
                .frame(height: 29.5)
                .background { PanelGlass(radius: 14.75) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct PanelGlass: View {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *), !reduceTransparency {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(Color(white: 0.11)).overlay { shape.strokeBorder(.white.opacity(0.15), lineWidth: 0.5) }
        }
    }
}

/// Desenfoque detras del panel, que crece hacia la derecha y se pierde hacia abajo, como el del
/// Centro de control. No oscurece. Usa clases privadas; sin ellas el panel queda sin desenfoque.
private final class ShadeView: NSView {
    private static let radius = 3.5

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let make = NSSelectorFromString("filterWithType:")
        guard let backdrop = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              let filters = NSClassFromString("CAFilter") as? NSObject.Type, filters.responds(to: make),
              let blur = filters.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject,
              let mask = Self.mask(frame.size) else { return }
        blur.setValue(Self.radius, forKey: "inputRadius")
        blur.setValue(mask, forKey: "inputMaskImage")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        let sheet = backdrop.init()
        sheet.setValue(true, forKey: "windowServerAware")
        sheet.setValue(UUID().uuidString, forKey: "groupName")
        sheet.setValue(1.0, forKey: "scale")
        sheet.filters = [blur]
        sheet.frame = bounds
        layer?.addSublayer(sheet)
    }

    required init?(coder: NSCoder) { nil }

    /// Cuanto se desenfoca cada punto: nada donde es transparente, todo donde es opaco.
    static func mask(_ size: NSSize) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func fade(_ stops: [(CGFloat, CGFloat)], to end: CGPoint) {
            let colors = stops.map { NSColor.black.withAlphaComponent($0.1).cgColor } as CFArray
            if let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: stops.map(\.0)) {
                context.drawLinearGradient(gradient, start: .zero, end: end, options: [])
            }
        }
        fade([(0, 0), (0.28, 0.08), (0.5, 0.7), (0.75, 1), (1, 1)], to: CGPoint(x: size.width, y: 0))
        context.setBlendMode(.destinationIn)
        fade([(0, 0), (0.16, 1), (1, 1)], to: CGPoint(x: 0, y: size.height))
        return context.makeImage()
    }
}

private final class QuickWindow: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Abre y cierra el panel.
final class QuickPanelController {
    private let model: IslandModel
    private let output = QuickOutput()
    private let openSettings: () -> Void
    private var window: QuickWindow?
    private var shade: NSWindow?
    private var monitors: [Any] = []
    private var closedAt = Date.distantPast

    init(model: IslandModel, openSettings: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
    }

    var isOpen: Bool { window != nil }

    func toggle(on screen: NSScreen?) {
        // El mismo clic que lo cierra por estar afuera llega despues al icono.
        guard Date().timeIntervalSince(closedAt) > 0.3 else { return }
        if isOpen { close() } else if let screen = screen ?? NSScreen.main { open(on: screen) }
    }

    /// Esquina de arriba a la derecha, debajo de la barra de menu.
    static func frame(height: CGFloat, screen: NSRect, visibleTop: CGFloat) -> NSRect {
        NSRect(x: screen.maxX - QuickLayout.inset.width - QuickLayout.width, y: visibleTop - QuickLayout.inset.height - height,
               width: QuickLayout.width, height: height)
    }

    private func open(on screen: NSScreen) {
        output.watch(true)
        let view = QuickPanel(settings: model.settings, media: model.media, model: model, output: output,
                              openSettings: { [weak self] in self?.close(); self?.openSettings() },
                              close: { [weak self] in self?.close() })
        let host = FirstClickHostingView(rootView: view)
        let frame = Self.frame(height: host.fittingSize.height, screen: screen.frame, visibleTop: screen.visibleFrame.maxY)

        let back = NSRect(x: screen.frame.maxX - QuickLayout.shade.width, y: frame.minY - QuickLayout.shade.height / 2,
                          width: QuickLayout.shade.width, height: screen.visibleFrame.maxY - frame.minY + QuickLayout.shade.height / 2)
        let shade = NSWindow(contentRect: back, styleMask: .borderless, backing: .buffered, defer: false)
        shade.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
        shade.ignoresMouseEvents = true
        shade.contentView = ShadeView(frame: NSRect(origin: .zero, size: back.size))

        let window = QuickWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .popUpMenu
        window.hidesOnDeactivate = false
        window.contentView = host
        window.onCancel = { [weak self] in self?.close() }

        for w in [shade, window] {
            w.isReleasedWhenClosed = false
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            w.alphaValue = 0
        }
        self.window = window
        self.shade = shade
        shade.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        fade([shade, window], to: 1)

        // Un clic en cualquier otro lado lo cierra.
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] _ in self?.close() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mouse, handler: { [weak self] event in
            if let self = self, event.window !== self.window { self.close() }
            return event
        }) { monitors.append(m) }
    }

    func close() {
        guard let window = window, let shade = shade else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        output.watch(false)
        closedAt = Date()
        self.window = nil
        self.shade = nil
        fade([shade, window], to: 0) {
            for w in [shade, window] { w.orderOut(nil); w.contentView = nil }
        }
    }

    private func fade(_ windows: [NSWindow], to alpha: CGFloat, then done: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            for w in windows { w.animator().alphaValue = alpha }
        }, completionHandler: done)
    }
}
