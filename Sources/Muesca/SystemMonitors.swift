import AppKit
import SwiftUI
import CoreAudio
import AudioToolbox
import Combine
import IOKit.ps

/// Brillo de la pantalla integrada. Usa DisplayServices (framework privado de Apple).
enum Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Put = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getter: Get? = symbol("DisplayServicesGetBrightness")
    private static let setter: Put? = symbol("DisplayServicesSetBrightness")

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle = handle, let ptr = dlsym(handle, name) else { return nil }
        return unsafeBitCast(ptr, to: T.self)
    }

    private static var display: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func get() -> Float? {
        guard let getter = getter, let id = display else { return nil }
        var value: Float = 0
        return getter(id, &value) == 0 ? value : nil
    }

    @discardableResult
    static func set(_ value: Float) -> Bool {
        guard let setter = setter, let id = display else { return false }
        return setter(id, min(max(value, 0), 1)) == 0
    }
}

/// Volumen y silencio del dispositivo de salida actual (CoreAudio).
enum Audio {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static var device: AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }

    static var volume: Float? {
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    static var muted: Bool {
        var a = address(kAudioDevicePropertyMute)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value)
        return value != 0
    }

    @discardableResult
    static func setVolume(_ new: Float) -> Bool {
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var value = Float32(min(max(new, 0), 1))
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    @discardableResult
    static func setMuted(_ new: Bool) -> Bool {
        var a = address(kAudioDevicePropertyMute)
        var value: UInt32 = new ? 1 : 0
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    static var deviceName: String { name(of: device) }

    static func name(of id: AudioDeviceID) -> String {
        var a = address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &name) == noErr, let value = name else { return "Audio" }
        return value.takeRetainedValue() as String
    }

    static func symbol(name: String, bluetooth: Bool, builtIn: Bool = false) -> String {
        if name.contains("AirPods Pro") { return "airpodspro" }
        if name.contains("AirPods Max") { return "airpodsmax" }
        if name.contains("AirPods") { return "airpods" }
        if bluetooth { return "headphones" }
        return builtIn ? "laptopcomputer" : "hifispeaker.fill"
    }

    /// Icono del dispositivo de salida actual.
    static var currentSymbol: String { symbol(name: deviceName, bluetooth: isBluetooth, builtIn: isBuiltIn) }

    /// Los parlantes del Mac muestran ondas segun el nivel; el resto, su propio icono.
    static func volumeSymbol(value: Double, muted: Bool, device: String, builtIn: Bool) -> String {
        if muted || value <= 0 { return "speaker.slash.fill" }
        guard builtIn else { return device }
        return value < 0.34 ? "speaker.wave.1.fill" : (value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
    }

    static var outputDevices: [(id: AudioDeviceID, name: String)] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var streams = address(kAudioDevicePropertyStreams)
            var bytes = UInt32(0)
            return AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr && bytes > 0
        }.map { ($0, name(of: $0)) }
    }

    static func select(_ id: AudioDeviceID) {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var value = id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &value)
    }

    private static var transport: UInt32 {
        var a = address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &a, 0, nil, &size, &type)
        return type
    }

    /// Alguna app esta usando la salida actual.
    static var isRunning: Bool {
        var a = address(kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value)
        return value != 0
    }

    static var isBluetooth: Bool {
        [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport)
    }

    static var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }
}

/// Distingue un cambio de volumen hecho por la persona de los que llegan solos con un dispositivo nuevo.
struct VolumeWatch {
    /// Al conectarse, los audifonos informan su volumen varias veces seguidas. Cuando empieza a
    /// sonar algo, pasan solos al volumen de la musica.
    static let settling: TimeInterval = 2
    static let playbackSettling: TimeInterval = 1
    private var volume: Float?
    private var muted = false
    private var quietEnd = Date.distantPast
    private var playing = false

    mutating func outputChanged(volume: Float?, muted: Bool, playing: Bool = false, at date: Date = Date()) {
        self.volume = volume
        self.muted = muted
        self.playing = playing
        quietEnd = date.addingTimeInterval(Self.settling)
    }

    /// Si suena algo en el dispositivo. Solo importa cuando empieza.
    mutating func playback(_ now: Bool, at date: Date = Date()) {
        if now, !playing { quietEnd = max(quietEnd, date.addingTimeInterval(Self.playbackSettling)) }
        playing = now
    }

    func isQuiet(at date: Date = Date()) -> Bool { date <= quietEnd }

