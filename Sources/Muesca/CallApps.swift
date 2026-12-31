import Foundation

/// De donde viene el audio de una llamada.
enum CallSource: Equatable {
    /// Una app de llamadas conocida, por su identificador.
    case app(String)
    /// Un navegador: Meet, Teams o Zoom en una pestana.
    case browser(String)
    /// FaceTime o una llamada del iPhone. El audio lo llevan procesos de macOS, no la app.
    case phone
    /// Otra app que usa el microfono. Solo cuenta si se enciende en Ajustes.
    case other(String)

    var isBrowser: Bool {
        if case .browser = self { return true }
        return false
    }

    /// Las apps de llamadas ganan a un navegador, y un navegador a cualquier otra app.
    var rank: Int {
        switch self {
        case .app: return 0
        case .phone: return 1
        case .browser: return 2
        case .other: return 3
        }
    }
}

/// Que hace un boton de una llamada, segun su texto.
enum CallButton: Equatable {
    case accept, decline, hangUp
}

/// Apps con las que se hacen llamadas, y como reconocerlas.
enum CallApps {
    /// Identificador y nombre corto de cada app de llamadas.
    static let names: [String: String] = [
        "net.whatsapp.WhatsApp": "WhatsApp",
        "desktop.WhatsApp": "WhatsApp",
        "com.apple.FaceTime": "FaceTime",
        "com.apple.mobilephone": "Teléfono",
        "com.microsoft.teams2": "Teams",
        "com.microsoft.teams": "Teams",
        "us.zoom.xos": "Zoom",
        "com.hnc.Discord": "Discord",
        "com.hnc.DiscordPTB": "Discord",
        "com.hnc.DiscordCanary": "Discord",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.skype.skype": "Skype",
        "Cisco-Systems.Spark": "Webex",
        "ru.keepcoder.Telegram": "Telegram",
        "org.telegram.desktop": "Telegram",
        "org.whispersystems.signal-desktop": "Signal",
        "com.facebook.archon": "Messenger"
    ]

