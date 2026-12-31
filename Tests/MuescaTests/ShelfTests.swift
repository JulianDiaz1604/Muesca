import AppKit
import SwiftUI
import Testing
@testable import Muesca

/// Carpeta y almacen propios, para no tocar los del usuario.
private struct Sandbox {
    let folder: URL
    let defaults = UserDefaults(suiteName: "muesca.tests.\(UUID().uuidString)")!

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func file(_ name: String, in subfolder: String? = nil) throws -> URL {
        let parent = subfolder.map { folder.appendingPathComponent($0) } ?? folder
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let url = parent.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return url
    }

    func shelf() -> FileShelf { FileShelf(defaults: defaults, folder: folder.appendingPathComponent("received")) }
}

private func names(_ shelf: FileShelf) -> [String] { shelf.items.map(\.name) }

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

@Suite(.serialized) struct FileShelfTests {
    @Test func addsInOrderWithoutRepeatingNorMissingFiles() throws {
        let box = try Sandbox()
        let shelf = box.shelf()
        let (a, b) = (try box.file("a.txt"), try box.file("b.txt"))
        #expect(shelf.add([a, b, a, box.folder.appendingPathComponent("falta.txt")]))
        #expect(names(shelf) == ["a.txt", "b.txt"])
        #expect(!shelf.add([URL(string: "https://example.com")!]))
        shelf.add([b])
        #expect(shelf.items.count == 2)
    }

    @Test func removingAndClearingKeepTheOriginals() throws {
        let box = try Sandbox()
        let shelf = box.shelf()
        let (a, b) = (try box.file("a.txt"), try box.file("b.txt"))
        shelf.add([a, b])
        shelf.remove(shelf.items[0].id)
        #expect(names(shelf) == ["b.txt"])
        shelf.clear()
        #expect(shelf.isEmpty && exists(a) && exists(b))
    }

    @Test func movesAnItemToAPlace() throws {
        let box = try Sandbox()
        let shelf = box.shelf()
        shelf.add([try box.file("a"), try box.file("b"), try box.file("c")])
        let a = shelf.items[0].id
        shelf.move(a, to: 2)
        #expect(names(shelf) == ["b", "c", "a"])
        shelf.move(a, to: 0)
        #expect(names(shelf) == ["a", "b", "c"])
        shelf.move(a, to: 99)
        #expect(names(shelf) == ["b", "c", "a"])
        #expect(names(box.shelf()) == ["b", "c", "a"])
    }

    @Test func survivesARestartAndFollowsRenames() throws {
        let box = try Sandbox()
        let (a, b, c) = (try box.file("a.txt"), try box.file("b.txt"), try box.file("c.txt"))
        box.shelf().add([a, b, c])
        try FileManager.default.moveItem(at: a, to: box.folder.appendingPathComponent("nuevo.txt"))
        try FileManager.default.removeItem(at: b)
        #expect(names(box.shelf()) == ["nuevo.txt", "c.txt"])
    }

    @Test func dropsAMissingFileWhenItIsNeeded() throws {
        let box = try Sandbox()
        let shelf = box.shelf()
        let (a, b) = (try box.file("a.txt"), try box.file("b.txt"))
        shelf.add([a, b])
        try FileManager.default.removeItem(at: a)
        #expect(shelf.file(shelf.items[0].id) == nil)
        #expect(names(shelf) == ["b.txt"])
        #expect(shelf.file(shelf.items[0].id)?.lastPathComponent == "b.txt")
    }

    @Test func purgesOnlyReceivedFilesWithoutAnItem() throws {
        let box = try Sandbox()
        let shelf = box.shelf()
        let kept = try box.file("foto.jpg", in: "received/1")
        let gone = try box.file("vieja.jpg", in: "received/2")
        let own = try box.file("mia.txt")
        shelf.add([kept, gone, own])
        shelf.remove(shelf.items[1].id)
        // Quien lo recibio puede estar leyendolo todavia.
        #expect(exists(gone))
        let again = box.shelf()
        again.purge()
        #expect(exists(kept) && !exists(gone) && exists(own))
        #expect(names(again) == ["foto.jpg", "mia.txt"])
    }
}

@Suite struct ShelfDropTests {
    @Test func copiesAndNeverMoves() {
        #expect(ShelfDrop.operation([.copy, .move, .link, .generic]) == .copy)
        #expect(ShelfDrop.operation([.move, .link]) == .link)
        #expect(ShelfDrop.operation([.move, .generic]) == .generic)
        #expect(ShelfDrop.operation(.move) == [])
    }

