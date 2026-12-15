import AppKit
import Testing
@testable import Muesca

private func feed(_ recognizer: inout SwipeRecognizer, dx: CGFloat = 0, dy: CGFloat = 0,
                  inverted: Bool = true, phase: NSEvent.Phase = .changed,
                  momentum: NSEvent.Phase = []) -> SwipeAction? {
    recognizer.feed(dx: dx, dy: dy, inverted: inverted, phase: phase, momentum: momentum)
}

@Suite struct SwipeTests {
    @Test func fingersDownWithNaturalScrolling() {
        var r = SwipeRecognizer()
        #expect(feed(&r, dy: 40, phase: .began) == .down)
    }

    @Test func fingersDownWithoutNaturalScrolling() {
        var r = SwipeRecognizer()
        #expect(feed(&r, dy: -40, inverted: false, phase: .began) == .down)
    }

    @Test func horizontalSwipes() {
        var r = SwipeRecognizer()
        #expect(feed(&r, dx: -50, phase: .began) == .left)
        #expect(feed(&r, dx: 50, phase: .began) == .right)
    }

    @Test func firesOncePerGesture() {
        var r = SwipeRecognizer()
        #expect(feed(&r, dy: 40, phase: .began) == .down)
        #expect(feed(&r, dy: 40) == nil)
        #expect(feed(&r, phase: .ended) == nil)
        #expect(feed(&r, dy: -40, phase: .began) == .up)
    }

    @Test func ignoresMouseWheelAndMomentum() {
        var r = SwipeRecognizer()
        #expect(feed(&r, dy: 40, phase: []) == nil)
        #expect(feed(&r, dy: 40, momentum: .changed) == nil)
    }
}

@Suite struct MouseGestureTests {
    @Test func wheelNotchCountsOncePerSpin() {
        var r = WheelRecognizer()
        #expect(r.feed(dx: 0, dy: -1, precise: false, inverted: false, time: 0) == .down)
        #expect(r.feed(dx: 0, dy: -1, precise: false, inverted: false, time: 0.05) == nil)
        #expect(r.feed(dx: 0, dy: 1, precise: false, inverted: false, time: 1) == .up)
    }

    @Test func preciseWheelNeedsSomeTravel() {
        var r = WheelRecognizer()
        #expect(r.feed(dx: 0, dy: 4, precise: true, inverted: true, time: 0) == nil)
        #expect(r.feed(dx: 0, dy: 8, precise: true, inverted: true, time: 0.02) == .down)
    }

    @Test func sidewaysWheelMovesLeftAndRight() {
        var r = WheelRecognizer()
        #expect(r.feed(dx: 1, dy: 0, precise: false, inverted: false, time: 0) == .left)
        #expect(r.feed(dx: -1, dy: 0, precise: false, inverted: false, time: 1) == .right)
    }

    @Test func dragBecomesAGestureOrAClick() {
        var r = DragRecognizer()
        r.begin(at: CGPoint(x: 100, y: 100))
        #expect(r.move(to: CGPoint(x: 70, y: 100)) == nil)
        #expect(r.move(to: CGPoint(x: 50, y: 100)) == .left)
        #expect(r.move(to: CGPoint(x: 0, y: 100)) == nil)
        #expect(r.end() == false)

        r.begin(at: CGPoint(x: 100, y: 100))
        #expect(r.move(to: CGPoint(x: 105, y: 60)) == .down)

        r.begin(at: CGPoint(x: 100, y: 100))
        #expect(r.move(to: CGPoint(x: 103, y: 98)) == nil)
        #expect(r.end() == true)
        #expect(r.end() == false)
    }

    @Test func pointerFromScrollPhases() {
        #expect(Pointer(phase: [], momentum: []) == .mouse)
        #expect(Pointer(phase: .changed, momentum: []) == .trackpad)
        #expect(Pointer(phase: [], momentum: .changed) == .trackpad)
    }

    @Test func onlyExternalMiceCount() {
        #expect(Pointer.isMouse(page: 1, usage: 2, builtIn: false, product: "MX Master 3"))
        #expect(!Pointer.isMouse(page: 1, usage: 2, builtIn: true, product: "Apple Internal Keyboard / Trackpad"))
        #expect(!Pointer.isMouse(page: 1, usage: 2, builtIn: false, product: "Magic Trackpad"))
        #expect(!Pointer.isMouse(page: 1, usage: 6, builtIn: false, product: "Keyboard"))
    }
}

