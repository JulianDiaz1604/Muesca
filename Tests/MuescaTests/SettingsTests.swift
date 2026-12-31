import AppKit
import Testing
@testable import Muesca

/// Ajustes aislados en su propio almacen, para no tocar los del usuario.
func testPrefs() -> Prefs {
    let suite = "muesca.tests.\(UUID().uuidString)"
    Prefs.store = UserDefaults(suiteName: suite)!
    return Prefs()
}

@Suite(.serialized) struct PrefsTests {
    @Test func defaultsMatchTheReference() {
        let prefs = testPrefs()
        #expect(prefs.overlayDuration == 3)
        #expect(prefs.batteryDuration == 5)
        #expect(prefs.accessoryDuration == 4)
        #expect(prefs.leftButton == .favorite)
        #expect(prefs.musicSource == .auto)
        #expect(prefs.hideInFullscreen)
    }

    @Test func valuesSurviveARestart() {
        let prefs = testPrefs()
        prefs.musicSource = .spotify
        prefs.hoverDelay = 0.4
        let again = Prefs()
        #expect(again.musicSource == .spotify)
        #expect(again.hoverDelay == 0.4)
    }

    @Test func resetRestoresEveryDefault() {
        let prefs = testPrefs()
        prefs.hapticFeedback = false; prefs.hapticStrength = .hard; prefs.expandOnHover = true; prefs.hoverDelay = 1; prefs.closeDelay = 3
        prefs.displayChoice = .main; prefs.hideInFullscreen = false; prefs.hideFrontApp = true; prefs.hideFromCapture = true; prefs.menuBarIcon = false
        prefs.lockSound = true; prefs.unlockSound = true; prefs.soundVolume = 0.2; prefs.mediaPlayer = false
        prefs.musicSource = .music; prefs.hiddenPlayers = ["com.google.Chrome"]; prefs.leftButton = .none; prefs.favoriteMatchesSong = true; prefs.collapseOnPause = false; prefs.liveWaves = true; prefs.islandMotion = false; prefs.notices = false; prefs.noticeSeconds = 7; prefs.noticeTap = .open; prefs.noticeAutoPreview = true; prefs.activityOrder = ActivityOrder([.timer, .music]); prefs.noticeContacts = true; prefs.hideSystemNotices = true; prefs.autoUpdates = false; prefs.installUpdates = true; prefs.roundCorners = true; prefs.headphones3D = false; prefs.playerHeadphones3D = true; prefs.explicitBadge = false; prefs.explicitMatchesSong = true
        prefs.pauseLinger = 9; prefs.brightnessOverlay = false; prefs.volumeOverlay = false; prefs.matchSongColor = true
        prefs.labelStyle = .name; prefs.overlayDuration = 9; prefs.replaceSystemHUD = true; prefs.chargerNotice = false
        prefs.batteryDuration = 9; prefs.accessoryNotice = false; prefs.outputNotice = false; prefs.accessoryDuration = 9
        prefs.activities = false; prefs.timerActivity = false; prefs.activityOpensApp = false; prefs.timerHaptics = false
        prefs.musicActivity = false; prefs.outputActivity = false; prefs.shelf = false; prefs.meetings = true; prefs.assistants = false; prefs.claudeActivity = false; prefs.codexActivity = false; prefs.grokActivity = false; prefs.desktopActivity = false; prefs.assistantWaiting = false
        prefs.codeIcon = .robot; prefs.desktopIcon = .robot; prefs.assistantTokens = false; prefs.assistantDone = false
        prefs.weather = false; prefs.weatherDetailed = true; prefs.weatherPrecise = true
        prefs.glassStyle = .native; prefs.glassArtwork = true; prefs.lockTint = 1; prefs.islandTint = 1; prefs.islandGlass = false; prefs.islandBlur = false
        prefs.lockLyrics = false; prefs.lockMotion = false; prefs.lyricsOffset = 300; prefs.lockDepth = false; prefs.lockWidgets = false; prefs.lockFocus = false
        prefs.lockAwake = true; prefs.lockAwakeMinutes = 30; prefs.lockPosition = 0.8; prefs.lockIsland = false
        prefs.lockScreenWidgets = true; prefs.focusNotice = false; prefs.listeningNotice = false; prefs.focusAllowsBattery = false
        prefs.focusAllowsAccessories = false; prefs.focusAllowsOverlays = false; prefs.batteryStyle = .classic
        prefs.calls = true; prefs.callIncoming = false; prefs.callBrowsers = false; prefs.callAnyApp = true; prefs.callHaptics = false; prefs.callWaves = false; prefs.callCamera = false; prefs.callShare = false; prefs.callTranscribe = true; prefs.transcriptDays = 1; prefs.transcriptLanguage = "es-MX"
        let changed = stored()
        prefs.reset()
        let after = stored()
        // Si se agrega un ajuste, falla hasta sumarlo a esta prueba.
        #expect(changed.count == Mirror(reflecting: prefs).children.count)
        #expect(changed.allSatisfy { after[$0.key] != $0.value })
    }

