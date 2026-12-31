import AppKit
import ApplicationServices
import IOKit.pwr_mgt

/// Lo que se puede hacer en una llamada con los botones de la propia app.
enum CallControlKind: CaseIterable {
    case mute, camera, share, hangUp
    /// Entrar o volver a entrar: no se ofrece, solo dice que todavia no se esta en la llamada.
    case join

    static let offered: [CallControlKind] = [.mute, .camera, .share, .hangUp]
}

/// Que controla un boton, por su texto. El estado es: silenciado, camara encendida o compartiendo.
struct CallLabel: Equatable {
    let kind: CallControlKind
    /// Estado que dice el texto solo: "Desactivar cámara" es que esta encendida.
    var state: Bool?
    /// Estado si el boton viene marcado o sin marcar. Nulo si la marca no agrega nada.
    var whenOn: Bool?
    var whenOff: Bool?
    /// Un texto corto, como "Silenciar", tambien puede ser de un chat o de otra persona: solo vale junto a los demas.
    var isBare = false

    func state(marked: Bool?) -> Bool? {
        guard let marked = marked else { return state }
        return (marked ? whenOn : whenOff) ?? state
    }

    /// Solo textos conocidos, enteros. Buscar palabras sueltas confundiria "Configuración de video" con la camara.
    static func read(_ text: String) -> CallLabel? { table[plain(text)] }

    /// La app avisa que alguien tiene que dejar entrar, o que la reunion no empezo.
    static func isWaiting(_ text: String) -> Bool {
        guard text.count < 200 else { return false }
        let text = plain(text)
        return waiting.contains { text.hasPrefix($0) }
    }

