import AppKit
import SwiftUI
import Testing
@testable import Muesca

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

private let meet = URL(string: "https://meet.google.com/abc-defg-hij")!

/// Una cita, con los minutos contados desde `t0`.
private func meeting(_ id: String, _ start: Double, _ length: Double = 30, link: URL? = nil, title: String? = nil, skip: Bool = false) -> Meeting {
    Meeting(id: id, title: title ?? id, start: at(start), end: at(start + length),
            link: link.map { MeetingLink(url: $0, service: "Google Meet") }, skipped: skip)
}

/// Calendario de mentira: las pruebas nunca abren el de verdad.
private final class FakeSource: MeetingSource {
    var access = CalendarAccess.allowed
    var events: [Meeting] = []
    var changed: () -> Void = {}
    var loads = 0
    var asked = 0
    var refreshes = 0
    var grants = true
    var held: [([Meeting]) -> Void]?

    func ask(_ done: @escaping () -> Void) {
        asked += 1
        access = grants ? .allowed : .denied
        done()
    }

    func refresh() { refreshes += 1 }

    func load(from: Date, to: Date, _ done: @escaping ([Meeting]) -> Void) {
        loads += 1
        if held != nil { held?.append(done) } else { done(events) }
    }
}

@Suite struct MeetingLinkTests {
    private func service(_ text: String) -> String? { MeetingLink.find(url: nil, location: nil, notes: text)?.service }

