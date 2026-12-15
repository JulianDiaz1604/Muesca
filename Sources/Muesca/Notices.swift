import AppKit
import ApplicationServices
import Contacts
import SwiftUI

/// Notificacion de otra app. El texto llega un momento despues que el aviso, y solo se guarda en memoria.
struct Notice: Equatable {
    /// Comienzo del identificador que le da macOS.
    var id: String
    /// Identificador de la app.
    var app: String
    var title = ""
    var subtitle = ""
    var message = ""
    /// El aviso muestra a una persona en lugar del icono de la app.
    var fromPerson = false
    var photo: NSImage?

    var hasText: Bool { !title.isEmpty || !subtitle.isEmpty || !message.isEmpty }
    /// Mensajes deja responder desde Muesca; las demas apps no ofrecen una via.
    var canReply: Bool { app == MessageReply.app && !title.isEmpty }
}

/// Lo que se escribe para responder un mensaje desde la isla.
final class ReplyDraft: ObservableObject {
    enum Status { case idle, sending, failed }
    @Published var text = ""
    @Published var status = Status.idle

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func clear() {
        text = ""
        status = .idle
    }
}

/// Envia una respuesta con Mensajes, al chat que tiene el nombre de quien escribio.
enum MessageReply {
    static let app = "com.apple.MobileSMS"

    /// Busca primero un chat con ese nombre y si no, uno con esa sola persona.
    static let script = """
    on run argv
        set who to item 1 of argv
        set body to item 2 of argv
        tell application "Messages"
            repeat with c in chats
                try
                    if name of c is who then
                        send body to c
                        return "ok"
                    end if
                end try
            end repeat
            repeat with c in chats
                try
                    set people to participants of c
                    if (count of people) is 1 then
                        set p to item 1 of people
                        if full name of p is who or name of p is who then
                            send body to c
                            return "ok"
                        end if
                    end if
                end try
            end repeat
        end tell
        return "none"
    end run
    """

    static func send(_ text: String, to who: String, done: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            // El texto va como argumento, nunca dentro del script.
            process.arguments = ["-e", script, NoticeBanner.plain(who), text]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            var sent = false
            if (try? process.run()) != nil {
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                sent = process.terminationStatus == 0 && String(data: output, encoding: .utf8)?.hasPrefix("ok") == true
            }
            Log.app.notice("respuesta de mensaje: \(sent ? "enviada" : "no enviada", privacy: .public)")
            DispatchQueue.main.async { done(sent) }
        }
    }
}

/// Avisos que macOS muestra en pantalla. El registro del sistema dice que app aviso, sin el texto, y
/// el texto se lee del propio aviso con el permiso de Accesibilidad. Lo que macOS calla, como en una
/// concentracion, tampoco llega aca.
final class Notices: ObservableObject {
    /// La que se muestra en el circulo.
    @Published private(set) var current: Notice?
    /// La ultima que llego, para la vista previa.
    @Published private(set) var last: Notice?
    /// Segundos que queda el circulo. Lo fija Ajustes.
    var duration = 5.0
    /// Buscar la foto de quien escribe en Contactos. Requiere su permiso.
    var contacts = false
    /// Esconder el aviso de macOS, que ya se ve en la isla. Lo fija Ajustes.
    var hidesBanners = false

    private static let start = "["
    private static let mark = "displaying as banner"
    /// Justo antes del aviso, macOS prepara la foto de quien escribe.
    private static let personMark = "generateEphemeralContactsForImageRendering"
    private let stream = LogStream(name: "notificaciones", predicate: """
    process == "NotificationCenter" AND ((subsystem == "com.apple.unc" AND eventMessage BEGINSWITH "\(start)" \
    AND eventMessage CONTAINS "\(mark)") OR (subsystem == "com.apple.UserNotificationsServices" \
    AND eventMessage CONTAINS "\(personMark)" AND eventMessage CONTAINS "Start getting contacts"))
    """)
    private let queue = DispatchQueue(label: "muesca.notices", qos: .userInitiated)
    /// Islas con el mouse sobre el circulo, que no se va mientras tanto.
    private var holders = Set<ObjectIdentifier>()
    private var work: DispatchWorkItem?
    private var person: (app: String, date: Date)?

    init() {
        stream.onMessage = { [weak self] in
            if let app = Self.person($0) {
                self?.person = (app, Date())
                return true
            }
            guard var notice = Self.parse($0) else { return false }
            if let person = self?.person, person.app == notice.app, Date().timeIntervalSince(person.date) < 1 { notice.fromPerson = true }
            self?.person = nil
            self?.arrived(notice)
            return true
        }
    }

