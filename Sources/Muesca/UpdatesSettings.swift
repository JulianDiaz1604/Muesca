import SwiftUI

/// Lo que trae cada version, segun CHANGELOG.md, que va dentro de la app.
struct Release: Equatable {
    struct Group: Equatable {
        var title: String?
        var items: [String]
    }

    let version: String
    var groups: [Group]

    static let all: [Release] = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(parse) ?? []

    /// `## version`, despues `### grupo` y una linea con guion por novedad.
    static func parse(_ text: String) -> [Release] {
        var found: [Release] = []
        for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("## ") {
                found.append(Release(version: String(line.dropFirst(3)), groups: []))
            } else if line.hasPrefix("### "), !found.isEmpty {
                found[found.count - 1].groups.append(Group(title: String(line.dropFirst(4)), items: []))
            } else if line.hasPrefix("- "), let last = found.indices.last {
                if found[last].groups.isEmpty { found[last].groups.append(Group(items: [])) }
                found[last].groups[found[last].groups.count - 1].items.append(String(line.dropFirst(2)))
            }
        }
        return found
    }
}

/// Version instalada, como se actualiza y que trae cada version.
struct UpdatesSettings: View {
    @ObservedObject var settings: Prefs
    @ObservedObject var updates = Updates.shared
    var releases = Release.all

    var body: some View {
        Card {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    RowLabel(title: "Versión \(Updates.installed)")
                    Text(message).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                SettingsButton("Buscar") { updates.check() }
                    .disabled(!updates.canCheck)
                    .accessibilityLabel("Buscar actualizaciones")
            }
            .frame(height: 56)
            RowDivider()
            SwitchRow(title: "Buscar automáticamente", isOn: $settings.autoUpdates)
            if settings.autoUpdates {
                RowDivider()
                SwitchRow(title: "Instalar automáticamente", isOn: $settings.installUpdates)
            }
        }
        Caption(!settings.autoUpdates ? "Muesca solo busca versiones nuevas cuando pulsas Buscar."
                : settings.installUpdates ? "Muesca busca al abrirse y cada 6 horas en GitHub. La versión nueva se instala sola cuando no la estás usando, y después te avisa para que veas las novedades."
                : "Muesca busca al abrirse y cada 6 horas en GitHub. Si hay una versión nueva, una ventana muestra las novedades y tú decides cuándo instalarla.")
        if !releases.isEmpty {
            GroupTitle("Novedades").padding(.top, -5)
            ForEach(releases.prefix(4), id: \.version) { release in
                Card { notes(release) }
            }
        }
    }

    private func notes(_ release: Release) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(release.version).font(.system(size: 15, weight: .bold))
            ForEach(Array(release.groups.enumerated()), id: \.offset) { _, group in
                if let title = group.title {
                    Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).padding(.top, 2)
                }
                ForEach(group.items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•").foregroundStyle(.white.opacity(0.4))
                        Text((try? AttributedString(markdown: item)) ?? AttributedString(item)).foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12.5))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 13)
    }

    private var message: String {
        guard updates.isAvailable else { return "Las actualizaciones funcionan en la app instalada." }
        guard let date = updates.lastCheck else { return "Todavía no se ha buscado." }
        return "Última búsqueda: \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}
