import AppKit
import QuickLookThumbnailing

/// Un archivo del estante. Es una referencia: el original se queda donde esta.
struct ShelfItem: Identifiable, Equatable {
    let id: UUID
    var url: URL
    /// Encuentra el archivo aunque cambie de nombre o de carpeta.
    fileprivate(set) var bookmark: Data

    var name: String { url.lastPathComponent }
}

/// Estante temporal: archivos que se dejan en la isla mientras se cambia de app.
final class FileShelf: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    /// Miniaturas, por archivo. Mientras no llegan se ve el icono.
    @Published private(set) var images: [UUID: NSImage] = [:]
    /// Archivos que otra app todavia esta escribiendo.
    @Published private(set) var receiving = 0

    private struct Saved: Codable {
        let id: UUID
        let bookmark: Data
    }

    private static let key = "shelfItems"
    /// Donde quedan los archivos que solo existen al soltarlos, como una foto de Fotos o un adjunto.
    static let received = URL.applicationSupportDirectory.appendingPathComponent("Muesca/Shelf")

    /// Nulo no guarda nada.
    private let defaults: UserDefaults?
    private let folder: URL
    private let queue = OperationQueue()
    /// Las transcripciones viven solo en el estante: al quitarlas se borran.
    private let transcripts: TranscriptStore?

    init(defaults: UserDefaults? = nil, folder: URL = FileShelf.received, transcripts: TranscriptStore? = nil) {
        self.defaults = defaults
        self.transcripts = transcripts
        self.folder = folder
        load()
    }

    var isEmpty: Bool { items.isEmpty }

    // MARK: Contenido

    /// Agrega al final los que faltan. Falso si no habia ningun archivo que se pueda usar.
    @discardableResult
    func add(_ urls: [URL]) -> Bool {
        var usable = false
        var next = items
        for url in urls where url.isFileURL {
            let url = url.standardizedFileURL
            guard Self.exists(url) else { continue }
            usable = true
            guard !next.contains(where: { $0.url.standardizedFileURL.path == url.path }), let bookmark = try? url.bookmarkData() else { continue }
            next.append(ShelfItem(id: UUID(), url: url, bookmark: bookmark))
        }
        if next != items { set(next) }
        return usable
    }

    func remove(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        set(items.filter { $0.id != id })
    }

    func clear() { set([]) }

    // MARK: Transcripciones

    func isTranscript(_ item: ShelfItem) -> Bool { transcripts?.owns(item.url) == true }
    func isTranscript(_ id: UUID) -> Bool { items.first { $0.id == id }.map(isTranscript) == true }

    /// Dias que le quedan a una transcripcion. Nulo en los demas archivos, y si se guarda hasta quitarla.
    func daysLeft(_ item: ShelfItem, days: Int) -> Int? { transcripts?.daysLeft(item.url, days: days) }

    /// Quita esos archivos. Las transcripciones ademas se borran del disco.
    func discard(_ ids: [UUID]) {
        for item in items where ids.contains(item.id) { transcripts?.delete(item.url) }
        set(items.filter { !ids.contains($0.id) })
    }

    /// Borra las transcripciones vencidas, del disco y del estante.
    func expireTranscripts(days: Int) {
        guard let gone = transcripts?.expire(days: days), !gone.isEmpty else { return }
        Log.app.notice("estante: \(gone.count) transcripciones vencidas")
        refresh()
    }

    /// Vuelve a poner las que quedaron sin lugar, por ejemplo si Muesca se cerro de golpe.
    func adoptTranscripts() {
        if let found = transcripts?.all, !found.isEmpty { add(found) }
    }

    /// Lo deja en ese lugar de la fila.
    func move(_ id: UUID, to index: Int) {
        guard let from = items.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index, 0), items.count - 1)
        guard target != from else { return }
        var next = items
        next.insert(next.remove(at: from), at: target)
        set(next)
    }

    /// El archivo, donde este ahora. Si ya no existe, sale del estante.
    func file(_ id: UUID) -> URL? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        guard let current = Self.current(items[index]) else {
            remove(id)
            return nil
        }
        if current != items[index] {
            var next = items
            next[index] = current
            set(next)
        }
        return current.url
    }

    /// Todos los archivos, sin los que ya no existen.
    var files: [URL] { items.map(\.id).compactMap(file) }

    /// Se pone al dia con lo que cambio en el disco.
    func refresh() {
        let next = items.compactMap(Self.current)
        if next != items { set(next) }
    }

    private func set(_ next: [ShelfItem]) {
        let old = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.url) })
        items = next
        images = images.filter { id, _ in next.contains { $0.id == id } }
        for item in next where old[item.id] != item.url { draw(item) }
        save()
    }

    // MARK: Guardado

    private func save() {
        defaults?.set(try? JSONEncoder().encode(items.map { Saved(id: $0.id, bookmark: $0.bookmark) }), forKey: Self.key)
    }

    private func load() {
        guard let data = defaults?.data(forKey: Self.key), let saved = try? JSONDecoder().decode([Saved].self, from: data) else { return }
        items = saved.compactMap { Self.current(ShelfItem(id: $0.id, url: URL(fileURLWithPath: "/"), bookmark: $0.bookmark)) }
        items.forEach(draw)
        if items.count != saved.count { save() }
    }

    private static func current(_ item: ShelfItem) -> ShelfItem? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: item.bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
              exists(url) else { return nil }
        var next = item
        next.url = url.standardizedFileURL
        if stale, let bookmark = try? url.bookmarkData() { next.bookmark = bookmark }
        return next
    }

    /// Lo que esta en la papelera cuenta como borrado.
    private static func exists(_ url: URL) -> Bool {
        !url.pathComponents.contains(".Trash") && FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: Archivos recibidos

    /// Lo que se suelta desde otra app: archivos que ya existen, o los que la app escribe al soltarlos.
    func receive(_ pasteboard: NSPasteboard) -> Bool {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if add(urls) { return true }
        let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        guard !promises.isEmpty else { return false }
        // Una carpeta por vez: dos archivos con el mismo nombre no se pisan.
        let target = folder.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            Log.app.error("estante: no se pudo crear la carpeta: \(error.localizedDescription, privacy: .public)")
            return false
        }
        for promise in promises {
            // Una promesa puede traer varios archivos, y avisa una vez por cada uno.
            var left = max(promise.fileTypes.count, 1)
            receiving += left
            promise.receivePromisedFiles(atDestination: target, options: [:], operationQueue: queue) { [weak self] url, error in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if left > 0 { left -= 1; self.receiving -= 1 }
                    if let error = error {
                        Log.app.error("estante: no llego un archivo: \(error.localizedDescription, privacy: .public)")
                    } else {
                        self.add([url])
                    }
                }
            }
        }
        return true
    }

    /// Borra los archivos recibidos que ya no estan en el estante. Solo al abrir Muesca: despues de
    /// sacar uno, la app que lo recibio puede estar leyendolo.
    func purge() {
        let manager = FileManager.default
        let used = items.map { $0.url.resolvingSymlinksInPath().path }
        for entry in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let path = entry.resolvingSymlinksInPath().path
            guard !used.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) else { continue }
            try? manager.removeItem(at: entry)
        }
    }

    // MARK: Miniaturas

    private func draw(_ item: ShelfItem) {
        images[item.id] = NSWorkspace.shared.icon(forFile: item.url.path)
        // La miniatura dejaria leer la conversacion.
        guard !isTranscript(item) else { return }
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: ShelfLayout.thumbnail, scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            guard let image = thumbnail?.nsImage else { return }
            DispatchQueue.main.async {
                guard let self = self, self.items.contains(where: { $0.id == item.id && $0.url == item.url }) else { return }
                self.images[item.id] = image
            }
        }
    }
}