    private func stored() -> [String: String] {
        let known = ["hapticFeedback", "hapticStrength", "expandOnHover", "hoverDelay", "closeDelay", "displayChoice", "hideInFullscreen", "hideFrontApp",
                     "hideFromCapture", "menuBarIcon", "lockSound", "unlockSound", "soundVolume", "mediaPlayer", "musicSource", "hiddenPlayers",
                     "leftButton", "favoriteMatchesSong", "collapseOnPause", "liveWaves", "islandMotion", "notices", "noticeSeconds", "noticeTap", "noticeAutoPreview", "activityOrder", "noticeContacts", "hideSystemNotices", "autoUpdates", "installUpdates", "roundCorners", "headphones3D", "playerHeadphones3D", "explicitBadge", "explicitMatchesSong", "pauseLinger", "display.enabled", "sound.enabled",
                     "matchSongColor", "labelStyle", "overlayDuration", "replaceSystemHUD", "chargerNotice", "batteryDuration",
                     "connectivityNotice", "outputNotice", "accessoryDuration", "lockScreenWidgets",
                     "lockLyrics", "lockMotion", "lyricsOffset", "lockDepth", "lockWidgets", "lockFocus", "lockAwake", "lockAwakeMinutes", "lockPosition", "lockIsland",
                     "glassStyle", "glassArtwork", "lockTint", "islandTint", "islandGlass", "islandBlur",
                     "weather", "weatherDetailed", "weatherPrecise", "activities", "timerActivity", "activityOpensApp", "timerHaptics",
                     "musicActivity", "outputActivity", "shelf", "meetings", "assistants", "claudeActivity", "codexActivity", "grokActivity", "desktopActivity", "assistantWaiting", "codeIcon", "desktopIcon", "assistantTokens", "assistantDone",
                     "focusNotice", "listeningNotice", "focusAllowsBattery", "focusAllowsAccessories", "focusAllowsOverlays", "batteryStyle",
                     "calls", "callIncoming", "callBrowsers", "callAnyApp", "callHaptics", "callWaves", "callCamera", "callShare", "callTranscribe", "transcriptDays", "transcriptLanguage"]
        return Dictionary(uniqueKeysWithValues: known.compactMap { key in
            Prefs.store.object(forKey: key).map { (key, "\($0)") }
        })
    }
}

@Suite(.serialized) struct IslandModelTests {
    private func model(playing: Bool = true) -> IslandModel {
        let media = NowPlaying()
        media.track = Track(app: "Music", title: "S", artist: "A", duration: 10, position: 0,
                            playing: playing, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        return IslandModel(settings: testPrefs(), media: media)
    }

    @Test func swipesOpenAndClose() {
        let m = model()
        m.perform(.down)
        #expect(m.expanded)
        m.perform(.up)
        #expect(!m.expanded)
    }

    @Test func swipingSidewaysChangesThePage() {
        let m = model()
        m.perform(.down)
        #expect(m.visiblePage == .music)
        m.perform(.left)
        #expect(m.visiblePage == .weather)
        m.perform(.right)
        #expect(m.visiblePage == .music)
    }

    @Test func theWeatherPageCanBeTurnedOff() {
        let m = model()
        m.perform(.down)
        m.perform(.left)
        m.settings.weather = false
        #expect(m.visiblePage == .music)
        m.perform(.left)
        #expect(m.visiblePage == .music)
    }

    @Test func opensOnTheWeatherWithoutMusic() {
        let m = IslandModel(settings: testPrefs(), media: NowPlaying())
        m.perform(.down)
        #expect(m.visiblePage == .weather)
    }

    @Test func pausedMusicStaysOnlyWhenCollapseIsOff() {
        let m = model(playing: false)
        #expect(!m.musicActive)
        m.settings.collapseOnPause = false
        #expect(m.musicActive)
    }

    @Test func hidesTheMusicOfTheFrontApp() {
        let m = model()
        m.media.track?.app = "Spotify"
        m.front = "com.spotify.client"
        // Viene apagado.
        #expect(m.musicActive)
        m.settings.hideFrontApp = true
        #expect(!m.musicActive && m.state == .idle)
        // En la pantalla de bloqueo no hay ninguna app a la vista.
        m.locked = true
        #expect(m.musicActive)
        m.locked = false
        m.front = "com.apple.finder"
        #expect(m.musicActive)
        m.front = "com.spotify.client"
        m.settings.hideFrontApp = false
        #expect(m.musicActive)
    }

    @Test func turningThePlayerOffHidesTheMusic() {
        let m = model()
        #expect(m.musicActive)
        m.settings.mediaPlayer = false
        #expect(!m.musicActive)
    }

    @Test func hoverGrowsOnlyTheClosedIsland() {
        let m = model()
        m.hoveredBall = .right
        #expect(m.scale == 1)
        m.hovering = true
        #expect(m.scale == IslandLayout.hoverScale)
        m.expanded = true
        #expect(m.scale == 1)
    }
}

@Suite(.serialized) struct FocusTests {
    @Test func findsTheMenuBarIcon() {
        #expect(!FocusIcon.isActive(in: ["com.apple.menuextra.clock"]))
        #expect(FocusIcon.isActive(in: ["com.apple.menuextra.clock", "com.apple.menuextra.focusmode"]))
    }

