import AppKit
import SwiftUI
import Testing
@testable import Muesca

/// Un elemento de mentira.
private final class Node: CallNode {
    let role: String
    var subrole = ""
    var labels: [String]
    var text = ""
    var marked: Bool?
    var isEnabled = true
    var url: URL?
    var children: [Node]
    var presses = 0

    init(_ role: String, _ label: String = "", _ children: [Node] = []) {
        self.role = role
        labels = label.isEmpty ? [] : [label]
        self.children = children
    }

    func press() -> Bool { presses += 1; return true }
}

private func button(_ label: String, marked: Bool? = nil) -> Node {
    let node = Node("AXButton", label)
    node.marked = marked
    return node
}
private func group(_ children: Node...) -> Node { Node("AXGroup", "", children) }
private func text(_ value: String) -> Node { let node = Node("AXStaticText"); node.text = value; return node }
private func page(_ url: String, _ children: Node...) -> Node { let node = Node("AXWebArea", "", children); node.url = URL(string: url); return node }
private func tab(_ title: String) -> Node { Node("AXRadioButton", title) }
private func window(_ children: Node...) -> Node { Node("AXWindow", "", children) }

private let room = "https://meet.google.com/abc-defg-hij"
private func scan(_ windows: Node..., arriving: Bool = false) -> CallScanner<Node>.Result {
    var scanner = CallScanner<Node>(readsWaiting: arriving)
    return scanner.browser(windows: windows)
}
private func scanApp(_ windows: Node..., menu: Node? = nil, bareMenu: Bool = false) -> CallScanner<Node>.Result {
    var scanner = CallScanner<Node>()
    return scanner.app(windows: windows, menu: menu, bareMenu: bareMenu)
}
/// La barra de Meet, como se leyo de Chrome.
private func meetBar(_ mic: String = "Desactivar micrófono", _ camera: String = "Desactivar cámara", _ share: String = "Compartir pantalla") -> Node {
    group(group(button(mic), Node("AXPopUpButton", "Configuración de video"), button(camera)), group(button(share), button("Abandonar la llamada")))
}

@Suite struct CallLabelTests {
    @Test(arguments: [
        ("Desactivar micrófono", CallControlKind.mute, false), ("Activar micrófono", .mute, true), ("Turn off microphone (⌘ + d)", .mute, false),
        ("Turn on microphone", .mute, true), ("Mute mic", .mute, false), ("Unmute my audio, currently muted", .mute, true), ("Mute my microphone", .mute, false),
        ("Reactivar audio", .mute, true), ("Silenciar", .mute, false), ("Unmute (⌘+Shift+M)", .mute, true), ("\u{200E}Mute Microphone", .mute, false),
        ("Desactivar cámara", .camera, true), ("Activar cámara", .camera, false), ("Start video", .camera, false), ("Stop Video", .camera, true),
        ("Iniciar video", .camera, false), ("Detener vídeo", .camera, true), ("Turn camera off", .camera, true), ("Turn Video On", .camera, false),
        ("Compartir pantalla", .share, false), ("Presentar ahora", .share, false), ("Share Screen…", .share, false), ("Present now", .share, false),
        ("Stop sharing", .share, true), ("Dejar de compartir pantalla", .share, true), ("Stop Share", .share, true),
    ])
    func readsBothDirections(_ label: String, _ kind: CallControlKind, _ state: Bool) {
        let found = CallLabel.read(label)
        #expect(found?.kind == kind && found?.state(marked: nil) == state)
    }