    /// Minusculas, sin tildes ni marcas invisibles, y sin el atajo: "Silenciar (⌘ + D)", "Mute, ⌘⇧A".
    static func plain(_ text: String) -> String {
        var text = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
            .replacingOccurrences(of: "’", with: "'")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US")).lowercased()
        if text.hasSuffix(")"), let open = text.range(of: " (", options: .backwards), isShortcut(text[open.upperBound...]) {
            text = String(text[..<open.lowerBound])
        }
        if let comma = text.range(of: ", "), isShortcut(text[comma.upperBound...]) || text[comma.upperBound...].hasPrefix("currently ") {
            text = String(text[..<comma.lowerBound])
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .…"))
    }

    private static func isShortcut(_ text: Substring) -> Bool {
        ["⌘", "⌃", "⌥", "⇧", "ctrl", "cmd", "command", "control +", "alt", "shift", "mayus"].contains { text.contains($0) }
    }

    private static let waiting = [
        "asking to join", "asking to be let in", "you'll join the call when", "you'll join when", "please wait until a meeting host", "please wait, the meeting host",
        "waiting for the host to start", "waiting for the host to let", "please wait for the host to start", "the host will let you in", "host has joined. we've let them know",
        "someone in the meeting should let you in", "someone will let you in", "someone from the meeting should let you in", "when the meeting starts, we'll let people know",
        "we've let people in the meeting know", "you're in the waiting room", "you are in the waiting room", "you're in the lobby", "you are in the lobby",
        "solicitando unirse", "solicitando permiso para unirte", "pidiendo unirse", "te uniras a la llamada cuando", "te uniras cuando", "espera a que el anfitrion", "espera a que un anfitrion",
        "esperando a que el anfitrion", "espera, el anfitrion", "el anfitrion te dejara entrar", "el anfitrion te admitira", "alguien te admitira", "alguien te dejara entrar",
        "alguien de la reunion", "estas en la sala de espera", "esta en la sala de espera", "cuando empiece la reunion, avisaremos",
    ]

    private static let table: [String: CallLabel] = {
        var table: [String: CallLabel] = [:]
        func add(_ texts: [String], _ label: CallLabel) { for text in texts where table[text] == nil { table[text] = label } }
        func mix(_ verbs: [String], _ nouns: [String]) -> [String] { verbs.flatMap { verb in nouns.map { "\(verb) \($0)" } } }

        // Microfono
        let mic = ["microphone", "mic", "my microphone", "my mic", "your microphone", "your mic"]
        let micro = ["microfono", "el microfono", "mi microfono", "tu microfono"]
        let audio = ["audio", "my audio"]
        add(mix(["mute"], mic + audio) + mix(["silenciar"], micro + ["audio", "mi audio", "el audio"]),
            CallLabel(kind: .mute, state: false, whenOn: true, whenOff: false))
        add(mix(["turn off", "disable"], mic) + mic.map { "turn \($0) off" } + mix(["desactivar", "apagar"], micro) + ["microphone on", "microfono activado", "microfono encendido"],
            CallLabel(kind: .mute, state: false))
        add(mix(["unmute", "turn on", "enable"], mic) + mic.map { "turn \($0) on" } + mix(["unmute"], audio)
            + mix(["activar", "reactivar", "encender", "desilenciar", "dejar de silenciar"], micro) + ["reactivar audio", "reactivar el audio", "reactivar mi audio"]
            + ["microphone muted", "microfono silenciado", "microfono en silencio"], CallLabel(kind: .mute, state: true))
        add(["mute", "silenciar"], CallLabel(kind: .mute, state: false, whenOn: true, whenOff: false, isBare: true))
        add(["unmute", "desilenciar", "dejar de silenciar", "cancelar silencio", "quitar silencio", "activar sonido"], CallLabel(kind: .mute, state: true, isBare: true))
        add(["microphone", "microfono"], CallLabel(kind: .mute, whenOn: false, whenOff: true, isBare: true))

        // Camara
        let camera = ["camera", "my camera", "your camera", "video", "my video", "your video"]
        let camara = ["camara", "la camara", "mi camara", "tu camara", "video", "el video", "mi video", "tu video"]
        add(mix(["turn off", "stop", "disable"], camera) + camera.map { "turn \($0) off" } + mix(["desactivar", "apagar", "detener"], camara) + ["camera on", "camara encendida", "camara activada"],
            CallLabel(kind: .camera, state: true))
        add(mix(["turn on", "start", "enable"], camera) + camera.map { "turn \($0) on" } + mix(["activar", "encender", "iniciar"], camara) + ["camera off", "camara apagada", "camara desactivada"],
            CallLabel(kind: .camera, state: false))
        add(["camera", "camara"], CallLabel(kind: .camera, whenOn: true, whenOff: false, isBare: true))

        // Pantalla
        let screen = ["screen", "my screen", "your screen", "the screen"]
        let pantalla = ["pantalla", "la pantalla", "mi pantalla", "tu pantalla"]
        add(mix(["share", "present"], screen) + mix(["compartir", "comparte", "presentar"], pantalla)
            + ["present now", "presentar ahora", "start screen sharing", "start sharing", "start share", "start presenting", "share content", "compartir contenido",
               "empezar a compartir pantalla", "comenzar a compartir pantalla", "empezar a presentar", "iniciar uso compartido", "screen sharing"],
            CallLabel(kind: .share, state: false, whenOn: true, whenOff: false))
        add(mix(["stop sharing"], screen) + mix(["dejar de compartir"], pantalla)
            + ["stop sharing", "stop share", "stop screen sharing", "stop presenting", "stop streaming", "stop presentation", "dejar de compartir", "dejar de presentar",
               "detener presentacion", "detener la presentacion", "dejar de transmitir", "detener uso compartido", "sharing screen", "compartiendo pantalla"],
            CallLabel(kind: .share, state: true))
        add(["share", "compartir"], CallLabel(kind: .share, state: false, whenOn: true, whenOff: false, isBare: true))

        // Colgar
        let call = ["call", "the call", "meeting", "the meeting", "huddle"]
        add(mix(["leave", "end"], call) + mix(["colgar", "finalizar", "terminar"], ["llamada", "la llamada"])
            + mix(["salir de", "abandonar"], ["la llamada", "la reunion", "la junta"]) + ["abandonar llamada", "abandonar reunion", "salir de reunion"]
            + ["hang up", "end meeting for all", "colgar", "finalizar reunion", "finalizar la reunion"], CallLabel(kind: .hangUp))
        add(["leave", "end", "salir", "abandonar", "finalizar", "terminar", "disconnect", "desconectar"], CallLabel(kind: .hangUp, isBare: true))

        // Antes de entrar, y despues de salir
        add(["join now", "ask to join", "join anyway", "join here too", "unirse ahora", "unirme ahora", "solicitar unirse", "solicitar unirme", "pedir unirse", "unirse de todos modos",
             "unirse aqui tambien", "entrar ahora", "participar ahora", "rejoin", "rejoin now", "rejoin call", "rejoin meeting", "return to home screen",
             "volver a unirse", "volver a unirme", "volver a entrar", "unirse de nuevo", "reincorporarse", "volver a la pantalla principal", "volver a la pantalla de inicio"],
            CallLabel(kind: .join))
        // En la portada de Zoom o el calendario de Teams tambien hay un "Unirse".
        add(["join", "join meeting", "join the meeting", "join call", "start meeting", "unirse", "unirme", "entrar", "unirse a la reunion", "unirse a la llamada", "iniciar reunion", "iniciar la reunion"],
            CallLabel(kind: .join, isBare: true))
        return table
    }()
}

/// Un elemento de la pantalla de otra app. Las pruebas usan uno de mentira.
protocol CallNode {
    var role: String { get }
    var subrole: String { get }
    /// Textos que lo nombran, por orden.
    var labels: [String] { get }
    /// Lo que dice un texto suelto.
    var text: String { get }
    /// Marcado o no, si es de los que se marcan.
    var marked: Bool? { get }
    var isEnabled: Bool { get }
    /// Direccion de la pagina, si es una.
    var url: URL? { get }
    var children: [Self] { get }
    func press() -> Bool
}

struct AXNode: CallNode {
    let element: AXUIElement

