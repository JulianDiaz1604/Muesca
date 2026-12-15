import AppKit
import Testing
@testable import Muesca

@MainActor
@Suite struct LyricsTests {
    private let file = """
    version: '1.0'
    metadata:
      title: Prueba
    lines:
    - text: "It's me: hola"
      start_ms: 1000
      end_ms: 3000
      words:
      - text: 'It''s '
        start_ms: 1000
      - text: 'me: '
        start_ms: 1500
      - text: hola
        start_ms: 2000
    - text: Otra linea
      start_ms: 4000
      end_ms: 5000
    plain: |-
      It's me: hola
      - text: no es una linea
    """

    @Test func readsTimedWords() {
        let lines = LyricsParser.timed(file)
        #expect(lines.count == 2)
        #expect(lines[0].text == "It's me: hola")
        #expect(lines[0].words == [.init(text: "It's ", start: 1), .init(text: "me: ", start: 1.5), .init(text: "hola", start: 2)])
        #expect(lines[0].end == 3)
        #expect(lines[1] == LyricLine(text: "Otra linea", start: 4, end: 5))
    }

    @Test func readsLineMarks() {
        let lines = LyricsParser.lrc("[ar:Alguien]\n[01:02.50] Dos\n[00:10.00][00:20.5]Coro\n[00:05] ")
        #expect(lines.map(\.start) == [5, 10, 20.5, 62.5])
        #expect(lines.map(\.text) == ["", "Coro", "Coro", "Dos"])
    }

    @Test func findsTheCurrentLine() {
        let lines = LyricsParser.timed(file)
        #expect(LyricsParser.index(at: 0.5, in: lines) == nil)
        #expect(LyricsParser.index(at: 3.5, in: lines) == 0)
        #expect(LyricsParser.index(at: 4, in: lines) == 1)
        #expect(LyricsParser.index(at: 4, in: []) == nil)
    }

    @Test func wordsFillOneAfterAnother() {
        let line = LyricsParser.timed(file)[0]
        #expect(line.progress(of: 0, at: 1.25, lineEnd: 3) == 0.5)
        #expect(line.progress(of: 1, at: 1.25, lineEnd: 3) == 0)
        #expect(line.progress(of: 2, at: 2.5, lineEnd: 3) == 0.5)
        #expect(line.progress(of: 2, at: 9, lineEnd: 3) == 1)
    }

    @Test func addsPausesOnlyWhenLong() {
        let lines = [LyricLine(text: "a", start: 10, end: 12), LyricLine(text: "b", start: 14, end: 15), LyricLine(text: "c", start: 25)]
        let result = LyricsParser.withPauses(lines)
        #expect(result.map(\.text) == ["", "a", "b", "", "c"])
        #expect(result[3].start == 15 && result[3].end == 25)
        // Con tiempos por linea, la pausa viene marcada con una linea vacia.
        let marked = [LyricLine(text: "a", start: 1), LyricLine(text: "", start: 4), LyricLine(text: "b", start: 6), LyricLine(text: "", start: 8), LyricLine(text: "c", start: 20)]
        #expect(LyricsParser.withPauses(marked).map(\.text) == ["a", "b", "", "c"])
    }

    @Test func findsBackingVocals() {
        func line(_ words: [String]) -> LyricLine { LyricLine(text: words.joined(), start: 0, words: words.map { .init(text: $0, start: 0) }) }
        #expect(line(["What ", "now ", "(lights, ", "lights)"]).backing == 2)
        #expect(line(["(lights, ", "lights)"]).backing == nil)
        #expect(line(["What (", "now) ", "then"]).backing == nil)
    }

    @Test func lettersFollowTheWord() {
        #expect(LyricMotion.letter(0, of: 4, word: 0.125) == 0.5)
        #expect(LyricMotion.letter(1, of: 4, word: 0.125) == 0)
        #expect(LyricMotion.letter(3, of: 4, word: 1) == 1)
        #expect(LyricMotion.swell(0, of: 4, word: 0) == 0)
        #expect(LyricMotion.swell(1, of: 4, word: 0.3) > LyricMotion.swell(3, of: 4, word: 0.3))
        #expect(LyricMotion.splits(.init(text: "dreams ", start: 0), lasting: 1.5))
        #expect(!LyricMotion.splits(.init(text: "dreams ", start: 0), lasting: 0.4))
        #expect(!LyricMotion.splits(.init(text: "\u{0645}\u{0631}\u{062D}", start: 0), lasting: 2))
    }

