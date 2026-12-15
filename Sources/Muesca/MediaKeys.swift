import AppKit
import ApplicationServices

/// Intercepta las teclas de volumen y brillo para reemplazar el HUD del sistema.
/// Requiere permiso de Accesibilidad. No lee ninguna otra tecla.
final class MediaKeys {
    private let monitors: SystemMonitors
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retry: Timer?

    init(monitors: SystemMonitors) {
        self.monitors = monitors
    }

    func start() {
        guard tap == nil else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            install()
        } else if retry == nil {
            retry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                if AXIsProcessTrusted() { self?.install() }
            }
        }
    }

    func stop() {
        retry?.invalidate()
        retry = nil
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func install() {
        retry?.invalidate()
        retry = nil
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context = context else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<MediaKeys>.fromOpaque(context).takeUnretainedValue()
            return me.handle(type, event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << 14), // eventos de sistema (teclas multimedia)
            callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.app.error("teclas multimedia: no se pudo crear el interceptor")
            return
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        Log.app.notice("teclas multimedia: interceptor activo")
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8 else { return pass }

        let key = (ns.data1 & 0xFFFF0000) >> 16
        let down = ((ns.data1 & 0xFF00) >> 8) == 0x0A
        let fine = ns.modifierFlags.contains([.option, .shift])
        let step: Float = fine ? 1.0 / 64 : 1.0 / 16

        switch key {
        case 0, 1: // subir / bajar volumen
            guard let current = Audio.volume else { return pass }
            if down {
                Audio.setMuted(false)
                Audio.setVolume(current + (key == 0 ? step : -step))
                monitors.showVolume()
            }
        case 7: // silencio
            guard Audio.volume != nil else { return pass }
            if down {
                Audio.setMuted(!Audio.muted)
                monitors.showVolume()
            }
        case 2, 3: // subir / bajar brillo
            guard let current = Brightness.get() else { return pass }
            if down {
                let new = min(max(current + (key == 2 ? step : -step), 0), 1)
                Brightness.set(new)
                monitors.showBrightness(new)
            }
        default:
            return pass
        }
        return nil
    }
}