@Suite struct LayoutTests {
    private let notch = CGSize(width: 224, height: 38)

    @Test func sizesMatchMeasuredReference() {
        #expect(IslandLayout.compact(notch: notch) == CGSize(width: 298, height: 38))
        #expect(IslandLayout.hud(notch: notch) == CGSize(width: 420, height: 40))
        #expect(IslandLayout.expanded(notch: notch) == CGSize(width: 380, height: 177))
    }

    @Test func marqueeStaysStillWhenTextFits() {
        #expect(Marquee.offset(elapsed: 10, textWidth: 100, width: 200) == 0)
    }

    @Test func marqueeWaitsThenScrollsAndLoops() {
        #expect(Marquee.offset(elapsed: 1, textWidth: 300, width: 200) == 0)
        #expect(Marquee.offset(elapsed: 3, textWidth: 300, width: 200) == -30)
        let cycle = 2 + Double(300 + Marquee.gap) / 30
        #expect(Marquee.offset(elapsed: cycle + 1, textWidth: 300, width: 200) == 0)
    }

    @Test func outputSymbolFollowsDevice() {
        #expect(Audio.symbol(name: "AirPods Pro de Ana", bluetooth: true) == "airpodspro")
        #expect(Audio.symbol(name: "AirPods", bluetooth: true) == "airpods")
        #expect(Audio.symbol(name: "WH-1000XM4", bluetooth: true) == "headphones")
        #expect(Audio.symbol(name: "AirPods Max", bluetooth: true) == "airpodsmax")
        #expect(Audio.symbol(name: "MacBook Pro Speakers", bluetooth: false, builtIn: true) == "laptopcomputer")
    }
}

@Suite struct PlaybackTests {
    private func track(_ playing: Bool) -> Track {
        Track(app: "Music", title: "S", artist: "A", duration: 10, position: 0,
              playing: playing, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
    }

    @Test func onlyAPauseStartsTheIdleLinger() {
        #expect(NowPlaying.justPaused(old: track(true), new: track(false)))
        #expect(!NowPlaying.justPaused(old: track(false), new: track(false)))
        #expect(!NowPlaying.justPaused(old: nil, new: track(false)))
    }
}

@Suite struct SystemPlayerTests {
    @Test func onlyWideBrowserArtworkIsAVideo() {
        #expect(NowPlaying.isVideo(app: "com.google.Chrome", artwork: CGSize(width: 150, height: 83)))
        #expect(!NowPlaying.isVideo(app: "com.google.Chrome", artwork: CGSize(width: 768, height: 768)))
        #expect(!NowPlaying.isVideo(app: "Spotify", artwork: CGSize(width: 150, height: 83)))
        #expect(!NowPlaying.isVideo(app: "com.google.Chrome", artwork: nil))
    }

    @Test func skippingStaysInsideTheVideo() {
        #expect(NowPlaying.skipped(from: 2, by: -5, duration: 100) == 0)
        #expect(NowPlaying.skipped(from: 50, by: 5, duration: 100) == 55)
        #expect(NowPlaying.skipped(from: 98, by: 5, duration: 100) == 100)
    }