    @Test func recognizesAFileDrag() {
        var watch = FileDragWatch()
        // Sin haber visto el clic no se sabe de quien es lo que hay en el portapapeles.
        #expect(!watch.dragged(count: 4) { [.fileURL] })
        watch.pressed(count: 4)
        #expect(!watch.dragged(count: 4) { [.fileURL] })
        #expect(watch.dragged(count: 5) { [.fileURL, .string] })
        #expect(watch.active)
        watch.released()
        #expect(!watch.active)
        #expect(!watch.dragged(count: 5) { [.fileURL] })
    }

    @Test func ignoresTextLinksAndWindows() {
        var watch = FileDragWatch()
        watch.pressed(count: 1)
        #expect(!watch.dragged(count: 2) { [.string, .URL] })
        #expect(!watch.dragged(count: 2) { [.fileURL] }, "los tipos se leen una vez por arrastre")
        watch.pressed(count: 2)
        #expect(!watch.dragged(count: 2) { [.fileURL] })
        #expect(watch.dragged(count: 3) { NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) } })
    }

    @Test func opensOnlyNearTheIsland() {
        let island = NSRect(x: 600, y: 860, width: 224, height: 40)
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let near = ShelfDrop.area(island: island, screen: screen, menuBar: 38)
        #expect(near.contains(NSPoint(x: 590, y: 850)))
        #expect(!near.contains(NSPoint(x: 500, y: 850)))
        #expect(!near.contains(NSPoint(x: 700, y: 780)))
        // Sin isla a la vista, el centro de arriba.
        let hidden = ShelfDrop.area(island: .zero, screen: screen, menuBar: 25)
        #expect(hidden.contains(NSPoint(x: 720, y: 890)))
        #expect(!hidden.contains(NSPoint(x: 300, y: 890)) && !hidden.contains(NSPoint(x: 720, y: 820)))
    }
}

@Suite struct ShelfLayoutTests {
    @Test func findsTheTileUnderThePointer() {
        let step = ShelfLayout.tile.width + ShelfLayout.spacing
        #expect(ShelfLayout.tile(at: 5, count: 2, offset: 0) == 0)
        #expect(ShelfLayout.tile(at: ShelfLayout.tile.width + 2, count: 2, offset: 0) == nil)
        #expect(ShelfLayout.tile(at: step + 5, count: 2, offset: 0) == 1)
        #expect(ShelfLayout.tile(at: 5, count: 3, offset: step) == 1)
        #expect(ShelfLayout.tile(at: step * 2 + 5, count: 2, offset: 0) == nil)
        #expect(ShelfLayout.slot(at: -20, count: 3, offset: 0) == 0)
        #expect(ShelfLayout.slot(at: 900, count: 3, offset: 0) == 2)
    }

    @Test func scrollsOnlyWhatDoesNotFit() {
        #expect(ShelfLayout.overflow(count: 3, width: 344) == 0)
        #expect(ShelfLayout.overflow(count: 8, width: 344) > 0)
        let strip = ShelfStrip()
        strip.width = 344
        strip.scroll(50, count: 3)
        #expect(strip.offset == 0)
        strip.scroll(50, count: 8)
        #expect(strip.offset == 50)
        strip.scroll(9999, count: 8)
        #expect(strip.offset == ShelfLayout.overflow(count: 8, width: 344))
        strip.fit(count: 2)
        #expect(strip.offset == 0)
    }
}

@Suite(.serialized) struct ShelfModelTests {
    private let box: Sandbox
    init() throws { box = try Sandbox() }