    private func parse(_ message: String) throws -> ModeLog.Event? {
        ModeLog.parse(try JSONSerialization.data(withJSONObject: ["eventMessage": message]))
    }

    private func focusMessage(_ configuration: String) -> String {
        "Did receive state update, will handle; stateUpdate=<DNDStateUpdate: 0x1; state: <DNDState: 0x2; "
            + "activeModeConfiguration: \(configuration); previousState: <DNDState: 0x3; activeModeConfiguration: (null)>"
    }

    @Test func readsTheFocusModeFromTheLog() throws {
        let work = "<C: 0x4; mode: <DNDMode: 0x5; name: Work; modeIdentifier: com.example.work; symbolImageName: curlybraces; tintColorName: systemBlueColor; symbolDescriptor: (null); semanticType: -1>>"
        #expect(try parse(focusMessage(work)) == .focus(FocusMode(id: "com.example.work", symbol: "curlybraces", color: "systemBlueColor")))
        let smart = "<C: 0x4; mode: <DNDMode: 0x5; modeIdentifier: com.example.smart; symbolImageName: moon.fill; tintColorName: systemIndigoColor; symbolDescriptor: <D: 0x6; tintStyle: 1; tintColorNames: (\n    systemPurpleColor,\n    systemTealColor\n); imageName: x>>>"
        #expect(try parse(focusMessage(smart)) == .focus(FocusMode(id: "com.example.smart", symbol: "apple.intelligence", color: "systemPurpleColor")))
        #expect(try parse(focusMessage("(null)")) == .focus(nil))
    }

    @Test func readsTheListeningModeFromTheLog() throws {
        #expect(try parse("Set ListeningMode device setting : ListeningMode value 3") == .listening(.transparency))
        #expect(try parse("Set ListeningMode device setting : ListeningMode value 9") == nil)
        #expect(try parse("otro mensaje") == nil)
        #expect(ModeLog.parse(Data("Filtering the log data".utf8)) == nil)
    }

    @Test func unknownIconsFallBackToTheMoon() {
        #expect(FocusMode(id: "a", symbol: "no.existe", color: "").availableSymbol == "moon.fill")
    }

    @Test func blockedNoticesStayHiddenOnlyDuringFocus() {
        let m = IslandModel(settings: testPrefs(), media: NowPlaying())
        m.settings.focusAllowsBattery = false
        #expect(m.allows(.battery))
        m.focused = true
        #expect(!m.allows(.battery))
        #expect(m.allows(.overlays))
        #expect(m.allows(.focus))
        m.show(HUD(title: "Cargando"), in: .battery, for: 1)
        #expect(m.hud == nil)
    }
}

@Suite struct SearchTests {
    @Test func ignoresAccentsAndCase() {
        #expect(SettingsSection.media.matches("MUSICA"))
        #expect(SettingsSection.general.matches("menú"))
        #expect(!SettingsSection.devices.matches("spotify"))
        #expect(SettingsSection.focus.matches("  "))
    }
}

@Suite struct FullscreenTests {
    @Test func fullscreenWindowCoversTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        #expect(Fullscreen.covers([CGRect(x: 0, y: 0, width: 1800, height: 1169)], screen: screen))
        #expect(!Fullscreen.covers([CGRect(x: 0, y: 38, width: 1800, height: 1131)], screen: screen))
    }
}

