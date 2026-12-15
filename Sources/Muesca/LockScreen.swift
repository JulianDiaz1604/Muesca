import AppKit
import Combine
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI

/// Bateria de la Mac. Nulo en una Mac de escritorio.
struct MacBattery: Equatable {
    var percent: Int
    var plugged: Bool

    var symbol: String {
        if plugged { return "bolt.fill" }
        let level = [0, 25, 50, 75, 100].min { abs($0 - percent) < abs($1 - percent) } ?? 100
        return "battery.\(level)percent"
    }

    static func read() -> MacBattery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let percent = d[kIOPSCurrentCapacityKey] as? Int,
                  let state = d[kIOPSPowerSourceStateKey] as? String else { continue }
            return MacBattery(percent: percent, plugged: state == kIOPSACPowerValue)
        }
        return nil
    }
}

/// Evita que la pantalla se apague, hasta cumplir el limite.
final class ScreenAwake {
    private var assertion = IOPMAssertionID(0)
    private var timer: Timer?

    var active: Bool { timer != nil }

    func start(minutes: Int) {
        stop()
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                          IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Muesca: pantalla de bloqueo" as CFString, &assertion) == kIOReturnSuccess else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in self?.stop() }
    }

    func stop() {
        guard active else { return }
        timer?.invalidate()
        timer = nil
        IOPMAssertionRelease(assertion)
    }
}

/// Pantalla de bloqueo. EXPERIMENTAL: usa SkyLight, una API privada de Apple que puede cambiar
/// en cualquier version de macOS. Son tres ventanas: la del fondo deja pasar los clics, y las otras
/// miden lo justo para no tapar el campo de la contrasena.
final class LockScreen {
    private let island: IslandModel
    private let model: LockModel
    private let awake = ScreenAwake()
    private var stage: NSWindow?
    private var card: NSWindow?
    /// Lugar al que va la tarjeta. No se compara con la ventana, que esta en camino mientras se anima.
    private var cardTarget = NSRect.zero
    private var buttons: NSWindow?
    private var battery: Timer?
    private var screenAsleep = false
    /// macOS avisa el bloqueo antes de mostrar su pantalla, que termina de aparecer entre 0,3 y 0,9 s despues.
    private static let entrance = 0.9
    private var entering: DispatchWorkItem?
    /// El protector de pantalla esta encima: lo de Muesca espera a que se vea el reloj.
    private var saver = false
    /// Los botones de arriba se van cuando macOS esconde el puntero.
    private var cursorTimer: Timer?
    private var pointerShown = true
    /// Segundos quieto tras los que macOS esconde el puntero en el bloqueo.
    private static let pointerIdle = 3.0
    private var entered = false
    private var bag = Set<AnyCancellable>()
    private lazy var space = FixedSpace(level: 400)
    private let headphoneQueue = DispatchQueue(label: "muesca.lock.headphones", qos: .utility)

