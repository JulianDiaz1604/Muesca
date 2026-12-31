import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// El portapapeles en Ajustes: encenderlo, y los archivos que tiene guardados.
struct ShelfSettings: View {
    @ObservedObject var settings: Prefs
    @ObservedObject var shelf: FileShelf
    @StateObject private var drop = Hover()

    var body: some View {
        Card { SwitchRow(title: "Mostrar en la isla", symbol: "tray.fill", isOn: $settings.shelf) }
        Caption("Arrastra archivos a la isla para dejarlos a mano mientras cambias de app, y sácalos arrastrando. Los originales siguen en su lugar.")
        HStack(spacing: 8) {
            GroupTitle(shelf.isEmpty ? "Archivos guardados" : "Archivos guardados (\(shelf.items.count))").padding(.bottom, 8)
            if !shelf.isEmpty { SettingsButton("Vaciar") { remove(shelf.items) } }
            SettingsButton("Agregar…", action: pick)
        }
        .padding(.top, -5)
        .padding(.bottom, -6)
        Card {
            if shelf.isEmpty { empty }
            ForEach(shelf.items) { item in
                if item != shelf.items.first { RowDivider() }
                ShelfRow(item: item, image: shelf.images[item.id], isTranscript: shelf.isTranscript(item), detail: detail(item),
                         files: { shelf.files }, file: { shelf.file(item.id) }, remove: { remove([item]) })
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(drop.inside ? 0.6 : 0), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        }
        .onDrop(of: [.fileURL], isTargeted: $drop.inside, perform: receive)
        .animation(.easeOut(duration: 0.15), value: shelf.items)
        .onAppear { shelf.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in shelf.refresh() }
        Caption(shelf.items.contains(where: shelf.isTranscript)
                ? "Doble clic abre un archivo. Quitarlo no toca el original, salvo las transcripciones, que solo existen aquí y se borran."
                : "Doble clic abre un archivo. Quitarlo de aquí no toca el original.")
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 20))
            Text("Todavía no hay archivos").font(.system(size: 13, weight: .medium))
            Text("Arrástralos a la isla o suéltalos aquí.").font(.system(size: 11.5))
        }
        .foregroundStyle(.white.opacity(0.5))
        .frame(maxWidth: .infinity)
        .frame(height: 120)
    }

    private func detail(_ item: ShelfItem) -> String {
        if shelf.isTranscript(item) {
            guard let days = shelf.daysLeft(item, days: settings.transcriptDays) else { return "Transcripción" }
            return "Transcripción, se borra en \(days == 1 ? "un día" : "\(days) días")"
        }
        return Self.place(item.url)
    }

    /// La carpeta donde esta el original, con la de usuario abreviada.
    static func place(_ url: URL) -> String {
        guard !url.path.hasPrefix(FileShelf.received.path) else { return "Guardado por Muesca" }
        return (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Agregar"
        panel.begin { if $0 == .OK { shelf.add(panel.urls) } }
    }

    private func receive(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url = url else { return }
                DispatchQueue.main.async { shelf.add([url]) }
            }
        }
        return !providers.isEmpty
    }

    /// Una transcripcion se borra de verdad, asi que antes pregunta.
    private func remove(_ items: [ShelfItem]) {
        let count = items.filter(shelf.isTranscript).count
        if count > 0 {
            let alert = NSAlert()
            alert.messageText = count == 1 ? "¿Borrar la transcripción?" : "¿Borrar \(count) transcripciones?"
            alert.informativeText = "Solo existe en Muesca, así que no se puede deshacer."
            alert.addButton(withTitle: "Borrar").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancelar")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        shelf.discard(items.map(\.id))
    }
}

/// Un archivo guardado, con lo que se puede hacer con el.
private struct ShelfRow: View {
    let item: ShelfItem
    let image: NSImage?
    let isTranscript: Bool
    let detail: String
    let files: () -> [URL]
    /// Donde esta el archivo ahora. Nulo si ya no existe.
    let file: () -> URL?
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            Group {
                if isTranscript {
                    Image(systemName: TranscriptLook.symbol).font(.system(size: 16, weight: .medium))
                        .frame(width: 34, height: 34).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Image(nsImage: image ?? NSImage()).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Menu { actions } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).frame(width: 28, height: 26).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Opciones de \(item.name)")
        }
        .frame(height: 54)
        .contentShape(Rectangle())
        .help(item.name)
        .onTapGesture(count: 2, perform: open)
        .onDrag { file().flatMap(NSItemProvider.init(contentsOf:)) ?? NSItemProvider() }
        .contextMenu { actions }
        .padding(.horizontal, -6)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Abrir", open)
    }

    @ViewBuilder
    private var actions: some View {
        Button("Abrir", action: open)
        Button("Vista previa") {
            guard let url = file() else { return }
            let all = files()
            ShelfPreview.shared.toggle(all, at: all.firstIndex(of: url) ?? 0)
        }
        Button("Mostrar en Finder") { file().map { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }
        if isTranscript {
            Divider()
            Button("Exportar…") { file().map(TranscriptExport.save) }
            Button("Guardar en Notas") { file().map { TranscriptExport.sendToNotes($0) {} } }
        }
        Divider()
        Button(isTranscript ? "Borrar" : "Quitar", action: remove)
    }

    private func open() { file().map { _ = NSWorkspace.shared.open($0) } }
}