    @Test(arguments: ["Abandonar la llamada", "Leave call", "Colgar", "End call", "Salir de la reunión", "Hang up", "Finalizar llamada"])
    func readsHangUp(_ label: String) { #expect(CallLabel.read(label) == CallLabel(kind: .hangUp)) }

    @Test(arguments: ["Unirse ahora", "Solicitar unirse", "Join now", "Ask to join", "Rejoin", "Volver a unirse"])
    func readsJoin(_ label: String) { #expect(CallLabel.read(label) == CallLabel(kind: .join)) }

    @Test(arguments: [
        "Configuración de video", "Control your music, videos, and more", "Compartir enlace", "Share link", "Silenciar chat", "Mute notifications",
        "Silenciar el micrófono de Ana", "Mute Ana Gómez", "Mute conversation", "Mute all", "Silenciar a todos", "Leave group", "Salir del grupo", "Audio settings",
        "Configuración de audio", "Efectos de cámara", "Camera Effects", "Compartir nombre y foto", "Rotate Camera", "End date", "Video", "Join audio", "",
    ])
    func rejectsNearMisses(_ label: String) { #expect(CallLabel.read(label) == nil) }

    @Test func markedButtonsGiveTheState() {
        #expect(CallLabel.read("Silenciar")?.state(marked: true) == true)
        #expect(CallLabel.read("Microphone")?.state(marked: true) == false)
        #expect(CallLabel.read("Microphone")?.state(marked: nil) == nil)
        #expect(CallLabel.read("Camera")?.state(marked: false) == false)
        // El texto ya dice el estado: la marca no lo cambia.
        #expect(CallLabel.read("Desactivar cámara")?.state(marked: false) == true)
    }

    @Test func knowsTheWaitingRoom() {
        #expect(CallLabel.isWaiting("You’ll join the call when someone lets you in"))
        #expect(CallLabel.isWaiting("Te unirás a la llamada cuando alguien te admita"))
        #expect(CallLabel.isWaiting("Please wait, the meeting host will let you in soon."))
        #expect(!CallLabel.isWaiting("Ana: waiting for the host"))
        #expect(!CallLabel.isWaiting("Waiting for others to join"))
    }
}

@Suite struct CallScannerTests {
    @Test func readsMeet() {
        let result = scan(window(button("Control your music, videos, and more"), tab("Meet - abc-defg-hij"), page(room, meetBar())))
        #expect(result.reading == CallReading(found: [.mute: .init(state: false), .camera: .init(state: true), .share: .init(state: false), .hangUp: .init(state: nil)],
                                              service: "Meet", presence: .inside, page: "meet.google.com/abc-defg-hij"))
        let quiet = scan(window(page(room, meetBar("Activar micrófono", "Activar cámara", "Dejar de presentar")))).reading
        #expect(quiet.state(.mute) == true && quiet.state(.camera) == false && quiet.state(.share) == true)
    }

    @Test func previewIsNotTheCall() {
        let preview = page(room, group(button("Desactivar micrófono"), button("Desactivar cámara")), button("Unirse ahora"))
        #expect(scan(window(preview)).presence == .outside)
        // En Teams y Zoom el boton es solo "Unirse": cuenta si al lado se prueba el microfono.
        #expect(scan(window(page("https://teams.microsoft.com/v2/", button("Mute mic"), button("Join")))).presence == .outside)
        #expect(scan(window(page("https://teams.microsoft.com/v2/", button("Join")))).isHidden)
        #expect(scanApp(window(button("Mute"), button("Start Video"), button("Join"))).presence == .outside)
        #expect(scanApp(window(button("Join"))).presence == nil)
        // Con un "Salir" de la vista previa tampoco se entro.
        #expect(scan(window(page(room, group(button("Mute"), button("Leave")), button("Join now")))).presence == .outside)
    }

    @Test func waitingToBeAdmittedIsNotTheCall() {
        let waiting = page(room, text("Te unirás a la llamada cuando alguien te admita"), meetBar())
        #expect(scan(window(waiting), arriving: true).presence == .outside)
        // Una vez dentro no se leen textos.
        #expect(scan(window(waiting)).presence == .inside)
        #expect(scan(window(page(room, Node("AXList", "", [text("You're in the waiting room")]), meetBar())), arriving: true).presence == .inside)
    }

    @Test func leftPageIsNotTheCall() {
        #expect(scan(window(page(room, button("Volver a unirse"), button("Volver a la pantalla principal")))).presence == .outside)
    }

    @Test func otherPagesAreIgnored() {
        let result = scan(window(tab("Meet - abc-defg-hij"), page("https://example.com", meetBar())))
        #expect(result.isHidden && result.controls.isEmpty && result.service == "Meet")
        #expect(scan(window(page("https://app.slack.com/client", button("Mute"), button("Compartir pantalla")))).isHidden)
        #expect(scan(window(page("https://meet.google.com/landing"))).isHidden)
        // La llamada le gana a la vista previa de otra ventana.
        let both = scan(window(page("https://meet.google.com/xyz-xyzz-xyz", button("Join now"), button("Mute mic"), button("Turn off camera"))), window(page(room, button("Leave call"))))
        #expect(both.presence == .inside && both.page == "meet.google.com/abc-defg-hij")
    }

    @Test func neverPicksSomeoneElse() {
        let own = button("Mute")
        let people = Node("AXList", "", [button("Mute"), button("Mute")])
        let result = scanApp(window(people, group(own, button("Leave"))))
        #expect(result.controls[.mute]?.node === own)
        // Dos iguales y ninguno en la barra: mejor ninguno.
        #expect(scanApp(window(group(button("Silenciar")), group(button("Silenciar")), button("Colgar"))).controls[.mute] == nil)
        // Un "Silenciar" suelto es de un chat.
        #expect(scanApp(window(button("Silenciar"), button("Compartir"))).controls.isEmpty)
        let disabled = button("Compartir pantalla")
        disabled.isEnabled = false
        #expect(scanApp(window(disabled, button("Colgar"))).controls[.share] == nil)
    }

    @Test func menusFillTheGaps() {
        let menu = Node("AXMenuBar", "", [Node("AXMenuBarItem", "", [Node("AXMenu", "", [Node("AXMenuItem", "Mute"), Node("AXMenuItem", "Share"), Node("AXMenuItem", "Start Video"), Node("AXMenuItem", "Join Meeting…")])])])
        let zoom = scanApp(window(button("Leave call")), menu: menu, bareMenu: true)
        #expect(zoom.reading.state(.mute) == false && zoom.reading.state(.camera) == false && !zoom.reading.has(.share) && !zoom.reading.has(.join))
        #expect(scanApp(window(), menu: menu).controls[.mute] == nil)
    }

    @Test func stopsAtTheLimit() {
        var scanner = CallScanner<Node>(budget: 50)
        let many = Node("AXGroup", "", (0..<500).map { _ in Node("AXGroup") } + [button("Colgar")])
        let found = scanner.app(windows: [window(many)], menu: nil, bareMenu: false)
        #expect(found.controls.isEmpty)
    }

    @Test func findsTheHiddenTab() {
        let meet = tab("Meet - abc-defg-hij")
        var scanner = CallScanner<Node>()
        let found = scanner.tab(windows: [window(tab("Correo")), window(tab("Notas"), meet)], service: "Meet")
        #expect(found?.tab === meet)
    }

    @Test func servicesByAddress() throws {
        func host(_ url: String) throws -> CallApps.WebHost? { CallApps.webHost(try #require(URL(string: url))) }
        #expect(try host(room)?.isDedicated == true)
        #expect(try host("https://meet.google.com/")?.isDedicated == false)
        #expect(try host("https://us02web.zoom.us/wc/123/join")?.name == "Zoom")
        #expect(try host("https://teams.live.com/v2")?.name == "Teams")
        #expect(try host("https://empresa.webex.com/meet/ana")?.name == "Webex")
        #expect(try host("https://discord.com/channels/1")?.name == "Discord")
        #expect(try host("https://web.whatsapp.com/")?.name == "WhatsApp")
        #expect(try host("https://notzoom.us/wc/1") == nil)
        #expect(try host("https://meet.google.com.evil.com/abc-defg-hij") == nil)
        #expect(CallApps.tabService("Meeting notes - Docs") == nil)
    }
}

/// #expect no deja cambiar un valor: esta clase lo guarda.
private final class Door {
    private var gate: CallGate
    init(_ source: CallSource) { gate = CallGate(source: source) }
    func check(_ presence: CallPresence?, linked: Bool?) -> Bool { gate.check(presence, linked: linked) }
}

@Suite struct CallGateTests {
    private let chrome = CallSource.browser("com.google.Chrome")

    @Test func buttonsDecide() {
        let gate = Door( chrome)
        #expect(!gate.check(.outside, linked: true))
        #expect(gate.check(.inside, linked: false))
    }

    @Test func connectionDecidesWhenThePageIsHidden() {
        let gate = Door( chrome)
        #expect(!gate.check(nil, linked: false) && !gate.check(nil, linked: false))
        #expect(!gate.check(nil, linked: true))
        #expect(gate.check(nil, linked: true))
    }

    /// Otra pestana ya tenia una conexion mientras se veia la vista previa.
    @Test func connectionFromBeforeProvesNothing() {
        let gate = Door( chrome)
        _ = gate.check(.outside, linked: true)
        #expect(!gate.check(nil, linked: true) && !gate.check(nil, linked: true) && !gate.check(nil, linked: true))
        // Se corta y vuelve: ahora si es nueva.
        #expect(!gate.check(nil, linked: false) && !gate.check(nil, linked: true))
        #expect(gate.check(nil, linked: true))
    }

    @Test func browsersThatSayNothingAreNotHidden() {
        let gate = Door( .browser("com.apple.Safari"))
        #expect(!gate.check(nil, linked: nil))
        #expect(gate.check(nil, linked: nil))
        let seen = Door( .browser("com.apple.Safari"))
        _ = seen.check(.outside, linked: nil)
        #expect(!seen.check(nil, linked: nil) && !seen.check(nil, linked: nil))
        #expect(seen.check(.inside, linked: nil))
    }

    @Test func readsTheConnection() {
        #expect(CallLink.read(["WebRTC has active PeerConnections"], browser: "com.google.Chrome") == true)
        #expect(CallLink.read(["Playing audio"], browser: "com.google.Chrome") == false)
        #expect(CallLink.read([], browser: "com.apple.Safari") == nil)
        #expect(CallLink.read(["WebRTC has active PeerConnections"], browser: "com.microsoft.edgemac") == true)
    }

    @Test func onlyWherePreviewsExist() {
        #expect(CallGate.watches(chrome) && CallGate.watches(.app("us.zoom.xos")) && CallGate.watches(.phone))
        #expect(!CallGate.watches(.app("net.whatsapp.WhatsApp")) && !CallGate.watches(.other("a")))
    }
}

/// Los microfonos, los botones y la hora, de mentira.
private final class Bench: CallPanel, @unchecked Sendable {
    private let lock = NSLock()
    private var _reading = CallReading()
    private var _presses: [(CallControlKind, Bool?)] = []
    private var _reads = 0
    var reading: CallReading { get { lock.withLock { _reading } } set { lock.withLock { _reading = newValue } } }
    var presses: [(CallControlKind, Bool?)] { lock.withLock { _presses } }
    var reads: Int { lock.withLock { _reads } }
    var works = true
    var link: Bool? = false
    var users: [MicUse.User] = []
    var now = Date(timeIntervalSince1970: 1_000_000)
    var mic: [Bool] = []
    var calls: Calls!

    init(grace: TimeInterval = 0.05) {
        calls = Calls(watches: false, users: { [unowned self] in users }, owner: { _ in nil }, panel: self, linked: { [unowned self] _ in link },
                      setMic: { [unowned self] in mic.append($0); return true }, clock: { [unowned self] in now }, grace: grace)
    }

    func read(_ source: CallSource, arriving: Bool) -> CallReading { lock.withLock { _reads += 1; return _reading } }
    func press(_ kind: CallControlKind, target: Bool?, in source: CallSource, page: String?) -> Bool {
        lock.withLock { _presses.append((kind, target)) }
        return works
    }
    func reveal(_ service: String, in source: CallSource) -> Bool { false }

    func open(_ bundle: String? = "com.google.Chrome") {
        users = bundle.map { [MicUse.User(pid: 1, bundle: $0, input: true, output: true)] } ?? []
    }

    /// Una vuelta: se miran los microfonos y se espera la respuesta.
    @MainActor func tick(_ seconds: TimeInterval = 1.5) async throws {
        now += seconds
        calls.update()
        try await Task.sleep(for: .seconds(0.03))
    }
    @MainActor func look() async throws {
        calls.look()
        try await Task.sleep(for: .seconds(0.03))
    }
}

private func inside(_ page: String = "a", muted: Bool = false) -> CallReading {
    CallReading(found: [.mute: .init(state: muted), .camera: .init(state: true), .share: .init(state: false), .hangUp: .init(state: nil)], service: "Jitsi", presence: .inside, page: page)
}
private func outside(_ page: String = "a") -> CallReading { CallReading(service: "Jitsi", presence: .outside, page: page) }
private let hidden = CallReading(isHidden: true)

@Suite(.serialized) @MainActor struct CallFlowTests {
    private func joined(_ reading: CallReading = inside()) async throws -> Bench {
        let bench = Bench()
        bench.reading = reading
        bench.open()
        bench.calls.enabled = true
        try await bench.tick()
        #expect(bench.calls.call?.stage == .active)
        return bench
    }

    @Test func previewThenJoin() async throws {
        let bench = Bench()
        bench.reading = outside()
        bench.open()
        bench.calls.enabled = true
        for _ in 0..<4 { try await bench.tick() }
        #expect(bench.calls.call == nil && bench.mic.isEmpty)
        // La espera a que lo admitan tampoco cuenta, y silenciar no hace nada.
        bench.calls.toggleMute()
        #expect(bench.mic.isEmpty)
        bench.reading = inside()
        try await bench.tick()
        // El tiempo corre desde que se entro.
        #expect(bench.calls.call?.started == bench.now && bench.calls.call?.name == "Jitsi")
    }

    @Test func leavingThePreviewForgetsIt() async throws {
        let bench = Bench()
        bench.reading = outside()
        bench.open()
        bench.calls.enabled = true
        try await bench.tick()
        bench.open(nil)
        try await bench.tick()
        #expect(bench.calls.call == nil)
    }

    @Test func joinsWithThePageHidden() async throws {
        let bench = Bench()
        bench.reading = hidden
        bench.open()
        bench.calls.enabled = true
        for _ in 0..<3 { try await bench.tick() }
        #expect(bench.calls.call == nil)
        bench.link = true
        try await bench.tick()
        try await bench.tick()
        // Una pagina sin servicio conocido se llama como el navegador.
        #expect(bench.calls.call?.stage == .active && bench.calls.call?.service == nil && bench.calls.call?.name == AppIcon.name("com.google.Chrome"))
    }

    @Test func changingTabsKeepsTheCallAndItsName() async throws {
        let bench = try await joined()
        let started = bench.calls.call?.started
        bench.reading = hidden
        try await bench.look()
        try await bench.tick()
        #expect(bench.calls.call?.started == started && bench.calls.call?.name == "Jitsi" && bench.calls.reading.isHidden)
        // La vista previa de otra sala no termina esta.
        bench.reading = outside("b")
        try await bench.look()
        #expect(bench.calls.call?.started == started && bench.calls.reading.isHidden)
    }

    @Test func leftPageEndsItWithTheMicrophoneOpen() async throws {
        let bench = try await joined()
        bench.reading = outside()
        try await bench.look()
        #expect(bench.calls.call == nil)
        for _ in 0..<3 { try await bench.tick() }
        #expect(bench.calls.call == nil)
        // Vuelve a entrar a la misma sala: es otra llamada.
        bench.reading = inside()
        try await bench.tick()
        #expect(bench.calls.call?.started == bench.now)
    }

    @Test func anotherRoomIsAnotherCall() async throws {
        let bench = try await joined()
        bench.now += 60
        bench.reading = inside("b")
        try await bench.look()
        #expect(bench.calls.call?.started == bench.now)
    }

    @Test func rejoiningWithinSecondsIsAnotherCall() async throws {
        let bench = Bench(grace: 30)
        bench.reading = inside()
        bench.open()
        bench.calls.enabled = true
        try await bench.tick()
        let started = bench.calls.call?.started
        // Cambiar de audifonos no: vuelve enseguida.
        bench.open(nil)
        try await bench.tick(1)
        bench.open()
        try await bench.tick(1)
        #expect(bench.calls.call?.started == started)
        bench.open(nil)
        try await bench.tick(1)
        bench.open()
        try await bench.tick(3)
        #expect(bench.calls.call?.started == bench.now && bench.calls.call?.started != started)
    }

    @Test func closedMicrophoneEndsItUnlessTheRoomIsStillThere() async throws {
        let bench = try await joined(inside(muted: true))
        let started = bench.calls.call?.started
        bench.open(nil)
        try await bench.tick()
        try await Task.sleep(for: .seconds(0.15))
        #expect(bench.calls.call?.started == started)
        bench.open()
        try await bench.tick(20)
        #expect(bench.calls.call?.started == started)
        bench.reading = hidden
        bench.open(nil)
        try await bench.tick()
        try await Task.sleep(for: .seconds(0.15))
        #expect(bench.calls.call == nil)
    }

    @Test func nativeAppsWithoutPreviewStartAtOnce() async throws {
        let bench = Bench()
        bench.open("net.whatsapp.WhatsApp")
        bench.calls.enabled = true
        #expect(bench.calls.call?.name == "WhatsApp")
        let zoom = Bench()
        zoom.link = nil
        zoom.reading = CallReading(presence: .outside)
        zoom.open("us.zoom.xos")
        zoom.calls.enabled = true
        try await zoom.tick()
        #expect(zoom.calls.call == nil)
        zoom.reading = CallReading(presence: .inside)
        try await zoom.tick()
        #expect(zoom.calls.call?.name == "Zoom")
    }

    @Test func muteUsesTheAppsButton() async throws {
        let bench = try await joined()
        #expect(!bench.calls.muted)
        bench.reading = inside(muted: true)
        bench.calls.toggleMute()
        try await Task.sleep(for: .seconds(0.03))
        #expect(bench.presses.map(\.0) == [.mute] && bench.presses[0].1 == true && bench.mic.isEmpty && bench.calls.muted)
        // Activarlo en la app tambien se ve aqui.
        bench.reading = inside()
        try await bench.look()
        #expect(!bench.calls.muted)
    }

    @Test func fallsBackToTheMacAndGivesItBack() async throws {
        let bench = try await joined()
        bench.works = false
        bench.calls.toggleMute()
        try await Task.sleep(for: .seconds(0.03))
        #expect(bench.mic == [true] && bench.calls.muted)
        // Quien silencio es quien lo devuelve, aunque ahora se vea el boton.
        bench.works = true
        bench.calls.toggleMute()
        #expect(bench.mic == [true, false] && !bench.calls.muted && bench.presses.count == 1)
        bench.reading = hidden
        try await bench.look()
        bench.calls.toggleMute()
        #expect(bench.mic == [true, false, true])
        bench.calls.enabled = false
        #expect(bench.mic.last == false && bench.calls.call == nil)
    }

    @Test func cameraAsksForTheOppositeState() async throws {
        let bench = try await joined()
        #expect(bench.calls.call?.video == true)
        bench.calls.toggleCamera()
        try await Task.sleep(for: .seconds(0.03))
        #expect(bench.presses.count == 1 && bench.presses[0].0 == .camera && bench.presses[0].1 == false)
    }

    @Test func readsWhenThePageOpens() async throws {
        let bench = try await joined()
        let before = bench.reads
        bench.calls.watch(ObjectIdentifier(bench), true)
        try await Task.sleep(for: .seconds(0.03))
        #expect(bench.reads == before + 1)
        bench.calls.watch(ObjectIdentifier(bench), false)
        try await Task.sleep(for: .seconds(0.03))
        #expect(bench.reads == before + 1)
    }

    @Test func muteOwnership() {
        #expect(MuteState().next == .system(true))
        #expect(MuteState(app: false).next == .app(true) && MuteState(app: true).next == .app(false))
        #expect(MuteState(system: true, app: false).next == .system(false) && MuteState(system: true).isMuted)
    }
}

@Suite struct CallPanelTests {
    static let states: [(String, CallReading, MuteState)] = [
        ("all", inside(), MuteState()),
        ("active", CallReading(found: [.mute: .init(state: true), .camera: .init(state: false), .share: .init(state: true), .hangUp: .init(state: nil)]), MuteState(app: true)),
        ("camera", CallReading(found: [.camera: .init(state: true)]), MuteState()),
        ("share", CallReading(found: [.share: .init(state: false)]), MuteState()),
        ("basic", CallReading(), MuteState(system: true)),
        ("hidden", CallReading(isHidden: true), MuteState()),
    ]

    @Test func showsOnlyWhatTheAppOffers() {
        func list(_ reading: CallReading, camera: Bool = true, share: Bool = true) -> [CallPanelButton] { CallPanelButton.list(reading, muted: false, camera: camera, share: share) }
        #expect(list(inside()) == [.mute(false), .camera(true), .share(false), .open(call: false), .hangUp])
        #expect(list(inside(), camera: false, share: false) == [.mute(false), .open(call: false), .hangUp])
        #expect(list(CallReading()).count == 3)
        #expect(list(CallReading(isHidden: true)) == [.mute(false), .open(call: true)])
    }

    @Test func stateIsNotOnlyColor() {
        for (on, off) in [(CallPanelButton.mute(true), CallPanelButton.mute(false)), (.camera(true), .camera(false)), (.share(true), .share(false))] {
            #expect(on.symbol != off.symbol && on.label != off.label)
            for symbol in [on.symbol, off.symbol] { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil) }
        }
    }

    /// Imagenes de la pagina: MUESCA_SNAPSHOTS=carpeta ./test.sh --filter CallPanel
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"] != nil))
    @MainActor func renderCalls() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"]!)
        for notch in [true, false] {
            for (name, reading, mute) in Self.states {
                let call = Call(source: .browser("com.google.Chrome"), app: "com.google.Chrome", name: "Meet", service: "Meet", stage: .active, started: Date())
                let model = IslandModel(settings: callPrefs(), media: NowPlaying(), calls: Calls(preview: call, reading: reading, mute: mute))
                model.still = true
                model.hasNotch = notch
                model.notchSize = notch ? CGSize(width: 224, height: 38) : CGSize(width: 72, height: 25)
                model.page = .call
                model.expanded = true
                let view = IslandView(model: model, media: model.media).frame(width: 624, height: 200).background(Color(white: 0.7))
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: folder.appendingPathComponent("call-\(notch ? "notch" : "pill")-\(name).png"))
            }
        }
    }
}
