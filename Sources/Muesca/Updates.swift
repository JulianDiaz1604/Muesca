import AppKit
import Combine
import Sparkle
import SwiftUI

/// Actualizaciones con Sparkle. Lee el appcast del repositorio, descarga la version nueva,
/// comprueba su firma EdDSA, la instala y vuelve a abrir la app.
@MainActor
final class Updates: ObservableObject {
    static let shared = Updates()

    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?
    private var controller: SPUStandardUpdaterController?
    private var bag = Set<AnyCancellable>()

    static var installed: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Sparkle solo arranca en la app empaquetada, que trae la clave publica en Info.plist.
    var isAvailable: Bool { controller != nil }

    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main)
            .sink { [weak self] in self?.canCheck = $0 }.store(in: &bag)
        controller.updater.publisher(for: \.lastUpdateCheckDate).receive(on: RunLoop.main)
            .sink { [weak self] in self?.lastCheck = $0 }.store(in: &bag)
    }

    /// Busca una vez por dia en segundo plano. Al encontrar una version, Sparkle muestra sus novedades y pregunta.
    func setAutomatic(_ on: Bool) {
        controller?.updater.automaticallyChecksForUpdates = on
    }

    func check() {
        // Muesca no tiene icono en el Dock: se activa para que la ventana de Sparkle quede adelante.
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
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
