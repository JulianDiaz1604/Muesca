import AppKit
import ApplicationServices
import AudioToolbox
import Combine
import CoreAudio
import CoreMediaIO

/// Una llamada que suena o que esta en curso.
struct Call: Equatable {
    enum Stage: Equatable {
        case ringing, active
    }

    /// De donde viene el audio. Mientras suena todavia no se sabe.
    var source: CallSource?
    /// App para el icono y para abrirla.
    var app: String
    /// Nombre corto: WhatsApp, Meet, FaceTime.
    var name: String
    /// Meet, Teams o Zoom cuando la llamada es en el navegador y no hay una app web instalada.
    var service: String?
    /// Quien llama, si el aviso lo dice.
    var caller: String?
    var stage: Stage
    var started: Date
    /// La camara esta encendida.
    var video = false
    /// El aviso trae un boton para contestar.
    var canAnswer = false
}

/// Lectura del arbol de Accesibilidad de otras apps.
enum AXTree {
    static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, name as CFString, &value) == .success, let found = value,
              CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        return (found as! AXUIElement)
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, "AXChildren") ?? [] }

    static func app(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return app
    }

    static func windows(_ pid: pid_t) -> [AXUIElement] { attribute(app(pid), "AXWindows") ?? [] }

    /// Texto que lee VoiceOver en un boton.
    static func label(_ element: AXUIElement) -> String {
        for name in ["AXTitle", "AXDescription", "AXHelp"] {
            if let text: String = attribute(element, name), !text.isEmpty { return text }
        }
        return ""
    }

    static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    /// Sigue en pantalla.
    static func alive(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, "AXRole" as CFString, &value) == .success
    }

    /// Recorre el arbol hasta que `visit` responde que encontro lo que buscaba, con un limite de elementos.
    @discardableResult
    static func walk(_ element: AXUIElement, depth: Int = 0, maxDepth: Int, budget: inout Int, _ visit: (AXUIElement) -> Bool) -> Bool {
        budget -= 1
        guard budget > 0 else { return false }
        if visit(element) { return true }
        guard depth < maxDepth else { return false }
        for child in children(element) where walk(child, depth: depth + 1, maxDepth: maxDepth, budget: &budget, visit) { return true }
        return false
    }

    /// Las apps de Electron, como Discord o Slack, solo muestran su contenido si se lo piden.
    static func expose(_ pid: pid_t) {
        AXUIElementSetAttributeValue(app(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
}

/// Un boton de otra app: un AXButton, o una accion con nombre de un aviso de macOS.
struct CallControl {
    let element: AXUIElement
    let action: String
    let label: String

    func press() -> Bool { AXUIElementPerformAction(element, action as CFString) == .success }

    /// Botones y acciones dentro de un elemento.
    static func all(in root: AXUIElement, maxDepth: Int = 10, budget: Int = 800) -> [CallControl] {
        var found: [CallControl] = []
        var budget = budget
        AXTree.walk(root, maxDepth: maxDepth, budget: &budget) { element in
            let role: String? = AXTree.attribute(element, "AXRole")
            let actions = AXTree.actions(element)
            if role == "AXButton", actions.contains("AXPress") {
                found.append(CallControl(element: element, action: "AXPress", label: AXTree.label(element)))
            }
            for action in actions where action.hasPrefix("Name:") {
                found.append(CallControl(element: element, action: action, label: CallApps.actionLabel(action)))
            }
            return false
        }
        return found
    }
}

/// Que apps usan el microfono y el sonido, segun Core Audio. Desde macOS 14 y sin pedir permiso.
enum MicUse {
    struct User: Equatable {
        var pid: pid_t
        var bundle: String?
        var input: Bool
        var output: Bool
    }

    /// Los procesos de audio de la app de una llamada.
    static func processes(of source: CallSource) -> [AudioObjectID] {
        processes.filter { id in
            var pid = pid_t(0)
            var size = UInt32(MemoryLayout<pid_t>.size)
            var a = Audio.address(kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal)
            AudioObjectGetPropertyData(id, &a, 0, nil, &size, &pid)
            return CallApps.source(bundle: bundle(id), owner: FrontApp.owner(of: pid), anyApp: true) == source
        }
    }

    static var processes: [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = Audio.address(kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    /// Procesos con el microfono o la salida abiertos.
    static var users: [User] {
        processes.compactMap { id -> User? in
            let input = flag(id, kAudioProcessPropertyIsRunningInput)
            let output = flag(id, kAudioProcessPropertyIsRunningOutput)
            guard input || output else { return nil }
            var pid = pid_t(0)
            var size = UInt32(MemoryLayout<pid_t>.size)
            var a = Audio.address(kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal)
            AudioObjectGetPropertyData(id, &a, 0, nil, &size, &pid)
            return User(pid: pid, bundle: bundle(id), input: input, output: output)
        }
    }

    private static func flag(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var a = Audio.address(selector, kAudioObjectPropertyScopeGlobal)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func bundle(_ id: AudioObjectID) -> String? {
        var a = Audio.address(kAudioProcessPropertyBundleID, kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &name) == noErr, let value = name else { return nil }
        let text = value.takeRetainedValue() as String
        return text.isEmpty ? nil : text
    }
}

/// Avisa cuando una app abre o cierra el microfono o la salida de sonido.
final class MicWatch {
    var onChange: (() -> Void)?
    private var listening = Set<AudioObjectID>()
    private var block: AudioObjectPropertyListenerBlock?
    private var listBlock: AudioObjectPropertyListenerBlock?
    private static let selectors = [kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyIsRunningOutput]
    /// Core Audio no siempre avisa, y una llamada llego a verse mas de un minuto tarde: tambien se mira cada tanto.
    private let interval: TimeInterval
    private var timer: Timer?

    init(interval: TimeInterval = 3) { self.interval = interval }

    deinit { timer?.invalidate() }

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { start() } else { stop() }
        }
    }

    private var listAddress = Audio.address(kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal)

    private func start() {
        block = { [weak self] _, _ in self?.onChange?() }
        let list: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.refresh()
            self?.onChange?()
        }
        listBlock = list
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &listAddress, .main, list)
        refresh()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.onChange?() }
        timer.tolerance = interval / 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let list = listBlock { AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &listAddress, .main, list) }
        listening.forEach(forget)
        listening = []
        block = nil
        listBlock = nil
    }

    /// Escucha a los procesos nuevos y deja los que ya no estan.
    private func refresh() {
        guard let block = block else { return }
        let now = Set(MicUse.processes)
        for id in now.subtracting(listening) {
            for selector in Self.selectors {
                var a = Audio.address(selector, kAudioObjectPropertyScopeGlobal)
                AudioObjectAddPropertyListenerBlock(id, &a, .main, block)
            }
        }
        listening.subtracting(now).forEach(forget)
        listening = now
    }

    private func forget(_ id: AudioObjectID) {
        guard let block = block else { return }
        for selector in Self.selectors {
            var a = Audio.address(selector, kAudioObjectPropertyScopeGlobal)
            AudioObjectRemovePropertyListenerBlock(id, &a, .main, block)
        }
    }
}