    @Test func ignoresTheArtistsInTheTitle() {
        let artists = "Metro Boomin, A$AP Rocky & Roisee"
        #expect(MotionSearch.plain("Am I Dreaming (Metro Boomin & A$AP Rocky, Roisee)", by: artists) == "Am I Dreaming")
        #expect(MotionSearch.plain("Am I Dreaming (Instrumental)", by: artists) == "Am I Dreaming (Instrumental)")
        #expect(MotionSearch.plain("Am I Dreaming", by: artists) == "Am I Dreaming")
    }

    @Test func simplifiesTitles() {
        #expect(LyricsParser.simpleTitle("Flashing Lights (feat. Dwele)") == "Flashing Lights")
        #expect(LyricsParser.simpleTitle("Come Together - Remastered 2009") == "Come Together")
        #expect(LyricsParser.simpleTitle("Come Together") == "Come Together")
        #expect(LyricsParser.simpleTitle("Without Me") == "Without Me")
    }
}

@MainActor
@Suite struct LockScreenTests {
    @Test func batterySymbols() {
        #expect(MacBattery(percent: 80, plugged: true).symbol == "bolt.fill")
        #expect(MacBattery(percent: 80, plugged: false).symbol == "battery.75percent")
        #expect(MacBattery(percent: 3, plugged: false).symbol == "battery.0percent")
    }

    @Test func clockFollowsTheRegion() {
        let date = Date(timeIntervalSince1970: 1_765_554_000)
        let zone = TimeZone(identifier: "UTC")!
        #expect(LockDate.time(date, locale: Locale(identifier: "en_US"), zone: zone) == "3:40")
        #expect(LockDate.time(date, locale: Locale(identifier: "es_ES"), zone: zone) == "15:40")
    }

    @Test func higherPositionRaisesTheCard() {
        let layout = LockLayout(size: CGSize(width: 1800, height: 1169))
        #expect(layout.cardY(open: false, position: Prefs.lockPositionDefault) == 792)
        #expect(layout.cardY(open: false, position: 1) < 792)
        // Nunca tapa la hora ni se sale por abajo.
        #expect(layout.cardY(open: false, position: 1) - LockCard.size.height / 2 > layout.widgetsY)
        #expect(layout.cardY(open: false, position: 0) + LockCard.size.height / 2 < 1169)
    }

    @Test func figureMustNotHideTheClock() {
        #expect(ArtworkLayers.allows(coverage: 0.1))
        #expect(!ArtworkLayers.allows(coverage: 0.8))
        #expect(!ArtworkLayers.allows(coverage: 0))
    }

    @Test func everyLockStartsWithTheCardAlone() {
        let m = LockModel(island: IslandModel(settings: testPrefs(), media: NowPlaying()))
        m.open = true
        m.showsLyrics = true
        m.full = true
        #expect(!m.isOpen)
        m.reset()
        #expect(!m.open && !m.showsLyrics && !m.full)
    }

    @Test func modeNames() {
        #expect(FocusMode(id: "com.apple.donotdisturb.mode.default", symbol: "", color: "").title == "No molestar")
        #expect(FocusMode(id: "com.apple.focus.work", symbol: "", color: "").title == "Trabajo")
        #expect(FocusMode(id: "ABC-123", symbol: "", color: "").title == nil)
    }

    @Test func awakeStops() {
        let awake = ScreenAwake()
        awake.start(minutes: 1)
        #expect(awake.active)
        awake.stop()
        #expect(!awake.active)
    }
}

@MainActor
@Suite struct MotionArtworkTests {
    @Test func choosesTheAlbumOfTheSong() {
        let songs: [MotionSearch.Song] = [
            .init(trackName: "Flashing Lights", artistName: "Vitamin String Quartet", trackTimeMillis: 237_000, collectionId: 1),
            .init(trackName: "Flashing Lights (feat. Dwele)", artistName: "Kanye West", trackTimeMillis: 237_440, collectionId: 2,
                  collectionViewUrl: "https://music.apple.com/us/album/flashing-lights/2?i=5&uo=4"),
            .init(trackName: "Flashing Lights", artistName: "Kanye West", trackTimeMillis: 400_000, collectionId: 3),
            .init(trackName: "Flashing Lights", artistName: "Kanye West & Dwele", trackTimeMillis: 238_000, collectionId: 2),
        ]
        #expect(MotionSearch.albums(for: "Flashing Lights (feat. Dwele)", artist: "Kanye West", duration: 237, in: songs) == [.init(id: 2, name: "flashing-lights")])
    }