    private func track(_ app: String, playing: Bool) -> Track {
        Track(app: app, title: "S", artist: "A", duration: 10, position: 0,
              playing: playing, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
    }

    @Test func readsABrowserSong() throws {
        let json = #"{"app":"com.google.Chrome","title":"S","artist":"A","duration":238.5,"elapsed":4,"timestamp":100,"playing":true,"artwork":"aGk="}"#
        let update = try #require(SystemPlayer.parse(Data(json.utf8), now: Date()))
        let track = try #require(update.track)
        #expect(track.playing)
        #expect(!track.scripted)
        #expect(track.duration == 238.5)
        #expect(track.fetchedAt == Date(timeIntervalSince1970: 100))
        #expect(update.artwork == Data("hi".utf8))
    }

    @Test func emptyLineMeansNothingIsPlaying() throws {
        let update = try #require(SystemPlayer.parse(Data("{}".utf8), now: Date()))
        #expect(update.track == nil)
        #expect(SystemPlayer.parse(Data("x".utf8), now: Date()) == nil)
    }

    @Test func whatIsPlayingWins() {
        let browser = track("com.google.Chrome", playing: true), music = track("Music", playing: true)
        var pausedBrowser = browser, pausedMusic = music
        pausedBrowser.playing = false
        pausedMusic.playing = false
        #expect(NowPlaying.choose(scripted: pausedMusic, system: browser, current: "Music") == browser)
        #expect(NowPlaying.choose(scripted: music, system: pausedBrowser, current: nil) == music)
        #expect(NowPlaying.choose(scripted: pausedMusic, system: pausedBrowser, current: browser.app) == pausedBrowser)
        #expect(NowPlaying.choose(scripted: pausedMusic, system: pausedBrowser, current: nil) == pausedMusic)
        #expect(NowPlaying.choose(scripted: nil, system: nil, current: nil) == nil)
    }

    @Test func musicAppsAreNotReadTwice() {
        #expect(track("com.apple.Music", playing: true).scriptedBundle)
        #expect(!track("com.google.Chrome", playing: true).scriptedBundle)
    }
}

@Suite struct TrackParsingTests {
    @Test func spotifyUsesMillisecondsAndCommaDecimals() throws {
        let out = "playing\nSong\nArtist\n215000\n12,5\ntrue\ntrue\nhttps://example.test/a.jpg"
        let track = try #require(NowPlaying.parse(out, app: "Spotify", now: Date()))
        #expect(track.title == "Song")
        #expect(track.artist == "Artist")
        #expect(track.duration == 215)
        #expect(track.position == 12.5)
        #expect(track.playing)
        #expect(track.shuffle)
        #expect(track.repeating)
        #expect(track.artworkURL == "https://example.test/a.jpg")
    }

    @Test func musicUsesSecondsAndHasNoArtworkURL() throws {
        let track = try #require(NowPlaying.parse("paused\nSong\nArtist\n215.4\n3.0\nfalse\nall", app: "Music", now: Date()))
        #expect(track.duration == 215.4)
        #expect(!track.playing)
        #expect(!track.shuffle)
        #expect(track.repeating)
        #expect(track.artworkURL.isEmpty)
    }

    @Test func favoriteIsUnknownUnlessTheAppReportsIt() throws {
        let loved = try #require(NowPlaying.parse("paused\nS\nA\n215\n3\nfalse\nall\n\ntrue", app: "Music", now: Date()))
        let spotify = try #require(NowPlaying.parse("paused\nS\nA\n215\n3\nfalse\nfalse\nurl\n", app: "Spotify", now: Date()))
        #expect(loved.favorite == true)
        #expect(spotify.favorite == nil)
    }

    @Test func rejectsEmptyOrShortOutput() {
        #expect(NowPlaying.parse("", app: "Music", now: Date()) == nil)
        #expect(NowPlaying.parse("playing\nSong", app: "Music", now: Date()) == nil)
    }
}

@Suite struct HUDTests {
    @Test func builtInSpeakerFollowsTheLevel() {
        func symbol(_ value: Double, muted: Bool = false) -> String {
            Audio.volumeSymbol(value: value, muted: muted, device: "laptopcomputer", builtIn: true)
        }
        #expect(symbol(0.1) == "speaker.wave.1.fill")
        #expect(symbol(0.5) == "speaker.wave.2.fill")
        #expect(symbol(1) == "speaker.wave.3.fill")
        #expect(symbol(0) == "speaker.slash.fill")
        #expect(symbol(0.5, muted: true) == "speaker.slash.fill")
    }

    @Test func changingTheLevelKeepsTheSameNotice() {
        let low = HUD(symbol: "speaker.wave.1.fill", title: "Volumen", value: 0.2)
        let high = HUD(symbol: "speaker.wave.3.fill", title: "Volumen", value: 0.9)
        #expect(low.kind == high.kind)
        #expect(low.kind != HUD(symbol: "sun.max.fill", title: "Pantalla", value: 0.2).kind)
    }

    @Test func headphonesKeepTheirOwnIcon() {
        #expect(Audio.volumeSymbol(value: 0.5, muted: false, device: "airpodspro", builtIn: false) == "airpodspro")
    }
}

@Suite struct WaveColorTests {
    @Test func darkCoversAreLightenedAndTheRestStayTheSame() {
        #expect(ArtworkColor.legible([0.9, 0.2, 0.1]) == [0.9, 0.2, 0.1])
        #expect(ArtworkColor.legible([0, 0, 0]) == [0.5, 0.5, 0.5])
        // Conserva el tono.
        let blue = ArtworkColor.legible([0.05, 0.1, 0.25])
        #expect(abs(blue[2] - 0.5) < 0.001 && abs(blue[0] - 0.1) < 0.001)
        // Un negro con apenas algo de rojo no se vuelve rojo fuerte.
        #expect(ArtworkColor.legible([0.02, 0, 0])[1] > 0.4)
    }