    var enabled = false {
        didSet {
            stream.enabled = enabled
            if !enabled { clear() }
        }
    }

    /// El mensaje empieza con la app y el identificador, y casi siempre con el que le puso la app:
    /// "[net.whatsapp.WhatsApp:2066CECC:73E8-FF3C][record: ...".
    static func parse(_ message: String) -> Notice? {
        guard message.contains(mark), let match = message.prefixMatch(of: #/\[([A-Za-z0-9._-]+):([0-9A-Fa-f]+)[:\]]/#) else { return nil }
        return Notice(id: String(match.2), app: String(match.1))
    }

    static func person(_ message: String) -> String? {
        guard message.contains(personMark) else { return nil }
        return message.prefixMatch(of: #/([A-Za-z0-9._-]+) \+\[/#).map { String($0.1) }
    }

    func arrived(_ notice: Notice) {
        Log.app.notice("notificacion nueva")
        last = notice
        current = notice
        schedule(duration)
        // La isla no muestra la de la app que esta al frente: ahi queda el aviso de macOS.
        if hidesBanners, NSWorkspace.shared.frontmostApplication?.bundleIdentifier != notice.app {
            queue.async {
                // La ventana de los avisos aparece un momento despues del registro.
                for _ in 0..<6 where !NoticeBanner.hideWindow() { Thread.sleep(forTimeInterval: 0.05) }
            }
        }
        queue.async { [weak self] in
            // El aviso tarda un momento en dibujarse.
            for attempt in 0..<8 {
                // Si el aviso no lleva el identificador, sirve el mas nuevo de esa app.
                if let banner = NoticeBanner.find(notice.id) ?? (attempt > 3 ? NoticeBanner.newest(of: AppIcon.name(notice.app)) : nil), let text = banner.text {
                    Log.app.notice("notificacion: texto leido, intento \(attempt)")
                    DispatchQueue.main.async { self?.fill(notice.id, text) }
                    if notice.fromPerson { self?.findPhoto(notice.id, text["title"] ?? "", banner) }
                    return
                }
                Thread.sleep(forTimeInterval: 0.15)
            }
            Log.app.notice("notificacion: sin texto")
        }
    }

    private func fill(_ id: String, _ text: [String: String]) {
        guard var notice = last, notice.id == id else { return }
        notice.title = text["title"] ?? ""
        notice.subtitle = text["subtitle"] ?? ""
        notice.message = text["body"] ?? ""
        last = notice
        if current?.id == id { current = notice }
    }

    private func findPhoto(_ id: String, _ name: String, _ banner: NoticeBanner) {
        if let image = banner.image {
            Log.app.notice("notificacion: foto de accesibilidad")
            return DispatchQueue.main.async { [weak self] in self?.setPhoto(id, image) }
        }
        guard contacts, ContactPhoto.allowed else {
            return Log.app.notice("notificacion: sin foto, falta \(self.contacts ? "el permiso de Contactos" : "el ajuste", privacy: .public)")
        }
        guard let image = ContactPhoto.find(name) else { return Log.app.notice("notificacion: sin foto") }
        Log.app.notice("notificacion: foto de contactos")
        DispatchQueue.main.async { [weak self] in self?.setPhoto(id, image) }
    }

    private func setPhoto(_ id: String, _ image: NSImage?) {
        guard let image = image, last?.id == id else { return }
        last?.photo = image
        if current?.id == id { current?.photo = image }
    }

    private func schedule(_ seconds: Double) {
        work?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.holders.isEmpty { self.current = nil } else { self.schedule(0.5) }
        }
        self.work = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func hold(_ island: ObjectIdentifier, _ on: Bool) {
        if on { holders.insert(island) } else { holders.remove(island) }
    }

    func dismiss() {
        work?.cancel()
        current = nil
    }

    private func clear() {
        dismiss()
        last = nil
    }

    /// Pulsar el aviso lleva al chat o a la sesion exacta. Con el aviso todavia en pantalla se pulsa ahi; si ya se
    /// fue, se pulsa en el Centro de notificaciones, que lo guarda. Si tampoco esta ahi, se abre la app.
    func open(_ notice: Notice) {
        dismiss()
        queue.async {
            if NoticeBanner.find(notice.id)?.press() == true { return }
            if NotificationList.press(notice) {
                return Log.app.notice("notificacion: abierta desde el Centro de notificaciones")
            }
            Log.app.notice("notificacion: no esta en el Centro de notificaciones, se abre la app")
            DispatchQueue.main.async { AppLauncher.open(notice.app) }
        }
    }
}

/// El aviso de macOS en pantalla. Requiere permiso de Accesibilidad.
struct NoticeBanner {
    private let element: AXUIElement

    static func find(_ id: String) -> NoticeBanner? {
        first { element in
            guard let name: String = attribute(element, "AXIdentifier") else { return false }
            return name.lowercased().hasPrefix(id.lowercased())
        }
    }

    /// La descripcion empieza con el nombre de la app. El mas nuevo va primero.
    static func newest(of app: String) -> NoticeBanner? {
        first { element in
            guard let text: String = attribute(element, "AXDescription") else { return false }
            return belongs(text, to: app)
        }
    }

    /// La descripcion de un aviso, o de una pila de avisos, empieza con el nombre de su app.
    static func belongs(_ description: String, to app: String) -> Bool {
        plain(description).hasPrefix(plain(app) + ",")
    }

    /// WhatsApp pone una marca invisible delante de su nombre.
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
    }

    private static func first(where matches: @escaping (AXUIElement) -> Bool) -> NoticeBanner? {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        let windows: [AXUIElement] = attribute(root, "AXWindows") ?? []
        return windows.lazy.compactMap { search($0, matches, depth: 0) }.first.map(NoticeBanner.init)
    }

    private static func search(_ element: AXUIElement, _ matches: @escaping (AXUIElement) -> Bool, depth: Int) -> AXUIElement? {
        if let subrole: String = attribute(element, "AXSubrole"), ["AXNotificationCenterBanner", "AXNotificationCenterAlert"].contains(subrole),
           matches(element) { return element }
        guard depth < 8 else { return nil }
        return children(element).lazy.compactMap { search($0, matches, depth: depth + 1) }.first
    }

    /// Titulo, subtitulo y cuerpo, con los nombres que les da macOS. Nulo si todavia no esta dibujado.
    var text: [String: String]? {
        var found: [String: String] = [:]
        func read(_ element: AXUIElement, _ depth: Int) {
            if let id: String = Self.attribute(element, "AXIdentifier"), ["title", "subtitle", "body"].contains(id),
               let value: String = Self.attribute(element, "AXValue") { found[id] = value }
            if depth < 5 { Self.children(element).forEach { read($0, depth + 1) } }
        }
        read(element, 0)
        return found.isEmpty ? nil : found
    }

    /// La foto, si el aviso la ofrece.
    var image: NSImage? {
        ([element] + Self.children(element)).lazy.compactMap { Self.attribute($0, "AXImageData") as Data? }.compactMap(NSImage.init(data:)).first
    }

    func press() -> Bool { AXUIElementPerformAction(element, "AXPress" as CFString) == .success }

    /// Lleva fuera de la pantalla la ventana de los avisos de macOS. El aviso sigue ahi, se puede leer y despues
    /// pasa al Centro de notificaciones como siempre. macOS crea otra ventana en su lugar cuando ya no quedan avisos.
    static func hideWindow() -> Bool {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return false }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        let windows: [AXUIElement] = attribute(root, "AXWindows") ?? []
        var away = CGPoint(x: 100_000, y: 100_000)
        guard let value = AXValueCreate(.cgPoint, &away) else { return false }
        var moved = false
        for window in windows where search(window, { _ in true }, depth: 0) != nil {
            moved = AXUIElementSetAttributeValue(window, "AXPosition" as CFString, value) == .success || moved
        }
        return moved
    }

