import AppKit
import AVFoundation
import SwiftUI
import Testing
@testable import Muesca

private let base = Date(timeIntervalSince1970: 1_790_000_000)
private let utc = TimeZone(identifier: "UTC")!

private func moment(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

private func line(_ speaker: Speaker, _ start: Double, _ end: Double, _ text: String) -> SpokenLine {
    SpokenLine(speaker: speaker, start: moment(start), end: moment(end), text: text)
}

private func chunk(_ time: Double, _ value: Float = 0.5, seconds: Double = 0.1, rate: Double = 1000) -> AudioChunk {
    AudioChunk(samples: [Float](repeating: value, count: Int(seconds * rate)), rate: rate, date: moment(time))
}

private func temporary(_ name: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

private func permissions(_ url: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
}

@MainActor private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return condition()
}

// MARK: Dobles

private final class FakeStream: SpeechStream {
    var fed: [AudioChunk] = []
    var heard: (SpeechResult) -> Void
    var failed: () -> Void
    var isCancelled = false
    /// Lo que reconoce recien al terminar.
    var late: SpeechResult?

    init(heard: @escaping (SpeechResult) -> Void, failed: @escaping () -> Void) {
        self.heard = heard
        self.failed = failed
    }

    func feed(_ chunk: AudioChunk) { fed.append(chunk) }
    func finish() async { if let late = late { heard(late) } }
    func cancel() { isCancelled = true }

    var hasSound: Bool { fed.contains { !$0.isSilent } }
}

private final class FakeEngine: SpeechEngine {
    var supported = ["es-MX", "en-US"]
    var state = SpeechReadiness.ready
    var downloads = 0
    var downloadFails = false
    var streams: [FakeStream] = []

    func languages() async -> [String] { supported }
    func resolve(_ choice: String) async -> String? { choice.isEmpty ? supported.first : supported.contains(choice) ? choice : nil }
    func readiness(_ language: String) async -> SpeechReadiness { state }
    func download(_ language: String, progress: @escaping (Double) -> Void) async throws {
        downloads += 1
        if downloadFails { throw CocoaError(.fileNoSuchFile) }
        state = .ready
    }
    func open(_ language: String, heard: @escaping (SpeechResult) -> Void, failed: @escaping () -> Void) async throws -> SpeechStream {
        let stream = FakeStream(heard: heard, failed: failed)
        streams.append(stream)
        return stream
    }
}

private final class FakeAudio: CallAudio {
    var onChunk: ((Speaker, AudioChunk) -> Void)?
    var onProblem: ((String) -> Void)?
    var allowed = true
    var problem: String?
    var asked = 0
    var starts = 0
    var isOn = false

    func permission() async -> Bool {
        asked += 1
        return allowed
    }
    func start(_ source: CallSource) -> String? {
        starts += 1
        isOn = problem == nil
        return problem
    }
    func stop() { isOn = false }
}

@MainActor private final class Rig {
    let engine = FakeEngine()
    let audio = FakeAudio()
    let store: TranscriptStore
    var now = base
    var saved: [URL] = []
    var problems: [String] = []
    var logs: [String] = []
    private(set) var transcriber: Transcriber!

    init() throws {
        store = TranscriptStore(folder: try temporary("transcripts").appendingPathComponent("Transcripts"))
        transcriber = Transcriber(engine: engine, audio: audio, store: store, clock: { [unowned self] in self.now }, log: { [unowned self] in self.logs.append($0) })
        transcriber.enabled = true
        transcriber.onSaved = { [unowned self] in self.saved.append($0) }
        transcriber.onProblem = { [unowned self] in self.problems.append($0) }
        transcriber.follow(call())
    }

    func call(_ started: Double = 0) -> Call {
        Call(source: .browser("com.google.Chrome"), app: "com.google.Chrome", name: "Meet", service: "Meet", caller: "Ana Pérez", stage: .active, started: moment(started))
    }

    func run() async {
        transcriber.press()
        if transcriber.state == .reminding { transcriber.accept() }
        _ = await eventually { self.transcriber.isRunning }
    }

    var mine: FakeStream { engine.streams[engine.streams.count - 2] }
    var theirs: FakeStream { engine.streams[engine.streams.count - 1] }

    /// Sonido de los dos lados, ya entregado al reconocedor.
    func sound(_ seconds: Int = 10) {
        for i in 0..<seconds * 10 {
            now = moment(Double(i) / 10)
            audio.onChunk?(.others, chunk(Double(i) / 10))
            audio.onChunk?(.me, chunk(Double(i) / 10))
        }
    }

    func text() throws -> String { try String(contentsOf: try #require(store.all.last), encoding: .utf8) }
    func ended() async -> Bool { await eventually { [.running, .finishing].contains(self.transcriber.state) == false } }
}

// MARK: Texto

@Suite struct TranscriptLogTests {
    @Test func ordersByWhenItWasSaid() {
        var log = TranscriptLog()
        log.add(line(.others, 5, 9, "segundo"), isFinal: true)
        log.add(line(.me, 1, 6, "primero"), isFinal: true)
        log.add(line(.me, 7, 8, "  tercero\n si "), isFinal: true)
        #expect(log.lines.map(\.text) == ["primero", "segundo", "tercero si"])
        #expect(log.lines.map(\.speaker) == [.me, .others, .me])
    }

    @Test func partialsAreReplacedAndOnlyCountAtTheEnd() {
        var log = TranscriptLog()
        let r1 = log.add(line(.me, 0, 1, "ho"), isFinal: false)
        #expect(!r1)
        let r2 = log.add(line(.others, 0, 1, "bue"), isFinal: false)
        #expect(!r2)
        #expect(log.isEmpty)
        let r3 = log.add(line(.me, 0, 1, "hola"), isFinal: true)
        #expect(r3)
        #expect(log.lines.map(\.text) == ["hola"] && log.partial[.me] == nil)
        log.closePartials()
        #expect(log.lines.map(\.text) == ["hola", "bue"] && log.partial.isEmpty)
        let r4 = log.add(line(.me, 3, 4, "  "), isFinal: true)
        #expect(!r4)
    }

    @Test func whatTheMicrophoneHearsFromTheSpeakersIsNotYours() {
        var log = TranscriptLog()
        log.add(line(.others, 1, 4, "Revisemos el presupuesto de la semana."), isFinal: true)
        log.add(line(.me, 1.2, 4.3, "revisemos el presupuesto de la semana"), isFinal: true)
        log.add(line(.others, 5, 6, "Sí"), isFinal: true)
        log.add(line(.me, 5, 6, "Sí"), isFinal: true)
        log.add(line(.me, 60, 63, "Revisemos el presupuesto de la semana"), isFinal: true)
        #expect(log.spoken.map(\.speaker) == [.others, .others, .me, .me])
    }

    @Test func theClockFollowsCuts() {
        var clock = AudioClock()
        #expect(clock.date(0) == nil)
        clock.add(1, at: moment(0))
        clock.add(1, at: moment(1.2))
        #expect(clock.date(1.5) == moment(1.5))
        #expect(clock.isGap(moment(30)))
        clock.add(1, at: moment(30))
        #expect(clock.date(1.5) == moment(1.5) && clock.date(2.5) == moment(30.5))
    }

    @Test func mutingErasesWhatWasStillHeld() {
        var gate = MicGate()
        let first = (0...2).flatMap { gate.pass(chunk(Double($0), seconds: 1), muted: false) }
        #expect(first.isEmpty)
        let next = gate.pass(chunk(3, seconds: 1), muted: false)
        #expect(next == [chunk(0, seconds: 1)])
        // Se supo que esta silenciado: lo del rato anterior tampoco pasa.
        let after = gate.pass(chunk(4, seconds: 1), muted: true) + (5...9).flatMap { gate.pass(chunk(Double($0), seconds: 1), muted: false) }
        #expect(after.map(\.isSilent) == [true, true, true, true, false, false])
    }
}

@Suite struct TranscriptTextTests {
    private let lines = [line(.me, 5, 6, "Hola a *todos* <b>"), line(.others, 7, 8, "Buenas")]

    @Test func writesServiceDateTimesAndSpeakers() {
        let text = TranscriptText.markdown(lines, service: "Meet", started: base, ended: moment(600), zone: utc)
        #expect(text.hasPrefix("# Transcripción de Meet\n"))
        #expect(text.contains("- Fecha: 21 de septiembre de 2026\n- Hora: 14:13 a 14:23\n"))
        #expect(text.contains("**14:13:25 · Tú:** Hola a \\*todos\\* \\<b\\>\n"))
        #expect(text.contains("**14:13:27 · Los demás:** Buenas\n"))
    }

    @Test func plainTextHasNoMarks() {
        let text = TranscriptText.plain(TranscriptText.markdown(lines, service: "Meet", started: base, ended: moment(600), zone: utc))
        #expect(text.hasPrefix("Transcripción de Meet\n"))
        #expect(text.contains("14:13:25 · Tú: Hola a *todos* <b>\n"))
    }

    @Test func namesTheFileWithoutPeopleNorPaths() {
        #expect(TranscriptText.fileName("Meet", base, zone: utc) == "Transcripción Meet 2026-09-21 14.13")
        #expect(!TranscriptText.fileName("../a/b:c", base, zone: utc).contains { "/:".contains($0) })
    }

    @Test func notesReceiveDataAndNeverCode() throws {
        let bad = "\" & (do shell script \"echo mal\") & \"\nend tell <script>x</script> \\ ¿ñ?"
        let note = TranscriptText.note("# Título \"raro\"\n\n\(TranscriptText.escape(bad))")
        #expect(note.title == "Título \"raro\"")
        #expect(note.body.contains("&lt;script&gt;x&lt;/script&gt;") && !note.body.contains("<script>"))
        // El mismo envio, con un script que devuelve lo que recibe en lugar de llamar a Notas.
        let echo = "on run argv\nset b to read (POSIX file (item 2 of argv)) as «class utf8»\nreturn (item 1 of argv) & \"|\" & b\nend run"
        var answer = ""
        #expect(TranscriptExport.run(echo, title: note.title, body: note.body) { answer = $0 } == .saved)
        #expect(answer == "\(note.title)|\(note.body)\n")
        #expect(TranscriptExport.script.contains("item 1 of argv") && !TranscriptExport.script.contains("do shell"))
    }

    @Test func aRefusalIsNotAFailure() {
        #expect(TranscriptExport.result("execution error: Not authorized to send Apple events to Notes. (-1743)") == .denied)
        #expect(TranscriptExport.result("execution error (-1728)") == .failed)
        #expect(TranscriptExport.run("error \"x\" number -1743", title: "", body: "") == .denied)
    }

    @Test func exportsBothFormatsAndKeepsTheOriginal() throws {
        let folder = try temporary("export"), store = TranscriptStore(folder: folder.appendingPathComponent("Transcripts"))
        let source = store.place("Transcripción Meet")
        try store.write("# Uno\n\n**10:00 · Tú:** a\\*b\n", to: source)
        for (format, expected) in [(TranscriptExport.Format.markdown, "# Uno\n\n**10:00 · Tú:** a\\*b\n"), (.text, "Uno\n\n10:00 · Tú: a*b\n")] {
            let target = folder.appendingPathComponent("salida-\(format.rawValue)")
            try TranscriptExport.write(source, to: target, as: format)
            #expect(try String(contentsOf: target, encoding: .utf8) == expected)
        }
        #expect(exists(source))
    }
}

// MARK: Archivos

@Suite struct TranscriptStoreTests {
    private final class Clock { var now = Date() }

    private func make() throws -> (root: URL, store: TranscriptStore, clock: Clock) {
        let root = try temporary("store"), clock = Clock()
        return (root, TranscriptStore(folder: root.appendingPathComponent("Transcripts"), clock: { clock.now }), clock)
    }

    @Test func onlyTheOwnerCanRead() throws {
        let (_, store, _) = try make()
        let url = store.place("Transcripción Meet")
        try store.write("uno", to: url)
        try store.write("dos", to: url)
        #expect(try permissions(url) == 0o600 && permissions(store.folder) == 0o700)
        #expect(try String(contentsOf: url, encoding: .utf8) == "dos")
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.folder.path).count == 1)
        #expect(store.place("Transcripción Meet").lastPathComponent == "Transcripción Meet 2.md")
    }

    @Test func expiresOnlyItsOwnFiles() throws {
        let (root, store, clock) = try make()
        let old = store.place("Transcripción A")
        try store.write("a", to: old)
        let renamed = store.folder.appendingPathComponent("otro nombre.txt")
        try store.write("b", to: store.place("Transcripción B"))
        try FileManager.default.moveItem(at: store.folder.appendingPathComponent("Transcripción B.md"), to: renamed)
        let foreign = store.folder.appendingPathComponent("ajeno.md"), outside = root.appendingPathComponent("Transcripción fuera.md")
        try Data("x".utf8).write(to: foreign)
        try Data("x".utf8).write(to: outside)
        let link = store.folder.appendingPathComponent("Transcripción enlace.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let draft = store.folder.appendingPathComponent(".\(UUID().uuidString)")
        try Data("x".utf8).write(to: draft)

        clock.now = Date().addingTimeInterval(6.9 * 86_400)
        #expect(store.expire(days: 7).isEmpty && store.daysLeft(old, days: 7) == 1)
        #expect(!exists(draft))
        clock.now = Date().addingTimeInterval(400 * 86_400)
        #expect(store.expire(days: 0).isEmpty && store.expiry(old, days: 0) == nil)
        #expect(store.expire(days: 30).count == 2)
        #expect(!exists(old) && !exists(renamed))
        #expect(exists(foreign) && exists(outside) && exists(link))
        #expect(!store.delete(outside) && !store.delete(link) && !store.delete(foreign))
    }

    @Test func aLinkedFolderIsNeverTouched() throws {
        let (root, store, clock) = try make()
        let real = root.appendingPathComponent("documentos")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let mine = real.appendingPathComponent("Transcripción mia.md")
        try Data("x".utf8).write(to: mine)
        try FileManager.default.createSymbolicLink(at: store.folder, withDestinationURL: real)
        clock.now = Date().addingTimeInterval(400 * 86_400)
        #expect(store.all.isEmpty && store.expire(days: 1).isEmpty && exists(mine))
        #expect(throws: (any Error).self) { try store.write("x", to: store.place("Transcripción B")) }
    }
}

@Suite(.serialized) struct TranscriptShelfTests {
    private func make() throws -> (shelf: FileShelf, store: TranscriptStore, transcript: URL, file: URL, model: IslandModel) {
        let root = try temporary("shelf")
        let store = TranscriptStore(folder: root.appendingPathComponent("Transcripts"))
        let transcript = store.place("Transcripción Meet"), file = root.appendingPathComponent("nota.txt")
        try store.write("hola", to: transcript)
        try Data("x".utf8).write(to: file)
        let shelf = FileShelf(folder: root.appendingPathComponent("received"), transcripts: store)
        shelf.add([transcript, file])
        let model = IslandModel(settings: testPrefs(), media: NowPlaying(), shelf: shelf)
        model.settings.hapticFeedback = false
        return (shelf, store, transcript, file, model)
    }

    @Test func removingATranscriptAsksAndDeletes() throws {
        let (shelf, _, transcript, file, model) = try make()
        let id = shelf.items[0].id
        #expect(shelf.isTranscript(id) && !shelf.isTranscript(shelf.items[1].id))
        model.removeFiles([id])
        #expect(model.removing == [id] && shelf.items.count == 2 && exists(transcript))
        model.confirmRemoval(false)
        #expect(model.removing.isEmpty && shelf.items.count == 2 && exists(transcript))
        model.removeFiles([id])
        model.confirmRemoval(true)
        #expect(shelf.items.count == 1 && !exists(transcript) && exists(file))
    }

    @Test func otherFilesLeaveWithoutAskingAndStayOnDisk() throws {
        let (shelf, _, transcript, file, model) = try make()
        model.removeFiles([shelf.items[1].id])
        #expect(model.removing.isEmpty && shelf.items.count == 1 && exists(file) && exists(transcript))
    }

    @Test func emptyingAsksWhenThereIsATranscript() throws {
        let (shelf, _, transcript, file, model) = try make()
        model.removeFiles(shelf.items.map(\.id))
        #expect(shelf.items.count == 2)
        model.close()
        #expect(model.removing.isEmpty)
        model.removeFiles(shelf.items.map(\.id))
        model.confirmRemoval(true)
        #expect(shelf.isEmpty && !exists(transcript) && exists(file))
    }

    @Test func draggingOutCopiesATranscript() throws {
        let (shelf, _, _, _, model) = try make()
        let view = ShelfMouseView(shelf: shelf, strip: model.strip, model: model)
        let session = NSDraggingSession()
        model.strip.dragged = shelf.items[0].id
        #expect(view.draggingSession(session, sourceOperationMaskFor: .outsideApplication) == .copy)
        #expect(view.draggingSession(session, sourceOperationMaskFor: .withinApplication).contains(.generic))
        view.draggingSession(session, endedAt: .zero, operation: .copy)
        #expect(shelf.items.count == 2)
        model.strip.dragged = shelf.items[1].id
        #expect(view.draggingSession(session, sourceOperationMaskFor: .outsideApplication) == [.copy, .move, .link, .generic])
        view.draggingSession(session, endedAt: .zero, operation: .copy)
        #expect(shelf.items.count == 1)
    }

    @Test func expiredOnesLeaveTheShelfAndLostOnesComeBack() throws {
        let (_, store, transcript, file, _) = try make()
        var now = Date()
        let aged = TranscriptStore(folder: store.folder, clock: { now })
        let shelf = FileShelf(folder: store.folder, transcripts: aged)
        shelf.add([file])
        shelf.adoptTranscripts()
        shelf.adoptTranscripts()
        #expect(shelf.items.count == 2 && shelf.daysLeft(shelf.items[1], days: 7) == 7 && shelf.daysLeft(shelf.items[0], days: 7) == nil)
        now = now.addingTimeInterval(8 * 86_400)
        shelf.expireTranscripts(days: 0)
        #expect(shelf.items.count == 2)
        shelf.expireTranscripts(days: 7)
        #expect(shelf.items.map(\.name) == ["nota.txt"] && !exists(transcript) && exists(file))
    }
}

// MARK: La transcripcion

@MainActor @Suite(.serialized) struct TranscriberTests {
    @Test func startsOnlyByHandAndRemindsOncePerCall() async throws {
        let rig = try Rig(), t = rig.transcriber!
        #expect(t.state == .off && rig.audio.asked == 0)
        t.press()
        #expect(t.state == .reminding && rig.audio.asked == 0 && rig.engine.streams.isEmpty)
        t.cancel()
        #expect(t.state == .off)
        await rig.run()
        #expect(t.isRunning && rig.audio.isOn)
        t.stop()
        #expect(await rig.ended())
        t.cancel()
        // En la misma llamada ya se recordo.
        t.press()
        #expect(t.state == .preparing)
        #expect(await eventually { t.isRunning })
        // Otra llamada empieza apagada, y vuelve a recordar.
        t.follow(rig.call(100))
        #expect(await rig.ended())
        #expect(!rig.audio.isOn && t.state == .off)
        t.press()
        #expect(t.state == .reminding)
    }

    @Test func labelsOrdersAndSavesWithoutNames() async throws {
        let rig = try Rig()
        await rig.run()
        rig.sound()
        rig.theirs.heard(SpeechResult(start: 4, end: 5, text: "Buenas tardes", isFinal: true))
        rig.mine.heard(SpeechResult(start: 1, end: 2, text: "Hola", isFinal: true))
        rig.mine.heard(SpeechResult(start: 5, end: 6, text: "Empec", isFinal: false))
        // Ya esta en el disco, sin esperar al final.
        var text = try rig.text()
        #expect(try #require(text.range(of: "Tú:** Hola")).lowerBound < #require(text.range(of: "Los demás:** Buenas tardes")).lowerBound)
        #expect(!text.contains("Empec") && !text.contains("Ana") && text.contains("Meet"))
        #expect(rig.saved.isEmpty)
        rig.mine.late = SpeechResult(start: 5, end: 6, text: "Empecemos", isFinal: true)
        rig.transcriber.press()
        #expect(await rig.ended())
        text = try rig.text()
        #expect(text.contains("Empecemos") && rig.saved.count == 1 && rig.transcriber.state == .off)
        #expect(try permissions(rig.saved[0]) == 0o600)
        #expect(rig.logs.allSatisfy { log in !["Hola", "Buenas", "Empec", "Meet", "Ana"].contains { log.contains($0) } })
    }

    @Test func nothingFromAMutedMicrophoneIsRecognized() async throws {
        let rig = try Rig(), t = rig.transcriber!
        await rig.run()
        t.mute(app: true, system: false)
        rig.sound()
        #expect(rig.theirs.hasSound && !rig.mine.hasSound && !rig.mine.fed.isEmpty)
        // Si el boton de la app deja de verse, vale lo ultimo que mostro.
        t.mute(app: nil, system: false)
        #expect(t.micMuted)
        t.mute(app: false, system: true)
        rig.sound()
        #expect(!rig.mine.hasSound)
        t.mute(app: false, system: false)
        rig.sound()
        #expect(rig.mine.hasSound)
    }

    @Test func leavesNoFileWithoutText() async throws {
        let rig = try Rig()
        await rig.run()
        rig.sound(2)
        rig.transcriber.stop()
        #expect(await rig.ended())
        #expect(rig.saved.isEmpty && !exists(rig.store.folder) && rig.transcriber.state == .failed(Transcriber.nothing))
    }

    @Test(arguments: ["call", "setting", "problem", "recognizer", "quit"])
    func everyEndKeepsTheText(_ reason: String) async throws {
        let rig = try Rig(), t = rig.transcriber!
        await rig.run()
        rig.sound()
        rig.theirs.heard(SpeechResult(start: 1, end: 2, text: "Nos vemos", isFinal: false))
        let stream = rig.theirs
        switch reason {
        case "call": t.follow(nil)
        case "setting": t.enabled = false
        case "problem": rig.audio.onProblem?("sin permiso")
        case "recognizer": stream.failed()
        default: t.quit()
        }
        #expect(await rig.ended())
        #expect(!rig.audio.isOn && rig.saved.count == 1 && stream.isCancelled)
        #expect(try rig.text().contains("Nos vemos"))
        if reason == "problem" { #expect(t.state == .failed("sin permiso")) }
        // Lo que llega despues ya no cuenta.
        stream.heard(SpeechResult(start: 3, end: 4, text: "tarde", isFinal: true))
        #expect(try !rig.text().contains("tarde"))
    }

    @Test func saysWhyItCannotStart() async throws {
        let rig = try Rig(), t = rig.transcriber!
        func attempt() async -> String? {
            t.press()
            if t.state == .reminding { t.accept() }
            _ = await eventually { t.state != .preparing }
            guard case .failed(let message) = t.state else { return nil }
            t.cancel()
            return message
        }
        t.hasShelf = false
        #expect(await attempt() == Transcriber.needsShelf)
        t.hasShelf = true
        t.choice = "xx-XX"
        #expect(await attempt()?.contains("No hay reconocimiento") == true)
        t.choice = ""
        rig.engine.state = .unsupported
        #expect(await attempt()?.contains("sin conexión") == true)
        rig.engine.state = .ready
        rig.audio.allowed = false
        #expect(await attempt() == SystemCallAudio.denied)
        rig.audio.allowed = true
        #expect(rig.audio.starts == 0)
        rig.audio.problem = SystemCallAudio.deafOthers
        #expect(await attempt() == SystemCallAudio.deafOthers)
        #expect(rig.engine.streams.allSatisfy(\.isCancelled) && !rig.audio.isOn)
    }

    @Test func aMissingLanguageLeadsToSettings() async throws {
        let rig = try Rig(), t = rig.transcriber!
        var opened = 0
        t.onSettings = { opened += 1 }
        rig.engine.state = .needsModel
        t.press()
        t.accept()
        #expect(await eventually { t.state == .needsModel })
        t.accept()
        #expect(t.state == .off && opened == 1 && rig.engine.downloads == 0 && rig.audio.starts == 0)
        rig.engine.state = .ready
        t.press()
        #expect(await eventually { t.isRunning })
    }

    /// Tres segundos bastan: lo retenido por el silencio de la app tambien se transcribe al detener.
    @Test func stoppingByHandKeepsTheLastWords() async throws {
        let rig = try Rig(), t = rig.transcriber!
        t.reread = { $0() }
        await rig.run()
        rig.sound(3)
        #expect(!rig.mine.hasSound)
        let mine = rig.mine
        t.stop()
        #expect(await rig.ended())
        #expect(mine.hasSound)
    }

    @Test(arguments: ["muted", "silent", "call", "setting"])
    func theLastWordsAreDroppedWhenInDoubt(_ reason: String) async throws {
        let rig = try Rig(), t = rig.transcriber!
        t.reread = { done in
            switch reason {
            // Se silencio justo antes de detenerla.
            case "muted":
                t.mute(app: true, system: false)
                done()
            case "silent": break
            default: done()
            }
        }
        await rig.run()
        rig.sound(3)
        let mine = rig.mine
        switch reason {
        case "call": t.follow(nil)
        case "setting": t.enabled = false
        default: t.stop()
        }
        #expect(await rig.ended())
        #expect(!mine.hasSound)
    }

    @Test func saysWhenNothingWasSaved() async throws {
        let rig = try Rig()
        await rig.run()
        rig.transcriber.stop()
        #expect(await rig.ended())
        #expect(rig.problems == [Transcriber.nothing])
    }

    @Test func choosingALanguageDownloadsIt() async throws {
        let engine = FakeEngine(), model = SpeechModel(engine: engine)
        engine.state = .needsModel
        model.check("es-MX")
        #expect(await eventually { model.state == .missing })
        #expect(engine.downloads == 0)
        engine.downloadFails = true
        model.check("es-MX", download: true)
        #expect(await eventually { model.state == .failed })
        engine.downloadFails = false
        model.check("es-MX", download: true)
        #expect(await eventually { model.state == .ready })
        #expect(engine.downloads == 2 && model.language == "es-MX")
        model.check("xx-XX", download: true)
        #expect(await eventually { model.state == .unsupported })
        #expect(engine.downloads == 2)
    }

    @Test func cancellingWhilePreparingNeverStarts() async throws {
        let rig = try Rig(), t = rig.transcriber!
        t.press()
        t.accept()
        t.follow(nil)
        #expect(t.state == .off)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(t.state == .off && rig.audio.starts == 0)
    }

    @Test func warnsWhenTheOthersAreNotHeard() async throws {
        let rig = try Rig(), t = rig.transcriber!
        await rig.run()
        for i in 0..<250 {
            rig.now = moment(Double(i) / 10)
            rig.audio.onChunk?(.others, chunk(Double(i) / 10, 0))
            rig.audio.onChunk?(.me, chunk(Double(i) / 10))
        }
        t.tick()
        #expect(t.warning?.contains("No se oye a los demás") == true)
        rig.mine.heard(SpeechResult(start: 1, end: 2, text: "Hola", isFinal: true))
        #expect(try rig.text().contains("solo está tu voz"))
        rig.audio.onChunk?(.others, chunk(25))
        #expect(t.warning == nil)
    }
}

@Suite(.serialized) struct TranscriptIslandTests {
    private func model(_ state: Transcriber.State, transcribe: Bool = true) -> IslandModel {
        let call = Call(source: .app("us.zoom.xos"), app: "us.zoom.xos", name: "Zoom", stage: .active, started: Date())
        let transcriber = Transcriber()
        transcriber.preview(state)
        let model = IslandModel(settings: callPrefs(), media: NowPlaying(), calls: Calls(preview: call), transcriber: transcriber)
        model.settings.hapticFeedback = false
        model.settings.callTranscribe = transcribe
        return model
    }

    @Test func theButtonIsThereOnlyWhenTurnedOn() {
        #expect(!testPrefs().callTranscribe && testPrefs().transcriptDays == 7)
        #expect(!model(.off, transcribe: false).callButtons.contains(.transcribe(false)))
        #expect(model(.off).callButtons == [.mute(false), .transcribe(false), .open(call: false), .hangUp])
        #expect(model(.running).callButtons.contains(.transcribe(true)))
    }

    @Test func theClosedIslandAlwaysShowsIt() {
        let quiet = model(.off), running = model(.running)
        for m in [quiet, running] {
            m.settings.hideFrontApp = true
            m.front = "us.zoom.xos"
        }
        #expect(quiet.state != .call && quiet.transcriptMark == nil)
        #expect(running.state == .call && running.transcriptMark != nil)
    }

    @Test func thePageGrowsAndAnUnansweredReminderEnds() {
        let m = model(.reminding)
        m.page = .call
        m.expanded = true
        #expect(m.islandSize.height == m.noticeTop + CallLayout.panel + TranscriptLook.space(.reminding) + 14)
        m.close()
        #expect(m.transcriber.state == .off)
    }

    @Test func followsTheSettings() {
        let call = Call(source: .app("us.zoom.xos"), app: "us.zoom.xos", name: "Zoom", stage: .active, started: Date())
        let settings = callPrefs(), transcriber = Transcriber()
        transcriber.follow(Calls(preview: call), settings)
        transcriber.press()
        #expect(transcriber.state == .off)
        settings.callTranscribe = true
        transcriber.press()
        #expect(transcriber.state == .reminding)
        settings.calls = false
        #expect(transcriber.state == .off)
        settings.calls = true
        settings.shelf = false
        transcriber.press()
        #expect(transcriber.state == .failed(Transcriber.needsShelf))
    }
}

// MARK: Reconocimiento

@Suite struct SpeechTests {
    @Test func picksTheSystemLanguage() {
        let all = ["en-GB", "en-US", "es-ES", "es-MX", "es-US"]
        #expect(SpeechLanguage.automatic(["es-CO", "en-US"], in: all) == "es-MX")
        #expect(SpeechLanguage.automatic(["es-US"], in: all) == "es-US")
        #expect(SpeechLanguage.automatic(["eu-ES", "en-CO"], in: all) == "en-US")
        #expect(SpeechLanguage.automatic(["eu-ES"], in: all) == nil)
        #expect(SpeechLanguage.automatic(["es-CO"], in: ["es-CL", "es-ES", "es-MX", "es-US"]) == "es-MX")
        #expect(SpeechLanguage.short("es-MX") == "español")
    }

    @Test(arguments: [44_100.0, 48_000, 24_000, 16_000]) func convertsAnyRate(_ rate: Double) throws {
        let fitter = AudioFitter(format: try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)))
        var frames = 0
        for _ in 0..<50 { frames += Int(fitter.fit(chunk(0, rate: rate))?.frameLength ?? 0) }
        #expect(abs(frames - 80_000) < 400)
    }

    /// Reconocimiento de verdad con voz sintetica, sin microfono ni permisos:
    /// MUESCA_SPEECH=carpeta con mia.aiff y ajena.aiff ./test.sh --filter SpeechTests
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["MUESCA_SPEECH"] != nil))
    func recognizesSyntheticSpeech() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MUESCA_SPEECH"]!)
        let audio = FakeAudio(), root = try temporary("speech")
        let store = TranscriptStore(folder: root.appendingPathComponent("Transcripts"))
        if ProcessInfo.processInfo.environment["MUESCA_SPEECH_LANGUAGE"] == "es" {
            // La misma descarga que hace Ajustes.
            let model = SpeechModel()
            model.check("es-CO", download: true)
            for _ in 0..<2400 where model.state != .ready && model.state != .failed { try await Task.sleep(nanoseconds: 100_000_000) }
            print("modelo", model.state, model.language ?? "-")
            try #require(model.state == .ready)
        }
        let transcriber = Transcriber(engine: SystemSpeech(), audio: audio, store: store)
        transcriber.enabled = true
        let spanish = ProcessInfo.processInfo.environment["MUESCA_SPEECH_LANGUAGE"] == "es"
        // Colombia no existe en el reconocedor: pasa por la region mas cercana.
        transcriber.choice = spanish ? "es-CO" : "en-US"
        transcriber.follow(Call(source: .app("us.zoom.xos"), app: "us.zoom.xos", name: "Zoom", stage: .active, started: Date()))
        transcriber.press()
        transcriber.accept()
        #expect(await eventually { ![.preparing].contains(transcriber.state) })
        guard transcriber.isRunning else { print("estado", transcriber.state); Issue.record("no empezo"); return }
        let start = Date()
        func pieces(_ name: String, delay: Double) throws -> [AudioChunk] {
            let file = try AVAudioFile(forReading: folder.appendingPathComponent(name))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let rate = file.processingFormat.sampleRate, size = Int(rate / 10)
            let samples = [Float](repeating: 0, count: Int(delay * rate)) + Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
                + [Float](repeating: 0, count: Int(4 * rate))
            return stride(from: 0, to: samples.count - size, by: size).map {
                AudioChunk(samples: Array(samples[$0..<$0 + size]), rate: rate, date: start.addingTimeInterval(Double($0) / rate))
            }
        }
        // Los demas hablan primero; tu, despues.
        for chunk in try pieces("ajena.aiff", delay: 0) { audio.onChunk?(.others, chunk) }
        for chunk in try pieces("mia.aiff", delay: 7) { audio.onChunk?(.me, chunk) }
        transcriber.stop()
        for _ in 0..<800 where transcriber.state == .finishing { try await Task.sleep(nanoseconds: 10_000_000) }
        let text = try String(contentsOf: try #require(store.all.first), encoding: .utf8)
        print(text)
        #expect(text.lowercased().contains(spanish ? "los demás:** buenos días" : "los demás:** good morning") && text.contains("Tú:**"))
    }
}