    @Test func aBlackCoverGivesVisibleWaves() throws {
        let black = NSImage(size: NSSize(width: 60, height: 60), flipped: false) { NSColor.black.setFill(); $0.fill(); return true }
        let waves = try #require(ArtworkColor.waves(of: black))
        let color = try #require(ArtworkColor.average(of: waves))
        #expect(color.brightnessComponent > 0.45)
    }
}

@Suite struct LiveWaveTests {
    private func feed(_ analyzer: WaveAnalyzer, hertz: Double, seconds: Double, volume: Float) {
        let wave = (0..<Int(seconds * 48_000)).map { Float(sin(2 * .pi * hertz * Double($0) / 48_000)) * volume }
        wave.withUnsafeBufferPointer { analyzer.feed($0) }
    }

    @Test func eachBarFollowsItsOwnTones() {
        let analyzer = WaveAnalyzer(rate: 48_000)
        feed(analyzer, hertz: 80, seconds: 0.4, volume: 0.5)
        #expect(analyzer.levels[0] > 0.8 && analyzer.levels[5] < 0.2)
        feed(analyzer, hertz: 5000, seconds: 0.6, volume: 0.5)
        #expect(analyzer.levels[5] > 0.8 && analyzer.levels[0] < 0.2)
    }

    @Test func silenceIsNoticedAndFallsToZero() {
        let analyzer = WaveAnalyzer(rate: 48_000)
        feed(analyzer, hertz: 80, seconds: 0.4, volume: 0.5)
        #expect(analyzer.quiet == 0)
        feed(analyzer, hertz: 80, seconds: 2, volume: 0)
        #expect(analyzer.quiet > LiveWaves.patience && analyzer.levels.allSatisfy { $0 < 0.05 })
    }

    @Test func helpersCountAsTheirApp() {
        #expect(AudioProcess.belongs("com.google.Chrome.helper", to: "com.google.Chrome"))
        #expect(!AudioProcess.belongs("com.apple.MusicKit", to: "com.apple.Music"))
    }

    @Test func withoutSoundTheWavesStayAnimated() {
        #expect(LiveWaves.shared.level(0, of: 5) == nil)
    }
}

@Suite struct DisplayTests {
    @Test func picksTheChosenScreens() {
        // Monitor externo como principal y la integrada despues.
        let screens: [(id: CGDirectDisplayID, notch: Bool)] = [(7, false), (1, true), (9, false)]
        #expect(DisplayChoice.main.pick(from: screens) == [7])
        #expect(DisplayChoice.builtIn.pick(from: screens) == [1])
        #expect(DisplayChoice.all.pick(from: screens) == [1, 7, 9])
    }

    @Test func withoutNotchTheMainScreenGoesFirst() {
        #expect(DisplayChoice.builtIn.pick(from: [(7, false), (9, false)]) == [7])
        #expect(DisplayChoice.all.pick(from: [(7, false), (9, false)]) == [7, 9])
        #expect(DisplayChoice.all.pick(from: []).isEmpty)
    }

    @Test func otherIslandsRepeatNoticesButOpenAlone() {
        let first = IslandModel(settings: testPrefs(), media: NowPlaying())
        let other = IslandModel(mirroring: first)
        first.hud = HUD(title: "Volumen")
        first.locked = true
        first.hidden = true
        #expect(other.hud?.title == "Volumen" && other.locked && other.hidden)
        first.expanded = true
        #expect(!other.expanded)
        first.hud = nil
        #expect(other.hud == nil)
    }

    @Test func theCapsuleFitsInTheMenuBar() {
        #expect(PillLayout.height(menuBar: 30) == 25)
        #expect(PillLayout.height(menuBar: 24) == 19)
        // Con la barra de menu oculta.
        #expect(PillLayout.height(menuBar: 0) == 25)
    }

