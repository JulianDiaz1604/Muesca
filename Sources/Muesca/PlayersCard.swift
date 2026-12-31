import SwiftUI

/// Que apps muestran su reproduccion en la isla, en Ajustes > Musica.
struct PlayersCard: View {
    @ObservedObject var settings: Prefs
    var apps = Players.list()

    var body: some View {
        GroupTitle("Apps que muestran la reproducción").padding(.top, -5)
        Card {
            ForEach(apps, id: \.self) { app in
                if app != apps.first { RowDivider() }
                Toggle(isOn: shown(app)) {
                    HStack(spacing: 11) {
                        AppIcon(app: app, size: 28)
                        Text(AppIcon.name(app)).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                    }
                }
                .toggleStyle(CapsuleToggle())
                .frame(height: 48)
            }
        }
        Caption("Apaga el navegador para que los videos y las series no aparezcan en la isla ni en la pantalla de bloqueo. La música que suene en ese navegador tampoco aparece. Las demás apps se agregan solas la primera vez que suenan.")
    }

    private func shown(_ app: String) -> Binding<Bool> {
        Binding(get: { !settings.hiddenPlayers.contains(app) },
                set: { on in settings.hiddenPlayers = settings.hiddenPlayers.filter { $0 != app } + (on ? [] : [app]) })
    }
}
