import AppKit
import SwiftUI
import Combine

@main
enum MuescaMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Prefs()
    private let media = NowPlaying()
    private let weather = WeatherService()
    private let timers = ClockTimers()
    private let assistants = Assistants()
    private let shelf = FileShelf(defaults: .standard, transcripts: TranscriptStore())
    private let transcriber = Transcriber()
    private let meetings = Meetings()
    private lazy var model = IslandModel(settings: settings, media: media, weather: weather, timers: timers, assistants: assistants, shelf: shelf, meetings: meetings, transcriber: transcriber)
    private lazy var island = IslandGroup(model: model)
    private let corners = ScreenCorners()
    private lazy var monitors = SystemMonitors(model: model)
    private lazy var keys = MediaKeys(monitors: monitors)
    private lazy var lockScreen = LockScreen(model: model)

    private lazy var quickPanel = QuickPanelController(model: model) { [weak self] in self?.openSettings() }

    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private let settingsSelection = SettingsSelection()
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.tophalf.filled", accessibilityDescription: "Muesca")
        item.button?.target = self
        item.button?.action = #selector(toggleQuickPanel)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusItem = item

        settings.$menuBarIcon
            .sink { [weak item] in item?.isVisible = $0 }
            .store(in: &bag)
        settings.$pauseLinger
            .sink { [weak self] in self?.media.pauseLinger = $0 }
            .store(in: &bag)
        settings.$mediaPlayer.combineLatest(settings.$musicSource)
            .sink { [weak self] on, source in self?.media.source = on ? source : nil }
            .store(in: &bag)

        settings.$hiddenPlayers
            .sink { [weak self] in self?.media.hidden = $0 }
            .store(in: &bag)

        settings.$weather.combineLatest(settings.$weatherPrecise)
            .sink { [weak self] on, precise in self?.weather.configure(enabled: on, precise: precise) }
            .store(in: &bag)

        settings.$activities.combineLatest(settings.$timerActivity)
            .sink { [weak self] all, on in self?.timers.enabled = all && on }
            .store(in: &bag)
        settings.$assistants.combineLatest(settings.$claudeActivity, settings.$desktopActivity, settings.$codexActivity.combineLatest(settings.$grokActivity))
            .sink { [weak self] all, code, desktop, others in
                let chosen: [(AssistantTurn.Kind, Bool)] = [(.code, code), (.desktop, desktop), (.codex, others.0), (.grok, others.1)]
                self?.assistants.configure(Set(chosen.filter { all && $0.1 }.map(\.0)))
            }
            .store(in: &bag)
        // Solo se escucha mientras hay ondas a la vista que mover.
        let workspace = NSWorkspace.shared.notificationCenter
        let asleep = workspace.publisher(for: NSWorkspace.screensDidSleepNotification).map { _ in true }
            .merge(with: workspace.publisher(for: NSWorkspace.screensDidWakeNotification).map { _ in false })
            .prepend(false)
        settings.$liveWaves.combineLatest(media.$track, model.$hidden.combineLatest(asleep).map { $0 || $1 }, settings.$mediaPlayer)
            .map { on, track, unseen, player -> String? in
                guard on, player, !unseen, let track = track, track.playing else { return nil }
                return NowPlaying.players[track.app] ?? track.app
            }
            .removeDuplicates()
            .debounce(for: .seconds(0.4), scheduler: DispatchQueue.main)
            .sink { LiveWaves.shared.listen(to: $0) }
            .store(in: &bag)
        settings.$notices.removeDuplicates()
            .sink { [weak self] in self?.model.notices.enabled = $0 }
            .store(in: &bag)
        settings.$noticeContacts.removeDuplicates()
            .sink { [weak self] in self?.model.notices.contacts = $0 }
            .store(in: &bag)
        // macOS pide el permiso solo al encenderlo en Ajustes, no en cada inicio.
        settings.$noticeContacts.dropFirst().filter { $0 && !ContactPhoto.allowed }
            .sink { _ in ContactPhoto.ask() }
            .store(in: &bag)
        settings.$meetings.removeDuplicates()
            .sink { [weak self] in self?.meetings.enabled = $0 }
            .store(in: &bag)
        // Como con Contactos: el permiso se pide al encenderlo, no en cada inicio.
        settings.$meetings.removeDuplicates().dropFirst().filter { $0 }
            .sink { [weak self] _ in self?.meetings.ask() }
            .store(in: &bag)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] _ in self?.meetings.recheck() }
            .store(in: &bag)
        settings.$hideSystemNotices
            .sink { [weak self] in self?.model.notices.hidesBanners = $0 }
            .store(in: &bag)
        settings.$noticeSeconds
            .sink { [weak self] in self?.model.notices.duration = $0 }
            .store(in: &bag)
        // Por si Muesca se cerro con el microfono silenciado en una llamada.
        MicMute.restore()
        settings.$callBrowsers.combineLatest(settings.$callAnyApp, settings.$callIncoming)
            .sink { [weak self] browsers, any, incoming in
                guard let calls = self?.model.calls else { return }
                calls.browsers = browsers
                calls.anyApp = any
                calls.incoming = incoming
            }
            .store(in: &bag)
        settings.$calls.removeDuplicates()
            .sink { [weak self] in self?.model.calls.enabled = $0 }
            .store(in: &bag)
        transcriber.onSaved = { [weak self] url in
            self?.shelf.add([url])
            self?.model.show(HUD(symbol: TranscriptLook.symbol, detail: "En el portapapeles"), in: .overlays, for: 4)
        }
        transcriber.onProblem = { [weak self] message in
            if message == Transcriber.nothing {
                // Con la pagina de la llamada abierta ya se lee ahi.
                guard let model = self?.model, !(model.expanded && model.visiblePage == .call) else { return }
                model.show(HUD(symbol: TranscriptLook.symbol, detail: "No se guardó"), in: .overlays, for: 6)
            } else {
                TranscriptExport.warn("Transcripción de la llamada", message)
            }
        }
        transcriber.onSettings = { [weak self] in
            self?.model.close()
            self?.settingsSelection.query = ""
            self?.settingsSelection.section = .calls
            self?.openSettings()
        }
        transcriber.follow(model.calls, settings)
        // Sin isla a la vista no hay como saber que se transcribe.
        model.$hidden.filter { $0 }
            .sink { [weak self] _ in self?.transcriber.leave() }
            .store(in: &bag)
        // Las ondas escuchan solo durante una llamada en curso, y sueltan el microfono al terminar.
        model.calls.$call.combineLatest(settings.$calls, settings.$callWaves)
            .map { call, on, waves -> String? in
                guard on, waves, let call = call, call.stage == .active, let source = call.source else { return nil }
                return CallApps.audioApp(source)
            }
            .removeDuplicates()
            .sink { CallLevels.shared.follow($0) }
            .store(in: &bag)
        // Una notificacion de una app de llamadas puede ser una llamada entrante.
        model.notices.$current.compactMap { $0?.app }
            .sink { [weak self] in self?.model.calls.noticed($0) }
            .store(in: &bag)
        // El permiso de Accesibilidad puede llegar con Muesca abierta.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] _ in self?.model.calls.retry() }
            .store(in: &bag)
        FrontApp.changes
            .sink { [weak self] in self?.model.front = $0 }
            .store(in: &bag)
        // Con Reloj adelante el circulo no se ve, asi que tampoco vibra. Una llamada entrante tambien vibra.
        let timerRings = timers.$current.combineLatest(model.$front, settings.$hideFrontApp, settings.$timerHaptics)
            .map { timer, front, hide, haptics in haptics && timer?.isRinging == true && !(hide && front == ClockTimers.app) }
        let callRings = model.calls.$call.combineLatest(settings.$calls, settings.$callHaptics)
            .map { call, on, haptics in on && haptics && call?.stage == .ringing }
        timerRings.combineLatest(callRings)
            .map { $0 || $1 }
            .removeDuplicates()
            .sink { [weak self] in self?.model.ring($0) }
            .store(in: &bag)

        Updates.shared.onFound = { [weak self] in
            self?.model.show(HUD(symbol: "arrow.down.circle.fill", detail: "v\($0)"), in: .overlays, for: 5)
        }
        Updates.shared.showNews = { [weak self] in
            self?.settingsSelection.section = .updates
            self?.openSettings()
            self?.settingsWindow?.orderFrontRegardless()
        }
        Updates.shared.onInstallsAlone = { [weak self] on in
            if self?.settings.installUpdates != on { self?.settings.installUpdates = on }
        }
        Updates.shared.interrupts = { [weak self] in
            guard let self = self else { return true }
            return self.model.locked || self.model.calls.call != nil || NSScreen.main.map(Fullscreen.active) == true
        }
        Updates.shared.busy = { [weak self] in
            guard let self = self else { return true }
            return self.model.expanded || self.model.calls.call != nil || self.transcriber.state != .off || self.settingsWindow?.isVisible == true
        }
        Updates.shared.start()
        settings.$installUpdates.removeDuplicates()
            .sink { Updates.shared.setInstallsAlone($0) }
            .store(in: &bag)
        settings.$autoUpdates.removeDuplicates()
            .sink { Updates.shared.setAutomatic($0) }
            .store(in: &bag)

        Prefs.tour
            .sink { [weak self] in self?.model.startTour() }
            .store(in: &bag)

        MotionArtwork.cleanUp()
        shelf.purge()
        // Las transcripciones vencen aunque Muesca quede abierta. La hora de sobra es por si la Mac duerme.
        shelf.expireTranscripts(days: settings.transcriptDays)
        shelf.adoptTranscripts()
        Timer.publish(every: 3600, tolerance: 300, on: .main, in: .common).autoconnect().map { _ in () }
            .merge(with: workspace.publisher(for: NSWorkspace.didWakeNotification).map { _ in () })
            .sink { [weak self] in self.map { $0.shelf.expireTranscripts(days: $0.settings.transcriptDays) } }
            .store(in: &bag)
        island.start()
        corners.start(settings)
        media.start()
        monitors.start()
        lockScreen.start()

        // Con la isla oculta, volumen y brillo vuelven a mostrar el aviso de macOS.
        settings.$replaceSystemHUD.combineLatest(model.$hidden)
            .map { $0 && !$1 }
            .removeDuplicates()
            .sink { [weak self] on in
                if on { self?.keys.start() } else { self?.keys.stop() }
            }
            .store(in: &bag)

        // El recorrido aparece solo la primera vez, cuando la isla ya esta en su lugar.
        if !Tour.seen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                Tour.seen = true
                self?.model.startTour()
            }
        }

        // Para revisar Ajustes sin buscar el icono: open Muesca.app --args --settings sound
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--settings") {
            settingsSelection.section = arguments.dropFirst(index + 1).first.flatMap(SettingsSection.init(rawValue:)) ?? .general
            openSettings()
        }
    }

    /// Una llamada silenciada desde la isla no queda silenciada al cerrar Muesca.
    func applicationWillTerminate(_ notification: Notification) {
        model.calls.release()
        transcriber.quit()
    }

    /// Con el icono oculto, abrir la app otra vez es la forma de llegar a Ajustes.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    @objc private func toggleQuickPanel() {
        quickPanel.toggle(on: statusItem?.button?.window?.screen)
    }

    @objc private func openSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindow.make(settings: settings, weather: weather, media: media, meetings: meetings, shelf: shelf, selection: settingsSelection) }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