/// Si alguna app usa la camara. Core Media IO lo dice sin pedir permiso.
enum Camera {
    private static func address<T: BinaryInteger>(_ selector: T) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    static var inUse: Bool {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var a = address(kCMIOHardwarePropertyDevices)
        var size = UInt32(0)
        guard CMIOObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [CMIODeviceID](repeating: 0, count: Int(size) / MemoryLayout<CMIODeviceID>.size)
        var used = UInt32(0)
        guard CMIOObjectGetPropertyData(system, &a, 0, nil, size, &used, &ids) == noErr else { return false }
        return ids.contains { id in
            var running = address(kCMIODevicePropertyDeviceIsRunningSomewhere)
            var value = UInt32(0)
            var read = UInt32(0)
            return CMIOObjectGetPropertyData(id, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &read, &value) == noErr && value != 0
        }
    }
}

/// Silencia el microfono para todas las apps. Si el dispositivo no tiene silencio, baja su volumen a cero y
/// guarda el anterior, asi se recupera aunque Muesca se cierre a mitad de la llamada.
enum MicMute {
    private static let savedKey = "callMicVolume"

    private static var device: AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = Audio.address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }

    private static func settable(_ selector: AudioObjectPropertySelector) -> Bool {
        var a = Audio.address(selector, kAudioDevicePropertyScopeInput)
        var can = DarwinBoolean(false)
        return AudioObjectHasProperty(device, &a) && AudioObjectIsPropertySettable(device, &a, &can) == noErr && can.boolValue
    }

    private static var volume: Float? {
        var a = Audio.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeInput)
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    @discardableResult
    private static func setVolume(_ new: Float) -> Bool {
        var a = Audio.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeInput)
        var value = Float32(min(max(new, 0), 1))
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    /// Responde si el microfono quedo como se pidio.
    @discardableResult
    static func set(_ muted: Bool) -> Bool {
        if settable(kAudioDevicePropertyMute) {
            var a = Audio.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)
            var value: UInt32 = muted ? 1 : 0
            if AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr { return true }
        }
        if muted {
            guard Prefs.store.object(forKey: savedKey) == nil else { return true }
            guard settable(kAudioHardwareServiceDeviceProperty_VirtualMainVolume), let now = volume else { return false }
            Prefs.store.set(Double(now), forKey: savedKey)
            return setVolume(0)
        }
        return restore()
    }

    /// Devuelve el volumen guardado. Se llama al abrir Muesca, por si se cerro con el microfono silenciado.
    @discardableResult
    static func restore() -> Bool {
        guard let saved = Prefs.store.object(forKey: savedKey) as? Double else { return true }
        Prefs.store.removeObject(forKey: savedKey)
        Log.app.notice("llamada: se devuelve el volumen del microfono")
        return setVolume(Float(saved))
    }
}