    @Test func recognizesTheServices() {
        for (text, name) in [
            ("https://meet.google.com/abc-defg-hij", "Google Meet"),
            ("https://us02web.zoom.us/j/123456?pwd=aBc.1", "Zoom"),
            ("https://zoom.us/my/julia", "Zoom"),
            ("https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d", "Teams"),
            ("https://teams.live.com/meet/9876?p=x", "Teams"),
            ("https://empresa.webex.com/meet/ana", "Webex"),
            ("https://empresa.webex.com/empresa/j.php?MTID=m1", "Webex"),
            ("https://app.slack.com/huddle/T1/C1", "Slack"),
            ("https://facetime.apple.com/join#v=1&p=x", "FaceTime"),
            ("https://whereby.com/sala", "Whereby"),
            ("https://meet.jit.si/MiSala", "Jitsi"),
            ("HTTPS://Meet.Google.com/abc-defg-hij", "Google Meet")
        ] { #expect(service(text) == name, "\(text)") }
    }

    @Test func rejectsLookalikes() {
        for text in [
            "https://meet.google.com.evil.com/abc", "https://evilzoom.us/j/1", "https://zoom.us.evil.com/j/1",
            "https://zoom.us@evil.com/j/1", "https://zoom.us\\@evil.com/j/1", "https://evil.com/https://zoom.us/j/1",
            "https://evil.com/?u=zoom.us/j/1", "https://zoom.us:8443/j/1", "http://zoom.us/j/1", "zoommtg://zoom.us/join?confno=1",
            "https://zооm.us/j/1", "https://user:pass@zoom.us/j/1", "https://fake-meet.google.com/abc"
        ] { #expect(MeetingLink.find(url: nil, location: nil, notes: text) == nil, "\(text)") }
    }

    @Test func ignoresPagesThatAreNotAMeeting() {
        for text in ["https://zoom.us", "https://zoom.us/u/abc", "https://support.zoom.us/hc/en-us", "https://meet.google.com/",
                     "https://teams.microsoft.com/meetingOptions/?x=1", "https://slack.com/help", "https://whereby.com"] {
            #expect(service(text) == nil, "\(text)")
        }
    }

    @Test func cleansNotes() {
        func url(_ notes: String) -> String? { MeetingLink.find(url: nil, location: nil, notes: notes)?.url.absoluteString }
        #expect(url("Entra en https://zoom.us/j/1. Gracias") == "https://zoom.us/j/1")
        #expect(url("(https://zoom.us/j/1), o llama") == "https://zoom.us/j/1")
        #expect(url("[sala](https://zoom.us/j/1)") == "https://zoom.us/j/1")
        #expect(url("<a href=\"https://zoom.us/j/1?a=1&amp;b=2\">https://zoom.us/j/1</a>") == "https://zoom.us/j/1?a=1&b=2")
        #expect(url("https://zoom.us/j/1&nbsp;<br>Hola") == "https://zoom.us/j/1")
        #expect(url("https://example.com y https://zoom.us/j/2") == "https://zoom.us/j/2")
        #expect(url("sin enlace") == nil)
    }

    @Test func unwrapsMailRedirectors() {
        let inner = "https%3A%2F%2Fzoom.us%2Fj%2F1%3Fpwd%3Dx"
        for text in ["https://eur01.safelinks.protection.outlook.com/?url=\(inner)&data=05", "https://www.google.com/url?q=\(inner)&sa=D"] {
            #expect(MeetingLink.find(url: nil, location: nil, notes: text)?.url.absoluteString == "https://zoom.us/j/1?pwd=x")
        }
        #expect(service("https://www.google.com/url?q=https%3A%2F%2Fevil.com%2Fj%2F1") == nil)
        #expect(service("https://evil.com/url?q=\(inner)") == nil)
    }

    @Test func prefersAServiceOverAPlainLink() {
        let page = URL(string: "https://www.empresa.com/agenda")!
        let found = MeetingLink.find(url: page, location: "Sala 2", notes: "https://zoom.us/j/1")
        #expect(found?.service == "Zoom")
        let plain = MeetingLink.find(url: page, location: nil, notes: "https://otra.com")
        #expect(plain?.url == page && plain?.service == nil && plain?.label == "empresa.com")
        #expect(MeetingLink.find(url: nil, location: "https://otra.com", notes: nil) == nil)
        #expect(MeetingLink.find(url: URL(string: "http://empresa.com")!, location: nil, notes: nil) == nil)
        #expect(MeetingLink.find(url: URL(string: "file:///etc/hosts")!, location: nil, notes: nil) == nil)
        #expect(MeetingLink.find(url: URL(string: "https://banco.com@evil.com/")!, location: nil, notes: nil) == nil)
    }
}

@Suite struct MeetingPickTests {
    private func current(_ list: [Meeting], _ minute: Double = 0) -> String? { MeetingClock.current(list, now: at(minute))?.id }

    @Test func picksTheOneThatMatters() {
        let long = meeting("larga", -60, 120), soon = meeting("pronto", 5), later = meeting("despues", 90)
        #expect(current([later, long, soon]) == "pronto")
        #expect(current([long]) == "larga")
        #expect(current([meeting("recien", -14), soon]) == "recien")
        #expect(current([meeting("recien", -15), soon]) == "pronto")
        #expect(current([meeting("termino", -10, 10)]) == nil)
        #expect(current([meeting("no", 5, skip: true), later]) == "despues")
        #expect(current([]) == nil)
        #expect(current([meeting("lejos", 24 * 60 + 1)]) == nil)
    }

    @Test func aLinkBreaksTies() {
        #expect(current([meeting("a", 10), meeting("b", 10, link: meet)]) == "b")
        #expect(current([meeting("a", -5), meeting("b", -5, link: meet)]) == "b")
    }

    @Test func imminentWindow() {
        let list = [meeting("a", 0)]
        func id(_ minute: Double, _ joined: Set<String> = []) -> String? { MeetingClock.imminent(list, now: at(minute), joined: joined)?.id }
        #expect(id(-10.1) == nil)
        #expect(id(-10) == "a")
        #expect(id(4.9) == "a")
        #expect(id(5) == nil)
        #expect(id(-1, ["a"]) == nil)
    }

    /// Dos seguidas: la que viene avisa aunque la anterior no haya terminado.
    @Test func backToBack() {
        let list = [meeting("a", 0, 15), meeting("b", 15, 15)]
        #expect(MeetingClock.imminent(list, now: at(4), joined: [])?.id == "a")
        #expect(MeetingClock.imminent(list, now: at(7), joined: [])?.id == "b")
    }

    @Test func minutesLeftRoundUp() {
        let m = meeting("a", 0)
        #expect(m.minutesLeft(at(-8)) == 8)
        #expect(m.minutesLeft(at(-7.5)) == 8)
        #expect(m.minutesLeft(at(-0.1)) == 1)
        #expect(m.minutesLeft(at(0)) == 0)
        #expect(m.minutesLeft(at(3)) == 0)
    }

    @Test func wakesOnlyWhenSomethingChanges() {
        let list = [meeting("a", 60)]
        #expect(MeetingClock.next(list, after: at(0), reload: 3600) == at(50))
        #expect(MeetingClock.next(list, after: at(50), reload: 3600) == at(51))
        #expect(MeetingClock.next(list, after: at(59.5), reload: 3600) == at(60))
        #expect(MeetingClock.next(list, after: at(60), reload: 3600) == at(65))
        #expect(MeetingClock.next(list, after: at(65), reload: 3600) == at(75))
        #expect(MeetingClock.next(list, after: at(75), reload: 3600) == at(90))
        #expect(MeetingClock.next([], after: at(0), reload: 3600) == at(60))
        #expect(MeetingClock.next([meeting("no", 5, skip: true)], after: at(0), reload: 3600) == at(60))
    }

    @Test func words() {
        let m = meeting("a", 0)
        #expect(MeetingText.relative(m, now: at(-8)) == "En 8 min")
        #expect(MeetingText.relative(m, now: at(-60)) == "En 1 h")
        #expect(MeetingText.relative(m, now: at(-130)) == "En 2 h 10 min")
        #expect(MeetingText.relative(m, now: at(0.5)) == "Ahora")
        #expect(MeetingText.relative(m, now: at(7)) == "Empezó hace 7 min")
        #expect(MeetingText.relative(m, now: at(61)) == "Empezó hace 1 h 1 min")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // 2027-01-15 08:00 UTC.
        func range(_ now: Double, _ locale: String) -> String {
            MeetingText.range(m, now: at(now), locale: Locale(identifier: locale), calendar: calendar)
                .replacingOccurrences(of: "\u{202f}", with: " ").replacingOccurrences(of: "\u{a0}", with: " ")
        }
        #expect(range(-8, "es_ES") == "8:00 – 8:30" || range(-8, "es_ES") == "08:00 – 08:30")
        #expect(range(-8, "en_US") == "8:00 AM – 8:30 AM")
        #expect(range(-12 * 60, "en_US") == "Mañana, 8:00 AM – 8:30 AM")
    }
}

@Suite(.serialized) struct MeetingServiceTests {
    @Test func offItNeverTouchesTheCalendar() {
        let source = FakeSource()
        source.events = [meeting("a", 5)]
        let meetings = Meetings(source: source, clock: { t0 })
        meetings.recheck()
        source.changed()
        #expect(source.loads == 0 && source.asked == 0 && meetings.current == nil)
        meetings.enabled = true
        #expect(source.loads == 1 && meetings.current?.id == "a")
        meetings.enabled = false
        #expect(meetings.current == nil && meetings.imminent == nil)
        source.changed()
        #expect(source.loads == 1)
    }

    @Test func withoutAccessItWaits() {
        let source = FakeSource()
        source.access = .denied
        source.events = [meeting("a", 5)]
        let meetings = Meetings(source: source, clock: { t0 })
        meetings.enabled = true
        #expect(source.loads == 0 && source.asked == 0 && meetings.access == .denied)
        // El permiso llega desde Ajustes del Sistema.
        source.access = .allowed
        meetings.recheck()
        #expect(meetings.access == .allowed && meetings.current?.id == "a")
        meetings.recheck()
        #expect(source.loads == 1)
    }

    @Test func asksOnlyOnce() {
        let source = FakeSource()
        source.access = .unknown
        source.events = [meeting("a", 5)]
        let meetings = Meetings(source: source, clock: { t0 })
        meetings.enabled = true
        #expect(source.asked == 0)
        meetings.ask()
        #expect(source.asked == 1 && meetings.current?.id == "a")
        meetings.ask()
        #expect(source.asked == 1)
        let refused = FakeSource()
        refused.access = .unknown
        refused.grants = false
        let other = Meetings(source: refused, clock: { t0 })
        other.enabled = true
        other.ask()
        #expect(other.access == .denied && refused.loads == 0)
    }

    @Test func reloadsWhenTheCalendarChanges() {
        let source = FakeSource()
        let meetings = Meetings(source: source, clock: { t0 })
        meetings.enabled = true
        #expect(meetings.current == nil)
        source.events = [meeting("a", 5)]
        source.changed()
        #expect(meetings.current?.id == "a")
    }

    /// Una lectura vieja que llega tarde no pisa a la nueva, ni revive lo apagado.
    @Test func openingTheIslandBringsNewEvents() {
        let source = FakeSource()
        var now = at(0)
        let meetings = Meetings(source: source, clock: { now })
        meetings.refreshIfOld()
        #expect(source.refreshes == 0)
        meetings.enabled = true
        #expect(source.refreshes == 1)
        // Recien leido no se vuelve a pedir.
        now = at(0.2)
        meetings.refreshIfOld()
        #expect(source.refreshes == 1)
        source.events = [meeting("nueva", 5)]
        now = at(2)
        meetings.refreshIfOld()
        #expect(source.refreshes == 2)
        #expect(meetings.imminent?.id == "nueva")
        // Un cambio del calendario solo se lee: pedirlo otra vez podria no terminar nunca.
        source.changed()
        #expect(source.refreshes == 2)
    }

    @Test func ignoresLateAnswers() {
        let source = FakeSource()
        source.held = []
        let meetings = Meetings(source: source, clock: { t0 })
        meetings.enabled = true
        source.changed()
        source.held?[1]([meeting("nueva", 5)])
        source.held?[0]([meeting("vieja", 5)])
        #expect(meetings.current?.id == "nueva")
        source.changed()
        meetings.enabled = false
        source.held?[2]([meeting("tarde", 5)])
        #expect(meetings.current == nil)
    }

    @Test func joiningSilencesTheReminder() {
        let source = FakeSource()
        source.events = [meeting("a", 5, link: meet)]
        let meetings = Meetings(source: source, clock: { t0 })
        meetings.enabled = true
        #expect(meetings.imminent?.id == "a")
        meetings.join("a")
        #expect(meetings.imminent == nil && meetings.current?.id == "a")
    }
}

@Suite(.serialized) struct MeetingModelTests {
    private func model(_ start: Double? = 5, link: URL? = meet, files: Int = 0, playing: Bool = true) throws -> IslandModel {
        let media = NowPlaying()
        if playing {
            media.track = Track(app: "Music", title: "S", artist: "A", duration: 10, position: 0,
                                playing: true, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        }
        let settings = testPrefs()
        settings.hapticFeedback = false
        settings.meetings = true
        let source = FakeSource()
        source.events = start.map { [meeting("a", $0, link: link)] } ?? []
        let meetings = Meetings(source: source, clock: { t0 })
        meetings.enabled = true
        let shelf = FileShelf()
        for _ in 0..<files {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-\(UUID().uuidString).txt")
            try Data().write(to: url)
            shelf.add([url])
        }
        let model = IslandModel(settings: settings, media: media, weather: WeatherService(preview: .sample), shelf: shelf, meetings: meetings)
        model.hasNotch = true
        return model
    }

    @Test func opensOnAnImminentMeeting() throws {
        let m = try model(5, files: 1)
        m.open()
        #expect(m.visiblePage == .meeting)
        #expect(m.islandSize == IslandLayout.expanded(notch: m.notchSize))
        let far = try model(120, files: 1)
        far.open()
        #expect(far.visiblePage == .shelf)
        let plain = try model(120)
        plain.open()
        #expect(plain.visiblePage == .music)
    }

    @Test func joinsThePages() throws {
        let m = try model(120, files: 1)
        m.page = .music
        m.expanded = true
        for page in [IslandPage.weather, .shelf, .meeting, .music] {
            m.perform(.left)
            #expect(m.visiblePage == page)
        }
        let none = try model(nil)
        none.open()
        for page in [IslandPage.weather, .music] {
            none.perform(.left)
            #expect(none.visiblePage == page)
        }
        none.page = .meeting
        #expect(none.visiblePage == .music)
        none.perform(.left)
        #expect(none.visiblePage == .weather)
    }

    @Test func theReminderTakesAFreeSide() throws {
        let m = try model(8, files: 2)
        #expect(m.ball(.right) == .meeting(minutes: 8, video: true))
        #expect(m.ball(.left) == .shelf(count: 2))
        m.openBallApp(.right)
        #expect(m.expanded && m.visiblePage == .meeting)
        #expect(m.ball(.right) == nil)
        #expect(try model(-2, link: nil).ball(.right) == .meeting(minutes: 0, video: false))
        #expect(try model(11).ball(.right) == nil)
        #expect(try model(-5).ball(.right) == nil)
    }

    @Test func activitiesComeFirstAndTheShelfLast() throws {
        let m = try model(8, files: 2)
        let turn = AssistantTurn(id: "a", kind: .code, start: Date(), tokens: 1, end: nil, waiting: false)
        let busy = IslandModel(settings: m.settings, media: m.media, assistants: Assistants(preview: turn), shelf: m.shelf, meetings: m.meetings)
        busy.hasNotch = true
        let sides = [busy.ball(.left), busy.ball(.right)]
        // Una actividad ocupa un costado y la cita el otro: el estante espera.
        #expect(sides.contains(.meeting(minutes: 8, video: true)))
        #expect(!sides.contains(.shelf(count: 2)))
        #expect(!sides.contains(nil))
    }

    @Test func aNoticeKeepsTheLeftSide() throws {
        let m = try model(8)
        m.notices.arrived(Notice(id: "n", app: "com.example.app", title: "Ana", message: "Hola"))
        guard case .notice = m.ball(.left) else { Issue.record("falta la notificacion"); return }
        #expect(m.ball(.right) == .meeting(minutes: 8, video: true))
    }

    @Test func theCapsuleShowsWithAReminder() throws {
        let m = try model(8, playing: false)
        m.hasNotch = false
        #expect(m.visible)
        let far = try model(60, playing: false)
        far.hasNotch = false
        #expect(!far.visible)
    }

    @Test func lockedOrOffItLeavesNoTrace() throws {
        for off in [true, false] {
            let m = try model(8, playing: false)
            m.page = .meeting
            m.expanded = true
            #expect(m.visiblePage == .meeting)
            if off { m.settings.meetings = false } else { m.locked = true }
            #expect(m.visiblePage == .music)
            m.close()
            m.hasNotch = false
            #expect(m.ball(.right) == nil && m.ball(.left) == nil && !m.visible)
            m.open()
            #expect(m.visiblePage != .meeting)
        }
    }

    @Test func enteringOpensTheLinkOnceAndCloses() throws {
        let m = try model(8)
        var opened: [URL] = []
        m.openLink = { opened.append($0) }
        m.open()
        #expect(opened.isEmpty)
        m.enterMeeting()
        #expect(opened == [meet] && !m.expanded && m.ball(.right) == nil)
    }

    @Test func withoutALinkItShowsTheCalendar() throws {
        let m = try model(8, link: nil)
        var opened: [URL] = []
        var calendar = 0
        m.openLink = { opened.append($0) }
        m.openCalendar = { calendar += 1 }
        m.open()
        m.enterMeeting()
        #expect(opened.isEmpty && calendar == 1 && !m.expanded)
        // Mirarla no es entrar: el aviso sigue.
        #expect(m.ball(.right) == .meeting(minutes: 8, video: false))
    }

    @Test func displaysShareTheMeetings() throws {
        let m = try model(8)
        #expect(IslandModel(mirroring: m).meetings === m.meetings)
    }
}

/// Imagenes para revisar a ojo, igual que `SnapshotTests`.
@Suite struct MeetingSnapshots {
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"] != nil))
    func renderMeetings() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"]!)
        for notch in [true, false] {
            for state in ["link", "plain", "none", "long", "soon", "now"] {
                let source = FakeSource()
                let long = "Revisión trimestral de producto con el equipo de diseño, ingeniería y todas las personas invitadas de otras oficinas"
                var event = meeting("a", state == "now" ? 0 : state == "link" ? 130 : 8, link: state == "none" ? nil : meet,
                                    title: state == "long" ? long : "Reunión de equipo")
                if state == "plain" { event.link = MeetingLink(url: URL(string: "https://www.empresa.com/agenda")!, service: nil) }
                source.events = [event]
                let meetings = Meetings(source: source, clock: { t0 })
                meetings.enabled = true
                let settings = testPrefs()
                settings.meetings = true
                let shelf = FileShelf()
                let model = IslandModel(settings: settings, media: NowPlaying(), shelf: shelf, meetings: meetings)
                model.still = true
                model.hasNotch = notch
                model.notchSize = notch ? CGSize(width: 224, height: 38) : CGSize(width: 72, height: 25)
                model.page = .meeting
                model.expanded = !["soon", "now"].contains(state)
                let view = IslandView(model: model, media: model.media).frame(width: 624, height: 220).background(Color(white: 0.7))
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: folder.appendingPathComponent("meeting-\(notch ? "notch" : "pill")-\(state).png"))
            }
        }
    }
}