    /// Si hay que mostrar el aviso de volumen.
    mutating func changed(volume: Float?, muted: Bool, at date: Date = Date()) -> Bool {
        defer { self.volume = volume; self.muted = muted }
        guard !isQuiet(at: date) else { return false }
        return volume != self.volume || muted != self.muted
    }
}

final class SystemMonitors {
    private let model: IslandModel

    private var listened = AudioDeviceID(0)
    private var volumeBlock: AudioObjectPropertyListenerBlock?
    private var volumeWatch = VolumeWatch()
    private var runningBlock: AudioObjectPropertyListenerBlock?
    private var lastBrightness: Float?
    private var brightnessTimer: Timer?
    private var charging: Bool?
    private let headphoneQueue = DispatchQueue(label: "muesca.headphones")
    private let modes = ModeLog()
    private var focus: FocusMode?
    /// Ya llego algun cambio de concentracion desde que Muesca lo mira.
    private var focusKnown = false
    private var listening: ListeningMode?
    private var outputDate = Date.distantPast
    private var bag = Set<AnyCancellable>()

    private var prefs: Prefs { model.settings }

    init(model: IslandModel) {
        self.model = model
    }

    func start() {
        listenToDevice()
        var a = Audio.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in
            self?.listenToDevice()
            self?.volumeWatch.outputChanged(volume: Audio.volume, muted: Audio.muted, playing: Audio.isRunning)
            self?.outputChanged()
        }
        lastBrightness = Brightness.get()
        brightnessTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self, let now = Brightness.get() else { return }
            // Ignora los cambios lentos del brillo automatico.
            if let last = self.lastBrightness, abs(now - last) > 0.04 { self.showBrightness(now) }
            self.lastBrightness = now
        }

        modes.onEvent = { [weak self] in self?.modeChanged($0) }
        Publishers.CombineLatest(
            Publishers.CombineLatest4(prefs.$focusNotice, prefs.$focusAllowsBattery, prefs.$focusAllowsAccessories, prefs.$focusAllowsOverlays),
            prefs.$listeningNotice.combineLatest(prefs.$lockFocus)
        )
        // Sin avisos y con todo permitido no hace falta saber los modos.
        .map { focus, other in focus.0 || other.0 || other.1 || !(focus.1 && focus.2 && focus.3) }
        .removeDuplicates()
        .sink { [weak self] in self?.watchModes($0) }
        .store(in: &bag)

        readBattery()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context = context else { return }
            Unmanaged<SystemMonitors>.fromOpaque(context).takeUnretainedValue().readBattery()
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    private func overlay(symbol: String, name: String, value: Double) {
        let byName = prefs.labelStyle == .name
        model.show(HUD(symbol: byName ? nil : symbol, title: name, value: value), in: .overlays, for: prefs.overlayDuration)
    }

    func showVolume() {
        guard prefs.volumeOverlay else { return }
        let muted = Audio.muted
        let value = Double(Audio.volume ?? 0)
        overlay(symbol: Audio.volumeSymbol(value: value, muted: muted, device: Audio.currentSymbol, builtIn: Audio.isBuiltIn),
                name: "Volumen", value: muted ? 0 : value)
    }

    func showBrightness(_ value: Float) {
        lastBrightness = value
        guard prefs.brightnessOverlay else { return }
        overlay(symbol: "sun.max.fill", name: "Pantalla", value: Double(value))
    }

    private func outputChanged() {
        outputDate = Date()
        let bluetooth = Audio.isBluetooth
        guard bluetooth ? prefs.accessoryNotice : prefs.outputNotice else { return }
        if model.showOutput(Audio.currentSymbol, for: prefs.accessoryDuration) { return }
        model.show(HUD(symbol: Audio.currentSymbol, detail: Audio.isBuiltIn ? "Integrado" : Audio.deviceName),
                   in: .accessories, for: prefs.accessoryDuration)
        if bluetooth { checkHeadphones() }
    }

    /// Lee la bateria en segundo plano. Recien conectados a veces aun no la reportan.
    private func checkHeadphones(attempt: Int = 0) {
        guard Audio.isBluetooth else { return }
        let name = Audio.deviceName
        headphoneQueue.async { [weak self] in
            let battery = HeadphoneBattery.read(device: name)
            DispatchQueue.main.async {
                guard let self = self, Audio.deviceName == name else { return }
                guard let battery = battery else {
                    if attempt < 2 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                            self.checkHeadphones(attempt: attempt + 1)
                        }
                    }
                    return
                }
                Log.app.notice("audifonos: bateria \(battery.lowest ?? -1)")
                self.showHeadphones(name: name, battery: battery)
            }
        }
    }

    private func showHeadphones(name: String, battery: HeadphoneBattery) {
        let symbol = Audio.symbol(name: name, bluetooth: true)
        var levels: [HUDLevel] = []
        if let lowest = battery.lowest { levels.append(HUDLevel(symbol: symbol, percent: lowest)) }
        if let box = battery.chargingCase {
            let caseSymbol = symbol == "airpodspro" ? "airpodspro.chargingcase.wireless.fill" : "airpods.chargingcase.fill"
            levels.append(HUDLevel(symbol: caseSymbol, percent: box))
        }

        model.show(HUD(symbol: symbol, levels: levels), in: .accessories, for: prefs.accessoryDuration)
    }

    private func watchModes(_ on: Bool) {
        modes.enabled = on
        focus = nil
        focusKnown = false
        model.focused = false
        model.focus = nil
        guard on else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let active = FocusIcon.isVisible()
            DispatchQueue.main.async {
                // Si ya llego un cambio, ese es mas nuevo.
                guard let self = self, self.modes.enabled, !self.focusKnown else { return }
                self.model.focused = active
            }
        }
    }

    private func modeChanged(_ event: ModeLog.Event) {
        switch event {
        case .focus(let mode):
            let previous = focus
            focus = mode
            model.focus = mode
            model.focused = mode != nil
            // macOS repite el mensaje aunque el modo sea el mismo.
            guard prefs.focusNotice, previous?.id != mode?.id || !focusKnown else { focusKnown = true; return }
            focusKnown = true
            model.show(HUD(symbol: mode?.availableSymbol ?? "moon.fill", detail: mode == nil ? "Off" : "On",
                           symbolColor: mode?.tint ?? .white.opacity(0.45), isOn: mode != nil),
                       in: .focus, for: 3)
        case .listening(let mode):
            let previous = listening
            listening = mode
            // Al conectarse, los audifonos informan su modo sin que nadie lo haya cambiado.
            guard prefs.listeningNotice, previous != mode, Audio.isBluetooth, Date().timeIntervalSince(outputDate) > 5 else { return }
            let device = Audio.device
            // Al sacarselos, los audifonos cambian de modo justo antes de desconectarse.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self, self.listening == mode, Audio.device == device else { return }
                self.model.show(HUD(symbol: Audio.currentSymbol, listening: mode), in: .accessories, for: self.prefs.accessoryDuration)
            }
        }
    }

    private func listenToDevice() {
        let selectors = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute]
        if let old = volumeBlock {
            for selector in selectors {
                var a = Audio.address(selector)
                AudioObjectRemovePropertyListenerBlock(listened, &a, .main, old)
            }
        }
        var running = Audio.address(kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal)
        if let old = runningBlock { AudioObjectRemovePropertyListenerBlock(listened, &running, .main, old) }
        listened = Audio.device
        if Audio.isBluetooth { volumeWatch.playback(Audio.isRunning) }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self = self else { return }
            let bluetooth = Audio.isBluetooth
            let playing = Audio.isRunning
            if bluetooth { self.volumeWatch.playback(playing) }
            guard self.volumeWatch.changed(volume: Audio.volume, muted: Audio.muted) else { return }
            guard bluetooth, !playing, self.model.hud?.title != "Volumen" else { return self.showVolume() }
            // En silencio, el cambio puede venir de algo que esta por sonar.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self = self, !self.volumeWatch.isQuiet() else { return }
                self.showVolume()
            }
        }
        volumeBlock = block
        for selector in selectors {
            var a = Audio.address(selector)
            AudioObjectAddPropertyListenerBlock(listened, &a, .main, block)
        }
        let started: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard Audio.isBluetooth else { return }
            self?.volumeWatch.playback(Audio.isRunning)
        }
        runningBlock = started
        AudioObjectAddPropertyListenerBlock(listened, &running, .main, started)
    }

    private func readBattery() {
        guard let battery = MacBattery.read() else { return }
        if let previous = charging, previous != battery.plugged, prefs.chargerNotice {
            model.show(HUD(title: battery.plugged ? "Cargando" : "Batería", detail: "\(battery.percent)%", charge: Double(battery.percent) / 100),
                       in: .battery, for: prefs.batteryDuration)
        }
        charging = battery.plugged
    }
}