/// Avisos y ventanas de llamadas entrantes. macOS no ofrece una forma publica de saber que alguien llama:
/// se busca un aviso o una ventana nueva de una app de llamadas que tenga botones para aceptar y rechazar.
/// Requiere el permiso de Accesibilidad.
final class IncomingCalls {
    struct Alert {
        let app: String
        let caller: String?
        let container: AXUIElement
        let accept: CallControl?
        let decline: CallControl?
    }

    /// Se llaman en el hilo principal.
    var onRing: ((Alert) -> Void)?
    var onEnd: (() -> Void)?

    private static let centerID = "com.apple.notificationcenterui"
    private let queue = DispatchQueue(label: "muesca.calls", qos: .userInitiated)
    private var observers: [pid_t: AXObserver] = [:]
    private var workspace: [NSObjectProtocol] = []
    private var current: Alert?
    private var watchTimer: Timer?
    private var scanning = false

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { start() } else { stop() }
        }
    }

    private func start() {
        let center = NSWorkspace.shared.notificationCenter
        workspace.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.launched(app)
        })
        workspace.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.unobserve(app.processIdentifier)
        })
        NSWorkspace.shared.runningApplications.filter(Self.watched).forEach { observe($0.processIdentifier) }
    }

    private func stop() {
        workspace.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspace = []
        Array(observers.keys).forEach(unobserve)
        end()
    }

    /// El centro de notificaciones y las apps de llamadas.
    private static func watched(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return id == centerID || CallApps.names[id] != nil
    }

    private func launched(_ app: NSRunningApplication) {
        guard Self.watched(app) else { return }
        observe(app.processIdentifier)
        // FaceTime se abre solo cuando entra una llamada.
        if app.bundleIdentifier != Self.centerID { look() }
    }

    /// Permiso dado despues de abrir Muesca: se vuelve a intentar con lo que falte.
    func retry() {
        guard enabled else { return }
        NSWorkspace.shared.runningApplications.filter(Self.watched).filter { observers[$0.processIdentifier] == nil }.forEach { observe($0.processIdentifier) }
    }

    private func observe(_ pid: pid_t) {
        guard observers[pid] == nil, AXIsProcessTrusted() else { return }
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon = refcon else { return }
            Unmanaged<IncomingCalls>.fromOpaque(refcon).takeUnretainedValue().look()
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer = observer else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let app = AXTree.app(pid)
        AXObserverAddNotification(observer, app, kAXWindowCreatedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func unobserve(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    /// Algo aparecio: un aviso, una ventana o una notificacion de una app de llamadas. Se busca unas veces,
    /// porque el aviso tarda un momento en dibujarse.
    func look() {
        guard enabled, current == nil, !scanning else { return }
        scanning = true
        queue.async { [weak self] in
            for delay in [0.15, 0.35, 0.6, 0.9] {
                Thread.sleep(forTimeInterval: delay)
                if let alert = Self.scan() {
                    DispatchQueue.main.async { self?.found(alert) }
                    return
                }
            }
            DispatchQueue.main.async { self?.scanning = false }
        }
    }

    private func found(_ alert: Alert) {
        scanning = false
        guard enabled, current == nil else { return }
        Log.app.notice("llamada entrante de \(alert.app, privacy: .public)")
        current = alert
        onRing?(alert)
        // Deja de sonar cuando el aviso se va: se contesto, se rechazo o se corto. Nunca mas de dos minutos.
        let until = Date().addingTimeInterval(120)
        watchTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, let current = self.current else { return }
            self.queue.async {
                let gone = !AXTree.alive(current.container) || Date() > until
                if gone { DispatchQueue.main.async { if let now = self.current?.container, CFEqual(now, current.container) { self.end() } } }
            }
        }
    }

    func end() {
        watchTimer?.invalidate()
        watchTimer = nil
        guard current != nil else { return }
        current = nil
        onEnd?()
    }

    /// Pulsa aceptar o rechazar. Responde en el hilo principal si se pudo.
    func answer(_ accept: Bool, done: @escaping (Bool) -> Void) {
        guard let alert = current, let control = accept ? alert.accept : alert.decline else { return done(false) }
        queue.async { [weak self] in
            let pressed = control.press()
            Log.app.notice("llamada: \(accept ? "aceptar" : "rechazar", privacy: .public) \(pressed ? "pulsado" : "fallo", privacy: .public)")
            DispatchQueue.main.async {
                if pressed { self?.end() }
                done(pressed)
            }
        }
    }

    /// Busca primero en los avisos de macOS y despues en las ventanas de las apps de llamadas.
    private static func scan() -> Alert? {
        guard AXIsProcessTrusted() else { return nil }
        let running = NSWorkspace.shared.runningApplications
        if let center = running.first(where: { $0.bundleIdentifier == centerID }) {
            for window in AXTree.windows(center.processIdentifier) {
                if let alert = scanBanners(window) { return alert }
            }
        }
        for app in running {
            guard let id = app.bundleIdentifier, CallApps.names[id] != nil else { continue }
            if CallApps.match(id, in: CallApps.electron) != nil { AXTree.expose(app.processIdentifier) }
            for window in AXTree.windows(app.processIdentifier) {
                if let alert = alert(in: window, app: id, caller: AXTree.attribute(window, "AXTitle")) { return alert }
            }
        }
        return nil
    }

    /// Avisos de macOS. Su descripcion empieza con el nombre de la app: "WhatsApp, Ana, Llamada de voz".
    private static func scanBanners(_ window: AXUIElement) -> Alert? {
        var result: Alert?
        var budget = 400
        AXTree.walk(window, maxDepth: 8, budget: &budget) { element in
            guard let subrole: String = AXTree.attribute(element, "AXSubrole"),
                  ["AXNotificationCenterBanner", "AXNotificationCenterAlert"].contains(subrole) else { return false }
            let description: String = AXTree.attribute(element, "AXDescription") ?? ""
            guard let app = CallApps.app(named: NoticeBanner.plain(description)) else { return false }
            result = alert(in: element, app: app, caller: title(of: element))
            return result != nil
        }
        return result
    }

    /// Un elemento que tenga a la vez aceptar y rechazar.
    private static func alert(in root: AXUIElement, app: String, caller: String?) -> Alert? {
        let controls = CallControl.all(in: root)
        let labels = controls.map(\.label)
        guard let accept = CallApps.prefersAudio(labels), let decline = labels.firstIndex(where: { CallApps.button($0) == .decline }) else { return nil }
        let name = caller.map(NoticeBanner.plain)?.trimmingCharacters(in: .whitespaces)
        return Alert(app: app, caller: name?.isEmpty == false && name != CallApps.names[app] ? name : nil,
                     container: root, accept: controls[accept], decline: controls[decline])
    }

    /// El titulo del aviso, que es quien llama.
    private static func title(of banner: AXUIElement) -> String? {
        var title: String?
        var budget = 60
        AXTree.walk(banner, maxDepth: 5, budget: &budget) { element in
            guard let id: String = AXTree.attribute(element, "AXIdentifier"), id == "title" else { return false }
            title = AXTree.attribute(element, "AXValue")
            return true
        }
        return title
    }

    /// Boton de colgar en las ventanas de la app, o en el aviso de la llamada de macOS.
    static func hangUp(app: String, pids: [pid_t]) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        var roots: [AXUIElement] = []
        for pid in pids {
            AXTree.expose(pid)
            roots += AXTree.windows(pid)
        }
        if let center = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == centerID }) {
            roots += AXTree.windows(center.processIdentifier)
        }
        for root in roots {
            let controls = CallControl.all(in: root, maxDepth: 25, budget: 3000)
            if let control = controls.first(where: { CallApps.button($0.label) == .hangUp }) {
                Log.app.notice("llamada: colgar con \(control.label, privacy: .public)")
                return control.press()
            }
        }
        Log.app.notice("llamada: sin boton de colgar en \(app, privacy: .public)")
        return false
    }

    /// Trae al frente la ventana donde esta la llamada.
    static func raise(_ pid: pid_t, service: String) -> Bool {
        guard let window = AXTree.windows(pid).first(where: { CallApps.webService([AXTree.attribute($0, "AXTitle") ?? ""]) == service }) else { return false }
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }
}