    var role: String { AXTree.attribute(element, "AXRole") ?? "" }
    var subrole: String { AXTree.attribute(element, "AXSubrole") ?? "" }
    var labels: [String] {
        ["AXTitle", "AXDescription", "AXHelp"].compactMap { AXTree.attribute(element, $0) as String? }.filter { !$0.isEmpty }
    }
    var text: String { AXTree.attribute(element, "AXValue") ?? "" }
    var marked: Bool? {
        if role == "AXMenuItem" { return (AXTree.attribute(element, "AXMenuItemMarkChar") as String?).map { !$0.isEmpty } }
        guard role == "AXCheckBox" || role == "AXSwitch" || ["AXSwitch", "AXToggle", "AXToggleButton"].contains(subrole) else { return nil }
        return (AXTree.attribute(element, "AXValue") as NSNumber?)?.boolValue
    }
    var isEnabled: Bool { AXTree.attribute(element, "AXEnabled") ?? true }
    var url: URL? { AXTree.attribute(element, "AXURL") }
    var children: [AXNode] { AXTree.children(element).map(AXNode.init) }
    func press() -> Bool { AXUIElementPerformAction(element, kAXPressAction as CFString) == .success }
}

/// Si ya se esta en la llamada, por los botones que se ven.
enum CallPresence: Equatable {
    case inside
    /// La vista previa, la sala de espera o la pagina de que ya se salio.
    case outside
}

/// Lo que se encontro en la app de la llamada.
struct CallReading: Equatable {
    /// Un boton que hay, con su estado si se sabe.
    struct Found: Equatable { var state: Bool? }

    var found: [CallControlKind: Found] = [:]
    /// La llamada esta en una pestana que no se ve: sus botones no se pueden leer.
    var isHidden = false
    /// Meet, Teams o Zoom, si la llamada es en el navegador.
    var service: String?
    /// Nulo si los botones no lo dicen.
    var presence: CallPresence?
    /// Que sala es, para no confundir la llamada con la vista previa de otra.
    var page: String?

    func has(_ kind: CallControlKind) -> Bool { found[kind] != nil }
    func state(_ kind: CallControlKind) -> Bool? { found[kind]?.state }
}

/// Busca los botones de una llamada. Tiene un limite de elementos y de tiempo, y nunca corre en el hilo principal.
struct CallScanner<Node: CallNode> {
    struct Candidate {
        let node: Node
        let label: CallLabel
        let state: Bool?
        /// Lugar en el arbol, para saber que botones estan juntos.
        let path: [Int]
        /// Dentro de una lista, como la de participantes.
        let inList: Bool
    }

    struct Result {
        var controls: [CallControlKind: Candidate] = [:]
        var isHidden = false
        var service: String?
        var presence: CallPresence?
        var page: String?

        var reading: CallReading {
            CallReading(found: controls.mapValues { .init(state: $0.state) }, isHidden: isHidden, service: service, presence: presence, page: page)
        }
    }

