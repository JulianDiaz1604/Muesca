import AppKit
import EventKit

/// Enlace de una cita. `service` es nulo si no es de un servicio de reuniones conocido.
struct MeetingLink: Equatable {
    let url: URL
    let service: String?

    /// Lo que se muestra: el servicio, o el sitio al que lleva.
    var label: String {
        if let service = service { return service }
        let host = url.host() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private struct Service {
        let name: String
        /// El sitio exacto.
        var hosts: [String] = []
        /// El sitio o cualquiera de sus subdominios.
        var domains: [String] = []
        /// Comienzo de la ruta de una reunion. Vacio acepta cualquiera, menos la portada.
        var paths: [String] = []

        func matches(host: String, path: String) -> Bool {
            guard hosts.contains(host) || domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return false }
            return paths.isEmpty ? path.count > 1 : paths.contains(where: path.contains)
        }
    }

    private static let services = [
        Service(name: "Google Meet", hosts: ["meet.google.com"]),
        Service(name: "Zoom", domains: ["zoom.us", "zoom.com", "zoomgov.com"], paths: ["/j/", "/my/", "/w/", "/wc/", "/s/"]),
        Service(name: "Teams", hosts: ["teams.microsoft.com", "teams.live.com", "teams.microsoft.us", "gov.teams.microsoft.us", "teams.cloud.microsoft"],
                paths: ["/l/meetup-join/", "/meet/"]),
        Service(name: "Webex", domains: ["webex.com"], paths: ["/meet/", "/join/", "/j.php", "/m/", "/wbxmjs/"]),
        Service(name: "Slack", hosts: ["app.slack.com"], paths: ["/huddle/"]),
        Service(name: "FaceTime", hosts: ["facetime.apple.com"], paths: ["/join"]),
        Service(name: "Whereby", domains: ["whereby.com"]),
        Service(name: "Jitsi", hosts: ["meet.jit.si", "8x8.vc"]),
        Service(name: "GoTo Meeting", hosts: ["meet.goto.com", "gotomeet.me", "app.goto.com", "global.gotomeeting.com"]),
        Service(name: "RingCentral", hosts: ["v.ringcentral.com"], paths: ["/join/"]),
        Service(name: "Zoho Meeting", hosts: ["meet.zoho.com", "meeting.zoho.com"]),
        Service(name: "Proton Meet", hosts: ["meet.proton.me"]),
        Service(name: "Discord", hosts: ["discord.gg"]),
        Service(name: "Cal Video", hosts: ["app.cal.com"], paths: ["/video/"])
    ]

    /// Primero un servicio conocido, en el enlace de la cita, el lugar o las notas. Si no hay, el enlace de la cita.
    static func find(url: URL?, location: String?, notes: String?) -> MeetingLink? {
        for text in [url?.absoluteString, location, notes] {
            for found in text.map(links) ?? [] {
                if let link = known(found) ?? unwrap(found).flatMap(known) { return link }
            }
        }
        guard let url = url, let parts = parts(url), parts.host.contains(".") else { return nil }
        return MeetingLink(url: url, service: nil)
    }

    private static func known(_ url: URL) -> MeetingLink? {
        guard let parts = parts(url), let service = services.first(where: { $0.matches(host: parts.host, path: parts.path) }) else { return nil }
        return MeetingLink(url: url, service: service.name)
    }

    /// Solo https, y sin usuario ni puerto: "https://zoom.us@otro.com" lleva a otro.com.
    private static func parts(_ url: URL) -> (host: String, path: String)? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil, let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        return (host, parts.path)
    }

    /// Algunos correos cambian los enlaces por uno propio que lleva el original adentro.
    private static func unwrap(_ url: URL) -> URL? {
        guard let parts = parts(url) else { return nil }
        let key: String
        if parts.host.hasSuffix(".safelinks.protection.outlook.com") {
            key = "url"
        } else if parts.host == "www.google.com", parts.path == "/url" {
            key = "q"
        } else {
            return nil
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        return items?.first { $0.name == key }?.value.flatMap(URL.init(string:))
    }

    private static let pattern = try? NSRegularExpression(pattern: #"https://[^\s<>"'`\\\[\]{}|^]+"#, options: .caseInsensitive)

    /// Los enlaces de un texto, que puede ser HTML.
    private static func links(_ text: String) -> [URL] {
        var text = text
        for entity in ["&nbsp;", "&lt;", "&gt;", "&quot;", "&#39;"] { text = text.replacingOccurrences(of: entity, with: " ") }
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        let found = pattern?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        return found.compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            var link = text[range]
            while let last = link.last, ".,;:!?)*_»”’".contains(last) { link.removeLast() }
            return URL(string: String(link))
        }
    }
}

/// Una cita del calendario.
struct Meeting: Identifiable, Equatable {
    /// Distinto en cada repeticion.
    let id: String
    var title: String
    let start: Date
    let end: Date
    var link: MeetingLink?
    /// De todo el dia, cancelada o rechazada: no se avisa.
    var skipped = false