// MARK: Imagenes

@Suite(.serialized) struct TranscriptSnapshots {
    /// MUESCA_SNAPSHOTS=carpeta ./test.sh --filter TranscriptSnapshots
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"] != nil))
    func render() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"]!)
        func save(_ view: some View, _ name: String) throws {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("transcript-\(name).png"))
        }
        let states: [(String, Transcriber.State, Bool, String?)] = [
            ("button", .off, true, nil), ("reminder", .reminding, true, nil), ("model", .needsModel, true, nil),
            ("running", .running, true, nil), ("deaf", .running, true, "No se oye a los demás. Revisa el permiso de audio del sistema."),
            ("failed", .failed(SystemCallAudio.deafOthers), true, nil), ("closed", .running, false, nil)
        ]
        let root = try temporary("snapshots"), store = TranscriptStore(folder: root.appendingPathComponent("Transcripts"))
        let transcript = store.place("Transcripción Meet 2026-12-31 10.32")
        try store.write("hola", to: transcript)
        for notch in [true, false] {
            func prepare(_ model: IslandModel) {
                model.still = true
                model.hasNotch = notch
                model.notchSize = notch ? CGSize(width: 224, height: 38) : CGSize(width: 72, height: 25)
            }
            for (name, state, open, warning) in states {
                let call = Call(source: .browser("com.google.Chrome"), app: "com.google.Chrome", name: "Meet", service: "Meet", stage: .active, started: Date())
                let reading = CallReading(found: [.mute: .init(state: false), .camera: .init(state: true), .share: .init(state: false), .hangUp: .init()], presence: .inside)
                let transcriber = Transcriber()
                transcriber.preview(state, warning: warning)
                let model = IslandModel(settings: callPrefs(), media: NowPlaying(), calls: Calls(preview: call, reading: reading), transcriber: transcriber)
                model.settings.callTranscribe = true
                prepare(model)
                model.page = .call
                model.expanded = open
                try save(IslandView(model: model, media: model.media).frame(width: 624, height: 280).background(Color(white: 0.7)), "\(notch ? "notch" : "pill")-\(name)")
            }
            let shelf = FileShelf(folder: root, transcripts: store)
            let other = root.appendingPathComponent("notas.txt")
            try Data("x".utf8).write(to: other)
            shelf.add([transcript, other])
            for name in ["shelf", "delete"] {
                let model = IslandModel(settings: testPrefs(), media: NowPlaying(), shelf: shelf)
                model.settings.hapticFeedback = false
                prepare(model)
                model.page = .shelf
                model.expanded = true
                if name == "delete" { model.removeFiles([shelf.items[0].id]) }
                try save(IslandView(model: model, media: model.media).frame(width: 624, height: 220).background(Color(white: 0.7)), "\(notch ? "notch" : "pill")-\(name)")
            }
        }
        for hasShelf in [true, false] {
            let settings = callPrefs()
            settings.callTranscribe = true
            settings.shelf = hasShelf
            let languages = TranscriptLanguages(all: ["en-US", "es-MX"], automatic: "en-US")
            let speech = SpeechModel(engine: FakeEngine())
            speech.preview(hasShelf ? .downloading(0.42) : .missing)
            settings.transcriptLanguage = "es-MX"
            try save(VStack(spacing: 18) { TranscriptSettings(settings: settings, languages: languages, model: speech) }.padding(24).frame(width: 520)
                .foregroundStyle(.white).background(Color(white: 0.2)).environment(\.colorScheme, .dark), "settings\(hasShelf ? "" : "-no-shelf")")
        }
    }
}

