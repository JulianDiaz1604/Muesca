import Foundation
import Testing
@testable import Muesca

@Suite struct AssistantTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func line(_ object: [String: Any], at seconds: TimeInterval) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var object = object
        object["timestamp"] = formatter.string(from: start.addingTimeInterval(seconds))
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private func answer(_ id: String, _ tokens: Int, at seconds: TimeInterval) -> Data {
        line(["type": "assistant", "message": ["id": id, "usage": ["output_tokens": tokens]]], at: seconds)
    }

    private func codex(_ payload: [String: Any], at seconds: TimeInterval) -> Data {
        line(["type": "event_msg", "payload": payload], at: seconds)
    }

    @Test func claudeCountsEachAnswerOnceAndOnlyFromThisTurn() {
        var log = ClaudeLog(start: start)
        #expect(!log.answered)
        log.read(answer("vieja", 900, at: -60))
        log.read(answer("a", 100, at: 1))
        log.read(answer("a", 100, at: 2))
        log.read(answer("b", 30, at: 3))
        log.read(Data("no es json \"output_tokens\"".utf8))
        #expect(log.tokens == 130)
        #expect(!log.interrupted)
        log.read(line(["type": "user", "message": ["content": [["type": "text", "text": "[Request interrupted by user]"]]]], at: 4))
        #expect(log.interrupted)
    }

    @Test func claudeWaitsUntilTheQuestionIsAnswered() {
        var log = ClaudeLog(start: start)
        log.read(line(["type": "assistant", "message": ["id": "a", "usage": ["output_tokens": 9],
                                                        "content": [["type": "tool_use", "id": "q", "name": "AskUserQuestion"]]]], at: 1))
        #expect(log.asks)
        log.read(line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "otra"]]]], at: 2))
        #expect(log.asks)
        log.read(line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "q"]]]], at: 3))
        #expect(!log.asks)
    }

    @Test func theDrawingsKeepTheirSize() {
        for mood in [AssistantIcon.Mood.working, .waiting, .still] {
            for frame in 0..<30 {
                #expect(AssistantIcon.critter(frame: frame, mood: mood).allSatisfy { $0.count == 16 })
                #expect(AssistantIcon.robot(frame: frame, mood: mood).allSatisfy { $0.count == 12 })
            }
        }
    }

    @Test func theBurstStretchesOneRayAtATimeAndTheDotsTakeTurns() {
        var stretched: Set<Int> = []
        for step in 0..<240 {
            let time = Double(step) / 20
            let rays = (0..<12).filter { AssistantIcon.stretch(ray: $0, at: time) > 0.01 }
            #expect(rays.count <= 1)
            stretched.formUnion(rays)
            #expect(abs(AssistantIcon.tilt(at: time)) <= 9)
        }
        #expect(stretched.count == 12)
        // Siempre hay dos o tres puntos, y en una vuelta salen los seis.
        var seen: Set<Int> = []
        for step in 0..<60 {
            let visible = (0..<6).filter { AssistantIcon.dot($0, at: Double(step) / 30 + 0.01) != nil }
            #expect((2...3).contains(visible.count))
            seen.formUnion(visible)
        }
        #expect(seen.count == 6)
    }

    @Test func codexCountsTheTokensOfTheTurn() {
        func count(_ total: Int, at seconds: TimeInterval) -> Data {
            codex(["type": "token_count", "info": ["total_token_usage": ["output_tokens": total]]], at: seconds)
        }
        var log = CodexLog(id: "a")
        log.read(codex(["type": "task_started"], at: 0))
        log.read(count(500, at: 1))
        log.read(codex(["type": "task_complete"], at: 10))
        #expect(log.turn?.tokens == 500)
        #expect(log.turn?.end == start.addingTimeInterval(10))
        log.read(codex(["type": "task_started"], at: 20))
        #expect(log.turn?.isDone == false)
        log.read(count(842, at: 21))
        #expect(log.turn?.tokens == 342)
        log.read(codex(["type": "turn_aborted"], at: 22))
        #expect(log.turn == nil)
    }

    @Test func tailReadsOnlyCompleteNewLines() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("uno\ndo".utf8).write(to: url)
        var tail = LogTail(url: url)
        #expect(tail.lines() == [Data("uno".utf8)])
        let file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
        try file.write(contentsOf: Data("s\ntres\n".utf8))
        #expect(tail.lines() == [Data("dos".utf8), Data("tres".utf8)])
        #expect(tail.lines().isEmpty)
    }

    /// El registro de Grok Build queda abierto y macOS no siempre avisa cuando crece: se lee igual sin avisos.
    @Test func findsAGrokTurnWithoutFileEvents() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let daemon = home.appendingPathComponent(".grok/agent-host-daemon")
        try FileManager.default.createDirectory(at: daemon, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = daemon.appendingPathComponent("daemon.log")
        try Data("2026-12-15T19:58:46.505Z INFO  requestContext.prewarm meta={workspaces: 1}\n".utf8).write(to: file)
        let assistants = Assistants(home: home, watchesFiles: false)
        assistants.configure([.grok])
        try await Task.sleep(for: .milliseconds(300))
        #expect(await MainActor.run { assistants.current } == nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((#"@anysphere/agent-host:turn-routing: Selected Agent Host turn runtime {"conversationId":"c","generationUUID":"g"}"# + "\n").utf8))
        var found = false
        for _ in 0..<40 where !found {
            found = await MainActor.run { assistants.current?.kind == .grok && assistants.current?.isDone == false }
            if !found { try await Task.sleep(for: .milliseconds(100)) }
        }
        try handle.close()
        #expect(found)
    }

    @Test func followsAClaudeSessionFromTheRequestToTheAnswer() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sessions = home.appendingPathComponent(".claude/sessions")
        let project = home.appendingPathComponent(".claude/projects/x")
        for folder in [sessions, project] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: home) }
        func status(_ status: String, at seconds: TimeInterval, waitingFor: String? = nil) throws {
            var object: [String: Any] = ["sessionId": "s", "entrypoint": "claude-desktop-3p", "pid": 1, "status": status,
                                         "statusUpdatedAt": start.addingTimeInterval(seconds).timeIntervalSince1970 * 1000]
            object["waitingFor"] = waitingFor
            try JSONSerialization.data(withJSONObject: object).write(to: sessions.appendingPathComponent("1.json"), options: .atomic)
        }
        func wait(_ condition: @escaping (AssistantTurn?) -> Bool, _ assistants: Assistants) async -> Bool {
            for _ in 0..<60 {
                if await MainActor.run(body: { condition(assistants.current) }) { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return false
        }
        let assistants = Assistants(home: home, doneLinger: 1, alive: { _ in true })
        // Esperar sin haber pedido nada es solo un menu abierto.
        try status("waiting", at: -5, waitingFor: "dialog open")
        assistants.configure([.desktop])
        try await Task.sleep(for: .milliseconds(300))
        #expect(await MainActor.run { assistants.current } == nil)
        try status("busy", at: 0)
        try (answer("a", 120, at: 1) + Data("\n".utf8)).write(to: project.appendingPathComponent("s.jsonl"))
        #expect(await wait({ $0?.tokens == 120 && $0?.isDone == false && $0?.kind == .desktop }, assistants))
        try status("waiting", at: 3, waitingFor: "input needed")
        #expect(await wait({ $0?.waiting == true && $0?.isDone == false }, assistants))
        try status("busy", at: 5)
        #expect(await wait({ $0?.waiting == false }, assistants))
        // La marca se ve un momento y se va sola.
        try status("idle", at: Date().timeIntervalSince(start))
        #expect(await wait({ $0?.isDone == true }, assistants))
        #expect(await wait({ $0 == nil }, assistants))
        assistants.configure([])
    }

    @Test func grokFollowsTheDaemonLog() {
        var log = GrokLog(app: "cursor")
        let id = "39e1aaaa-0000-4000-8000-000000000001"
        let turn = "7b2c0000-0000-4000-8000-000000000002"
        func read(_ text: String) { log.read(Data(text.utf8), now: start.addingTimeInterval(500)) }
        read("2026-12-14T19:59:10.000Z INFO  RunInference attempt opened meta={transportMode: http2}")
        read(#"@anysphere/agent-host:turn-routing: Selected Agent Host turn runtime {"runtime":"managed-local","conversationId":"\#(id)","generationUUID":"\#(turn)","actionCase":"userMessageAction"}"#)
        #expect(log.turns[id]?.isDone == false && log.turns[id]?.kind == .grok && log.turns[id]?.app == "cursor")
        #expect(log.turns[id]?.start == LogDateForTests.parse("2026-12-14T19:59:10.000Z"))
        read("2026-12-14T19:59:12.000Z DEBUG Setting token details for client token ring meta={modelName: cursor-grok-4.5-high, usedTokens: 144996, outputTokens: 68, cacheReadTokens: 0}")
        read("2026-12-14T19:59:14.000Z DEBUG Setting token details for client token ring meta={outputTokens: 32}")
        #expect(log.turns[id]?.tokens == 100)
        // Releer otro turno de la misma conversacion no termina este.
        read("2026-12-14T19:59:15.000Z INFO  Turn terminal blob reads ctx=agent_host.\(id).0000aaaa-0000-4000-8000-000000000009/agent_host.turn meta={component: storage}")
        #expect(log.turns[id]?.isDone == false)
        read("2026-12-14T19:59:20.000Z INFO  Turn terminal blob reads ctx=agent_host.\(id).\(turn)/agent_host.turn meta={component: storage}")
        #expect(log.turns[id]?.end == LogDateForTests.parse("2026-12-14T19:59:20.000Z"))

        // Un turno que quedo abierto se quita cuando el programa dice dos veces seguidas que no corre ninguno
        // y el registro sigue quieto entre las dos.
        read(#"turn-routing: Selected Agent Host turn runtime {"conversationId":"otra","generationUUID":"x"}"#)
        #expect(log.turns["otra"]?.isDone == false)
        log.running(0, at: LogDateForTests.parse("2026-12-14T20:01:00.000Z")!)
        log.running(0, at: LogDateForTests.parse("2026-12-14T20:01:00.000Z")!)
        #expect(log.turns["otra"]?.isDone == false)
        log.running(0, at: LogDateForTests.parse("2026-12-14T20:02:00.000Z")!)
        #expect(log.turns["otra"] == nil && log.turns[id] != nil)
    }

    /// El programa a veces anota que no corre ningun turno con uno en marcha. Si el registro sigue
    /// escribiendo, el turno se mantiene.
    @Test func grokKeepsATurnThatStillWritesToTheLog() {
        var log = GrokLog()
        let id = "39e1aaaa-0000-4000-8000-000000000001"
        func read(_ text: String) { log.read(Data(text.utf8), now: start) }
        read("2026-12-15T19:36:58.713Z INFO  requestContext.prewarm meta={workspaces: 1}")
        read(#"@anysphere/agent-host:turn-routing: Selected Agent Host turn runtime {"conversationId":"\#(id)","generationUUID":"cf19c7f9-0000-4000-8000-000000000006"}"#)
        log.running(0, at: LogDateForTests.parse("2026-12-15T19:37:36.014Z")!)
        #expect(log.turns[id]?.isDone == false)
        read("2026-12-15T19:38:10.000Z DEBUG Setting token details for client token ring meta={outputTokens: 40}")
        log.running(0, at: LogDateForTests.parse("2026-12-15T19:38:36.019Z")!)
        #expect(log.turns[id]?.isDone == false && log.turns[id]?.tokens == 40)
        // Un turno nuevo vuelve a empezar la cuenta.
        log.running(1, at: LogDateForTests.parse("2026-12-15T19:39:36.022Z")!)
        log.running(0, at: LogDateForTests.parse("2026-12-15T19:40:36.000Z")!)
        #expect(log.turns[id]?.isDone == false)
    }

    @Test func grokReadsBothLineFormats() {
        var log = GrokLog()
        let id = "39e1aaaa-0000-4000-8000-000000000001"
        let first = "94e56653-0000-4000-8000-000000000003"
        let second = "c9cae236-0000-4000-8000-000000000004"
        func read(_ text: String) { log.read(Data(text.utf8), now: start) }
        // Con hora: los ids vienen en ctx y en meta sin comillas en las claves.
        read(#"2026-12-14T19:23:34.979Z INFO  Selected Agent Host turn runtime ctx=agent_host.\#(id).\#(first)/agent_host.turn meta={runtime: "managed-local", conversationId: "\#(id)"}"#)
        #expect(log.turns[id]?.isDone == false)
        read(#"2026-12-14T19:23:36.717Z INFO  Turn terminal blob reads ctx=agent_host.\#(id).\#(first)/agent_host.turn meta={component: "storage", sessionId: "\#(id)", turnId: "\#(first)"}"#)
        #expect(log.turns[id]?.end == LogDateForTests.parse("2026-12-14T19:23:36.717Z"))
        // Sin hora: JSON, y el fin no trae ctx.
        read("2026-12-14T20:08:00.273Z INFO  requestContext.prewarm meta={workspaces: 1}")
        read(#"@anysphere/agent-host:turn-routing: Selected Agent Host turn runtime {"runtime":"managed-local","conversationId":"\#(id)","generationUUID":"\#(second)"}"#)
        #expect(log.turns[id]?.isDone == false && log.turns[id]?.start == LogDateForTests.parse("2026-12-14T20:08:00.273Z"))
        read("2026-12-14T20:09:00.000Z INFO  RunInference attempt opened meta={transportMode: \"http2\"}")
        read(#"agent-host:storage: Turn terminal blob reads {"component":"storage","sessionId":"\#(id)","turnId":"\#(second)","count":189}"#)
        #expect(log.turns[id]?.end == LogDateForTests.parse("2026-12-14T20:09:00.000Z"))
    }

    @Test func grokWaitsWhileAskingForPermission() {
        var log = GrokLog()
        let id = "39e1aaaa-0000-4000-8000-000000000001"
        let tool = #"call-b1a405be-be0f-46d9-8113-df4db9142bb4-178\nfc_eade13c2-7"#
        func read(_ text: String) { log.read(Data(text.utf8), now: start) }
        read(#"@anysphere/agent-host:turn-routing: Selected Agent Host turn runtime {"conversationId":"\#(id)","generationUUID":"ee137df6-0000-4000-8000-000000000005"}"#)
        read(#"2026-12-14T20:35:27.025Z INFO  nal.tool_call.start meta={harnessToolName: "Shell", toolCallId: "\#(tool)", toolName: "shell"}"#)
        #expect(log.turns[id]?.waiting == false)
        read(#"2026-12-14T20:35:27.034Z INFO  Smart Mode shell native approval requested meta={toolName: "SHELL", toolId: "\#(tool)", toolCallId: "\#(tool)"}"#)
        read(#"permissions-service: Shell permissions: requesting shell approval {"toolCallId":"\#(tool)","approvalMode":"allowlist","requestedPolicyType":"insecure_none"}"#)
        #expect(log.turns[id]?.waiting == true && log.turns[id]?.isDone == false)
        // Otra herramienta que termina no responde el permiso.
        read(#"2026-12-14T20:35:28.000Z INFO  nal.tool_call.success meta={harnessToolName: "Read", toolCallId: "call-0000\nfc_1"}"#)
        #expect(log.turns[id]?.waiting == true)
        read(#"local-exec:shell-stream: Shell stream: approval gate allowed command {"toolCallId":"\#(tool)","skipApproval":false}"#)
        #expect(log.turns[id]?.waiting == false)

        // Otro pedido, y la respuesta no se anota: al volver a pensar deja de esperar.
        read(#"permissions-service: Shell permissions: requesting shell approval {"toolCallId":"call-2222\nfc_3","approvalMode":"allowlist"}"#)
        read("2026-12-14T20:40:49.000Z DEBUG Setting token details for client token ring meta={outputTokens: 12}")
        #expect(log.turns[id]?.waiting == true)
        read("2026-12-14T20:41:20.000Z INFO  Running step meta={modelName: \"cursor-grok-4.5-high\"}")
        #expect(log.turns[id]?.waiting == false)
    }

    @Test func picksTheOneThatJustFinishedAndThenTheOneThatWorks() {
        let working = AssistantTurn(id: "a", kind: .code, start: start)
        let done = AssistantTurn(id: "b", kind: .codex, start: start.addingTimeInterval(5), end: start.addingTimeInterval(9))
        #expect(AssistantTurn.pick([done, working]) == done)
        #expect(AssistantTurn.pick([working]) == working)
        // El que espera una respuesta va antes que otro que trabaja.
        let waiting = AssistantTurn(id: "c", kind: .desktop, start: start.addingTimeInterval(-60), waiting: true)
        #expect(AssistantTurn.pick([working, waiting]) == waiting)
        #expect(AssistantTurn.pick([]) == nil)
    }

    @Test func writesShortNumbers() {
        #expect([0, 999, 1234, 12_345, 123_456, 2_500_000].map(AssistantTurn.short(tokens:)) == ["0", "999", "1.2k", "12.3k", "123k", "2.5M"])
        #expect([6.2, 82, 3660].map(AssistantTurn.short(seconds:)) == ["6s", "1:22", "1h1m"])
    }

    @Test func hidesTheAssistantOfTheFrontApp() {
        let terminal = AssistantTurn(id: "a", kind: .code, start: start, app: "com.apple.Terminal")
        let desktop = AssistantTurn(id: "b", kind: .desktop, start: start.addingTimeInterval(-9), app: "com.anthropic.claudefordesktop")
        let timer = ClockTimer(id: "a", duration: 60, state: .paused(remaining: 30))
        let m = IslandModel(settings: testPrefs(), media: NowPlaying(), timers: ClockTimers(preview: timer), assistants: Assistants(preview: terminal, desktop))
        #expect(m.assistant == terminal)
        m.settings.hideFrontApp = true
        m.front = "com.apple.Terminal"
        #expect(m.assistant == desktop)
        #expect(m.ball(.left) == .timer(timer))
        m.front = ClockTimers.app
        #expect(m.assistant == terminal && m.ball(.left) == nil)
    }

    @Test func showsASecondAssistantOnAFreeSide() {
        let claude = AssistantTurn(id: "a", kind: .code, start: start)
        let grok = AssistantTurn(id: "b", kind: .grok, start: start.addingTimeInterval(-9))
        let m = IslandModel(settings: testPrefs(), media: NowPlaying(), assistants: Assistants(preview: claude, grok))
        m.settings.assistants = true
        m.settings.activities = true
        #expect(m.assistant == claude)
        #expect(m.ball(.right) == .assistant(grok, icon: .grok, showsWaiting: m.settings.assistantWaiting))
        #expect(m.ball(.left) == nil)
        // Sin varias actividades, solo la de la isla.
        m.settings.activities = false
        #expect(m.ball(.right) == nil)
    }

    @Test func claudeKeepsTheRightSideNextToTheMusic() {
        let media = NowPlaying()
        media.track = Track(app: "Music", title: "S", artist: "A", duration: 10, position: 0,
                            playing: true, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        let claude = AssistantTurn(id: "a", kind: .code, start: start)
        // Grok Build empieza despues, y Claude sigue a la derecha.
        let grok = AssistantTurn(id: "b", kind: .grok, start: start.addingTimeInterval(30))
        let m = IslandModel(settings: testPrefs(), media: media, assistants: Assistants(preview: claude, grok))
        m.settings.assistants = true
        m.settings.activities = true
        m.settings.activityOrder = ActivityOrder([.music, .assistant, .timer])
        #expect(m.main == .music)
        #expect(m.ball(.right) == .assistant(claude, icon: m.settings.icon(.code), showsWaiting: m.settings.assistantWaiting))
        #expect(m.ball(.left) == .assistant(grok, icon: .grok, showsWaiting: m.settings.assistantWaiting))
        // Sin Claude, Grok Build toma la derecha.
        let alone = IslandModel(settings: m.settings, media: media, assistants: Assistants(preview: grok))
        #expect(alone.ball(.right) == .assistant(grok, icon: .grok, showsWaiting: m.settings.assistantWaiting))
        #expect(alone.ball(.left) == nil)
    }

    /// Nada se ve dos veces entre la isla y los circulos, con cualquier mezcla de actividades.
    @Test func neverShowsTheSameThingTwice() {
        let all = [AssistantTurn(id: "c", kind: .code, start: start),
                   AssistantTurn(id: "d", kind: .desktop, start: start.addingTimeInterval(9)),
                   AssistantTurn(id: "g", kind: .grok, start: start.addingTimeInterval(5), waiting: true),
                   AssistantTurn(id: "x", kind: .codex, start: start.addingTimeInterval(-5))]
        let orders: [[ActivityKind]] = [[.assistant, .music, .timer], [.music, .assistant, .timer], [.music, .timer, .assistant], [.timer, .assistant, .music]]
        func key(_ item: BallItem?) -> String? {
            switch item {
            case .music: return "music"
            case .timer: return "timer"
            case .output: return "output"
            case .notice: return "notice"
            case .shelf: return "shelf"
            case .meeting: return "meeting"
            case .assistant(let turn, _, _): return "turn " + (turn.kind.isClaude ? "claude" : turn.id)
            case nil: return nil
            }
        }
        var checked = 0
        for count in 1...4 { for music in [false, true] { for timing in [false, true] { for notice in [false, true] { for output in [false, true] { for order in orders {
            let media = NowPlaying()
            if music {
                media.track = Track(app: "Music", title: "S", artist: "A", duration: 10, position: 0,
                                    playing: true, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
            }
            let turns = Array(all.prefix(count))
            let timers = timing ? ClockTimers(preview: ClockTimer(id: "t", duration: 60, state: .paused(remaining: 30))) : ClockTimers()
            let m = IslandModel(settings: testPrefs(), media: media, timers: timers, assistants: count == 1 ? Assistants(preview: turns[0])
                                    : count == 2 ? Assistants(preview: turns[0], turns[1])
                                    : count == 3 ? Assistants(preview: turns[0], turns[1], turns[2]) : Assistants(preview: turns[0], turns[1], turns[2], turns[3]))
            m.settings.assistants = true
            m.settings.activities = true
            m.settings.notices = true
            m.settings.timerActivity = true
            m.settings.musicActivity = true
            m.settings.outputActivity = true
            m.settings.activityOrder = ActivityOrder(order)
            if notice { m.notices.arrived(Notice(id: "n", app: "net.whatsapp.WhatsApp")) }
            if output { _ = m.showOutput("headphones", for: 60) }
            var seen: [String] = []
            switch m.main {
            case .music: seen.append("music")
            case .timer: seen.append("timer")
            // Dos sesiones de Claude cuentan como el mismo agente.
            case .assistant: seen.append("turn " + (m.assistant.map { $0.kind.isClaude ? "claude" : $0.id } ?? "?"))
            case nil: break
            }
            seen += [key(m.ball(.left)), key(m.ball(.right))].compactMap { $0 }
            #expect(Set(seen).count == seen.count, "\(seen) con \(count) asistentes, musica \(music), temporizador \(timing), aviso \(notice), salida \(output), orden \(order)")
            // Con lugar libre, se ven todos los asistentes.
            if !notice, !output, !music, !timing, count == 3 { #expect(seen.filter { $0.hasPrefix("turn") }.count == 2) }
            checked += 1
        } } } } } }
        #expect(checked == 4 * 2 * 2 * 2 * 2 * orders.count)
    }

    @Test func readsTheQuestion() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var log = ClaudeLog(start: start)
        let ask: [String: Any] = ["type": "assistant", "timestamp": "1970-01-12T13:46:41.000Z",
            "message": ["id": "m", "usage": ["output_tokens": 3], "content": [["type": "tool_use", "id": "q", "name": "AskUserQuestion",
                "input": ["questions": [["question": "¿Qué color?", "options": [["label": "Rojo"], ["label": "Azul"]]]]]]]]]
        log.read(try JSONSerialization.data(withJSONObject: ask))
        #expect(log.question == AssistantQuestion(text: "¿Qué color?", options: ["Rojo", "Azul"]))
        let answer: [String: Any] = ["type": "user", "timestamp": "1970-01-12T13:46:42.000Z",
            "message": ["content": [["type": "tool_result", "tool_use_id": "q"]]]]
        log.read(try JSONSerialization.data(withJSONObject: answer))
        #expect(log.question == nil && !log.asks)

        var turn = AssistantTurn(id: "a", kind: .code, start: start)
        turn.waiting = true
        turn.question = AssistantQuestion(text: "¿Qué color?", options: ["Rojo", "Azul"])
        let m = IslandModel(settings: testPrefs(), media: NowPlaying(), assistants: Assistants(preview: turn))
        m.settings.hapticFeedback = false
        m.click()
        #expect(m.expanded && m.visiblePage == .question)
        #expect(m.size(.expanded).height > QuestionLayout.height(nil))
        m.close()
        m.openBallApp(.right)
        #expect(!m.expanded)
    }

    @Test func ordersTheActivities() {
        let order = ActivityOrder.standard
        #expect(ActivityOrder(text: "timer,bogus,timer") == ActivityOrder([.timer, .assistant, .music]))
        #expect(ActivityOrder(text: order.text) == order)
        let all: Set<ActivityKind> = [.assistant, .music, .timer]
        #expect(order.places(all) == (.assistant, .music, .timer))
        // Sin el asistente, la siguiente entra en la isla y la otra guarda su lado.
        #expect(order.places([.music, .timer]) == (.music, nil, .timer))
        // Hacia la derecha: la de la isla va a ese lado y entra la que estaba ahi.
        #expect(order.moving(toward: .right, all)!.places(all) == (.music, .assistant, .timer))
        #expect(order.moving(toward: .left, all)!.places(all) == (.timer, .music, .assistant))
        // Si ese lado esta libre, entra la del otro lado.
        let two: Set<ActivityKind> = [.music, .timer]
        #expect(order.moving(toward: .right, two)!.places(two) == (.timer, .music, nil))
        #expect(order.moving(toward: .right, [.music]) == nil)
        #expect(order.first(.timer).kinds == [.timer, .music, .assistant])
    }

    @Test func swipingMovesTheActivity() {
        let media = NowPlaying()
        media.track = Track(app: "Music", title: "a", artist: "b", duration: 9, position: 0, playing: true,
                            shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        let turn = AssistantTurn(id: "a", kind: .code, start: start)
        let timer = ClockTimer(id: "t", duration: 60, state: .paused(remaining: 30))
        let m = IslandModel(settings: testPrefs(), media: media, timers: ClockTimers(preview: timer), assistants: Assistants(preview: turn))
        m.settings.hapticFeedback = false
        #expect(m.state == .assistant && m.ball(.right) == .music && m.ball(.left) == .timer(timer))
        m.perform(.right)
        #expect(m.main == .music && m.state == .compact && m.ball(.right) == .assistant(turn, icon: .critter, showsWaiting: true))
        #expect(m.showOutput("airpodspro", for: 4) && m.ball(.left) == .output(symbol: "airpodspro"))
        m.perform(.left)
        #expect(m.mainTimer == timer && m.state == .assistant && m.ball(.right) == .assistant(turn, icon: .critter, showsWaiting: true))
        // Deslizar desde el circulo hacia la isla la trae; hacia afuera no hace nada.
        m.pull(.right, .right)
        #expect(m.mainTimer == timer)
        m.pull(.right, .left)
        #expect(m.assistant == turn && m.ball(.right) == .timer(timer))
        m.perform(.left)
        // Deslizar ya no cambia de cancion, y con una sola actividad no hace nada.
        m.settings.assistants = false
        m.settings.timerActivity = false
        m.perform(.left)
        #expect(m.main == .music && m.media.track?.title == "a")
    }

    @Test func findsTheParentProcess() {
        #expect(FrontApp.parent(of: getpid()) == getppid())
    }

    @Test func musicAndTimerMoveAsideForTheAssistant() {
        let timer = ClockTimer(id: "a", duration: 60, state: .paused(remaining: 30))
        let media = NowPlaying()
        media.track = Track(app: "Music", title: "a", artist: "b", duration: 9, position: 0, playing: true,
                            shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        let turn = AssistantTurn(id: "a", kind: .code, start: start, end: start.addingTimeInterval(9))
        let m = IslandModel(settings: testPrefs(), media: media, timers: ClockTimers(preview: timer), assistants: Assistants(preview: turn))
        #expect(m.ball(.left) == .timer(timer))
        #expect(m.ball(.right) == .music)
        // El aviso de los audifonos anteriores no se queda junto al nuevo.
        m.hud = HUD(symbol: "airpodsmax", listening: .off)
        #expect(m.showOutput("airpodspro", for: 4))
        #expect(m.hud == nil)
        #expect(m.ball(.left) == .output(symbol: "airpodspro"))
        m.settings.assistants = false
        #expect(m.ball(.left) == .timer(timer))
        #expect(m.ball(.right) == nil)
        #expect(!m.showOutput("airpodspro", for: 4))
    }
}

private enum LogDateForTests {
    static func parse(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

@Suite struct OutputBallTests {
    /// Con un asistente a la vista, el cambio de salida va al costado: ahi tambien giran los audifonos en 3D.
    @Test func turnsTheHeadphonesWhenThe3DIconIsOn() {
        #expect(ActivityBall.spinning("airpodspro", headphones3D: true) == .proBuds)
        #expect(ActivityBall.spinning("airpodspro", headphones3D: false) == nil)
        #expect(ActivityBall.spinning("hifispeaker.fill", headphones3D: true) == nil)
    }
}
