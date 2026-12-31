import AppKit
import SwiftUI
import Testing
@testable import Muesca

@Suite struct CallWaveTests {
    @Test func eachVoiceMovesItsOwnSide() {
        let mine = CallWave.heights(22, mine: { _ in 1 }, theirs: { _ in 0 })
        #expect(mine[..<11].max()! > 0.9 && mine[11...].allSatisfy { $0 == 0 })
        let both = CallWave.heights(22, mine: { _ in 0.8 }, theirs: { _ in 0.8 })
        #expect(both[..<11].max()! > 0.7 && both[11...].max()! > 0.7)
        // Las dos iguales se ven como un espejo.
        #expect(zip(both, both.reversed()).allSatisfy { abs($0 - $1) < 1e-9 })
    }

    @Test func theEdgesStayAsDotsAndThePeaksDoNot() {
        for bars in [12, 22] {
            let full = CallWave.heights(bars, mine: { _ in 1 }, theirs: { _ in 1 })
            #expect(full[0] < 0.1 && full[bars - 1] < 0.1)
            // Dos picos: el centro, donde se juntan, es mas bajo.
            #expect(full[bars / 2 - 1] < full[..<(bars / 2)].max()! * 0.7)
            #expect((0..<bars).allSatisfy { (0...Double(WaveAnalyzer.bands - 1)).contains(CallWave.band($0, of: bars)) })
        }
        #expect(CallWave.heights(22, mine: { _ in 0 }, theirs: { _ in 0 }).allSatisfy { $0 == 0 })
    }
}

@Suite(.serialized) struct PlayersTests {
    private func track(_ app: String) -> Track {
        Track(app: app, title: "S", artist: "A", duration: 10, position: 0, playing: true, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
    }

    @Test func aHiddenAppDoesNotShow() {
        let hidden = ["com.google.Chrome", "com.spotify.client"]
        #expect(!Players.shows(track("com.google.Chrome"), hidden: hidden))
        // Una app web instalada desde Chrome es Chrome.
        #expect(!Players.shows(track("com.google.Chrome.app.abc"), hidden: hidden))
        #expect(!Players.shows(track("Spotify"), hidden: hidden))
        #expect(Players.shows(track("Music"), hidden: hidden))
        #expect(Players.shows(track("com.apple.Safari"), hidden: hidden))
        #expect(Players.shows(track("com.google.Chrome"), hidden: []))
    }

    @Test func newAppsJoinTheListOnce() {
        _ = testPrefs()
        Players.note("com.example.player")
        Players.note("com.example.player")
        Players.note("com.google.Chrome")
        Players.note("com.google.Chrome.helper")
        Players.note("")
        #expect(Players.seen == ["com.example.player"])
        let list = Players.list { $0 != "com.apple.Safari" }
        #expect(list.contains("com.example.player") && list.contains("com.google.Chrome") && !list.contains("com.apple.Safari"))
        #expect(Set(list).count == list.count)
    }
}

@Suite struct ReleaseNotesTests {
    @Test func readsVersionsGroupsAndItems() {
        let text = "# Novedades\n\n## 2.0\n\n### Nuevo\n- **Uno:** a\n- Dos\n### Arreglado\n- Tres\n\n## 1.0\n- Solo"
        #expect(Release.parse(text) == [
            Release(version: "2.0", groups: [.init(title: "Nuevo", items: ["**Uno:** a", "Dos"]), .init(title: "Arreglado", items: ["Tres"])]),
            Release(version: "1.0", groups: [.init(title: nil, items: ["Solo"])])
        ])
        #expect(Release.parse("").isEmpty)
    }

    /// La version de Info.plist siempre tiene sus novedades.
    @Test func thisVersionHasNotes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let releases = Release.parse(try String(contentsOf: root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8))
        let info = try #require(NSDictionary(contentsOf: root.appendingPathComponent("Info.plist")))
        let version = try #require(info["CFBundleShortVersionString"] as? String)
        #expect(releases.contains { $0.version == version && $0.groups.contains { !$0.items.isEmpty } })
    }

    @Test func theNewsOpenOnlyAfterAnUpdate() {
        #expect(Updates.isUpdate(from: "7", to: "8", used: true))
        #expect(!Updates.isUpdate(from: "8", to: "8", used: true))
        #expect(!Updates.isUpdate(from: "9", to: "8", used: true))
        #expect(Updates.isUpdate(from: "9", to: "10", used: true))
        // Las anteriores no guardaban nada; una instalacion nueva tampoco.
        #expect(Updates.isUpdate(from: nil, to: "8", used: true))
        #expect(!Updates.isUpdate(from: nil, to: "8", used: false))
    }
}