/// Llamadas de cualquier app: la que suena y la que esta en curso.
/// Una llamada en curso es una app de llamadas con el microfono abierto, y ya fuera de la vista previa. Sigue mientras la app tenga el microfono
/// o el sonido, y termina unos segundos despues de soltar los dos.
final class Calls: ObservableObject {
    @Published private(set) var call: Call?
    /// Los botones que ofrece la app de la llamada, y como estan.
    @Published private(set) var reading = CallReading()
    @Published private var mute = MuteState()
    var muted: Bool { mute.isMuted }
    /// Quien silencio el microfono. La app es nula si no se sabe.
    var muteChanges: AnyPublisher<MuteState, Never> { $mute.eraseToAnyPublisher() }

    /// Lo fijan los ajustes.
    var browsers = true
    var anyApp = false
    var incoming = true {
        didSet { ringer.enabled = enabled && incoming && watches }
    }

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            mic.enabled = enabled && watches
            ringer.enabled = enabled && incoming && watches
            if enabled { update() } else {
                closeGate()
                finish()
            }
        }
    }

    private let mic = MicWatch()
    private let ringer = IncomingCalls()
    private let queue = DispatchQueue(label: "muesca.calls.state", qos: .userInitiated)
    /// La ultima que sono, para saber quien llama cuando se contesta.
    private var rang: (call: Call, date: Date)?
    private var endWork: DispatchWorkItem?
    private var cameraTimer: Timer?
    /// Cuanto sigue una llamada solo con sonido, sin microfono.
    private static let mutedLimit = 180.0
    private var lastInput = Date.distantPast
    private var gap = CallGap()

    /// El microfono esta abierto, pero quiza en la vista previa. Mientras tanto no se muestra nada.
    private var gate: CallGate?
    private var gateTimer: Timer?
    /// Cambia con cada espera y con cada llamada: lo que se leyo para la anterior no cuenta.
    private var gateTurn = 0
    private var turn = 0
    private var isChecking = false
    private var isReading = false
    private var readings: [DispatchWorkItem] = []
    /// La sala donde se entro.
    private var page: String?
    private var ticks = 0
    /// Islas que muestran la pagina de la llamada.
    private var viewers = Set<ObjectIdentifier>()
    private var viewTimer: Timer?
    private var staleWork: DispatchWorkItem?
    /// Sin mirar, el estado de la app deja de valer pasado este tiempo: puede haber cambiado alla.
    private static let fresh = 10.0

    private let watches: Bool
    private let users: () -> [MicUse.User]
    private let owner: (pid_t) -> String?
    private let panel: CallPanel
    private let linked: (CallSource) -> Bool?
    private let setMic: (Bool) -> Bool
    private let clock: () -> Date
    private let grace: TimeInterval

    /// Para las pruebas y las imagenes: una llamada fija, sin mirar el sistema.
    convenience init(preview: Call, reading: CallReading = CallReading(), mute: MuteState = MuteState()) {
        self.init(watches: false)
        call = preview
        self.reading = reading
        self.mute = mute
    }

    /// Las pruebas no miran los microfonos ni las apps de verdad.
    init(watches: Bool = true, users: @escaping () -> [MicUse.User] = { MicUse.users }, owner: @escaping (pid_t) -> String? = { FrontApp.owner(of: $0) },
         panel: CallPanel = SystemCallPanel(), linked: @escaping (CallSource) -> Bool? = CallLink.active, setMic: @escaping (Bool) -> Bool = { MicMute.set($0) },
         clock: @escaping () -> Date = { Date() }, grace: TimeInterval = 4) {
        self.watches = watches
        self.users = users
        self.owner = owner
        self.panel = panel
        self.linked = linked
        self.setMic = setMic
        self.clock = clock
        self.grace = grace
        mic.onChange = { [weak self] in self?.update() }
        ringer.onRing = { [weak self] in self?.ringing($0) }
        ringer.onEnd = { [weak self] in self?.stoppedRinging() }
    }

    /// Llego una notificacion de esa app: puede ser una llamada.
    func noticed(_ app: String) {
        guard enabled, incoming, CallApps.names[app] != nil else { return }
        ringer.look()
    }

    func retry() { ringer.retry() }

    /// Devuelve el microfono si quedo silenciado.
    func release() {
        guard mute.system else { return }
        _ = setMic(false)
        mute.system = false
    }

    // MARK: En curso

    func update() {
        guard enabled else { return }
        let found = users().compactMap { user -> (source: CallSource, user: MicUse.User)? in
            guard let source = CallApps.source(bundle: user.bundle, owner: owner(user.pid), anyApp: anyApp),
                  browsers || !source.isBrowser else { return nil }
            return (source, user)
        }
        if let call = call, call.stage == .active, let source = call.source {
            let talking = found.contains { $0.source == source && $0.user.input }
            if talking { lastInput = clock() }
            // Algunas apps sueltan el microfono al silenciarse: siguen en la llamada mientras suenan, un rato.
            // Otras dejan el sonido abierto siempre, y asi la llamada igual termina.
            let sounding = !source.isBrowser && clock().timeIntervalSince(lastInput) < Self.mutedLimit
                && found.contains { $0.source == source && $0.user.output }
            if talking || sounding {
                keep()
                // Colgar y volver a entrar enseguida es otra llamada, aunque la anterior no haya terminado de cerrarse.
                guard gap.back(clock()), talking else { return }
                finish()
                return approach(source)
            }
        }
        if let source = CallApps.best(found.filter { $0.user.input }.map { $0.source }), source != call?.source || call?.stage != .active {
            if call?.stage == .active { endSoon() }
            return approach(source)
        }
        closeGate()
        if call?.stage == .active { endSoon() }
    }

    // MARK: Antes de entrar

    /// Con el microfono abierto, se mira si ya se entro. Sin vista previa posible, la llamada empieza enseguida.
    private func approach(_ source: CallSource) {
        // Si recien sono y se contesto, no hay nada que comprobar.
        let answered = rang.map { Date().timeIntervalSince($0.date) < 90 } ?? false
        guard CallGate.watches(source), !(source == .phone && answered) else { return begin(source) }
        if gate?.source != source {
            closeGate()
            gate = CallGate(source: source)
            Log.app.notice("llamada: micrófono abierto, falta saber si ya se entró")
            if watches {
                // Core Audio no avisa al pasar de la vista previa a la llamada.
                let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.update() }
                RunLoop.main.add(timer, forMode: .common)
                gateTimer = timer
            }
        }
        guard !isChecking else { return }
        isChecking = true
        let turn = gateTurn
        queue.async { [weak self, panel, linked] in
            let found = panel.read(source, arriving: true)
            let link = linked(source)
            DispatchQueue.main.async {
                guard let self = self, turn == self.gateTurn else { return }
                self.isChecking = false
                if self.gate?.check(found.presence, linked: link) == true { self.begin(source, found) }
            }
        }
    }

    private func closeGate() {
        gateTimer?.invalidate()
        gateTimer = nil
        gate = nil
        isChecking = false
        gateTurn += 1
    }

    private func keep() {
        endWork?.cancel()
        endWork = nil
    }

    private func begin(_ source: CallSource, _ found: CallReading? = nil) {
        keep()
        closeGate()
        reset()
        var next = Call(source: source, app: Self.app(for: source), name: "", stage: .active, started: clock(), video: watches && Camera.inUse)
        next.name = Self.name(for: source, app: next.app)
        // Si recien sono, se sabe quien es.
        if let rang = rang, Date().timeIntervalSince(rang.date) < 90, rang.call.app == next.app || source == .phone {
            next.app = rang.call.app
            next.name = rang.call.name
            next.caller = rang.call.caller
        }
        rang = nil
        lastInput = clock()
        let wasRinging = call?.stage == .ringing
        Log.app.notice("llamada en curso: \(next.app, privacy: .public)")
        call = next
        // Se contesto desde la app: el aviso ya no hace falta.
        if wasRinging { ringer.end() }
        if let found = found { took(found) }
        readSoon()
        guard watches else { return }
        cameraTimer?.invalidate()
        // Durante la llamada se mira la camara, y si la app sigue en la llamada aunque nada cambie.
        cameraTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self = self, self.call?.stage == .active else { return }
            let video = self.reading.state(.camera) ?? Camera.inUse
            if self.call?.video != video { self.call?.video = video }
            self.update()
            self.checkStillInside(source)
        }
    }

    /// Al salir, el microfono puede seguir abierto un rato. Si la conexion sigue viva alcanza con mirar cada tanto.
    private func checkStillInside(_ source: CallSource) {
        guard call?.source == source, CallGate.watches(source), source != .phone, viewers.isEmpty else { return }
        ticks += 1
        if ticks % 4 == 0 || linked(source) != true && ticks % (source.isBrowser ? 1 : 2) == 0 { look() }
    }

    /// Nada de una llamada pasa a la siguiente, y el microfono vuelve a como estaba.
    private func reset() {
        release()
        turn += 1
        ticks = 0
        gap = CallGap()
        page = nil
        readings.forEach { $0.cancel() }
        readings = []
        staleWork?.cancel()
        isReading = false
        reading = CallReading()
        mute = MuteState()
    }

    // MARK: Botones de la app

    /// Al empezar: la sala tarda en dibujarse.
    private func readSoon() {
        for delay in [0.0, 3, 10, 30] {
            let work = DispatchWorkItem { [weak self] in self?.look() }
            readings.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    /// Mientras se ve la pagina de la llamada, los botones se leen seguido.
    func watch(_ viewer: ObjectIdentifier, _ on: Bool) {
        if on { viewers.insert(viewer) } else { viewers.remove(viewer) }
        guard viewers.isEmpty == (viewTimer != nil) || !watches else { return }
        viewTimer?.invalidate()
        viewTimer = nil
        guard !viewers.isEmpty else { return expire() }
        look()
        guard watches else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.look() }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        viewTimer = timer
    }

    /// Lee los botones fuera del hilo principal.
    func look(_ done: (() -> Void)? = nil) {
        guard enabled, let source = call?.source, call?.stage == .active, done != nil || !isReading else { return }
        isReading = true
        let turn = self.turn
        queue.async { [weak self, panel] in
            let found = panel.read(source, arriving: false)
            DispatchQueue.main.async {
                guard let self = self, turn == self.turn else { return }
                self.isReading = false
                self.took(found)
                if turn == self.turn { done?() }
            }
        }
    }

    private func took(_ found: CallReading) {
        guard let source = call?.source, call?.stage == .active else { return }
        var found = found
        let isOther = page != nil && found.page != nil && found.page != page
        switch found.presence {
        case .inside where isOther:
            Log.app.notice("llamada: se entró en otra sala")
            return begin(source, found)
        case .outside where !isOther:
            Log.app.notice("llamada terminada: se salió de la sala")
            finish()
            return update()
        case .outside:
            // Es la vista previa de otra: la llamada sigue en una pestana que no se ve.
            found = CallReading(isHidden: true)
        case .inside: page = found.page
        case nil: break
        }
        if reading != found { reading = found }
        // Solo si se lee el estado: silenciar a ciegas podria hacer lo contrario.
        let app = found.state(.mute)
        if mute.app != app { mute.app = app }
        if let video = found.state(.camera), call?.video != video { call?.video = video }
        name(found.service)
        expire()
    }

    /// Un "silenciado" viejo es peor que ninguno.
    private func expire() {
        staleWork?.cancel()
        guard viewers.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            guard self?.mute.app != nil else { return }
            self?.mute.app = nil
        }
        staleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fresh, execute: work)
    }

    /// Meet, Teams o Zoom en vez del nombre del navegador. Una vez que se sabe, no cambia al pasar de pestana.
    private func name(_ service: String?) {
        guard let service = service, let call = call, case .browser(let browser) = call.source, call.service == nil, call.app == browser else { return }
        let webApp = CallApps.webApp(service, browser: browser)
        Log.app.notice("llamada en el navegador: \(service, privacy: .public)\(webApp == nil ? "" : ", con app web", privacy: .public)")
        self.call?.name = service
        if let webApp = webApp { self.call?.app = webApp } else { self.call?.service = service }
    }

    /// Pulsa un boton de la app. Despues se vuelve a leer, porque manda lo que ella muestre.
    private func press(_ kind: CallControlKind, target: Bool?, _ done: @escaping (Bool) -> Void) {
        guard let source = call?.source, call?.stage == .active else { return }
        let turn = self.turn
        queue.async { [weak self, panel, page] in
            let pressed = panel.press(kind, target: target, in: source, page: page)
            DispatchQueue.main.async {
                guard let self = self, turn == self.turn else { return }
                done(pressed)
                for delay in [0.3, 1.2] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.look() } }
            }
        }
    }

    private func endSoon() {
        gap.silent(clock())
        guard endWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.endWork = nil
            guard self.call?.stage == .active else { return }
            guard self.call?.source?.isBrowser == true else { return self.over() }
            // Algunas paginas sueltan el microfono al silenciarse: si se ve el boton de colgar, la llamada sigue.
            self.look { [weak self] in
                guard let self = self else { return }
                if self.reading.presence == .inside { self.gap.stillInside() } else { self.over() }
            }
        }
        endWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + grace, execute: work)
    }

    private func over() {
        Log.app.notice("llamada terminada")
        finish()
    }

    /// Sin llamada, el microfono vuelve a como estaba.
    private func finish() {
        keep()
        cameraTimer?.invalidate()
        cameraTimer = nil
        reset()
        if !enabled { ringer.end() }
        call = nil
    }

    private static func app(for source: CallSource) -> String {
        switch source {
        case .app(let app), .browser(let app), .other(let app): return app
        case .phone: return phoneApp
        }
    }

    private static func name(for source: CallSource, app: String) -> String {
        switch source {
        case .app(let id): return CallApps.names[id] ?? AppIcon.name(id)
        case .phone: return CallApps.names[app] ?? "FaceTime"
        case .browser(let id), .other(let id): return AppIcon.name(id)
        }
    }

    /// Desde macOS 26 las llamadas del iPhone estan en la app Telefono.
    private static var phoneApp: String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mobilephone") != nil ? "com.apple.mobilephone" : "com.apple.FaceTime"
    }

    // MARK: Entrante

    private func ringing(_ alert: IncomingCalls.Alert) {
        guard enabled, incoming, call?.stage != .active else { return }
        let next = Call(source: nil, app: alert.app, name: CallApps.names[alert.app] ?? AppIcon.name(alert.app), caller: alert.caller,
                        stage: .ringing, started: Date(), canAnswer: alert.accept != nil)
        rang = (next, Date())
        call = next
    }

    private func stoppedRinging() {
        if call?.stage == .ringing { call = nil }
        update()
    }

    func accept() {
        guard call?.stage == .ringing else { return }
        ringer.answer(true) { [weak self] pressed in
            if !pressed { self?.open() }
        }
    }

    func decline() {
        guard call?.stage == .ringing else { return }
        rang = nil
        ringer.answer(false) { [weak self] pressed in
            if !pressed { self?.open() }
        }
    }

    // MARK: Controles

    func toggleMute() {
        guard call?.stage == .active else { return }
        switch mute.next {
        case .system(let on): muteSystem(on)
        case .app(let on):
            press(.mute, target: on) { [weak self] pressed in
                if pressed { self?.mute.app = on }
                // Sin su boton, al menos el microfono de la Mac se calla.
                if !pressed, on { self?.muteSystem(true) }
            }
        }
    }

    private func muteSystem(_ on: Bool) {
        if setMic(on) { mute.system = on }
    }

    func toggleCamera() {
        guard reading.has(.camera) else { return }
        press(.camera, target: reading.state(.camera).map { !$0 }) { [weak self] pressed in if !pressed { self?.open() } }
    }

    /// Para compartir, la app pasa adelante: ahi se elige que mostrar.
    func toggleShare() {
        guard reading.has(.share) else { return }
        if reading.state(.share) == true { return press(.share, target: false) { [weak self] pressed in if !pressed { self?.open() } } }
        open()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.press(.share, target: true) { _ in } }
    }

    /// Pulsa el boton de colgar de la app. Si no lo encuentra, abre la app para colgar ahi.
    func hangUp() {
        guard let call = call, call.stage == .active else { return }
        let pids = Self.pids(of: call)
        queue.async { [weak self, panel, page] in
            // En un navegador solo vale el boton de la pagina de la llamada: otra pestana puede tener un "Salir".
            let done = call.source.map { panel.press(.hangUp, target: nil, in: $0, page: page) } == true
                || call.source?.isBrowser == false && IncomingCalls.hangUp(app: call.app, pids: pids)
            if !done { DispatchQueue.main.async { self?.open() } }
        }
    }

    func open() {
        guard let call = call else { return }
        if case .browser(let browser) = call.source, call.app == browser,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: browser).first {
            let service = call.name
            queue.async { [panel] in
                // Con la pestana ya a la vista alcanza con su ventana.
                if !IncomingCalls.raise(app.processIdentifier, service: service) { _ = panel.reveal(service, in: .browser(browser)) }
                DispatchQueue.main.async { app.activate() }
            }
            return
        }
        AppLauncher.open(call.app)
    }

    private static func pids(of call: Call) -> [pid_t] {
        var ids = [call.app]
        if case .browser(let browser) = call.source { ids = [browser] }
        if call.source == .phone { ids += ["com.apple.FaceTime", "com.apple.mobilephone"] }
        return ids.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).map(\.processIdentifier) }
    }
}
