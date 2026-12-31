import AppKit
import Combine
import Sparkle
import UserNotifications

/// Actualizaciones con Sparkle. Lee el appcast del repositorio, descarga la version nueva,
/// comprueba su firma EdDSA, la instala y vuelve a abrir la app.
/// Cuando la encuentra sola, muestra las novedades en una ventana que queda adelante de las demas. Si interrumpe,
/// por ejemplo en una llamada, avisa con una notificacion y un clic abre esa ventana.
/// Con la instalacion automatica, la descarga sin preguntar y la instala en un momento libre.
@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate, UNUserNotificationCenterDelegate {
    static let shared = Updates()
    nonisolated private static let notice = "muesca.update"
    nonisolated private static let done = "muesca.updated"
    /// Ultima compilacion que se abrio, y si se instalo sola.
    private static let lastBuild = "lastBuild", alone = "updatedAlone"

    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?
    /// Se llama con la version nueva al encontrarla en una busqueda automatica.
    var onFound: ((String) -> Void)?
    /// Muestra las novedades de la version recien instalada.
    var showNews: (() -> Void)?
    /// La instalacion automatica cambio desde la ventana de Sparkle, que tiene la misma opcion.
    var onInstallsAlone: ((Bool) -> Void)?
    /// No es momento de abrir una ventana encima de todo.
    var interrupts: () -> Bool = { false }
    /// No es momento de cerrar y volver a abrir Muesca.
    var busy: () -> Bool = { false }
    private var controller: SPUStandardUpdaterController?
    private var raising: Timer?
    private var installing: Timer?
    private var bag = Set<AnyCancellable>()

    static var installed: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Sparkle solo arranca en la app empaquetada, que trae la clave publica en Info.plist.
    var isAvailable: Bool { controller != nil }

    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        UNUserNotificationCenter.current().delegate = self
        greet()
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main)
            .sink { [weak self] in self?.canCheck = $0 }.store(in: &bag)
        controller.updater.publisher(for: \.lastUpdateCheckDate).receive(on: RunLoop.main)
            .sink { [weak self] in self?.lastCheck = $0 }.store(in: &bag)
        controller.updater.publisher(for: \.automaticallyDownloadsUpdates).dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] in self?.onInstallsAlone?($0) }.store(in: &bag)
    }

    func setInstallsAlone(_ on: Bool) {
        guard let updater = controller?.updater, updater.automaticallyDownloadsUpdates != on else { return }
        updater.automaticallyDownloadsUpdates = on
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
        raise()
    }

    // MARK: Adelante de todo

    /// macOS no siempre deja que una app sin icono en el Dock pase adelante. Mientras dura la actualizacion, las ventanas
    /// de Sparkle se ponen por encima de las demas apps, sin quitarles el teclado.
    private func raise() {
        raising?.invalidate()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self = self, self.controller?.updater.sessionInProgress == true else { return timer.invalidate() }
                Self.lift(NSApp.windows)
            }
        }
        raising = timer
        // Tambien con un aviso abierto, que detiene el modo normal.
        RunLoop.main.add(timer, forMode: .common)
    }

    static func lift(_ windows: [NSWindow]) {
        for window in windows where window.isVisible && window.level.rawValue < NSWindow.Level.floating.rawValue && isSparkle(window) {
            window.level = .floating
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.orderFrontRegardless()
        }
    }

    private static func isSparkle(_ window: NSWindow) -> Bool {
        guard let owner = window.windowController else { return false }
        return Bundle(for: type(of: owner)) == Bundle(for: SPUUpdater.self)
    }

    // MARK: Version recien instalada

    /// Al abrir por primera vez una version nueva se muestran sus novedades. Si se instalo sola solo se avisa:
    /// una ventana que aparece sin que nadie la pida interrumpe.
    private func greet() {
        let defaults = UserDefaults.standard
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let updated = Self.isUpdate(from: defaults.string(forKey: Self.lastBuild), to: build, used: defaults.bool(forKey: "SUHasLaunchedBefore"))
        let alone = defaults.bool(forKey: Self.alone)
        defaults.set(build, forKey: Self.lastBuild)
        defaults.removeObject(forKey: Self.alone)
        guard updated else { return }
        Log.app.notice("actualizaciones: primera vez con la compilacion \(build, privacy: .public)")
        if alone {
            notify(Self.done, "Muesca se actualizó a la \(Self.installed)", "Haz clic para ver las novedades.")
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showNews?() }
        }
    }

    /// Las versiones que no guardaban la compilacion se reconocen porque Sparkle ya se habia usado.
    nonisolated static func isUpdate(from last: String?, to build: String, used: Bool) -> Bool {
        guard let last = last else { return used }
        return (Int(build) ?? 0) > (Int(last) ?? 0)
    }

    // MARK: Instalacion automatica

    /// La version ya se descargo y se comprobo. Se instala cuando Muesca no se esta usando, o al cerrarla.
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        MainActor.assumeIsolated {
            UserDefaults.standard.set(true, forKey: Self.alone)
            Log.app.notice("actualizaciones: la \(item.displayVersionString, privacy: .public) espera un momento libre")
            installing?.invalidate()
            installing = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self = self, !self.busy() else { return }
                    timer.invalidate()
                    install()
                }
            }
        }
        return true
    }

    // MARK: Aviso de version nueva

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// En las busquedas automaticas Sparkle dejaria su ventana detras de las otras apps: aqui se decide si se abre, y `raise` la pone adelante.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        MainActor.assumeIsolated { !interrupts() }
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !state.userInitiated else { return }
        let version = update.displayVersionString
        Task { @MainActor in
            self.onFound?(version)
            if handleShowingUpdate {
                self.raise()
            } else {
                self.notify(Self.notice, "Hay una versión nueva de Muesca", "La \(version) está lista. Haz clic para ver las novedades e instalarla.")
            }
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notice])
    }

    private func notify(_ id: String, _ title: String, _ body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        switch response.notification.request.identifier {
        case Self.notice: Task { @MainActor in self.check() }
        case Self.done: Task { @MainActor in self.showNews?() }
        default: break
        }
        completionHandler()
    }

    /// Con Muesca adelante, macOS no muestra el aviso salvo que se pida.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
