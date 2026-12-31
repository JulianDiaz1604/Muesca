import Foundation
import Testing
@testable import Muesca

@Suite struct CallTests {
    @Test func recognizesCallAppsAndTheirHelpers() {
        #expect(CallApps.source(bundle: "com.microsoft.teams2.helper", owner: nil) == .app("com.microsoft.teams2"))
        #expect(CallApps.source(bundle: "net.whatsapp.WhatsApp", owner: nil) == .app("net.whatsapp.WhatsApp"))
        #expect(CallApps.source(bundle: "com.google.Chrome.helper", owner: "com.google.Chrome") == .browser("com.google.Chrome"))
        #expect(CallApps.source(bundle: "com.apple.WebKit.GPU", owner: nil) == .browser("com.apple.Safari"))
        #expect(CallApps.source(bundle: "com.apple.avconferenced", owner: nil) == .phone)
        #expect(CallApps.source(bundle: "com.apple.FaceTime", owner: nil) == .phone)
    }

    @Test func otherAppsCountOnlyWhenAskedAndNeverDictation() {
        #expect(CallApps.source(bundle: "com.apple.VoiceMemos", owner: nil) == nil)
        #expect(CallApps.source(bundle: "com.apple.VoiceMemos", owner: nil, anyApp: true) == .other("com.apple.VoiceMemos"))
        #expect(CallApps.source(bundle: "com.apple.SpeechRecognitionCore.speechrecognitiond", owner: nil, anyApp: true) == nil)
        #expect(CallApps.best([.other("a"), .browser("b"), .app("c")]) == .app("c"))
    }

    @Test func ownMicrophoneNeverCountsAsACall() {
        #expect(CallApps.source(bundle: "local.muesca.app", owner: nil) == nil)
        #expect(CallApps.source(bundle: "local.muesca.app", owner: nil, anyApp: true) == nil)
    }

    /// macOS no siempre avisa cuando se abre el microfono: tambien se revisa cada tanto.
    @Test func looksAgainWithoutBeingTold() async throws {
        let watch = MicWatch(interval: 0.05)
        var looks = 0
        watch.onChange = { looks += 1 }
        watch.enabled = true
        try await Task.sleep(for: .seconds(0.6))
        #expect(looks >= 3)
        watch.enabled = false
        try await Task.sleep(for: .seconds(0.1))
        let after = looks
        try await Task.sleep(for: .seconds(0.3))
        #expect(looks == after)
    }

    @Test func meetTitleAndWaveSources() {
        #expect(CallApps.webService(["Meet: Integracion - FONAT 🔊"]) == "Meet")
        #expect(CallApps.webStyle("Meet").symbol == "video.fill")
        #expect(CallApps.webStyle("Jitsi").symbol == "phone.fill")
        #expect(CallApps.audioApp(.phone) == "com.apple.avconferenced")
        #expect(CallApps.audioApp(.browser("com.google.Chrome")) == "com.google.Chrome")
    }

    @Test func findsOnlyTheWebAppOfThatBrowser() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        func app(_ name: String, _ id: String) throws {
            let contents = folder.appendingPathComponent("\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        }
        try app("Microsoft Teams", "com.microsoft.teams2")
        #expect(CallApps.webApp("Teams", browser: "com.google.Chrome", in: [folder]) == nil)
        try app("Google Meet", "com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan")
        #expect(CallApps.webApp("Meet", browser: "com.google.Chrome", in: [folder]) == "com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan")
    }

    @Test func namesTheServiceInTheBrowser() {
        #expect(CallApps.webService(["YouTube", "Meet - abc-defg-hij - Google Chrome"]) == "Meet")
        #expect(CallApps.webService(["Chat | Microsoft Teams"]) == "Teams")
        #expect(CallApps.webService(["YouTube"]) == nil)
    }

    @Test func readsCallButtons() {
        #expect(CallApps.button("Aceptar") == .accept)
        #expect(CallApps.button("Rechazar") == .decline)
        #expect(CallApps.button("Leave call") == .hangUp)
        #expect(CallApps.button("End") == .hangUp)
        // Responder un mensaje no es contestar una llamada, y salir de un grupo no es colgar.
        #expect(CallApps.button("Responder") == nil)
        #expect(CallApps.button("Leave group") == nil)
        #expect(CallApps.prefersAudio(["Accept with video", "Accept with audio", "Decline"]) == 1)
        #expect(CallApps.actionLabel("Name:Aceptar\nTarget:0x0\nSelector:(null)") == "Aceptar")
        #expect(CallApps.app(named: "WhatsApp, Ana, Llamada de voz") == "net.whatsapp.WhatsApp")
    }

    @Test func formatsTheDuration() {
        #expect(CallApps.duration(83) == "1:23")
        #expect(CallApps.duration(3723) == "1:02:03")
    }

    private func playing() -> NowPlaying {
        let media = NowPlaying()
        media.track = Track(app: "Music", title: "a", artist: "b", duration: 9, position: 0, playing: true,
                            shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        return media
    }

    @Test func activeCallTakesTheIslandAndMusicMovesAside() {
        let call = Call(source: .app("net.whatsapp.WhatsApp"), app: "net.whatsapp.WhatsApp", name: "WhatsApp", stage: .active, started: Date())
        let m = IslandModel(settings: callPrefs(), media: playing(), calls: Calls(preview: call))
        m.settings.hapticFeedback = false
        #expect(m.state == .call && m.ball(.right) == .music && !m.canMove)
        m.open()
        #expect(m.visiblePage == .call)
        m.close()
        m.settings.calls = false
        #expect(m.state == .compact)
    }

    @Test func ringingCallGrowsTheIslandAndKeepsItClosed() {
        let call = Call(app: "com.apple.FaceTime", name: "FaceTime", caller: "Ana", stage: .ringing, started: Date(), canAnswer: true)
        let m = IslandModel(settings: callPrefs(), media: playing(), calls: Calls(preview: call))
        m.settings.hapticFeedback = false
        #expect(m.state == .ringing && m.ball(.right) == nil)
        #expect(m.islandSize.width == CallLayout.width)
        m.click()
        #expect(!m.expanded)
    }
}

/// Las llamadas vienen apagadas por ser beta: las pruebas las encienden.
func callPrefs() -> Prefs {
    let prefs = testPrefs()
    prefs.calls = true
    return prefs
}
