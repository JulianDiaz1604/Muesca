import AppKit
import Combine

/// Un temporizador de la app Reloj.
struct ClockTimer: Equatable {
    enum State: Equatable {
        case running(until: Date)
        case paused(remaining: TimeInterval)
        /// Termino y todavia no se descarto.
        case rang(Date)
    }

    var id: String
    var duration: TimeInterval
    var state: State

    var isRinging: Bool {
        if case .rang = state { return true }
        return false
    }

    /// Segundos que faltan.
    func remaining(at date: Date) -> TimeInterval {
        switch state {
        case .running(let end): return max(0, end.timeIntervalSince(date))
        case .paused(let left): return max(0, left)
        case .rang: return 0
        }
    }

    /// Parte que falta, de 0 a 1.
    func fraction(at date: Date) -> Double {
        if isRinging { return 1 }
        return duration > 0 ? min(1, remaining(at: date) / duration) : 0
    }

    /// "4:05", o "1:02:09" con horas. Se redondea hacia arriba, como en Reloj.
    static func text(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        let rest = String(format: "%02d", total % 60)
        return total >= 3600 ? "\(total / 3600):" + String(format: "%02d", total % 3600 / 60) + ":" + rest : "\(total / 60):" + rest
    }
}

/// Temporizadores de Reloj. macOS los guarda en las preferencias de `mobiletimerd`,
/// que avisan cuando cambian: no hace falta consultarlas cada tanto.
final class ClockTimers: NSObject, ObservableObject {
    /// El que suena, o el que termina antes.
    @Published private(set) var current: ClockTimer?

    private static let key = "MTTimers"
    /// Pasado este rato, un temporizador que sono y no se descarto ya no se muestra.
    private static let ringLimit: TimeInterval = 10 * 60
    private var store: UserDefaults?
    private var expiry: Timer?

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled {
                store = UserDefaults(suiteName: "com.apple.mobiletimerd")
                store?.addObserver(self, forKeyPath: Self.key, options: [.initial], context: nil)
            } else {
                store?.removeObserver(self, forKeyPath: Self.key)
                store = nil
                expiry?.invalidate()
                current = nil
            }
        }
    }

    /// Para las imagenes de las pruebas y la vista previa de Ajustes.
    convenience init(preview: ClockTimer) {
        self.init()
        current = preview
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { [weak self] in self?.read() }
    }

    private func read() {
        guard enabled, let store = store else { return }
        let now = Date()
        let next = Self.pick(Self.parse(store.object(forKey: Self.key), now: now))
        if next != current {
            switch next?.state {
            case .running: Log.app.notice("temporizador en marcha")
            case .paused: Log.app.notice("temporizador en pausa")
            case .rang: Log.app.notice("temporizador terminado")
            case nil: Log.app.notice("sin temporizadores")
            }
            current = next
        }
        // Un rato despues de sonar se deja de mostrar, aunque Reloj no avise nada.
        expiry?.invalidate()
        guard case .rang(let date) = next?.state else { return }
        expiry = Timer.scheduledTimer(withTimeInterval: max(1, date.timeIntervalSince(now) + Self.ringLimit), repeats: false) { [weak self] _ in self?.read() }
    }

    static func pick(_ timers: [ClockTimer]) -> ClockTimer? {
        func order(_ timer: ClockTimer) -> (Int, TimeInterval) {
            switch timer.state {
            case .rang(let date): return (0, -date.timeIntervalSince1970)
            case .running(let end): return (1, end.timeIntervalSince1970)
            case .paused(let left): return (2, left)
            }
        }
        return timers.min { order($0) < order($1) }
    }

    static func parse(_ object: Any?, now: Date) -> [ClockTimer] {
        let list = (object as? [String: Any])?["MTTimers"] as? [[String: Any]] ?? []
        return list.compactMap { entry in
            guard let timer = entry["$MTTimer"] as? [String: Any], let id = timer["MTTimerID"] as? String,
                  let duration = timer["MTTimerDuration"] as? Double else { return nil }
            func make(_ state: ClockTimer.State) -> ClockTimer { ClockTimer(id: id, duration: duration, state: state) }
            switch timer["MTTimerState"] as? Int {
            case 3:
                return (find(timer["MTTimerFireTime"]) as Date?).flatMap { $0 > now ? make(.running(until: $0)) : nil }
            case 2:
                return (find(timer["MTTimerFireTime"]) as Double?).map { make(.paused(remaining: $0)) }
            default:
                guard let fired = timer["MTTimerFiredDate"] as? Date, now.timeIntervalSince(fired) < ringLimit else { return nil }
                if let dismissed = timer["MTTimerDismissedDate"] as? Date, dismissed >= fired { return nil }
                return make(.rang(fired))
            }
        }
    }

    /// El valor viene dentro de un diccionario con el nombre de su clase.
    private static func find<Value>(_ object: Any?) -> Value? {
        if let value = object as? Value { return value }
        return (object as? [String: Any])?.values.lazy.compactMap { find($0) as Value? }.first
    }

    static let app = "com.apple.clock"
    static func openClock() { AppLauncher.open(app) }

    /// Botones del aviso de Reloj que detienen el sonido.
    static func isStop(_ label: String) -> Bool {
        let text = label.lowercased()
        return ["detener", "stop", "parar"].contains { !text.isEmpty && text.hasPrefix($0) }
    }

    /// Pulsa "Detener" en el aviso de Reloj que suena. Funciona aunque Muesca esconda los avisos de macOS.
    /// Requiere el permiso de Accesibilidad. Bloquea un momento: llamarla fuera del hilo principal.
    @discardableResult
    static func silence() -> Bool {
        guard AXIsProcessTrusted(),
              let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return false }
        let root = AXUIElementCreateApplication(center.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        let name = AppIcon.name(app)
        var alert: AXUIElement?
        var budget = 1500
        AXTree.walk(root, maxDepth: 12, budget: &budget) { element in
            guard let text: String = AXTree.attribute(element, "AXDescription"), NoticeBanner.belongs(text, to: name) else { return false }
            alert = element
            return true
        }
        guard let alert = alert, let stop = CallControl.all(in: alert).first(where: { isStop($0.label) }) else { return false }
        return stop.press()
    }
}

enum AppLauncher {
    static func open(_ bundle: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