    static let browsers = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.apple.Safari",
        "com.apple.SafariTechnologyPreview", "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac",
        "org.mozilla.firefox", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "app.zen-browser.zen"
    ]

    /// Apps hechas con Electron: solo muestran sus botones a Accesibilidad si se lo piden.
    static let electron = ["com.hnc.Discord", "com.tinyspeck.slackmacgap", "org.whispersystems.signal-desktop", "desktop.WhatsApp", "com.microsoft.teams"]

    /// Procesos de macOS que llevan el audio de FaceTime y de las llamadas del iPhone.
    static let phoneProcesses = ["com.apple.avconferenced", "com.apple.telephonyutilities", "com.apple.TelephonyUtilities", "com.apple.callservicesd"]

    /// Procesos que usan el microfono sin que haya una llamada: el dictado, Siri y la propia Muesca.
    static let ignored = ["com.apple.siri", "com.apple.corespeech", "com.apple.SpeechRecognitionCore", "com.apple.assistant",
                          "com.apple.controlcenter", "com.apple.dictation", "local.muesca.app"]

    /// Igual, o un ayudante de esa app, como "com.google.Chrome.helper".
    static func match(_ id: String, in list: [String]) -> String? {
        list.first { id == $0 || id.hasPrefix($0 + ".") }
    }

    /// Reconoce un proceso que usa el audio. `owner` es la app de la que depende, si se conoce.
    static func source(bundle: String?, owner: String?, anyApp: Bool = false) -> CallSource? {
        for id in [owner, bundle].compactMap({ $0 }) {
            if match(id, in: phoneProcesses) != nil { return .phone }
            if let app = match(id, in: Array(names.keys)) { return app == "com.apple.FaceTime" || app == "com.apple.mobilephone" ? .phone : .app(app) }
            if let app = match(id, in: browsers) { return .browser(app) }
            // Safari reproduce y graba desde los procesos de WebKit, que no dependen de el.
            if id.hasPrefix("com.apple.WebKit.") { return .browser("com.apple.Safari") }
        }
        guard anyApp, let id = owner ?? bundle, match(id, in: ignored) == nil else { return nil }
        return .other(id)
    }

    /// La mas probable entre varias.
    static func best(_ sources: [CallSource]) -> CallSource? {
        sources.min { $0.rank < $1.rank }
    }

    /// Servicios que se reconocen por el titulo de la ventana del navegador.
    static let web: [(needle: String, name: String)] = [
        ("google meet", "Meet"), ("meet.google.com", "Meet"), ("microsoft teams", "Teams"), ("teams.microsoft", "Teams"),
        ("zoom", "Zoom"), ("discord", "Discord"), ("whatsapp", "WhatsApp"), ("slack", "Slack"), ("skype", "Skype"),
        ("messenger", "Messenger"), ("webex", "Webex"), ("jitsi", "Jitsi"), ("whereby", "Whereby"), ("facetime", "FaceTime")
    ]

    /// Un servicio de llamadas, por la direccion de la pagina.
    struct WebHost: Equatable {
        let name: String
        /// El sitio es solo para llamadas. En los demas, como Slack, tambien se chatea.
        let isDedicated: Bool
        /// Que sala es. Solo Meet la deja fija en la direccion.
        let page: String
    }

    static func webHost(_ url: URL) -> WebHost? {
        guard let host = url.host()?.lowercased() else { return nil }
        let path = url.path()
        func inside(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        func service(_ name: String, _ isDedicated: Bool = false, page: String? = nil) -> WebHost {
            WebHost(name: name, isDedicated: isDedicated, page: page ?? host)
        }
        // La portada de Meet no es una reunion: una sala es "/abc-defg-hij".
        if host == "meet.google.com" { return service("Meet", path.split(separator: "-").count == 3 || path.hasPrefix("/lookup/"), page: host + path) }
        if ["teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft"].contains(host) { return service("Teams") }
        if inside("zoom.us") || inside("zoom.com") { return service("Zoom", path.contains("/wc/")) }
        if inside("webex.com") { return service("Webex", path.contains("/meet") || path.contains("/wbxmjs/")) }
        if inside("discord.com") { return service("Discord") }
        if host == "app.slack.com" { return service("Slack") }
        if host == "web.whatsapp.com" { return service("WhatsApp") }
        if inside("messenger.com") { return service("Messenger", path.hasPrefix("/groupcall")) }
        if host == "facetime.apple.com" { return service("FaceTime", path.hasPrefix("/join")) }
        if host == "meet.jit.si" || host == "8x8.vc" { return service("Jitsi", path.count > 1) }
        if inside("whereby.com") { return service("Whereby", path.count > 1) }
        return nil
    }

    /// Servicio de una pestana que no se ve, por su titulo. Solo los de reuniones: una pestana de Slack o de
    /// WhatsApp suele estar abierta sin ninguna llamada.
    static func tabService(_ title: String) -> String? {
        let text = title.lowercased()
        if ["meet - ", "meet: ", "meet – ", "google meet: "].contains(where: text.hasPrefix) { return "Meet" }
        if text.contains("| microsoft teams") { return "Teams" }
        if text.hasPrefix("zoom meeting") || text.contains("- zoom") || text.contains("| zoom") { return "Zoom" }
        if text.contains("webex meeting") || text.contains("| webex") { return "Webex" }
        if text.contains("jitsi meet") { return "Jitsi" }
        return nil
    }

    /// Icono propio de cada servicio web: un simbolo sobre un color, sin logos de otras empresas.
    static let webStyles: [String: (symbol: String, red: Double, green: Double, blue: Double)] = [
        "Meet": ("video.fill", 0.0, 0.6, 0.38),
        "Teams": ("person.2.fill", 0.38, 0.36, 0.78),
        "Zoom": ("video.fill", 0.16, 0.45, 0.98)
    ]

    static func webStyle(_ service: String) -> (symbol: String, red: Double, green: Double, blue: Double) {
        webStyles[service] ?? ("phone.fill", 0.45, 0.45, 0.48)
    }

    /// Carpetas donde los navegadores instalan sus apps web.
    static var webAppFolders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appendingPathComponent("Applications/Chrome Apps.localized"), home.appendingPathComponent("Applications"),
                URL(fileURLWithPath: "/Applications")]
    }

    /// App web instalada de ese servicio, como "Google Meet.app". Solo cuenta si la hizo ese navegador,
    /// para no abrir la app de escritorio cuando la llamada es en una pestana.
    static func webApp(_ service: String, browser: String, in folders: [URL] = webAppFolders) -> String? {
        for folder in folders {
            let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in apps where url.pathExtension == "app" && url.lastPathComponent.localizedCaseInsensitiveContains(service) {
                if let id = Bundle(url: url)?.bundleIdentifier, id.hasPrefix(browser + ".app.") { return id }
            }
        }
        return nil
    }

    /// Proceso que lleva el sonido de la llamada, para las ondas de quien habla del otro lado.
    static func audioApp(_ source: CallSource) -> String {
        switch source {
        case .app(let id), .browser(let id), .other(let id): return id
        case .phone: return "com.apple.avconferenced"
        }
    }

    /// Nombre del servicio de llamadas que muestra alguna ventana del navegador. Meet pone su nombre al principio:
    /// "Meet - abc-defg-hij".
    static func webService(_ titles: [String]) -> String? {
        for title in titles {
            let text = title.lowercased()
            if text.hasPrefix("meet ") || text.hasPrefix("meet:") { return "Meet" }
            if let found = web.first(where: { text.contains($0.needle) }) { return found.name }
        }
        return nil
    }

    /// Nombre de una app de llamadas que aparece al comienzo de un aviso: "WhatsApp, Ana, Llamada de voz".
    static func app(named text: String) -> String? {
        let text = text.lowercased()
        // Las versiones actuales primero, cuando dos apps comparten nombre.
        let current = ["net.whatsapp.WhatsApp", "com.microsoft.teams2", "com.hnc.Discord"]
        let known = names.sorted { (current.contains($0.key) ? 0 : 1, $0.key) < (current.contains($1.key) ? 0 : 1, $1.key) }
            .map { ($0.key, $0.value) } + [("com.apple.mobilephone", "Phone"), ("com.apple.mobilephone", "iPhone")]
        return known.first { text.hasPrefix($0.1.lowercased()) }?.0
    }

    private static let accept = ["aceptar", "accept", "answer", "contestar", "atender", "unirse", "join"]
    private static let decline = ["rechazar", "decline", "reject", "ignorar", "ignore"]
    private static let hangUp = ["colgar", "hang up", "end call", "finalizar llamada", "terminar llamada", "leave call", "salir de la llamada",
                                 "abandonar la llamada", "disconnect", "desconectar", "end meeting", "leave meeting", "salir de la reunión",
                                 "abandonar la reunión"]
    /// Palabras que, solas, tambien cuelgan. Dentro de un texto mas largo pueden significar otra cosa.
    private static let hangUpAlone = ["end", "finalizar", "terminar", "leave", "salir", "abandonar", "colgar"]

    /// Que hace un boton, por su texto. Responder no cuenta: en los mensajes es escribir una respuesta.
    static func button(_ label: String) -> CallButton? {
        let text = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if decline.contains(where: { text.contains($0) }) { return .decline }
        if hangUp.contains(where: { text.contains($0) }) || hangUpAlone.contains(text) { return .hangUp }
        if accept.contains(where: { text.contains($0) }) { return .accept }
        return nil
    }

    /// Entre varios botones de aceptar, el de solo audio.
    static func prefersAudio(_ labels: [String]) -> Int? {
        let accepts = labels.indices.filter { button(labels[$0]) == .accept }
        return accepts.first { !labels[$0].lowercased().contains("video") && !labels[$0].lowercased().contains("vídeo") } ?? accepts.first
    }

    /// Las acciones de un aviso de macOS se llaman "Name:Aceptar\nTarget:0x0\nSelector:(null)".
    static func actionLabel(_ action: String) -> String {
        guard action.hasPrefix("Name:") else { return action }
        return String(action.dropFirst(5).prefix { $0 != "\n" })
    }

    /// Minutos y segundos de la llamada, con horas si pasa de una.
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds), 0)
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