    @Test func capsuleIconsAreLargerThanTheRest() {
        let model = IslandModel(settings: testPrefs(), media: NowPlaying())
        model.hasNotch = false
        model.notchSize = CGSize(width: 72, height: 19)
        #expect(model.iconUnit == model.unit * PillLayout.iconBoost)
        model.hasNotch = true
        #expect(model.iconUnit == 1)
    }

    @Test func theCapsuleOnlyShowsWithSomethingToSay() {
        let model = IslandModel(settings: testPrefs(), media: NowPlaying())
        model.hasNotch = false
        model.notchSize = CGSize(width: 72, height: 25)
        #expect(!model.visible)
        model.hud = HUD(symbol: "sun.max", value: 0.5)
        #expect(model.visible && model.islandSize == CGSize(width: 222, height: 25))
        model.expanded = true
        #expect(model.islandSize == CGSize(width: 320, height: 175))
        model.expanded = false
        model.hud = nil
        model.hasNotch = true
        #expect(model.visible)
    }
}

@Suite struct TourTests {
    private func model(weather: Bool = true) -> IslandModel {
        let prefs = testPrefs()
        prefs.weather = weather
        prefs.hapticFeedback = false
        return IslandModel(settings: prefs, media: NowPlaying(), weather: WeatherService(preview: .sample))
    }

    private func hint(_ model: IslandModel) -> String {
        model.tour?.hint(expanded: model.expanded, page: model.visiblePage).text ?? ""
    }

    @Test func asksForGesturesThatWorkRightNow() {
        let model = model()
        model.startTour()
        #expect(model.state == .tour)
        #expect(hint(model).contains("mover"))
        // Sin actividades el gesto cuenta como practica.
        model.perform(.right)
        #expect(hint(model).contains("abrir"))
        model.open()
        model.page = .music
        #expect(hint(model).contains("clima"))
        model.perform(.left)
        #expect(model.tour?.isDone == true)
    }

    @Test func openingFirstNeverAsksForASongWhileOpen() {
        let model = model()
        model.startTour()
        model.open()
        model.page = .music
        #expect(hint(model).contains("clima"))
        model.perform(.left)
        #expect(model.page == .weather)
        #expect(hint(model).contains("cerrar"))
        model.close()
        #expect(hint(model).contains("mover"))
        model.perform(.left)
        #expect(model.tour?.isDone == true)
    }

    @Test func skipsThePagesWithASinglePage() {
        let model = model(weather: false)
        model.startTour()
        model.perform(.left)
        model.open()
        #expect(model.tour?.isDone == true)
    }

    @Test func mouseHintsTalkAboutDragAndWheel() {
        let model = model()
        model.startTour()
        let tour = model.tour!
        #expect(tour.hint(expanded: false, page: .music, pointer: .mouse).text.contains("Arrastra"))
        #expect(tour.hint(expanded: true, page: .music, pointer: .mouse).text.contains("rueda"))
        #expect(tour.hint(expanded: true, page: .music, pointer: .trackpad).text.contains("dos dedos"))
    }

    @Test func wheelFlipsPagesWhenOpen() {
        let model = model()
        model.startTour()
        model.wheel(.down)
        #expect(model.expanded)
        model.page = .music
        model.wheel(.down)
        #expect(model.page == .weather)
        model.wheel(.up)
        #expect(model.page == .music && model.expanded)
    }

    @Test func canBeSkippedAndRepeated() {
        let model = model()
        model.startTour()
        model.endTour()
        #expect(model.tour == nil && model.state == .idle)
        model.startTour()
        #expect(model.tour?.isDone == false)
    }
}

@Suite struct HeadphoneModelTests {
    @Test func everyHeadphoneSymbolHasAModel() {
        for name in ["AirPods Pro de Ana", "AirPods Max", "AirPods", "WH-1000XM5"] {
            #expect(HeadphoneModel(symbol: Audio.symbol(name: name, bluetooth: true)) != nil)
        }
        #expect(HeadphoneModel(symbol: Audio.symbol(name: "MacBook Pro Speakers", bluetooth: false, builtIn: true)) == nil)
        #expect(HeadphoneModel(symbol: nil) == nil)
    }