@Suite struct HeadphoneBatteryTests {
    private let output = """
    Bluetooth Controller:
          Connected:
              Julian’s AirPods Pro:
                  Address: 00:00:00:00:00:00
                  Case Battery Level: 93 %
                  Left Battery Level: 77 %
                  Right Battery Level: 76 %
                  Case Version: 9B47
              Teclado:
                  Battery Level: 40 %
          Not Connected:
              Julian’s AirPods Max:
                  Address: 00:00:00:00:00:01
    """

    @Test func readsBudsAndCase() throws {
        let battery = try #require(HeadphoneBattery.parse(output, device: "Julian’s AirPods Pro"))
        #expect(battery.left == 77)
        #expect(battery.right == 76)
        #expect(battery.chargingCase == 93)
        #expect(battery.lowest == 76)
    }

    @Test func readsASingleBattery() throws {
        let battery = try #require(HeadphoneBattery.parse(output, device: "Teclado"))
        #expect(battery.single == 40)
        #expect(battery.lowest == 40)
    }

    @Test func noDataMeansNil() {
        #expect(HeadphoneBattery.parse(output, device: "Julian’s AirPods Max") == nil)
        #expect(HeadphoneBattery.parse(output, device: "Otro") == nil)
    }
}

@Suite struct ArtworkColorTests {
    @Test func averageOfASolidImage() throws {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).setFill()
            rect.fill()
            return true
        }
        let color = try #require(ArtworkColor.average(of: image))
        #expect(color.redComponent > 0.9)
        #expect(color.greenComponent < 0.1)
    }

    @Test func darkColorsAreLightened() {
        let color = ArtworkColor.readable(NSColor(srgbRed: 0.1, green: 0, blue: 0, alpha: 1))
        #expect(color.redComponent > 0.7)
    }

    @Test func volumeThatArrivesWithANewDeviceIsNotShown() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var watch = VolumeWatch()
        watch.outputChanged(volume: 0.5, muted: false, at: start)
        let changes: [(volume: Float, muted: Bool, seconds: TimeInterval)] =
            [(0.3, false, 0.2), (0.3, false, 5), (0.4, false, 6), (0.4, true, 7)]
        let shown = changes.map { watch.changed(volume: $0.volume, muted: $0.muted, at: start.addingTimeInterval($0.seconds)) }
        // Primero se ignora; despues solo cuenta si de verdad cambio.
        #expect(shown == [false, false, true, true])
        // Al empezar la musica, los audifonos cambian solos de volumen.
        watch.playback(true, at: start.addingTimeInterval(20))
        let alone = watch.changed(volume: 0.6, muted: true, at: start.addingTimeInterval(20.5))
        // Con la musica ya sonando, el cambio se muestra enseguida.
        watch.playback(true, at: start.addingTimeInterval(23))
        let byHand = watch.changed(volume: 0.7, muted: true, at: start.addingTimeInterval(23))
        #expect(!alone && byHand)
    }
}

@Suite struct GlassTintTests {
    @Test func theMiddleKeepsTheUsualLook() {
        #expect(GlassTint.values(0.5) == GlassTint.Values(solid: 0.3, middle: 0.75, bottom: 0.3))
    }

    @Test func moreTintAlwaysCoversMore() {
        let steps = stride(from: 0, through: 1, by: 0.05).map { GlassTint.values($0) }
        for (a, b) in zip(steps, steps.dropFirst()) {
            #expect(b.solid > a.solid && b.middle > a.middle && b.bottom > a.bottom)
        }
        #expect(GlassTint.values(-1) == steps.first)
        #expect(GlassTint.values(2) == GlassTint.values(1))
    }
}

@Suite struct QuickPanelTests {
    @Test func opensInTheCornerUnderTheMenuBar() {
        let frame = QuickPanelController.frame(height: 500, screen: NSRect(x: 0, y: 0, width: 1800, height: 1169), visibleTop: 1130)
        #expect(frame == NSRect(x: 1480, y: 623, width: 320, height: 500))
    }

    @Test @MainActor func hidingTheIslandIsNotKept() {
        let model = IslandModel(settings: testPrefs(), media: NowPlaying(), weather: WeatherService(preview: .sample))
        model.hidden = true
        #expect(!IslandModel(settings: testPrefs(), media: NowPlaying(), weather: WeatherService(preview: .sample)).hidden)
    }
}