/// Que se acepta y donde, al arrastrar archivos hacia la isla.
enum ShelfDrop {
    static let types: [NSPasteboard.PasteboardType] =
        [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    static func hasFiles(_ found: [NSPasteboard.PasteboardType]) -> Bool { found.contains(where: types.contains) }

    /// Nunca mover: la app de origen podria borrar el original.
    static func operation(_ allowed: NSDragOperation) -> NSDragOperation {
        [.copy, .link, .generic].first(where: allowed.contains) ?? []
    }

    /// Zona que abre el estante. Sin isla a la vista, el centro de arriba de la pantalla.
    static func area(island: NSRect, screen: NSRect, menuBar: CGFloat) -> NSRect {
        guard island.isEmpty else { return island.insetBy(dx: -30, dy: -24) }
        let size = CGSize(width: PillLayout.expanded.width, height: menuBar + 16)
        // Un punto de mas arriba: el puntero llega hasta el borde.
        return NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height, width: size.width, height: size.height + 2)
    }
}

/// Reconoce un arrastre de archivos de otra app. macOS no avisa cuando empieza uno, pero el
/// portapapeles de arrastre cambia entre el clic y el primer movimiento.
struct FileDragWatch {
    /// Cuenta del portapapeles al pulsar. Nula si no se vio el clic.
    private var start: Int?
    private var seen: Int?
    private(set) var active = false

    mutating func pressed(count: Int) {
        start = count
        seen = nil
        active = false
    }

    mutating func dragged(count: Int, types: () -> [NSPasteboard.PasteboardType]) -> Bool {
        guard let start = start, count != start else { return false }
        // Los tipos se leen una vez por arrastre, no en cada movimiento.
        if seen != count {
            seen = count
            active = ShelfDrop.hasFiles(types())
        }
        return active
    }

    mutating func released() {
        start = nil
        seen = nil
        active = false
    }
}
