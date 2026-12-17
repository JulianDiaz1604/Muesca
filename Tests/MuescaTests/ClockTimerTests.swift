import Foundation
import Testing
@testable import Muesca

@Suite struct ClockTimerTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func entry(_ id: String, state: Int, fire: [String: Any], fired: Date? = nil, dismissed: Date? = nil) -> [String: Any] {
        var timer: [String: Any] = ["MTTimerID": id, "MTTimerDuration": 60.0, "MTTimerState": state, "MTTimerFireTime": fire]
        timer["MTTimerFiredDate"] = fired
        timer["MTTimerDismissedDate"] = dismissed
        return ["$MTTimer": timer]
    }

    private func parse(_ entries: [String: Any]...) -> [ClockTimer] {
        ClockTimers.parse(["MTTimers": entries], now: now)
    }

    @Test func readsRunningAndPausedTimers() {
        let end = now.addingTimeInterval(30)
        let timers = parse(entry("a", state: 3, fire: ["$MTTimerDate": ["MTTimerDate": end]]),
                           entry("b", state: 2, fire: ["$MTTimerTimeInterval": ["MTTimerTimeInterval": 15.0]]))
        #expect(timers.map(\.state) == [.running(until: end), .paused(remaining: 15)])
        #expect(timers.map { $0.fraction(at: now) } == [0.5, 0.25])
    }

    @Test func ringsUntilItIsDismissed() {
        let fire: [String: Any] = ["$MTTimerTimeInterval": ["MTTimerTimeInterval": 60.0]]
        let fired = now.addingTimeInterval(-5)
        #expect(parse(entry("a", state: 1, fire: fire, fired: fired)).first?.isRinging == true)
        // La fecha de descarte puede ser de una vez anterior.
        #expect(parse(entry("a", state: 1, fire: fire, fired: fired, dismissed: now.addingTimeInterval(-90))).count == 1)
        #expect(parse(entry("a", state: 1, fire: fire, fired: fired, dismissed: now)).isEmpty)
        #expect(parse(entry("a", state: 1, fire: fire, fired: now.addingTimeInterval(-3600))).isEmpty)
        #expect(parse(entry("a", state: 1, fire: fire)).isEmpty)
        #expect(ClockTimers.parse(nil, now: now).isEmpty)
    }

    @Test func showsTheRingingOneAndThenTheNext() {
        let late = ClockTimer(id: "late", duration: 60, state: .running(until: now.addingTimeInterval(50)))
        let soon = ClockTimer(id: "soon", duration: 60, state: .running(until: now.addingTimeInterval(5)))
        let rang = ClockTimer(id: "rang", duration: 60, state: .rang(now))
        #expect(ClockTimers.pick([late, soon])?.id == "soon")
        #expect(ClockTimers.pick([late, rang, soon])?.id == "rang")
        #expect(ClockTimers.pick([]) == nil)
    }

    @Test func aLoneTimerTakesTheIsland() {
        let timer = ClockTimer(id: "a", duration: 60, state: .paused(remaining: 30))
        let m = IslandModel(settings: testPrefs(), media: NowPlaying(), timers: ClockTimers(preview: timer))
        #expect(m.mainTimer == timer && m.state == .assistant && m.ball(.right) == nil)
        m.open()
        #expect(m.state == .expanded)
        m.close()
        m.settings.timerActivity = false
        #expect(m.mainTimer == nil && m.state == .idle)
        #expect(ClockTimer.text(125.2) == "2:06" && ClockTimer.text(3725) == "1:02:05")
    }

    /// Un clic en el temporizador que suena lo silencia: en la gota del costado o en la isla.
    @Test func aClickSilencesTheRingingTimer() {
        let rang = ClockTimer(id: "a", duration: 60, state: .rang(Date()))
        let terminal = AssistantTurn(id: "t", kind: .code, start: Date(), app: "com.apple.Terminal")
        let m = IslandModel(settings: testPrefs(), media: NowPlaying(), timers: ClockTimers(preview: rang), assistants: Assistants(preview: terminal))
        m.settings.hapticFeedback = false
        var silenced = 0
        m.silenceClock = { silenced += 1 }
        let side: BallSide = m.ball(.left) == .timer(rang) ? .left : .right
        #expect(m.ball(side) == .timer(rang))
        m.openBallApp(side)
        #expect(silenced == 1)

        let alone = IslandModel(settings: testPrefs(), media: NowPlaying(), timers: ClockTimers(preview: rang))
        alone.settings.hapticFeedback = false
        alone.silenceClock = { silenced += 1 }
        #expect(alone.mainTimer == rang)
        alone.click()
        #expect(silenced == 2 && !alone.expanded)
    }

    @Test func aClickOnARunningTimerStillOpensTheIsland() {
        let running = ClockTimer(id: "a", duration: 60, state: .paused(remaining: 30))
        let m = IslandModel(settings: testPrefs(), media: NowPlaying(), timers: ClockTimers(preview: running))
        var silenced = 0
        m.silenceClock = { silenced += 1 }
        m.click()
        #expect(silenced == 0 && m.expanded)
    }

    @Test func findsTheStopButtonOfTheClockAlert() {
        #expect(ClockTimers.isStop("Detener") && ClockTimers.isStop("Stop") && ClockTimers.isStop("Parar"))
        #expect(!ClockTimers.isStop("Repetir") && !ClockTimers.isStop("Repeat") && !ClockTimers.isStop(""))
    }
}