    private struct Page {
        let host: CallApps.WebHost
        let controls: [CallControlKind: Candidate]
        let presence: CallPresence?
        var rank: Int { (presence == .inside ? 100 : presence == .outside ? 50 : 0) + controls.count }
    }

    /// Buscar tambien el aviso de la sala de espera. Una vez dentro no hace falta leer ningun texto.
    var readsWaiting = false
    var budget = 5000
    var deadline = Date().addingTimeInterval(1.5)
    private var isWaiting = false

    init(readsWaiting: Bool = false, budget: Int = 5000) {
        self.readsWaiting = readsWaiting
        self.budget = budget
    }

    private static var pressable: Set<String> { ["AXButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXSwitch"] }
    /// No tienen botones adentro.
    private static var leaves: Set<String> { ["AXStaticText", "AXImage", "AXTextArea", "AXTextField", "AXScrollBar", "AXSlider"] }
    private static var lists: Set<String> { ["AXRow", "AXCell", "AXTable", "AXOutline", "AXList"] }

    private mutating func spend() -> Bool {
        budget -= 1
        return budget > 0 && Date() < deadline
    }

    // MARK: Apps

    /// Botones de una app. Los menus completan lo que las ventanas no muestran.
    mutating func app(windows: [Node], menu: Node?, bareMenu: Bool) -> Result {
        var result = Result()
        var best = -1
        // La ventana de la llamada es la que tiene el boton de colgar.
        for window in windows {
            let (controls, presence) = examine(window)
            let rank = (presence == .inside ? 100 : presence == .outside ? 50 : 0) + controls.count
            if rank > best { (best, result.controls, result.presence) = (rank, controls, presence) }
        }
        guard result.controls.count < CallControlKind.offered.count, let menu = menu else { return result }
        // En un menu, "Compartir" es del archivo y "Silenciar" puede ser de un chat.
        for item in collect(menu, maxDepth: 5) where item.node.isEnabled && item.label.kind != .join && result.controls[item.label.kind] == nil {
            guard !item.label.isBare || bareMenu && item.label.kind == .mute else { continue }
            result.controls[item.label.kind] = item
        }
        return result
    }

    // MARK: Navegador

    /// Botones de la pagina de la llamada. De las demas paginas no se lee nada.
    mutating func browser(windows: [Node]) -> Result {
        var pages: [Page] = []
        var tabs: [Node] = []
        for window in windows { search(window, 0, &pages, &tabs) }
        // Una pagina de chat, como Slack, solo es la llamada si tiene el boton de colgar o el de entrar.
        let valid = pages.filter { $0.host.isDedicated || $0.presence != nil }
        guard let page = valid.max(by: { $0.rank < $1.rank }) else {
            return Result(isHidden: true, service: tabs.lazy.compactMap { $0.labels.first.flatMap(CallApps.tabService) }.first)
        }
        return Result(controls: page.controls, service: page.host.name, presence: page.presence, page: page.host.page)
    }

    /// La pestana de una llamada que no se ve, para abrirla cuando la persona lo pide.
    mutating func tab(windows: [Node], service: String) -> (window: Node, tab: Node)? {
        for window in windows {
            var pages: [Page] = []
            var tabs: [Node] = []
            search(window, 0, &pages, &tabs, reads: false)
            if let tab = tabs.first(where: { $0.labels.first.flatMap(CallApps.tabService) == service }) { return (window, tab) }
        }
        return nil
    }

    private mutating func search(_ node: Node, _ depth: Int, _ pages: inout [Page], _ tabs: inout [Node], reads: Bool = true) {
        guard depth < 40, spend() else { return }
        let role = node.role
        if role == "AXWebArea" {
            guard reads, let url = node.url, let host = CallApps.webHost(url) else { return }
            let (controls, presence) = examine(node)
            return pages.append(Page(host: host, controls: controls, presence: presence))
        }
        if role == "AXRadioButton" { return tabs.append(node) }
        guard !Self.leaves.contains(role) else { return }
        for child in node.children { search(child, depth + 1, &pages, &tabs, reads: reads) }
    }

    // MARK: Eleccion

    private mutating func examine(_ root: Node) -> (controls: [CallControlKind: Candidate], presence: CallPresence?) {
        isWaiting = false
        let all = collect(root)
        let controls = Self.resolve(all)
        return (controls, isWaiting ? .outside : Self.presence(all, hangUp: controls[.hangUp]))
    }