    fileprivate static func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, "AXChildren") ?? [] }

    fileprivate static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
}

/// El Centro de notificaciones guarda cada aviso con el mismo identificador que tuvo en pantalla. Pulsarlo ahi hace
/// lo mismo que pulsar el aviso: la app abre el chat o la sesion que lo envio. El panel se abre con el reloj de la
/// barra de menus y se cierra solo al pulsar el aviso. Requiere permiso de Accesibilidad.
enum NotificationList {
    private static let banners: Set<String> = ["AXNotificationCenterBanner", "AXNotificationCenterAlert"]
    private static let stack = "AXNotificationCenterBannerStack"
    private static let history = "AXShowHistoryButton"

    static func press(_ notice: Notice) -> Bool {
        // Sin la app instalada no hay a donde llevar el aviso.
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: notice.app) != nil, AXIsProcessTrusted(), let clock = clock(),
              AXUIElementPerformAction(clock, "AXPress" as CFString) == .success else { return false }
        let name = AppIcon.name(notice.app)
        // Las pilas se abren una sola vez: abiertas dejan ver cada aviso con su identificador.
        var opened = Set<String>()
        var listed = false
        for _ in 0..<40 {
            Thread.sleep(forTimeInterval: 0.05)
            let items = list()
            guard !items.isEmpty else { continue }
            if let item = items.first(where: { id($0).lowercased().hasPrefix(notice.id.lowercased()) }) {
                if subrole(item) == stack {
                    if opened.insert(id(item)).inserted { _ = AXUIElementPerformAction(item, "AXPress" as CFString) }
                    continue
                }
                if banners.contains(subrole(item)) { return AXUIElementPerformAction(item, "AXPress" as CFString) == .success }
            } else if let pile = items.first(where: { subrole($0) == stack && !opened.contains(id($0))
                && NoticeBanner.belongs(NoticeBanner.attribute($0, "AXDescription") ?? "", to: name) }) {
                // No es el mas nuevo de su app: queda escondido dentro de la pila.
                opened.insert(id(pile))
                _ = AXUIElementPerformAction(pile, "AXPress" as CFString)
            } else if !listed, let more = items.first(where: { id($0) == history }) {
                // Los avisos viejos quedan tras "mas notificaciones".
                listed = true
                _ = AXUIElementPerformAction(more, "AXPress" as CFString)
            }
        }
        // No estaba: se cierra el panel que se abrio.
        if !list().isEmpty { _ = AXUIElementPerformAction(clock, "AXPress" as CFString) }
        return false
    }

    /// El reloj de la barra de menus. Desde macOS 27 lo dibuja MenuBarAgent; antes, el Centro de control.
    private static func clock() -> AXUIElement? {
        for bundle in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { continue }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.5)
            guard let bar: AXUIElement = NoticeBanner.attribute(root, "AXExtrasMenuBar") else { continue }
            if let item = find(bar, depth: 0, { NoticeBanner.attribute($0, "AXIdentifier") == "com.apple.menuextra.clock" }) { return item }
        }
        return nil
    }

    /// Avisos, pilas y el boton de los avisos viejos, en el orden del panel. Vacio con el panel cerrado.
    private static func list() -> [AXUIElement] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return [] }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        var found: [AXUIElement] = []
        func collect(_ element: AXUIElement, _ depth: Int) {
            let role = subrole(element)
            if banners.contains(role) || role == stack || id(element) == history { return found.append(element) }
            if depth < 8 { NoticeBanner.children(element).forEach { collect($0, depth + 1) } }
        }
        let windows: [AXUIElement] = NoticeBanner.attribute(root, "AXWindows") ?? []
        windows.forEach { collect($0, 0) }
        return found
    }

    private static func find(_ element: AXUIElement, depth: Int, _ matches: (AXUIElement) -> Bool) -> AXUIElement? {
        if matches(element) { return element }
        guard depth < 3 else { return nil }
        for child in NoticeBanner.children(element) {
            if let found = find(child, depth: depth + 1, matches) { return found }
        }
        return nil
    }

    private static func id(_ element: AXUIElement) -> String { NoticeBanner.attribute(element, "AXIdentifier") ?? "" }
    private static func subrole(_ element: AXUIElement) -> String { NoticeBanner.attribute(element, "AXSubrole") ?? "" }
}