@Suite(.serialized) struct SettingsPagesTests {
    @Test func everySectionIsInTheSidebarOnce() {
        let shown = SettingsSection.groups.flatMap(\.1)
        #expect(shown.count == SettingsSection.allCases.count && Set(shown) == Set(SettingsSection.allCases))
    }

    @Test func theSearchFindsTheNewPlaces() {
        func found(_ text: String) -> [SettingsSection] { SettingsSection.allCases.filter { $0.matches(text) } }
        #expect(found("chrome") == [.media])
        #expect(found("estante") == [.shelf])
        #expect(found("registro de cambios") == [.updates])
        #expect(found("esquinas") == [.island])
        #expect(found("proxima reunion") == [.calendar])
    }

    @Test func showsWhereAFileIs() {
        #expect(ShelfSettings.place(URL.homeDirectory.appendingPathComponent("Documents/a.pdf")) == "~/Documents")
        #expect(ShelfSettings.place(FileShelf.received.appendingPathComponent("x/foto.png")) == "Guardado por Muesca")
    }

    /// Imagenes de cada pagina: MUESCA_SNAPSHOTS=carpeta ./test.sh --filter SettingsPages
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"] != nil))
    @MainActor func render() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"]!)
        let prefs = testPrefs()
        prefs.calls = true; prefs.meetings = true; prefs.hiddenPlayers = ["com.google.Chrome"]
        let box = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: box) }
        let store = TranscriptStore(folder: box.appendingPathComponent("Transcripts"))
        let transcript = store.place("Transcripción Meet 2026-12-31 10.32")
        try store.write("hola", to: transcript)
        let shelf = FileShelf(folder: box, transcripts: store)
        for name in ["Presupuesto 2027.xlsx", "Propuesta.pdf"] { try Data("x".utf8).write(to: box.appendingPathComponent(name)) }
        shelf.add([box.appendingPathComponent("Presupuesto 2027.xlsx"), box.appendingPathComponent("Propuesta.pdf"), transcript])
        let notes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("CHANGELOG.md")
        func save(_ view: some View, _ size: CGSize, _ name: String) throws {
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(white: 0.2, alpha: 1)
            window.contentView = host
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            try #require(image.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name).png"))
        }
        for section in SettingsSection.allCases {
            let selection = SettingsSelection()
            selection.section = section
            let view = SettingsView(settings: prefs, weather: WeatherService(preview: .sample), player: NowPlaying(), meetings: Meetings(source: FakeSource()), shelf: shelf, selection: selection)
            try save(view.background(Color(white: 0.2)), SettingsStyle.size, "settings-\(section.rawValue)")
        }
        let releases = Release.parse(try String(contentsOf: notes, encoding: .utf8))
        let updates = VStack(spacing: 17) { UpdatesSettings(settings: prefs, releases: releases) }
        try save(updates.padding(20).frame(width: 402).foregroundStyle(.white).background(Color(white: 0.2)), CGSize(width: 402, height: 1300), "updates-page")
        let levels = [0.9, 0.8, 0.95, 0.7, 0.5, 0.35]
        let quiet = [0.1, 0.12, 0.08, 0.05, 0.02, 0]
        let waves = VStack(spacing: 24) {
            ForEach(Array([(levels, levels), (levels, quiet), (quiet, levels), (quiet.map { _ in 0 }, quiet.map { _ in 0 })].enumerated()), id: \.offset) { _, pair in
                HStack(spacing: 40) {
                    CallWaves(bars: 22, height: 24, bar: 2, gap: 1.7, sample: CallWave.heights(22, mine: { pair.0[$0] }, theirs: { pair.1[$0] }))
                    CallWaves(height: 15, sample: CallWave.heights(12, mine: { pair.0[$0] }, theirs: { pair.1[$0] }))
                }
            }
        }
        try save(waves.scaleEffect(3).frame(width: 600, height: 520).background(.black), CGSize(width: 600, height: 520), "waves")
    }
}