    private func model(files: Int, playing: Bool = true, turn: AssistantTurn? = nil, calls: Calls = Calls()) throws -> IslandModel {
        let media = NowPlaying()
        if playing {
            media.track = Track(app: "Music", title: "S", artist: "A", duration: 10, position: 0,
                                playing: true, shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        }
        let shelf = box.shelf()
        for index in 0..<files { shelf.add([try box.file("\(index).txt")]) }
        let settings = testPrefs()
        settings.hapticFeedback = false
        let model = IslandModel(settings: settings, media: media, weather: WeatherService(preview: .sample),
                                assistants: turn.map { Assistants(preview: $0) } ?? Assistants(), calls: calls, shelf: shelf)
        model.hasNotch = true
        return model
    }

    @Test func opensOnTheShelfOnlyWithFiles() throws {
        let empty = try model(files: 0)
        empty.open()
        #expect(empty.visiblePage == .music)
        let full = try model(files: 1)
        full.open()
        #expect(full.visiblePage == .shelf)
        #expect(full.islandSize == IslandLayout.expanded(notch: full.notchSize))
    }

    @Test func pagesGoAround() throws {
        let m = try model(files: 1)
        m.open()
        m.perform(.left)
        #expect(m.visiblePage == .music)
        m.perform(.left)
        #expect(m.visiblePage == .weather)
        m.perform(.left)
        #expect(m.visiblePage == .shelf)
        m.perform(.right)
        #expect(m.visiblePage == .weather)
        m.settings.weather = false
        m.page = .shelf
        m.wheel(.down)
        #expect(m.visiblePage == .music)
        m.wheel(.down)
        #expect(m.visiblePage == .shelf)
    }

    @Test func anEmptyShelfIsNotAPage() throws {
        let m = try model(files: 0)
        m.open()
        for page in [IslandPage.weather, .music, .weather] {
            m.perform(.left)
            #expect(m.visiblePage == page)
        }
        // Abierta por un arrastre se puede salir de ella.
        m.page = .shelf
        #expect(m.visiblePage == .shelf)
        m.perform(.left)
        #expect(m.visiblePage == .music)
    }

    @Test func aFreeLeftSideShowsTheCount() throws {
        let m = try model(files: 3)
        #expect(m.ball(.left) == .shelf(count: 3) && m.ball(.right) == nil)
        m.openBallApp(.left)
        #expect(m.expanded && m.visiblePage == .shelf)
        #expect(m.ball(.left) == nil)
        m.close()
        m.shelf.clear()
        #expect(m.ball(.left) == nil)
    }

    @Test func otherActivitiesComeFirst() throws {
        let turn = AssistantTurn(id: "a", kind: .code, start: Date(), tokens: 1, end: nil, waiting: false)
        let m = try model(files: 1, turn: turn)
        m.settings.activityOrder = ActivityOrder([.assistant, .timer, .music])
        #expect(m.ball(.left) == .music)
        m.settings.activityOrder = .standard
        #expect(m.ball(.left) == .shelf(count: 1))
    }

    @Test func theCapsuleShowsWithFilesOrADrag() throws {
        let m = try model(files: 0, playing: false)
        m.hasNotch = false
        #expect(!m.visible)
        m.filesNear = true
        #expect(m.visible)
        m.filesNear = false
        m.shelf.add([try box.file("x")])
        #expect(m.visible)
        m.settings.shelf = false
        #expect(!m.visible)
    }

    @Test func turnedOffItLeavesNoTrace() throws {
        let m = try model(files: 2)
        m.settings.shelf = false
        #expect(!m.acceptsFiles && m.ball(.left) == nil)
        m.open()
        #expect(m.visiblePage == .music)
        m.page = .shelf
        #expect(m.visiblePage == .music)
        m.close()
        m.openForDrop()
        #expect(!m.expanded)
    }

    @Test func acceptsFilesOnlyWhenItCanBeSeen() throws {
        let m = try model(files: 0)
        #expect(m.acceptsFiles)
        m.hidden = true
        #expect(!m.acceptsFiles)
        m.hidden = false
        m.locked = true
        #expect(!m.acceptsFiles)
        m.locked = false
        m.openForDrop()
        #expect(m.expanded && m.visiblePage == .shelf)
        m.perform(.left)
        m.openForDrop()
        #expect(m.visiblePage == .shelf)
    }

    @Test func displaysShareTheShelf() throws {
        let m = try model(files: 1)
        let other = IslandModel(mirroring: m)
        #expect(other.shelf === m.shelf && other.strip !== m.strip)
    }

    @Test func holdsUntilEveryReasonEnds() throws {
        let m = try model(files: 1)
        m.hold(.drag, true)
        m.hold(.share, true)
        m.hold(.drag, false)
        #expect(m.held)
        m.hold(.share, false)
        #expect(!m.held)
    }
}

/// Imagenes para revisar a ojo, igual que `SnapshotTests`.
@Suite struct ShelfSnapshots {
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"] != nil))
    func renderShelf() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"]!)
        let box = try Sandbox()
        for notch in [true, false] {
            for state in ["empty", "dropping", "one", "many", "closed"] {
                let shelf = box.shelf()
                shelf.clear()
                let files = ["Informe final 2026.pdf", "foto.png", "notas.txt", "Presupuesto.xlsx", "video.mov", "archivo.zip", "a.swift"]
                let count = ["one": 1, "many": 7, "closed": 3][state] ?? 0
                for name in files.prefix(count) { shelf.add([try box.file(name)]) }
                let model = IslandModel(settings: testPrefs(), media: NowPlaying(), shelf: shelf)
                model.still = true
                model.hasNotch = notch
                model.notchSize = notch ? CGSize(width: 224, height: 38) : CGSize(width: 72, height: 25)
                model.page = .shelf
                model.expanded = state != "closed"
                model.filesNear = state == "dropping"
                if state == "many" {
                    model.strip.width = 344
                    model.strip.hovered = shelf.items[1].id
                    model.strip.selected = shelf.items[2].id
                    model.strip.scroll(20, count: 7)
                }
                let view = IslandView(model: model, media: model.media).frame(width: 624, height: 220).background(Color(white: 0.7))
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: folder.appendingPathComponent("shelf-\(notch ? "notch" : "pill")-\(state).png"))
            }
        }
    }
}
