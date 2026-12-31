import SwiftUI

/// La proxima reunion, en Ajustes.
struct CalendarSettings: View {
    @ObservedObject var settings: Prefs
    @ObservedObject var meetings: Meetings

    var body: some View {
        Card {
            SwitchRow(title: "Próxima reunión", symbol: "calendar", isOn: $settings.meetings)
            if settings.meetings && meetings.access != .allowed {
                RowDivider()
                access
            }
        }
        Caption("Muestra la hora, el título y el enlace de tu siguiente cita, y desde 10 minutos antes avisa al costado de la isla. Lee los calendarios de la app Calendario; las cuentas se agregan en Ajustes del Sistema, Cuentas de Internet. Muesca no los modifica ni los comparte.")
    }

    /// Falta el permiso. macOS solo pregunta una vez: despues se cambia en Ajustes del Sistema.
    private var access: some View {
        let denied = meetings.access == .denied
        return HStack(spacing: 12) {
            Text(denied ? "macOS no permite leer el calendario. Dale a Muesca acceso completo en Privacidad y seguridad, Calendarios." : "Falta el permiso para leer el calendario.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            SettingsButton(denied ? "Abrir Ajustes" : "Permitir") {
                guard denied, let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else { return meetings.ask() }
                NSWorkspace.shared.open(pane)
            }
        }
        .padding(.vertical, 12)
    }
}

struct SettingsButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12).frame(height: 26)
                .background(.white.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
                .fixedSize()
        }
        .buttonStyle(.plain)
    }
}