/// Foto guardada en Contactos para el nombre que muestra el aviso.
enum ContactPhoto {
    private static let store = CNContactStore()

    static var allowed: Bool { CNContactStore.authorizationStatus(for: .contacts) == .authorized }

    static func ask() { store.requestAccess(for: .contacts) { _, _ in } }

    static func find(_ title: String) -> NSImage? {
        let name = key(title)
        guard allowed, !name.isEmpty else { return nil }
        let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactNicknameKey as CNKeyDescriptor,
                    CNContactThumbnailImageDataKey as CNKeyDescriptor, CNContactImageDataKey as CNKeyDescriptor,
                    CNContactImageDataAvailableKey as CNKeyDescriptor]
        let query = CNContact.predicateForContacts(matchingName: NoticeBanner.plain(title))
        let found = (try? store.unifiedContacts(matching: query, keysToFetch: keys)) ?? []
        let same = found.filter { key(CNContactFormatter.string(from: $0, style: .fullName) ?? "") == name || key($0.nickname) == name }
        // Con dos personas del mismo nombre no se sabe cual escribe, salvo que solo una tenga foto.
        let pictured = (same.isEmpty ? found : same).filter(\.imageDataAvailable)
        Log.app.notice("foto: \(found.count, privacy: .public) parecidos, \(same.count, privacy: .public) iguales, \(pictured.count, privacy: .public) con foto")
        guard pictured.count == 1 else { return nil }
        let data = pictured[0].thumbnailImageData ?? pictured[0].imageData
        return data.flatMap(NSImage.init(data:))
    }

    static func key(_ name: String) -> String {
        NoticeBanner.plain(name).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Icono de una app instalada.
struct AppIcon: View {
    let app: String
    let size: CGFloat

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "bell.fill").font(.system(size: size * 0.6, weight: .medium)).frame(width: size, height: size)
        }
    }

    static func name(_ app: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return "Notificación" }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