    @Test func everyModelHasAFullTurn() {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources")
        for model in HeadphoneModel.allCases { #expect(model.frames(in: folder).count == 72) }
        // Sin el archivo queda el icono plano.
        #expect(HeadphoneModel.proBuds.frames(in: nil).isEmpty)
    }
}

@Suite struct ScreenCornersTests {
    @Test func coversOnlyTheOutsideOfTheCurve() {
        let r = ScreenCorners.radius
        let frames = ScreenCorners.frames(in: CGRect(x: -1800, y: 50, width: 1800, height: 1169))
        #expect(frames == [CGRect(x: -1800, y: 50, width: r, height: r), CGRect(x: -r, y: 50, width: r, height: r)])
        let left = ScreenCorners.shape(left: true), right = ScreenCorners.shape(left: false)
        #expect(left.contains(CGPoint(x: 0.5, y: 0.5)) && !left.contains(CGPoint(x: r - 1, y: r - 1)))
        #expect(right.contains(CGPoint(x: r - 0.5, y: 0.5)) && !right.contains(CGPoint(x: 1, y: r - 1)))
    }
}

@MainActor

@Suite struct BorrowedCoverTests {
    private func track(_ app: String, _ title: String) -> Track {
        Track(app: app, title: title, artist: "A", duration: 1, position: 0, playing: true, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
    }

    @Test func usesTheSystemCoverOnlyForTheSameSong() {
        let song = track("Music", "Non-Stop")
        #expect(NowPlaying.same(song, track("com.apple.Music", "Non-Stop")))
        #expect(!NowPlaying.same(song, track("com.apple.Music", "Otra")))
        #expect(!NowPlaying.same(song, track("com.google.Chrome", "Non-Stop")))
        #expect(!NowPlaying.same(song, nil))
    }
}

@Suite struct FavoriteTests {
    private func track(_ app: String, playing: Bool = false, favorite: Bool? = nil) -> Track {
        Track(app: app, title: "A", artist: "B", duration: 1, position: 0, playing: playing, shuffle: false, repeating: false, favorite: favorite, artworkURL: "", fetchedAt: Date())
    }

    @Test func pausingKeepsTheSameApp() {
        let both = [track("Spotify"), track("Music")]
        #expect(NowPlaying.pick(both, current: "Music")?.app == "Music")
        #expect(NowPlaying.pick(both, current: nil)?.app == "Spotify")
        #expect(NowPlaying.pick([track("Spotify", playing: true), track("Music")], current: "Music")?.app == "Spotify")
    }

    @Test func theStarIgnoresLateReadings() {
        let now = Date(), song = track("Music", favorite: false)
        let chosen = NowPlaying.Favorite(song: song.id, value: true, until: now + 4)
        #expect(chosen.applied(to: song, now: now)?.favorite == true)
        #expect(chosen.applied(to: song, now: now + 5)?.favorite == false)
        // Otra cancion, o una app sin favoritos, no cambia.
        #expect(chosen.applied(to: track("Spotify"), now: now)?.favorite == nil)
    }
}

@MainActor
@Suite struct NoticeTests {
    private func model(_ notice: Notice) -> IslandModel {
        let m = IslandModel(settings: testPrefs(), media: NowPlaying())
        m.hasNotch = true
        m.notices.arrived(notice)
        return m
    }

    @Test func readsTheAppFromTheLog() {
        let line = #"[net.whatsapp.WhatsApp:2066CECC][record: <NotificationRecord app:"net.whatsapp.WhatsApp">] displaying as banner, body: <private>"#
        #expect(Notices.parse(line) == Notice(id: "2066CECC", app: "net.whatsapp.WhatsApp"))
        // Las apps agregan su propio identificador.
        #expect(Notices.parse(line.replacingOccurrences(of: "2066CECC", with: "2066CECC:73E8-FF3C")) == Notice(id: "2066CECC", app: "net.whatsapp.WhatsApp"))
        #expect(NoticeBanner.plain("\u{200E}WhatsApp") == "WhatsApp")
        #expect(Notices.parse("[net.whatsapp.WhatsApp:2066CECC] updating existing notification") == nil)
        #expect(Notices.parse("displaying as banner") == nil)
    }

    @Test func findsTheStackOfTheApp() {
        #expect(NoticeBanner.belongs("\u{200E}WhatsApp, Ana, Hola, stacked", to: "WhatsApp"))
        #expect(NoticeBanner.belongs("Claude, Muesca, Listo", to: "Claude"))
        #expect(!NoticeBanner.belongs("Claude Duet, Claude Duet, Hola", to: "Claude"))
        #expect(!NoticeBanner.belongs("WhatsApp", to: "WhatsApp"))
    }

