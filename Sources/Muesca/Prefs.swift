import Combine
import Foundation
import ServiceManagement

/// Boton a la izquierda de los controles del reproductor.
/// Que hace un clic en una notificacion.
enum NoticeTap: String, CaseIterable {
    case preview, open
}

/// Actividad que puede ocupar la isla o un costado.
enum ActivityKind: String, CaseIterable {
    case assistant, music, timer
}

/// Lugar de cada actividad: la isla, la derecha y la izquierda, en ese orden.
/// Una que no esta activa guarda su lugar para cuando vuelva.
struct ActivityOrder: Equatable {
    static let standard = ActivityOrder([.assistant, .music, .timer])
    private(set) var kinds: [ActivityKind]

    init(_ kinds: [ActivityKind]) {
        // Cualquier lista guardada termina con las tres, sin repetir.
        var seen: [ActivityKind] = []
        for kind in kinds + ActivityKind.allCases where !seen.contains(kind) { seen.append(kind) }
        self.kinds = seen
    }

    init(text: String) { self.init(text.split(separator: ",").compactMap { ActivityKind(rawValue: String($0)) }) }

    var text: String { kinds.map(\.rawValue).joined(separator: ",") }

    /// Que va en cada lugar, con las activas. Si la de la isla no esta, entra la siguiente.
    func places(_ active: Set<ActivityKind>) -> (island: ActivityKind?, right: ActivityKind?, left: ActivityKind?) {
        let island = kinds.first(where: active.contains)
        func side(_ index: Int) -> ActivityKind? { active.contains(kinds[index]) && kinds[index] != island ? kinds[index] : nil }
        return (island, side(1), side(2))
    }

    /// La de la isla va hacia ese lado. Entra la que estaba ahi, o si no hay, la del otro lado.
    func moving(toward side: BallSide, _ active: Set<ActivityKind>) -> ActivityOrder? {
        let now = places(active)
        guard let island = now.island else { return nil }
        let (near, far) = side == .right ? (now.right, now.left) : (now.left, now.right)
        guard let incoming = near ?? far else { return nil }
        var slots: [ActivityKind?] = [incoming, nil, nil]
        slots[side == .right ? 1 : 2] = island
        if near == nil, let far = far, far != incoming { slots[side == .right ? 2 : 1] = far }
        // Las que no estan activas ocupan los lugares que quedan, en su orden.
        var rest = kinds.filter { !slots.contains($0) }
        for index in slots.indices where slots[index] == nil { slots[index] = rest.removeFirst() }
        return ActivityOrder(slots.compactMap { $0 })
    }

    /// Pone esa actividad en la isla y la que estaba ahi en su lugar.
    func first(_ kind: ActivityKind) -> ActivityOrder {
        guard let index = kinds.firstIndex(of: kind) else { return self }
        var next = kinds
        next.swapAt(0, index)
        return ActivityOrder(next)
    }
}

enum LeftButton: String, CaseIterable {
    case favorite, shuffle, repeating, none
}

enum MusicSource: String, CaseIterable {
    case auto, spotify, music

    /// Nombres de las apps que se consultan.
    var players: [String] {
        switch self {
        case .auto: return ["Spotify", "Music"]
        case .spotify: return ["Spotify"]
        case .music: return ["Music"]
        }
    }
}

enum DisplayChoice: String, CaseIterable {
    case all, builtIn, main
}

enum HapticStrength: String, CaseIterable {
    case soft, medium, hard
}

enum LabelStyle: String, CaseIterable {
    case icon, name
}

enum BatteryStyle: String, CaseIterable {
    case modern, classic
}

/// Dibujo con el que se ve un asistente en la isla.
enum AssistantIconStyle: String, CaseIterable {
    case critter, burst, dots, robot
    /// Solo para Grok Build: no se elige.
    case grok

    /// Los que se pueden elegir para Claude.
    static let choices: [AssistantIconStyle] = [.critter, .burst, .dots, .robot]

    var title: String {
        switch self {
        case .grok: return "Grok"
        case .critter: return "Bichito"
        case .burst: return "Destello"
        case .dots: return "Puntos"
        case .robot: return "Robot"
        }
    }
}

/// Vidrio de la tarjeta de la pantalla de bloqueo.
enum GlassStyle: String, CaseIterable {
    case clear, frosted, native