    @Test func marksExplicitSongs() {
        func song(_ mark: String, artist: String = "Kendrick Lamar", seconds: Double = 177) -> MotionSearch.Song {
            .init(trackName: "HUMBLE.", artistName: artist, trackTimeMillis: seconds * 1000, trackExplicitness: mark)
        }
        func check(_ songs: MotionSearch.Song...) -> Bool { MotionSearch.isExplicit("HUMBLE.", artist: "Kendrick Lamar", duration: 177, in: songs) }
        #expect(check(song("notExplicit"), song("explicit")))
        // La edicion censurada solo existe si la original es explicita.
        #expect(check(song("cleaned")))
        #expect(!check(song("notExplicit")))
        #expect(!check(song("explicit", artist: "Otra Banda"), song("explicit", seconds: 300)))
    }

    @Test func readsOnlyVideosFromApple() {
        func page(_ url: String) -> String { #"{"motionDetailSquare":{"previewFrame":{"width":1},"video":"\#(url)"}}"# }
        #expect(MotionSearch.video(in: page("https://mvod.itunes.apple.com/a/b_default.m3u8"))?.lastPathComponent == "b_default.m3u8")
        #expect(MotionSearch.video(in: page("https://example.com/b.m3u8")) == nil)
        #expect(MotionSearch.video(in: #"{"videoArtwork":null}"#) == nil)
    }

    @Test func followsOtherEditionsOfTheSameAlbum() {
        let page = #"<a href="/us/album/graduation/10"><a href="https://music.apple.com/us/album/graduation/20"><a href="/us/album/ye/30"><a href="/us/album/graduation/20">"#
        #expect(MotionSearch.editions(in: page, of: 10) == [.init(id: 20, name: "graduation")])
    }
}

@MainActor
@Suite struct LockLookTests {
    @Test func readsTheClockFaceChosenInMacOS() {
        func face(_ values: [String: Any]) -> ClockFace { ClockFace.read { values[$0] } }
        #expect(face(["ClockFontIdentifier": "newYork", "ClockFontWeight": "729.95"]) == ClockFace(style: .newYork, weight: 729.95))
        #expect(face(["ClockFontIdentifier": "rail", "ClockFontWeight": 5000]) == ClockFace(style: .rail, weight: 1000))
        #expect(face(["ClockFontIdentifier": "desconocida"]) == ClockFace())
        #expect(face([:]) == ClockFace())
    }

    @Test func lyricsAndFullScreenTakeTurns() {
        let media = NowPlaying()
        let model = LockModel(island: IslandModel(settings: testPrefs(), media: media), lyrics: LyricsService(preview: [LyricLine(text: "a", start: 0)]))
        media.track = Track(app: "x", title: "a", artist: "b", duration: 10, position: 0, playing: false, shuffle: false, repeating: false, favorite: false, artworkURL: "", fetchedAt: Date())
        media.artwork = NSImage(size: NSSize(width: 10, height: 10))
        model.open = true
        #expect(model.motionOpen && !model.lyricsOpen)
        model.full = true
        model.toggleLyrics()
        #expect(model.lyricsOpen && !model.full && !model.motionOpen)
        model.full = true
        #expect(!model.lyricsOpen && model.motionOpen)
        // Desde pantalla completa la letra siempre se abre, aunque ya estuviera elegida.
        model.toggleLyrics()
        #expect(model.lyricsOpen)
        model.toggleLyrics()
        #expect(!model.lyricsOpen)
    }
}

@MainActor
@Suite struct FluidityTests {
    @Test func lyricClockNeverJumpsWithSmallErrors() {
        let timer = LyricTimer()
        let start = Date()
        var previous = timer.position(10, playing: true, at: start)
        for frame in 1...600 {
            let seconds = Double(frame) / 60
            // El reproductor se adelanta y atrasa hasta tres decimas en cada aviso.
            let noise = Int(seconds) % 2 == 0 ? 0.3 : -0.3
            let now = timer.position(10 + seconds + noise, playing: true, at: start.addingTimeInterval(seconds))
            #expect(now > previous && now - previous < 1.1 / 60)
            previous = now
        }
        #expect(abs(previous - 20) < 0.3)
        // Mover la barra o pausar si cambia de golpe.
        #expect(timer.position(90, playing: true, at: start.addingTimeInterval(10.1)) == 90)
        #expect(timer.position(90.4, playing: false, at: start.addingTimeInterval(10.2)) == 90.4)
    }