    init(model: IslandModel) {
        island = model
        self.model = LockModel(island: model)
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if self.island.settings.lockSound { Sounds.play("Bottle", volume: self.island.settings.soundVolume) }
            self.show()
        }
        center.addObserver(forName: Notification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            self?.saverStarted()
        }
        center.addObserver(forName: Notification.Name("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            self?.saverStopped()
        }
        center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if self.island.settings.unlockSound { Sounds.play("Pop", volume: self.island.settings.soundVolume) }
            self.hide()
        }
    }

    private func show() {
        island.locked = true
        let settings = island.settings
        if settings.lockAwake { awake.start(minutes: settings.lockAwakeMinutes) }
        guard stage == nil, let screen = NSScreen.screens.first,
              settings.lockScreenWidgets || settings.lockWidgets || settings.lockFocus else { return }
        entered = false
        pointerShown = true
        if !saver { scheduleEntrance() }

        let stage = window(screen.frame, LockStage(model: model, island: island, lyrics: model.lyrics, motion: model.motion))
        stage.ignoresMouseEvents = true
        self.stage = stage
        if settings.lockScreenWidgets {
            cardTarget = cardFrame(screen)
            card = window(cardTarget, LockScreenView(model: model, media: island.media, settings: settings))
            screenAsleep = false
            model.aspect = screen.frame.width / max(screen.frame.height, 1)
            follow(screen)
            watchScreen(screen)
        }
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkPointer() }
        if settings.lockWidgets {
            readLevels()
            battery = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.readLevels() }
        }
    }

    private func scheduleEntrance() {
        entering?.cancel()
        let entering = DispatchWorkItem { [weak self] in self?.enter() }
        self.entering = entering
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.entrance, execute: entering)
    }

    /// Muestra todo junto cuando la pantalla de bloqueo ya esta a la vista.
    private func enter() {
        entered = true
        fade(to: 1)
    }

    private func fade(to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            for w in [stage, card].compactMap({ $0 }) { w.animator().alphaValue = alpha }
            buttons?.animator().alphaValue = alpha * buttonAlpha
        }
    }

    private var buttonAlpha: CGFloat { pointerShown ? 1 : 0 }

    /// El protector tapa el bloqueo y no muestra el reloj: lo de Muesca se va hasta que termine.
    private func saverStarted() {
        saver = true
        guard stage != nil else { return }
        entering?.cancel()
        entering = nil
        entered = false
        fade(to: 0)
    }

    private func saverStopped() {
        saver = false
        guard stage != nil, !entered else { return }
        scheduleEntrance()
    }

    private func checkPointer() {
        // macOS avisa el fin del protector recien al desbloquear, pero el reloj ya se ve al tocar algo.
        let anyInput = CGEventType(rawValue: ~0)!
        if saver, stage != nil, !entered, CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) < 1 {
            saver = false
            scheduleEntrance()
        }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        let shown = idle < Self.pointerIdle
        guard shown != pointerShown else { return }
        pointerShown = shown
        guard entered, let buttons = buttons else { return }
        buttons.ignoresMouseEvents = !shown
        NSAnimationContext.runAnimationGroup { context in
            context.duration = shown ? 0.2 : 0.5
            buttons.animator().alphaValue = buttonAlpha
        }
    }

    /// Con la pantalla apagada el video se detiene, para no gastar bateria.
    private func watchScreen(_ screen: NSScreen) {
        let center = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            center.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.screenAsleep = asleep
                    self?.arrange(screen)
                }
                .store(in: &bag)
        }
    }

    private func hide() {
        island.locked = false
        entering?.cancel()
        entering = nil
        awake.stop()
        cursorTimer?.invalidate()
        cursorTimer = nil
        saver = false
        bag.removeAll()
        battery?.invalidate()
        battery = nil
        for w in [stage, card, buttons].compactMap({ $0 }) { close(w) }
        stage = nil
        card = nil
        buttons = nil
        model.reset()
    }

    private func window<Content: View>(_ frame: NSRect, _ content: Content) -> NSWindow {
        let w = FreeWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.contentView = FirstClickHostingView(rootView: content)
        w.alphaValue = entered ? 1 : 0
        w.setFrame(frame, display: true)
        w.orderFrontRegardless()
        space?.add(w)
        return w
    }

    private func close(_ w: NSWindow) {
        space?.remove(w)
        w.orderOut(nil)
    }

    /// Mueve la tarjeta y busca fondos y letra mientras dura el bloqueo.
    private func follow(_ screen: NSScreen) {
        island.media.$artwork
            .removeDuplicates { $0 === $1 }
            .sink { [weak self] image in DispatchQueue.main.async { self?.model.prepare(image) } }
            .store(in: &bag)
        if island.settings.lockLyrics {
            island.media.$track
                .removeDuplicates { $0?.id == $1?.id }
                .sink { [weak self] in self?.model.lyrics.load($0) }
                .store(in: &bag)
        }
        if island.settings.lockMotion {
            island.media.$track
                .removeDuplicates { $0?.id == $1?.id }
                .sink { [weak self] in self?.model.motion.load($0) }
                .store(in: &bag)
        }
        model.objectWillChange
            .merge(with: island.media.objectWillChange, model.lyrics.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.arrange(screen) }
            .store(in: &bag)
    }

    private func arrange(_ screen: NSScreen) {
        model.motion.show(model.motionOpen && !screenAsleep)
        if let card = card {
            let frame = cardFrame(screen)
            if cardTarget != frame {
                cardTarget = frame
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.5
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                    card.animator().setFrame(frame, display: true)
                }
            }
        }
        if model.isOpen, buttons == nil {
            let buttons = window(NSRect(x: screen.frame.minX + 31, y: screen.frame.maxY - 31 - LockButtons.height, width: 130, height: LockButtons.height),
                                 LockButtons(model: model, lyrics: model.lyrics))
            buttons.alphaValue = entered ? buttonAlpha : 0
            buttons.ignoresMouseEvents = !pointerShown
            self.buttons = buttons
        } else if !model.isOpen, let old = buttons {
            close(old)
            buttons = nil
        }
    }

    private func cardFrame(_ screen: NSScreen) -> NSRect {
        LockLayout(size: screen.frame.size)
            .cardFrame(on: screen.frame, open: model.isOpen, lyrics: model.lyricsOpen, position: island.settings.lockPosition)
    }

    private func readLevels() {
        model.mac = MacBattery.read()
        guard Audio.isBluetooth else { model.headphones = nil; return }
        let name = Audio.deviceName
        let symbol = Audio.currentSymbol
        headphoneQueue.async { [weak self] in
            let level = HeadphoneBattery.read(device: name)?.lowest
            DispatchQueue.main.async {
                guard let self = self, self.stage != nil, Audio.isBluetooth, Audio.deviceName == name else { return }
                self.model.headphones = level.map { HUDLevel(symbol: symbol, percent: $0) }
            }
        }
    }
}