    var title: String {
        switch self {
        case .clear: return "Claro"
        case .frosted: return "Escarchado"
        case .native: return "Nativo"
        }
    }
}

final class Prefs: ObservableObject {
    /// Las pruebas lo cambian por un almacen propio.
    static var store = UserDefaults.standard

    /// Codex y Grok Build tienen un solo icono, y no se elige.
    func icon(_ kind: AssistantTurn.Kind) -> AssistantIconStyle? {
        switch kind {
        case .code: return codeIcon
        case .desktop: return desktopIcon
        case .codex: return nil
        case .grok: return .grok
        }
    }

    private static func value<T>(_ key: String, _ fallback: T) -> T {
        store.object(forKey: key) as? T ?? fallback
    }

    private static func choice<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        (store.string(forKey: key)).flatMap(T.init(rawValue:)) ?? fallback
    }

    private static func save(_ value: Any, _ key: String) {
        store.set(value, forKey: key)
    }

    /// Pedido de repetir el recorrido inicial, desde Ajustes.
    static let tour = PassthroughSubject<Void, Never>()

    // General
    @Published var hapticFeedback = Prefs.value("hapticFeedback", true) { didSet { Self.save(hapticFeedback, "hapticFeedback") } }
    @Published var hapticStrength = Prefs.choice("hapticStrength", HapticStrength.medium) { didSet { Self.save(hapticStrength.rawValue, "hapticStrength") } }
    @Published var expandOnHover = Prefs.value("expandOnHover", false) { didSet { Self.save(expandOnHover, "expandOnHover") } }
    /// Segundos que el mouse espera sobre la isla antes de abrirla.
    @Published var hoverDelay = Prefs.value("hoverDelay", 0.0) { didSet { Self.save(hoverDelay, "hoverDelay") } }
    /// Segundos que la isla abierta espera al salir el mouse, por si vuelve.
    @Published var closeDelay = Prefs.value("closeDelay", 1.5) { didSet { Self.save(closeDelay, "closeDelay") } }
    @Published var displayChoice = Prefs.choice("displayChoice", DisplayChoice.builtIn) { didSet { Self.save(displayChoice.rawValue, "displayChoice") } }
    /// Notificaciones de otras apps en un circulo.
    @Published var notices = Prefs.value("notices", true) { didSet { Self.save(notices, "notices") } }
    /// Lo mismo que dura el aviso de macOS.
    @Published var noticeSeconds = Prefs.value("noticeSeconds", 5.0) { didSet { Self.save(noticeSeconds, "noticeSeconds") } }
    @Published var activityOrder = ActivityOrder(text: Prefs.value("activityOrder", ActivityOrder.standard.text)) {
        didSet { Self.save(activityOrder.text, "activityOrder") }
    }
    @Published var noticeTap = Prefs.choice("noticeTap", NoticeTap.preview) { didSet { Self.save(noticeTap.rawValue, "noticeTap") } }
    /// Al llegar una notificacion, la isla se abre sola con su mensaje.
    @Published var noticeAutoPreview = Prefs.value("noticeAutoPreview", false) { didSet { Self.save(noticeAutoPreview, "noticeAutoPreview") } }
    /// Foto de quien escribe, si esta en Contactos.
    @Published var noticeContacts = Prefs.value("noticeContacts", false) { didSet { Self.save(noticeContacts, "noticeContacts") } }
    /// Esconde el aviso de macOS de las notificaciones que muestra la isla, para no verlas dos veces.
    @Published var hideSystemNotices = Prefs.value("hideSystemNotices", false) { didSet { Self.save(hideSystemNotices, "hideSystemNotices") } }
    /// Busca una version nueva una vez por dia.
    @Published var autoUpdates = Prefs.value("autoUpdates", true) { didSet { Self.save(autoUpdates, "autoUpdates") } }
    /// Las versiones nuevas se instalan sin preguntar.
    @Published var installUpdates = Prefs.value("installUpdates", false) { didSet { Self.save(installUpdates, "installUpdates") } }
    /// Esquinas inferiores de la pantalla redondeadas.
    @Published var roundCorners = Prefs.value("roundCorners", false) { didSet { Self.save(roundCorners, "roundCorners") } }
    /// La actividad de la app en primer plano no se muestra: ya esta a la vista.
    @Published var hideFrontApp = Prefs.value("hideFrontApp", false) { didSet { Self.save(hideFrontApp, "hideFrontApp") } }
    @Published var hideInFullscreen = Prefs.value("hideInFullscreen", true) { didSet { Self.save(hideInFullscreen, "hideInFullscreen") } }
    @Published var hideFromCapture = Prefs.value("hideFromCapture", false) { didSet { Self.save(hideFromCapture, "hideFromCapture") } }
    @Published var menuBarIcon = Prefs.value("menuBarIcon", true) { didSet { Self.save(menuBarIcon, "menuBarIcon") } }
    @Published var lockSound = Prefs.value("lockSound", false) { didSet { Self.save(lockSound, "lockSound") } }
    @Published var unlockSound = Prefs.value("unlockSound", false) { didSet { Self.save(unlockSound, "unlockSound") } }
    @Published var soundVolume = Prefs.value("soundVolume", 1.0) { didSet { Self.save(soundVolume, "soundVolume") } }

    // Musica
    @Published var mediaPlayer = Prefs.value("mediaPlayer", true) { didSet { Self.save(mediaPlayer, "mediaPlayer") } }
    @Published var musicSource = Prefs.choice("musicSource", MusicSource.auto) { didSet { Self.save(musicSource.rawValue, "musicSource") } }
    /// Apps cuya reproduccion no aparece en la isla, por identificador.
    @Published var hiddenPlayers = Prefs.value("hiddenPlayers", [String]()) { didSet { Self.save(hiddenPlayers, "hiddenPlayers") } }
    @Published var leftButton = Prefs.choice("leftButton", LeftButton.favorite) { didSet { Self.save(leftButton.rawValue, "leftButton") } }
    @Published var favoriteMatchesSong = Prefs.value("favoriteMatchesSong", false) { didSet { Self.save(favoriteMatchesSong, "favoriteMatchesSong") } }
    @Published var collapseOnPause = Prefs.value("collapseOnPause", true) { didSet { Self.save(collapseOnPause, "collapseOnPause") } }
    /// Las ondas siguen el sonido real. Necesita el permiso de audio del sistema.
    @Published var liveWaves = Prefs.value("liveWaves", false) { didSet { Self.save(liveWaves, "liveWaves") } }
    /// Etiqueta de las canciones explicitas, junto al titulo.
    @Published var explicitBadge = Prefs.value("explicitBadge", true) { didSet { Self.save(explicitBadge, "explicitBadge") } }
    @Published var explicitMatchesSong = Prefs.value("explicitMatchesSong", false) { didSet { Self.save(explicitMatchesSong, "explicitMatchesSong") } }
    /// Caratula animada en la isla abierta.
    @Published var islandMotion = Prefs.value("islandMotion", true) { didSet { Self.save(islandMotion, "islandMotion") } }
    @Published var pauseLinger = Prefs.value("pauseLinger", 3.0) { didSet { Self.save(pauseLinger, "pauseLinger") } }

    // Llamadas
    /// Llamadas en la isla: la que esta en curso y la que suena.
    @Published var calls = Prefs.value("calls", false) { didSet { Self.save(calls, "calls") } }
    @Published var callIncoming = Prefs.value("callIncoming", true) { didSet { Self.save(callIncoming, "callIncoming") } }
    /// Meet, Teams o Zoom en el navegador.
    @Published var callBrowsers = Prefs.value("callBrowsers", true) { didSet { Self.save(callBrowsers, "callBrowsers") } }
    /// Cualquier app que use el microfono cuenta como llamada.
    @Published var callAnyApp = Prefs.value("callAnyApp", false) { didSet { Self.save(callAnyApp, "callAnyApp") } }
    @Published var callHaptics = Prefs.value("callHaptics", true) { didSet { Self.save(callHaptics, "callHaptics") } }
    /// Ondas de quien habla: tu microfono en verde y el otro lado en naranja.
    /// Botones de la camara y de compartir pantalla, en las apps que los ofrecen.
    @Published var callCamera = Prefs.value("callCamera", true) { didSet { Self.save(callCamera, "callCamera") } }
    @Published var callShare = Prefs.value("callShare", true) { didSet { Self.save(callShare, "callShare") } }
    @Published var callWaves = Prefs.value("callWaves", true) { didSet { Self.save(callWaves, "callWaves") } }
    /// Boton para transcribir la llamada. Experimental, y nunca empieza solo.
    @Published var callTranscribe = Prefs.value("callTranscribe", false) { didSet { Self.save(callTranscribe, "callTranscribe") } }
    /// Dias que se guarda una transcripcion. Cero la deja hasta quitarla.
    @Published var transcriptDays = Prefs.value("transcriptDays", 7) { didSet { Self.save(transcriptDays, "transcriptDays") } }
    /// Vacio usa el idioma del sistema.
    @Published var transcriptLanguage = Prefs.value("transcriptLanguage", "") { didSet { Self.save(transcriptLanguage, "transcriptLanguage") } }

    // Clima
    @Published var weather = Prefs.value("weather", true) { didSet { Self.save(weather, "weather") } }
    @Published var weatherDetailed = Prefs.value("weatherDetailed", false) { didSet { Self.save(weatherDetailed, "weatherDetailed") } }
    @Published var weatherPrecise = Prefs.value("weatherPrecise", false) { didSet { Self.save(weatherPrecise, "weatherPrecise") } }

    // Actividades junto a la isla
    @Published var activities = Prefs.value("activities", true) { didSet { Self.save(activities, "activities") } }
    @Published var timerActivity = Prefs.value("timerActivity", true) { didSet { Self.save(timerActivity, "timerActivity") } }
    @Published var activityOpensApp = Prefs.value("activityOpensApp", true) { didSet { Self.save(activityOpensApp, "activityOpensApp") } }
    @Published var timerHaptics = Prefs.value("timerHaptics", true) { didSet { Self.save(timerHaptics, "timerHaptics") } }
    @Published var musicActivity = Prefs.value("musicActivity", true) { didSet { Self.save(musicActivity, "musicActivity") } }
    @Published var outputActivity = Prefs.value("outputActivity", true) { didSet { Self.save(outputActivity, "outputActivity") } }

    /// Estante de archivos: se arrastran a la isla y se sacan despues.
    @Published var shelf = Prefs.value("shelf", true) { didSet { Self.save(shelf, "shelf") } }

    /// Proxima cita del calendario. Viene apagada porque necesita permiso.
    @Published var meetings = Prefs.value("meetings", false) { didSet { Self.save(meetings, "meetings") } }

    // Asistentes de codigo
    @Published var assistants = Prefs.value("assistants", true) { didSet { Self.save(assistants, "assistants") } }
    @Published var claudeActivity = Prefs.value("claudeActivity", true) { didSet { Self.save(claudeActivity, "claudeActivity") } }
    @Published var desktopActivity = Prefs.value("desktopActivity", true) { didSet { Self.save(desktopActivity, "desktopActivity") } }
    @Published var codexActivity = Prefs.value("codexActivity", true) { didSet { Self.save(codexActivity, "codexActivity") } }
    @Published var grokActivity = Prefs.value("grokActivity", true) { didSet { Self.save(grokActivity, "grokActivity") } }
    @Published var codeIcon = Prefs.choice("codeIcon", AssistantIconStyle.critter) { didSet { Self.save(codeIcon.rawValue, "codeIcon") } }
    @Published var desktopIcon = Prefs.choice("desktopIcon", AssistantIconStyle.burst) { didSet { Self.save(desktopIcon.rawValue, "desktopIcon") } }
    @Published var assistantTokens = Prefs.value("assistantTokens", true) { didSet { Self.save(assistantTokens, "assistantTokens") } }
    @Published var assistantWaiting = Prefs.value("assistantWaiting", true) { didSet { Self.save(assistantWaiting, "assistantWaiting") } }
    @Published var assistantDone = Prefs.value("assistantDone", true) { didSet { Self.save(assistantDone, "assistantDone") } }

    // Vidrio
    @Published var glassStyle = Prefs.choice("glassStyle", GlassStyle.frosted) { didSet { Self.save(glassStyle.rawValue, "glassStyle") } }
    @Published var glassArtwork = Prefs.value("glassArtwork", false) { didSet { Self.save(glassArtwork, "glassArtwork") } }
    /// Cuanto se tine el vidrio: 0 deja ver todo, 1 casi lo tapa.
    @Published var lockTint = Prefs.value("lockTint", 0.0) { didSet { Self.save(lockTint, "lockTint") } }
    @Published var islandTint = Prefs.value("islandTint", 0.5) { didSet { Self.save(islandTint, "islandTint") } }
    @Published var islandGlass = Prefs.value("islandGlass", true) { didSet { Self.save(islandGlass, "islandGlass") } }
    @Published var islandBlur = Prefs.value("islandBlur", true) { didSet { Self.save(islandBlur, "islandBlur") } }

    // Sonido y pantalla
    @Published var brightnessOverlay = Prefs.value("display.enabled", true) { didSet { Self.save(brightnessOverlay, "display.enabled") } }
    @Published var volumeOverlay = Prefs.value("sound.enabled", true) { didSet { Self.save(volumeOverlay, "sound.enabled") } }
    @Published var matchSongColor = Prefs.value("matchSongColor", false) { didSet { Self.save(matchSongColor, "matchSongColor") } }
    @Published var labelStyle = Prefs.choice("labelStyle", LabelStyle.icon) { didSet { Self.save(labelStyle.rawValue, "labelStyle") } }
    @Published var overlayDuration = Prefs.value("overlayDuration", 3.0) { didSet { Self.save(overlayDuration, "overlayDuration") } }
    @Published var replaceSystemHUD = Prefs.value("replaceSystemHUD", false) { didSet { Self.save(replaceSystemHUD, "replaceSystemHUD") } }
    /// Aviso al cambiar el modo de concentracion, y que otros avisos aparecen mientras haya uno activo.
    @Published var focusNotice = Prefs.value("focusNotice", true) { didSet { Self.save(focusNotice, "focusNotice") } }
    @Published var listeningNotice = Prefs.value("listeningNotice", true) { didSet { Self.save(listeningNotice, "listeningNotice") } }
    @Published var focusAllowsBattery = Prefs.value("focusAllowsBattery", true) { didSet { Self.save(focusAllowsBattery, "focusAllowsBattery") } }
    @Published var focusAllowsAccessories = Prefs.value("focusAllowsAccessories", true) { didSet { Self.save(focusAllowsAccessories, "focusAllowsAccessories") } }
    @Published var focusAllowsOverlays = Prefs.value("focusAllowsOverlays", true) { didSet { Self.save(focusAllowsOverlays, "focusAllowsOverlays") } }

    // Dispositivos
    @Published var chargerNotice = Prefs.value("chargerNotice", true) { didSet { Self.save(chargerNotice, "chargerNotice") } }
    @Published var batteryDuration = Prefs.value("batteryDuration", 5.0) { didSet { Self.save(batteryDuration, "batteryDuration") } }
    @Published var batteryStyle = Prefs.choice("batteryStyle", BatteryStyle.modern) { didSet { Self.save(batteryStyle.rawValue, "batteryStyle") } }
    @Published var accessoryNotice = Prefs.value("connectivityNotice", true) { didSet { Self.save(accessoryNotice, "connectivityNotice") } }
    /// Audifonos en 3D en lugar del icono plano.
    @Published var headphones3D = Prefs.value("headphones3D", true) { didSet { Self.save(headphones3D, "headphones3D") } }
    @Published var playerHeadphones3D = Prefs.value("playerHeadphones3D", false) { didSet { Self.save(playerHeadphones3D, "playerHeadphones3D") } }
    @Published var outputNotice = Prefs.value("outputNotice", true) { didSet { Self.save(outputNotice, "outputNotice") } }
    @Published var accessoryDuration = Prefs.value("accessoryDuration", 4.0) { didSet { Self.save(accessoryDuration, "accessoryDuration") } }

    // Pantalla de bloqueo
    @Published var lockScreenWidgets = Prefs.value("lockScreenWidgets", false) { didSet { Self.save(lockScreenWidgets, "lockScreenWidgets") } }

    static let lockPositionDefault = 0.3
    @Published var lockLyrics = Prefs.value("lockLyrics", true) { didSet { Self.save(lockLyrics, "lockLyrics") } }
    @Published var lockMotion = Prefs.value("lockMotion", true) { didSet { Self.save(lockMotion, "lockMotion") } }
    /// Milisegundos: positivo adelanta la letra.
    @Published var lyricsOffset = Prefs.value("lyricsOffset", 0.0) { didSet { Self.save(lyricsOffset, "lyricsOffset") } }
    /// La figura de la caratula tapa una parte del reloj.
    @Published var lockDepth = Prefs.value("lockDepth", true) { didSet { Self.save(lockDepth, "lockDepth") } }
    @Published var lockWidgets = Prefs.value("lockWidgets", true) { didSet { Self.save(lockWidgets, "lockWidgets") } }
    @Published var lockFocus = Prefs.value("lockFocus", true) { didSet { Self.save(lockFocus, "lockFocus") } }
    @Published var lockAwake = Prefs.value("lockAwake", false) { didSet { Self.save(lockAwake, "lockAwake") } }
    @Published var lockAwakeMinutes = Prefs.value("lockAwakeMinutes", 15) { didSet { Self.save(lockAwakeMinutes, "lockAwakeMinutes") } }
    /// Altura de la tarjeta, de 0, abajo, a 1, arriba.
    @Published var lockPosition = Prefs.value("lockPosition", Prefs.lockPositionDefault) { didSet { Self.save(lockPosition, "lockPosition") } }
    /// La isla sigue a la vista con la Mac bloqueada.
    @Published var lockIsland = Prefs.value("lockIsland", true) { didSet { Self.save(lockIsland, "lockIsland") } }

    /// Vuelve a los valores iniciales. No cambia el inicio automatico.
    func reset() {
        hapticFeedback = true
        hapticStrength = .medium
        expandOnHover = false
        hoverDelay = 0
        closeDelay = 1.5
        displayChoice = .builtIn
        hideFrontApp = false
        hideInFullscreen = true
        roundCorners = false
        autoUpdates = true
        installUpdates = false
        notices = true
        noticeSeconds = 5
        noticeTap = .preview
        noticeAutoPreview = false
        activityOrder = .standard
        noticeContacts = false
        hideSystemNotices = false
        hideFromCapture = false
        menuBarIcon = true
        lockSound = false
        unlockSound = false
        soundVolume = 1
        mediaPlayer = true
        musicSource = .auto
        hiddenPlayers = []
        leftButton = .favorite
        favoriteMatchesSong = false
        collapseOnPause = true
        pauseLinger = 3
        liveWaves = false
        islandMotion = true
        explicitBadge = true
        explicitMatchesSong = false
        calls = false
        callIncoming = true
        callBrowsers = true
        callAnyApp = false
        callHaptics = true
        callWaves = true
        callCamera = true
        callShare = true
        callTranscribe = false
        transcriptDays = 7
        transcriptLanguage = ""
        weather = true
        weatherDetailed = false
        weatherPrecise = false
        activities = true
        timerActivity = true
        activityOpensApp = true
        timerHaptics = true
        musicActivity = true
        outputActivity = true
        shelf = true
        meetings = false
        assistants = true
        claudeActivity = true
        codexActivity = true
        grokActivity = true
        assistantTokens = true
        assistantDone = true
        assistantWaiting = true
        desktopActivity = true
        codeIcon = .critter
        desktopIcon = .burst
        brightnessOverlay = true
        volumeOverlay = true
        matchSongColor = false
        labelStyle = .icon
        overlayDuration = 3
        replaceSystemHUD = false
        focusNotice = true
        listeningNotice = true
        focusAllowsBattery = true
        focusAllowsAccessories = true
        focusAllowsOverlays = true
        chargerNotice = true
        batteryDuration = 5
        batteryStyle = .modern
        accessoryNotice = true
        outputNotice = true
        headphones3D = true
        playerHeadphones3D = false
        accessoryDuration = 4
        lockScreenWidgets = false
        lockLyrics = true
        lockMotion = true
        lyricsOffset = 0
        lockDepth = true
        lockWidgets = true
        lockFocus = true
        lockAwake = false
        lockAwakeMinutes = 15
        lockPosition = Self.lockPositionDefault
        lockIsland = true
        glassStyle = .frosted
        glassArtwork = false
        lockTint = 0
        islandTint = 0.5
        islandGlass = true
        islandBlur = true
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                Log.app.error("no se pudo cambiar el inicio automatico: \(error.localizedDescription, privacy: .public)")
            }
            objectWillChange.send()
        }
    }
}