    @Test func hidesTheNoticeOfTheFrontApp() {
        let notice = Notice(id: "1", app: "net.whatsapp.WhatsApp")
        let m = model(notice)
        #expect(m.ball(.left) == .notice(notice))
        m.settings.hideFrontApp = true
        m.front = notice.app
        #expect(m.ball(.left) == nil)
    }

    @Test func knowsWhenAPersonWrites() {
        #expect(Notices.person("net.whatsapp.WhatsApp +[UNSImageProvider generateEphemeralContactsForImageRenderingWithContext:bundleIdentifier:]: Start getting contacts") == "net.whatsapp.WhatsApp")
        #expect(Notices.person("[net.whatsapp.WhatsApp:1] displaying as banner") == nil)
        #expect(ContactPhoto.key("\u{200E}Ana  Pérez ") == ContactPhoto.key("ana perez"))
    }

    @Test func showsTheNoticeOnTheLeft() {
        let notice = Notice(id: "1", app: "a", title: "Ana", message: "Hola")
        let m = model(notice)
        #expect(m.ball(.left) == .notice(notice) && m.ball(.right) == nil)
        m.locked = true
        #expect(m.ball(.left) == nil)
        m.locked = false
        m.settings.notices = false
        #expect(m.ball(.left) == nil)
    }

    @Test func onlyMessagesCanBeAnswered() {
        let sms = Notice(id: "1", app: MessageReply.app, title: "Ana", message: "Hola")
        #expect(sms.canReply && NoticeLayout.total(sms) == NoticeLayout.height(sms) + NoticeLayout.replyGap + NoticeLayout.reply)
        let other = Notice(id: "2", app: "net.whatsapp.WhatsApp", title: "Ana", message: "Hola")
        #expect(!other.canReply && NoticeLayout.total(other) == NoticeLayout.height(other))
        let draft = ReplyDraft()
        draft.text = "  "
        #expect(draft.isEmpty)
    }

    @Test func aClickPreviewsTheMessage() {
        let m = model(Notice(id: "1", app: "a", title: "Ana", message: "Hola"))
        m.openBallApp(.left)
        #expect(m.expanded && m.visiblePage == .notice && m.notices.current == nil)
        // Con la Mac bloqueada el mensaje no se ve.
        m.locked = true
        #expect(m.visiblePage == .music)
    }

    @Test func thePreviewFitsTheMessage() {
        func height(_ text: String) -> CGFloat { NoticeLayout.height(Notice(id: "1", app: "a", title: "Ana", message: text)) }
        let long = String(repeating: "palabras ", count: 80)
        #expect(height("Hola") == NoticeLayout.icon)
        #expect(height(long) > height("Hola") && height(long) == height(long + long))
        let m = model(Notice(id: "1", app: "a", title: "Ana", message: "Hola"))
        m.openBallApp(.left)
        #expect(m.islandSize.height < IslandLayout.expanded(notch: m.notchSize).height)
    }

    @Test func theMessageCanOpenOnArrival() {
        let off = model(Notice(id: "1", app: "a", title: "Ana", message: "Hola"))
        off.autoPreview(off.notices.current)
        #expect(!off.expanded)
        let m = model(Notice(id: "1", app: "a", title: "Ana", message: "Hola"))
        m.settings.noticeAutoPreview = true
        m.autoPreview(m.notices.current)
        #expect(m.expanded && m.visiblePage == .notice && m.notices.current == nil && m.autoPreviewing)
        // Cerrarla a mano no la vuelve a abrir, y sin texto no se abre.
        m.close()
        m.autoPreview(Notice(id: "1", app: "a", title: "Ana", message: "Hola"))
        m.autoPreview(Notice(id: "2", app: "a"))
        #expect(!m.expanded && !m.autoPreviewing)
    }

    @Test func aClickCanOpenTheAppInstead() {
        let m = model(Notice(id: "1", app: "no.existe", title: "Ana"))
        m.settings.noticeTap = .open
        m.openBallApp(.left)
        #expect(!m.expanded && m.notices.current == nil)
        // Sin texto tampoco hay vista previa.
        let empty = model(Notice(id: "2", app: "no.existe"))
        empty.openBallApp(.left)
        #expect(!empty.expanded)
    }
}
