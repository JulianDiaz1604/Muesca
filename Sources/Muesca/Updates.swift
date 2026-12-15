import AppKit
import Combine
import Sparkle
import SwiftUI
import UserNotifications

/// Actualizaciones con Sparkle. Lee el appcast del repositorio, descarga la version nueva,
/// comprueba su firma EdDSA, la instala y vuelve a abrir la app.
/// Cuando la encuentra sola, avisa con una notificacion de macOS y en la isla; un clic abre la ventana para instalarla.
@MainActor
final class Updates: NSObject, ObservableObject, SPUStandardUserDriverDelegate, UNUserNotificationCenterDelegate {
    static let shared = Updates()
    private static let notice = "muesca.update"

    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?
    /// Se llama con la version nueva al encontrarla en una busqueda automatica.
    var onFound: ((String) -> Void)?
    private var controller: SPUStandardUpdaterController?
    private var bag = Set<AnyCancellable>()

    static var installed: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Sparkle solo arranca en la app empaquetada, que trae la clave publica en Info.plist.
    var isAvailable: Bool { controller != nil }

    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        UNUserNotificationCenter.current().delegate = self
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main)
            .sink { [weak self] in self?.canCheck = $0 }.store(in: &bag)
        controller.updater.publisher(for: \.lastUpdateCheckDate).receive(on: RunLoop.main)
            .sink { [weak self] in self?.lastCheck = $0 }.store(in: &bag)
    }

    /// Busca al abrir la app y despues cada pocas horas.
    func setAutomatic(_ on: Bool) {
        controller?.updater.automaticallyChecksForUpdates = on
        // Sparkle espera el intervalo desde la ultima busqueda; al abrir la app tambien se busca.
        if on { controller?.updater.checkForUpdatesInBackground() }
    }

    func check() {
        // Muesca no tiene icono en el Dock: se activa para que la ventana de Sparkle quede adelante.
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    // MARK: Aviso de version nueva

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// En las busquedas automaticas Sparkle no abre su ventana: avisa Muesca.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate, !state.userInitiated else { return }
        let version = update.displayVersionString
        Task { @MainActor in self.announce(version) }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notice])
    }

    private func announce(_ version: String) {
        onFound?(version)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Hay una versión nueva de Muesca"
            content.body = "La \(version) está lista. Haz clic para ver las novedades e instalarla."
            content.sound = .default
            center.add(UNNotificationRequest(identifier: Self.notice, content: content, trigger: nil))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.identifier == Self.notice {
            Task { @MainActor in self.check() }
        }
        completionHandler()
    }

    /// Con Muesca adelante, macOS no muestra el aviso salvo que se pida.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

/// Version instalada, boton para buscar y busqueda automatica.
struct UpdatesCard: View {
    @ObservedObject var settings: Prefs
    @ObservedObject var updates = Updates.shared

    var body: some View {
        Card {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    RowLabel(title: "Versión \(Updates.installed)")
                    Text(message).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Button("Buscar") { updates.check() }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(.white.opacity(0.12), in: Capsule())
                    .disabled(!updates.canCheck)
                    .accessibilityLabel("Buscar actualizaciones")
            }
            .frame(height: 56)
            RowDivider()
            SwitchRow(title: "Buscar e instalar actualizaciones", isOn: $settings.autoUpdates)
        }
    }

    private var message: String {
        guard updates.isAvailable else { return "Las actualizaciones funcionan en la app instalada." }
        guard let date = updates.lastCheck else { return "Todavía no se ha buscado." }
        return "Última búsqueda: \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}