    private mutating func collect(_ root: Node, maxDepth: Int = 60) -> [Candidate] {
        var found: [Candidate] = []
        visit(root, [], false, maxDepth, &found)
        return found
    }

    private mutating func visit(_ node: Node, _ path: [Int], _ inList: Bool, _ maxDepth: Int, _ found: inout [Candidate]) {
        guard spend() else { return }
        let role = node.role
        if role == "AXStaticText", readsWaiting, !inList, !isWaiting { isWaiting = CallLabel.isWaiting(node.text) }
        guard !Self.leaves.contains(role) else { return }
        if Self.pressable.contains(role), let label = node.labels.lazy.compactMap(CallLabel.read).first {
            found.append(Candidate(node: node, label: label, state: label.state(marked: node.marked), path: path, inList: inList))
        }
        guard path.count < maxDepth else { return }
        let inside = inList || Self.lists.contains(role)
        for (index, child) in node.children.enumerated() { visit(child, path + [index], inside, maxDepth, &found) }
    }

    /// Colgar es estar en la llamada; entrar, sin colgar, es que todavia no.
    static func presence(_ all: [Candidate], hangUp: Candidate?) -> CallPresence? {
        let joins = all.filter { $0.label.kind == .join && !$0.inList }
        let sure = joins.contains { !$0.label.isBare }
        // "Salir" tambien esta en algunas vistas previas.
        if let hangUp = hangUp { return hangUp.label.isBare && sure ? .outside : .inside }
        // Un "Unirse" solo es la vista previa si al lado se prueban el microfono o la camara.
        let tests = all.contains { [.mute, .camera].contains($0.label.kind) && !$0.inList }
        return sure || !joins.isEmpty && tests ? .outside : nil
    }

    /// Un boton de cada clase. El de uno mismo esta en la barra de la llamada, junto a colgar; los de otras
    /// personas estan en listas, o repetidos.
    static func resolve(_ all: [Candidate]) -> [CallControlKind: Candidate] {
        let all = all.filter { $0.node.isEnabled }
        var found: [CallControlKind: Candidate] = [:]
        let ends = all.filter { $0.label.kind == .hangUp }
        let media = all.first { [.mute, .camera].contains($0.label.kind) && !$0.inList }
        // "Salir" solo cuelga si en el mismo lugar se maneja el microfono o la camara.
        let hang = ends.first { !$0.label.isBare } ?? (media == nil ? nil : ends.filter { !$0.inList }.max { near($0, media) < near($1, media) })
        found[.hangUp] = hang
        for kind in [CallControlKind.mute, .camera, .share] {
            let own = all.filter { $0.label.kind == kind }
            let exact = own.filter { !$0.label.isBare }
            if !exact.isEmpty {
                // El primero de los mas cercanos.
                let best = exact.map { near($0, hang) }.max()
                found[kind] = exact.first { near($0, hang) == best }
            } else if let hang = hang {
                let bare = own.filter { !$0.inList }
                let best = bare.map { near($0, hang) }.max()
                let closest = bare.filter { near($0, hang) == best }
                // Varios iguales son de los participantes: mejor ninguno que silenciar a otro.
                if closest.count == 1 { found[kind] = closest[0] }
            }
        }
        return found
    }

    /// Cuanto camino comparten en el arbol.
    private static func near(_ a: Candidate, _ b: Candidate?) -> Int {
        guard let b = b else { return 0 }
        return zip(a.path, b.path).prefix { $0 == $1 }.count
    }
}

/// La puerta de la llamada: el microfono ya esta abierto, pero falta saber si de verdad se entro.
struct CallGate {
    let source: CallSource
    private var sawOutside = false
    /// Habia conexiones cuando se veia la vista previa: entonces no dicen nada de esta llamada.
    private var linkedOutside = false
    private var hits = 0

    init(source: CallSource) { self.source = source }