/// La foto de quien escribe con el icono de la app en la esquina, o solo el icono.
struct NoticeIcon: View {
    let notice: Notice
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let photo = notice.photo {
                Image(nsImage: photo).resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
                AppIcon(app: notice.app, size: size * 0.46).offset(x: size * 0.1, y: size * 0.1)
            } else {
                AppIcon(app: notice.app, size: size)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.2), value: notice.photo)
    }
}

/// Medidas de la vista previa: la isla crece solo lo que necesita el mensaje.
enum NoticeLayout {
    static let width: CGFloat = 340
    static let icon: CGFloat = 34
    static let side: CGFloat = 20
    static let gap: CGFloat = 11
    static let spacing: CGFloat = 1
    static let lines = 3
    static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let font = NSFont.systemFont(ofSize: 12)
    /// Campo para responder, debajo del mensaje.
    static let reply: CGFloat = 30
    static let replyGap: CGFloat = 12

    /// Alto con el campo de respuesta, si la app lo permite.
    static func total(_ notice: Notice) -> CGFloat { height(notice) + (notice.canReply ? replyGap + reply : 0) }

    /// Alto del contenido, sin los margenes.
    static func height(_ notice: Notice, width: CGFloat = width) -> CGFloat {
        let room = width - side * 2 - icon - gap
        let line = ceil(NSLayoutManager().defaultLineHeight(for: font))
        var rows: [CGFloat] = []
        if !notice.title.isEmpty { rows.append(ceil(NSLayoutManager().defaultLineHeight(for: titleFont))) }
        if !notice.subtitle.isEmpty { rows.append(line) }
        if !notice.message.isEmpty {
            let text = (notice.message as NSString).boundingRect(
                with: CGSize(width: room, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: [.font: font])
            rows.append(line * min(max((text.height / line).rounded(), 1), CGFloat(lines)))
        }
        return max(icon, rows.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }
}

/// El mensaje en la isla abierta. Un clic lleva a la app.
struct NoticeView: View {
    let notice: Notice
    let open: () -> Void
    var draft: ReplyDraft?
    var send: () -> Void = {}

    var body: some View {
        VStack(spacing: NoticeLayout.replyGap) {
            message
            if notice.canReply, let draft = draft {
                ReplyField(draft: draft, to: notice.title, send: send)
                    .padding(.horizontal, NoticeLayout.side)
            }
        }
    }

    private var message: some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: NoticeLayout.gap) {
                NoticeIcon(notice: notice, size: NoticeLayout.icon)
                VStack(alignment: .leading, spacing: NoticeLayout.spacing) {
                    if !notice.title.isEmpty { Text(notice.title).font(Font(NoticeLayout.titleFont)).lineLimit(1) }
                    if !notice.subtitle.isEmpty { Text(notice.subtitle).font(Font(NoticeLayout.font)).lineLimit(1) }
                    if !notice.message.isEmpty {
                        Text(notice.message).font(Font(NoticeLayout.font)).foregroundStyle(.white.opacity(0.75))
                            .multilineTextAlignment(.leading)
                            .lineLimit(NoticeLayout.lines)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: NoticeLayout.height(notice))
            .padding(.horizontal, NoticeLayout.side)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([AppIcon.name(notice.app), notice.title, notice.subtitle, notice.message].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint("Abre la app")
    }
}

/// Campo para responder un mensaje. Enter lo envia.
struct ReplyField: View {
    @ObservedObject var draft: ReplyDraft
    let to: String
    let send: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(draft.status == .failed ? "No se pudo enviar. Intenta de nuevo" : "Responder a \(NoticeBanner.plain(to))", text: $draft.text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .disabled(draft.status == .sending)
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: draft.status == .sending ? "ellipsis" : "arrow.up.circle.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(draft.isEmpty ? .white.opacity(0.3) : Color.blue)
            }
            .buttonStyle(.plain)
            .disabled(draft.isEmpty || draft.status == .sending)
            .accessibilityLabel("Enviar")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: NoticeLayout.reply)
        .background(.white.opacity(0.1), in: Capsule())
    }
}