struct LockScreenView: View {
    @ObservedObject var model: LockModel
    @ObservedObject var media: NowPlaying
    @ObservedObject var settings: Prefs

    var body: some View {
        Group {
            if media.track != nil {
                LockCard(media: media, settings: settings, compact: model.isOpen,
                         onArtwork: model.canOpen ? { model.open = true } : nil)
                    .transition(.blurReplace)
            }
        }
        .animation(LockStage.change, value: model.isOpen)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// Tarjeta del reproductor en la pantalla de bloqueo, con el vidrio elegido.
struct LockCard: View {
    static let size = CGSize(width: 344, height: 185)
    /// Sin caratula, cuando se ve grande en el centro.
    static let compactHeight: CGFloat = 142
    static let radius: CGFloat = 36
    @ObservedObject var media: NowPlaying
    @ObservedObject var settings: Prefs
    var compact = false
    var onArtwork: (() -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        MusicView(media: media, settings: settings, card: true, compact: compact,
                  glassArtwork: settings.glassArtwork && !reduceTransparency, onArtwork: onArtwork)
            .padding(.horizontal, media.showsVideo ? 22 : 0)
            .frame(width: Self.size.width, height: compact ? Self.compactHeight : Self.size.height)
            .background {
                LockGlass(settings: settings, radius: Self.radius)
            }
    }
}

/// Vidrio de lo que flota en la pantalla bloqueada, con el estilo y el tinte de Ajustes.
struct LockGlass: View {
    @ObservedObject var settings: Prefs
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    var body: some View {
        glass.overlay { shape.fill(Color(white: 0.12).opacity(settings.lockTint * 0.85)) }
    }

    @ViewBuilder
    private var glass: some View {
        if #available(macOS 26, *), !reduceTransparency {
            switch settings.glassStyle {
            case .clear: LensGlass(look: .subtle, radius: radius)
            case .frosted: Color.clear.glassEffect(.regular, in: shape)
            case .native: LensGlass(look: .bright, radius: radius)
            }
        } else {
            shape.fill(.ultraThinMaterial)
        }
    }
}

/// Vidrio que no desenfoca. El vidrio claro comun se vuelve opaco cuando la ventana no esta activa,
/// y la isla y la pantalla de bloqueo nunca lo estan, asi que se pide una variante privada. Si una
/// version de macOS no la tiene, queda el vidrio claro comun.
@available(macOS 26, *)
struct LensGlass: NSViewRepresentable {
    enum Look: Int {
        /// Borde brillante, dobla bastante lo que hay detras.
        case bright = 11
        /// Casi invisible, con destellos de color en el borde.
        case subtle = 19
    }

    let look: Look
    let radius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .clear
        if view.responds(to: NSSelectorFromString("set_variant:")) { view.setValue(look.rawValue, forKey: "_variant") }
        view.cornerRadius = radius
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        if view.cornerRadius != radius { view.cornerRadius = radius }
    }
}

/// macOS baja las ventanas que quedan bajo la barra de menus. Aqui esa barra no esta.
private final class FreeWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