    /// Donde puede haber una vista previa con el microfono abierto.
    static func watches(_ source: CallSource) -> Bool {
        switch source {
        case .browser, .phone: return true
        case .app(let id): return ["us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "Cisco-Systems.Spark"].contains(id)
        case .other: return false
        }
    }

    /// Responde si ya se esta en la llamada. `linked`: el navegador tiene una conexion en vivo; nulo si no lo dice.
    mutating func check(_ presence: CallPresence?, linked: Bool?) -> Bool {
        switch presence {
        case .inside: return true
        case .outside:
            sawOutside = true
            linkedOutside = linked != false
            hits = 0
            return false
        case nil:
            if linked == false {
                linkedOutside = false
                hits = 0
                return false
            }
            // Despues de ver la vista previa, sin otra senal se espera a volver a verla.
            guard !(sawOutside && (linked == nil || linkedOutside)) else { return false }
            hits += 1
            // Una pagina a medio cargar no tiene botones: hace falta verlo dos veces.
            return hits >= (source == .phone ? 1 : 2)
        }
    }
}

/// Los navegadores basados en Chromium evitan que la Mac se duerma mientras una pagina tiene una conexion en vivo.
/// Es publico y no pide permiso, pero no dice en que pestana.
enum CallLink {
    /// Donde se comprobo que tambien avisa cuando no hay ninguna. En los demas, que falte no significa nada.
    static let sure: Set<String> = ["com.google.Chrome", "com.brave.Browser"]

    static func active(_ source: CallSource) -> Bool? {
        guard case .browser(let id) = source else { return nil }
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess else { return nil }
        let all = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] ?? [:]
        let names = NSRunningApplication.runningApplications(withBundleIdentifier: id).flatMap { app in
            (all[NSNumber(value: app.processIdentifier)] ?? []).compactMap { $0["AssertName"] as? String }
        }
        return read(names, browser: id)
    }

    static func read(_ names: [String], browser: String) -> Bool? {
        if names.contains(where: { $0.contains("WebRTC") && $0.contains("PeerConnection") }) { return true }
        return sure.contains(browser) ? false : nil
    }
}

/// Quien silencio el microfono: Muesca, para toda la Mac, o la app de la llamada con su boton.
struct MuteState: Equatable {
    enum Step: Equatable {
        /// El microfono de la Mac.
        case system(Bool)
        /// El boton de la app, hasta dejarlo asi.
        case app(Bool)
    }

    var system = false
    /// Lo que mostraba la app la ultima vez que se leyo. Nulo si no se sabe, o si ya paso un rato.
    var app: Bool?

    var isMuted: Bool { system || app == true }

    /// Quien lo silencio es quien lo devuelve.
    var next: Step {
        if system { return .system(false) }
        if let app = app { return .app(!app) }
        return .system(true)
    }
}

/// Distingue un corte breve del microfono de colgar y volver a entrar.
struct CallGap {
    /// Cambiar de audifonos corta el microfono menos que esto.
    static let rejoin: TimeInterval = 2
    private var since: Date?
    private var held = false

    mutating func silent(_ now: Date) { if since == nil { since = now } }

    /// Sin microfono, pero se vio el boton de colgar: la app lo solto al silenciarse.
    mutating func stillInside() { held = true }

    /// Volvio el microfono. Responde si es otra llamada.
    mutating func back(_ now: Date) -> Bool {
        defer { (since, held) = (nil, false) }
        return since.map { !held && now.timeIntervalSince($0) >= Self.rejoin } ?? false
    }
}

/// Lee y pulsa los botones de la llamada. No se llama desde el hilo principal.
protocol CallPanel {
    /// `arriving`: todavia no se sabe si se entro.
    func read(_ source: CallSource, arriving: Bool) -> CallReading
    /// Vuelve a buscar el boton antes de pulsarlo. Con `target`, no lo pulsa si ya esta asi; con `page`, solo en esa sala.
    func press(_ kind: CallControlKind, target: Bool?, in source: CallSource, page: String?) -> Bool
    /// Pasa a la pestana de la llamada, porque la persona lo pidio.
    func reveal(_ service: String, in source: CallSource) -> Bool
}

struct SystemCallPanel: CallPanel {
    func read(_ source: CallSource, arriving: Bool) -> CallReading { scan(source, arriving: arriving)?.reading ?? CallReading() }

    func press(_ kind: CallControlKind, target: Bool?, in source: CallSource, page: String?) -> Bool {
        guard let result = scan(source, arriving: false), let found = result.controls[kind],
              page == nil || result.page == page else { return false }
        if let target = target, found.state == target { return true }
        let done = found.node.press()
        Log.app.notice("llamada: \(String(describing: kind), privacy: .public) \(done ? "pulsado" : "fallo", privacy: .public)")
        return done
    }