    /// Minutos hasta que empieza, hacia arriba. Cero si ya empezo.
    func minutesLeft(_ now: Date) -> Int { max(0, Int((start.timeIntervalSince(now) / 60).rounded(.up))) }
}

/// Cual cita importa en cada momento.
enum MeetingClock {
    /// El aviso al costado: desde antes de empezar hasta poco despues.
    static let before: TimeInterval = 10 * 60
    static let after: TimeInterval = 5 * 60
    /// Una recien empezada sigue siendo la actual, para quien llega tarde.
    static let late: TimeInterval = 15 * 60
    static let range: TimeInterval = 24 * 3600
    static let reload: TimeInterval = 5 * 60
    /// Menos que esto se considera al dia.
    static let fresh: TimeInterval = 30

    private static func open(_ list: [Meeting], _ now: Date) -> [Meeting] { list.filter { !$0.skipped && $0.end > now } }

    /// Con la misma hora gana la que tiene enlace.
    private static func earlier(_ a: Meeting, _ b: Meeting) -> Bool {
        a.start != b.start ? a.start < b.start : a.link != nil && b.link == nil
    }

    private static func later(_ a: Meeting, _ b: Meeting) -> Bool {
        a.start != b.start ? a.start > b.start : a.link != nil && b.link == nil
    }

    /// La recien empezada, o la que viene, o una que sigue en curso.
    static func current(_ list: [Meeting], now: Date) -> Meeting? {
        let list = open(list, now)
        let started = list.filter { $0.start <= now }.sorted(by: later).first
        if let started = started, now.timeIntervalSince(started.start) < late { return started }
        return list.filter { $0.start > now && $0.start.timeIntervalSince(now) <= range }.sorted(by: earlier).first ?? started
    }

    /// La que esta por empezar o recien empezo, si todavia no se entro.
    static func imminent(_ list: [Meeting], now: Date, joined: Set<String>) -> Meeting? {
        open(list, now).filter {
            let left = $0.start.timeIntervalSince(now)
            return left <= before && left > -after && !joined.contains($0.id)
        }
        .sorted(by: earlier).first
    }

    /// Proximo momento en que cambia lo que se ve, o en que toca leer otra vez el calendario.
    static func next(_ list: [Meeting], after now: Date, reload: TimeInterval = reload) -> Date {
        var moments = [now.addingTimeInterval(reload)]
        for meeting in open(list, now) {
            // Los minutos que faltan, uno por uno, solo mientras se ven.
            let countdown = stride(from: -before, through: 0, by: 60).map(meeting.start.addingTimeInterval)
            moments += countdown + [meeting.start.addingTimeInterval(after), meeting.start.addingTimeInterval(late), meeting.end]
        }
        return moments.filter { $0 > now }.min() ?? now.addingTimeInterval(reload)
    }
}

enum MeetingText {
    static func relative(_ meeting: Meeting, now: Date) -> String {
        guard meeting.start <= now else { return "En " + span(meeting.minutesLeft(now)) }
        let minutes = Int(now.timeIntervalSince(meeting.start) / 60)
        return minutes < 1 ? "Ahora" : "Empezó hace " + span(minutes)
    }

    private static func span(_ minutes: Int) -> String {
        let (hours, rest) = (minutes / 60, minutes % 60)
        return [hours > 0 ? "\(hours) h" : nil, rest > 0 ? "\(rest) min" : nil].compactMap { $0 }.joined(separator: " ")
    }

    /// Con 12 o 24 horas, segun el sistema.
    static func range(_ meeting: Meeting, now: Date, locale: Locale = .autoupdatingCurrent, calendar: Calendar = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = calendar.timeZone
        let hours = "\(meeting.start.formatted(style)) – \(meeting.end.formatted(style))"
        return meeting.start > now && !calendar.isDate(meeting.start, inSameDayAs: now) ? "Mañana, \(hours)" : hours
    }
}

enum CalendarAccess {
    /// Todavia no se pregunto.
    case unknown
    case allowed, denied
}

/// De donde salen las citas. Las pruebas usan una de mentira.
protocol MeetingSource: AnyObject {
    var access: CalendarAccess { get }
    /// El calendario cambio.
    var changed: () -> Void { get set }
    /// Pide el permiso. Avisa en el hilo principal, haya respondido que si o que no.
    func ask(_ done: @escaping () -> Void)
    /// Pide a macOS que traiga lo nuevo de las cuentas, como Google. Si hay algo, avisa con `changed`.
    func refresh()
    /// Contesta en el hilo principal.
    func load(from: Date, to: Date, _ done: @escaping ([Meeting]) -> Void)
}

/// El calendario de macOS. No se abre hasta que hace falta.
final class SystemCalendar: MeetingSource {
    var changed: () -> Void = {}
    private let queue = DispatchQueue(label: "muesca.meetings", qos: .utility)
    private var observer: NSObjectProtocol?