/// La isla ya abierta tiene que mostrar cada paso de la transcripcion, no solo crecer.
@Suite(.serialized) struct TranscriptLiveTests {
    @MainActor private func picture(_ view: NSView) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// Pixeles blancos en la franja que ocupa la transcripcion. El borde de colores no cuenta.
    @MainActor private func light(_ view: NSView, _ model: IslandModel) throws -> Int {
        let rep = try picture(view), unit = CGFloat(rep.pixelsHigh) / view.bounds.height
        let top = Int((model.noticeTop + CallLayout.panel + 4) * unit)
        let bottom = Int((model.noticeTop + CallLayout.panel + TranscriptLook.space(.reminding)) * unit)
        var count = 0
        for y in top..<min(bottom, rep.pixelsHigh) {
            for x in 0..<rep.pixelsWide {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.9, color.brightnessComponent > 0.8, color.saturationComponent < 0.1 { count += 1 }
            }
        }
        return count
    }

    @MainActor @Test func anOpenPageShowsTheReminder() async throws {
        let call = Call(source: .browser("com.google.Chrome"), app: "com.google.Chrome", name: "Meet", service: "Meet", stage: .active, started: Date())
        let reading = CallReading(found: [.mute: .init(state: false), .hangUp: .init()], presence: .inside)
        let settings = callPrefs(), transcriber = Transcriber()
        settings.callTranscribe = true
        let calls = Calls(preview: call, reading: reading)
        transcriber.follow(calls, settings)
        let model = IslandModel(settings: settings, media: NowPlaying(), calls: calls, transcriber: transcriber)
        model.still = true
        model.hasNotch = true
        model.notchSize = CGSize(width: 224, height: 38)
        model.page = .call
        model.expanded = true
        let host = NSHostingView(rootView: IslandView(model: model, media: model.media).frame(width: 500, height: 320, alignment: .top).background(.black))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 320), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 320)
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(try light(host, model) == 0)
        model.press(.transcribe(false))
        #expect(transcriber.state == .reminding)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        if let folder = ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"] {
            try picture(host).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("transcript-live.png"))
        }
        #expect(try light(host, model) > 100)
    }
}