    func reveal(_ service: String, in source: CallSource) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        var scanner = CallScanner<AXNode>()
        guard let found = scanner.tab(windows: Self.windows(source), service: service) else { return false }
        AXUIElementPerformAction(found.window.element, kAXRaiseAction as CFString)
        return found.tab.press()
    }

    private func scan(_ source: CallSource, arriving: Bool) -> CallScanner<AXNode>.Result? {
        guard AXIsProcessTrusted() else { return nil }
        var scanner = CallScanner<AXNode>(readsWaiting: arriving)
        if source.isBrowser { return scanner.browser(windows: Self.windows(source)) }
        var best: CallScanner<AXNode>.Result?
        for app in Self.apps(source) {
            let pid = app.processIdentifier
            let electron = app.bundleIdentifier.map { CallApps.match($0, in: CallApps.electron) != nil } == true
            if electron { AXTree.expose(pid) }
            let bar: AXUIElement? = electron ? nil : AXTree.element(AXTree.app(pid), "AXMenuBar")
            let bare = source == .phone || app.bundleIdentifier == "us.zoom.xos"
            let found = scanner.app(windows: AXTree.windows(pid).map(AXNode.init), menu: bar.map(AXNode.init), bareMenu: bare)
            if best == nil || found.presence == .inside && best?.presence != .inside || found.presence == best?.presence && found.controls.count > best?.controls.count ?? 0 {
                best = found
            }
        }
        return best
    }

    private static func windows(_ source: CallSource) -> [AXNode] {
        apps(source).flatMap { AXTree.windows($0.processIdentifier).map(AXNode.init) }
    }

    private static func apps(_ source: CallSource) -> [NSRunningApplication] {
        switch source {
        case .app(let id), .other(let id): return NSRunningApplication.runningApplications(withBundleIdentifier: id)
        case .phone: return ["com.apple.FaceTime", "com.apple.mobilephone"].flatMap(NSRunningApplication.runningApplications)
        case .browser(let id):
            // Las apps web instaladas tienen su propio proceso.
            return NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == id || $0.bundleIdentifier?.hasPrefix(id + ".app.") == true }
        }
    }
}

/// Un boton de la llamada en la isla abierta.
enum CallPanelButton: Equatable {
    case mute(Bool)
    case camera(Bool?)
    case share(Bool)
    /// Transcribir la llamada, o detenerla.
    case transcribe(Bool)
    /// `call` cuando la llamada esta en una pestana que no se ve.
    case open(call: Bool)
    case hangUp

    /// Cada uno solo donde la app lo permite.
    static func list(_ reading: CallReading, muted: Bool, camera: Bool, share: Bool) -> [CallPanelButton] {
        guard !reading.isHidden else { return [.mute(muted), .open(call: true)] }
        var buttons: [CallPanelButton] = [.mute(muted)]
        if camera, reading.has(.camera) { buttons.append(.camera(reading.state(.camera))) }
        if share, reading.has(.share) { buttons.append(.share(reading.state(.share) == true)) }
        return buttons + [.open(call: false), .hangUp]
    }

    var symbol: String {
        switch self {
        case .mute(let on): return on ? "mic.slash.fill" : "mic.fill"
        case .camera(let on): return on == false ? "video.slash.fill" : "video.fill"
        case .share(let on): return on ? "rectangle.on.rectangle.slash" : "rectangle.on.rectangle"
        case .transcribe(let on): return on ? "stop.fill" : TranscriptLook.symbol
        case .open: return "arrow.up.forward.app"
        case .hangUp: return "phone.down.fill"
        }
    }

    var label: String {
        switch self {
        case .mute(let on): return on ? "Activar micrófono" : "Silenciar"
        case .camera(let on): return on.map { $0 ? "Apagar cámara" : "Encender cámara" } ?? "Cámara"
        case .share(let on): return on ? "Dejar de compartir" : "Compartir pantalla"
        case .transcribe(let on): return on ? "Detener la transcripción" : "Transcribir la llamada"
        case .open(let call): return call ? "Abrir la llamada" : "Abrir"
        case .hangUp: return "Colgar"
        }
    }

    /// Resaltado: silenciado, sin camara o compartiendo.
    var isActive: Bool {
        switch self {
        case .mute(let on), .share(let on), .transcribe(let on): return on
        case .camera(let on): return on == false
        case .open, .hangUp: return false
        }
    }
}