    private lazy var store: EKEventStore = {
        let store = EKEventStore()
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in self?.changed() }
        return store
    }()

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    var access: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .allowed
        case .notDetermined: return .unknown
        default: return .denied
        }
    }

    func ask(_ done: @escaping () -> Void) {
        // Una app sin ventanas adelante puede dejar el pedido escondido detras.
        NSApp.activate(ignoringOtherApps: true)
        store.requestFullAccessToEvents { [weak self] _, error in
            if let error = error { Log.app.error("reuniones: sin permiso: \(error.localizedDescription, privacy: .public)") }
            DispatchQueue.main.async {
                // Lo que se abrio sin permiso no ve los calendarios hasta reiniciarlo.
                self?.store.reset()
                done()
            }
        }
    }

    func refresh() {
        let store = self.store
        queue.async { store.refreshSourcesIfNecessary() }
    }

    func load(from: Date, to: Date, _ done: @escaping ([Meeting]) -> Void) {
        let store = self.store
        queue.async {
            let events = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
            let meetings = events.compactMap(Self.meeting)
            DispatchQueue.main.async { done(meetings) }
        }
    }

    private static func meeting(_ event: EKEvent) -> Meeting? {
        guard let start = event.startDate, let end = event.endDate else { return nil }
        let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } == true
        let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Meeting(id: "\(event.calendarItemIdentifier)-\(start.timeIntervalSince1970)", title: title.isEmpty ? "Sin título" : title,
                       start: start, end: end, link: MeetingLink.find(url: event.url, location: event.location, notes: event.notes),
                       skipped: event.isAllDay || event.status == .canceled || declined)
    }
}

/// Las citas de las proximas 24 horas. Apagado o sin permiso no lee nada.
final class Meetings: ObservableObject {
    @Published private(set) var access = CalendarAccess.unknown
    /// La que se muestra en la isla abierta.
    @Published private(set) var current: Meeting?
    /// La que esta por empezar, para el aviso al costado.
    @Published private(set) var imminent: Meeting?
    /// Ultimo momento en que se miro la hora. Entre uno y otro nada cambia.
    @Published private(set) var now: Date

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            enabled ? start() : stop()
        }
    }

    private let source: MeetingSource
    private let clock: () -> Date
    private var list: [Meeting] = []
    private var joined = Set<String>()
    private var loaded = Date.distantPast
    /// Numero de la ultima lectura: las que llegan tarde no cuentan.
    private var reading = 0
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(source: MeetingSource = SystemCalendar(), clock: @escaping () -> Date = Date.init) {
        self.source = source
        self.clock = clock
        now = clock()
    }

    deinit {
        timer?.invalidate()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    /// Pide el permiso, una sola vez: macOS no vuelve a preguntar.
    func ask() {
        guard source.access == .unknown else { return recheck() }
        source.ask { [weak self] in self?.recheck() }
    }

    /// El permiso puede cambiar en Ajustes del Sistema con Muesca abierta.
    func recheck() {
        guard enabled, source.access != access else { return }
        access = source.access
        if access == .allowed { update() } else { clear() }
    }

    /// Al abrir la isla. Una cita recien creada en otro lado puede no haber llegado a esta Mac.
    func refreshIfOld() {
        guard clock().timeIntervalSince(loaded) >= MeetingClock.fresh else { return }
        update()
    }

    /// Trae lo nuevo de las cuentas y lee.
    private func update() {
        guard enabled, access == .allowed else { return }
        source.refresh()
        load()
    }

    /// Ya se entro: el aviso no hace falta.
    func join(_ id: String) {
        joined.insert(id)
        tick()
    }

    private func start() {
        source.changed = { [weak self] in self?.load() }
        let center = NSWorkspace.shared.notificationCenter
        // Dormida, el reloj se detiene y las citas pueden haber cambiado.
        observers = [center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.update() }]
        access = source.access
        update()
    }

    private func stop() {
        source.changed = {}
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        clear()
    }

    private func clear() {
        reading += 1
        timer?.invalidate()
        timer = nil
        list = []
        joined = []
        current = nil
        imminent = nil
    }

    private func load() {
        guard enabled, access == .allowed else { return }
        reading += 1
        let turn = reading
        let from = clock()
        loaded = from
        source.load(from: from, to: from.addingTimeInterval(MeetingClock.range)) { [weak self] found in
            guard let self = self, turn == self.reading else { return }
            if found.count != self.list.count { Log.app.notice("reuniones: \(found.count, privacy: .public) citas") }
            self.list = found
            self.joined.formIntersection(found.map(\.id))
            self.tick()
        }
    }

    private func tick() {
        let time = clock()
        now = time
        let next = MeetingClock.current(list, now: time)
        if next != current { current = next }
        let soon = MeetingClock.imminent(list, now: time, joined: joined)
        if soon != imminent { imminent = soon }
        timer?.invalidate()
        let timer = Timer(fire: MeetingClock.next(list, after: time), interval: 0, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.clock().timeIntervalSince(self.loaded) >= MeetingClock.reload - 60 ? self.update() : self.tick()
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