    @Test func wordsLightUpOnlyBehindTheSweep() {
        for edge in [0.1, 0.45, 2.5] {
            // Luz en un punto de la palabra, como la pinta el degradado.
            func light(_ x: Double, _ progress: Double) -> Double {
                let s = LyricMotion.sweep(progress, edge: edge)
                return x <= s.full ? s.light : x >= s.empty ? 0 : s.light * (s.empty - x) / (s.empty - s.full)
            }
            for x in stride(from: 0.0, through: 1, by: 0.1) {
                var previous = 0.0
                for step in 0...200 {
                    let now = light(x, Double(step) / 200)
                    // Nunca se apaga algo que ya se encendio.
                    #expect(now >= previous - 1e-9)
                    previous = now
                }
                #expect(light(x, 0) < 0.001 && light(x, 1) > 0.999)
            }
        }
    }

    @Test func choosesOneLightVideoFile() {
        func entry(_ rate: Int, _ side: Int, _ codec: String, _ url: String) -> String {
            "#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=\(rate),CODECS=\"\(codec)\",RESOLUTION=\(side)x\(side)\n\(url)\n"
        }
        let host = "https://mvod.itunes.apple.com/"
        let master = entry(300_000, 1080, "avc1", host + "a.m3u8") + entry(3_100_000, 1080, "hvc1", host + "b.m3u8")
            + entry(9_000_000, 1080, "hvc1", host + "c.m3u8") + entry(3_000_000, 2160, "hvc1", host + "d.m3u8") + entry(3_200_000, 1080, "hvc1", "https://example.com/e.m3u8")
        let variant = MotionSearch.variant(in: master)
        #expect(variant?.lastPathComponent == "b.m3u8")
        let base = URL(string: host + "x/b.m3u8")!
        #expect(MotionSearch.file(in: "#EXTM3U\n#EXTINF:3\nv.mp4\n#EXTINF:3\nv.mp4\n", at: base)?.absoluteString == host + "x/v.mp4")
        #expect(MotionSearch.file(in: "1.mp4\n2.mp4", at: base) == nil)
        #expect(MotionSearch.file(in: "https://example.com/v.mp4", at: base) == nil)
    }
}

@Suite struct IslandMotionTests {
    private func playing() -> NowPlaying {
        let media = NowPlaying()
        // Sin artista no se busca nada en la red.
        media.track = Track(app: "Music", title: "a", artist: "", duration: 100, position: 0, playing: true, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        media.artwork = NSImage(size: NSSize(width: 100, height: 100))
        return media
    }

    @Test func runsOnlyWhileTheIslandShowsMusic() {
        let prefs = testPrefs()
        prefs.hapticFeedback = false
        let model = IslandModel(settings: prefs, media: playing(), weather: WeatherService(preview: .sample))
        #expect(!model.motion.active)
        model.open()
        #expect(model.motion.active)
        model.page = .weather
        #expect(!model.motion.active)
        model.page = .music
        #expect(model.motion.active)
        model.close()
        #expect(!model.motion.active)
        prefs.islandMotion = false
        model.open()
        #expect(!model.motion.active)
    }

    @Test func keepsRunningWhileAnotherIslandIsOpen() {
        let prefs = testPrefs()
        prefs.hapticFeedback = false
        let first = IslandModel(settings: prefs, media: playing(), weather: WeatherService(preview: .sample))
        let second = IslandModel(mirroring: first)
        first.open()
        second.open()
        first.close()
        #expect(first.motion.active)
        second.close()
        #expect(!first.motion.active)
    }

    @Test func lockScreenKeepsItsOwnSwitch() {
        let prefs = testPrefs()
        let lock = LockModel(island: IslandModel(settings: prefs, media: playing()))
        lock.open = true
        #expect(lock.motionOpen)
        prefs.lockMotion = false
        #expect(!lock.motionOpen)
    }
}

@Suite struct LockCardFrameTests {
    @Test(arguments: [CGSize(width: 2560, height: 1440), CGSize(width: 1728, height: 1117), CGSize(width: 1512, height: 982)])
    func cardWindowUsesWholePoints(size: CGSize) {
        let layout = LockLayout(size: size)
        for open in [true, false] {
            for lyrics in [true, false] {
                let frame = layout.cardFrame(on: CGRect(origin: .zero, size: size), open: open, lyrics: lyrics, position: 0.37)
                #expect(frame == frame.integral)
            }
        }
    }
}
