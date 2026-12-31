import AppKit
import SwiftUI
import Combine

/// Un nivel de bateria con su icono, a la derecha del aviso.
struct HUDLevel: Equatable {
    var symbol: String
    var percent: Int
}

/// Grupo de un aviso, para decidir si aparece con un modo de concentracion activo.
enum NoticeGroup {
    case battery, accessories, overlays, focus
}

/// Aviso breve a los lados del notch. Sin `symbol` se muestra `title`.
struct HUD: Equatable {
    var symbol: String?
    var title = ""
    var value: Double?
    var detail: String?
    /// Nivel de carga, de 0 a 1: dibuja la bateria verde.
    var charge: Double?
    var levels: [HUDLevel] = []
    /// Color del icono, si no es blanco.
    var symbolColor: Color?
    /// Aviso de concentracion: si el modo se activo o se apago.
    var isOn: Bool?
    /// Aviso del modo de escucha de los audifonos.
    var listening: ListeningMode?

    /// Los avisos de modo son mas angostos y cambian de contenido en su lugar.
    var isMode: Bool { isOn != nil || listening != nil }

    /// Mientras no cambia, el aviso se actualiza en su lugar (por ejemplo, al subir el volumen).
    var kind: String {
        if isOn != nil { return "concentracion" }
        if listening != nil { return "escucha" }
        return value != nil ? "nivel-\(title)" : "\(symbol ?? "")\(title)\(detail ?? "")\(levels.count)"
    }
}

/// Medidas de la isla, tomadas en una pantalla con notch de 220 x 38 puntos.
/// `notch` ya incluye los 4 puntos de margen.
enum IslandLayout {
    /// Con el mouse encima, la isla cerrada crece completa desde arriba.
    static let hoverScale: CGFloat = 1.15

    static func compact(notch: CGSize) -> CGSize {
        CGSize(width: notch.width + 74, height: notch.height)
    }

    static func hud(notch: CGSize) -> CGSize {
        CGSize(width: notch.width + 196, height: notch.height + 2)
    }

    /// Asistente de codigo.
    static func assistant(notch: CGSize) -> CGSize {
        CGSize(width: notch.width + 111, height: notch.height)
    }

    /// Aviso de concentracion o de modo de escucha.
    static func mode(notch: CGSize) -> CGSize {
        CGSize(width: notch.width + 74, height: notch.height + 2)
    }

    static func expanded(notch: CGSize) -> CGSize {
        CGSize(width: 380, height: notch.height + 139)
    }
}

/// Medidas de la isla en una pantalla sin notch: una capsula dentro de la barra de menu.
/// Estan tomadas con una capsula de 25 puntos de alto.
enum PillLayout {
    /// Desde el borde de arriba de la pantalla.
    static let top: CGFloat = 3
    static let expanded = CGSize(width: 320, height: 175)
    /// Espacio hasta la actividad del costado.
    static let gap: CGFloat = 8
    /// Icons inside the capsule are drawn larger than the rest, so they stay readable in a short menu bar.
    static let iconBoost: CGFloat = 1.3

    /// Entra en la barra con 3 puntos arriba y 2 abajo. Con la barra oculta usa la medida comun.
    static func height(menuBar: CGFloat) -> CGFloat { menuBar > 20 ? min(menuBar - 5, 34) : 25 }

    static func width(_ state: IslandState) -> CGFloat {
        switch state {
        case .idle: return 72
        case .compact, .mode: return 148
        case .hud: return 222
        case .assistant, .call: return 100
        case .ringing: return expanded.width
        case .tour: return 400
        case .expanded: return expanded.width
        }
    }
}

enum IslandState {
    case idle, compact, hud, mode, assistant, tour, expanded
    /// Llamada en curso, en la isla cerrada.
    case call
    /// Llamada entrante: la isla crece con los botones para contestar.
    case ringing
}

/// Cuanto se achica el contenido en la capsula. Con notch vale 1.
private struct IslandUnitKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

/// Scale for icons only. In the capsule it is larger than `islandUnit`.
private struct IslandIconUnitKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var islandUnit: CGFloat {
        get { self[IslandUnitKey.self] }
        set { self[IslandUnitKey.self] = newValue }
    }

    var islandIconUnit: CGFloat {
        get { self[IslandIconUnitKey.self] }
        set { self[IslandIconUnitKey.self] = newValue }
    }
}

/// Paginas de la isla abierta.
enum IslandPage {
    case music, weather
    /// Vista previa de una notificacion.
    case notice
    /// Lo que pregunta el asistente.
    case question
    /// La llamada en curso, con sus controles.
    case call
    /// Los archivos del estante.
    case shelf
    /// La proxima cita del calendario.
    case meeting
}

/// Por que la isla no se cierra aunque el mouse se aleje.
enum HoldReason { case drag, share, menu }

final class IslandModel: ObservableObject {
    let settings: Prefs
    let media: NowPlaying
    let weather: WeatherService
    let timers: ClockTimers
    let assistants: Assistants
    let motion: MotionArtwork
    let notices: Notices
    let calls: Calls
    let shelf: FileShelf
    let meetings: Meetings
    let transcriber: Transcriber
    /// La fila del estante en esta isla.
    let strip = ShelfStrip()

    @Published var expanded = false
    @Published var page = IslandPage.music
    @Published var hud: HUD?
    /// Mouse sobre la isla cerrada.
    @Published var hovering = false
    /// Mouse o trackpad, segun lo ultimo que se uso. Cambia los textos del recorrido.
    @Published var pointer = Pointer.guess()
    /// Salida de sonido recien elegida, al lado del asistente.
    @Published private(set) var output: String?
    /// Mouse sobre un circulo. La isla no crece: apenas se inclina hacia el.
    @Published var hoveredBall: BallSide?
    @Published var notchSize = CGSize(width: 190, height: 32)
    @Published var hasNotch = false
    /// Hay un modo de concentracion activo.
    var focused = false
    /// Modo activo, si se conoce.
    @Published var focus: FocusMode?
    @Published var locked = false
    /// App en primer plano.
    @Published var front: String?
    /// Oculta desde el panel de la barra de menu. No se guarda: al abrir la app la isla vuelve.
    @Published var hidden = false
    /// Recorrido inicial, mientras se muestra.
    @Published private(set) var tour: Tour?
    private var tourWork: DispatchWorkItem?
    /// Hay un arrastre de archivos cerca de la isla.
    @Published var filesNear = false
    @Published private(set) var holds: Set<HoldReason> = []
    /// Sin animaciones de entrada, para las imagenes de las pruebas.
    var still = false
    /// Lo que se pidio quitar del estante y espera un si, porque se borra.
    @Published private(set) var removing: [UUID] = []
    private var ringing: Timer?

    private var hudWork: DispatchWorkItem?
    /// Cierra la vista previa que se abrio sola al llegar una notificacion.
    private var previewWork: DispatchWorkItem?
    /// Ultima notificacion que se abrio sola, para no abrirla de nuevo al llegar su foto.
    private var previewed: String?
    /// Mouse sobre la isla o sus circulos. Lo fija la ventana.
    var pointerInside = false
    private var outputWork: DispatchWorkItem?
    private var bag = Set<AnyCancellable>()

    init(settings: Prefs, media: NowPlaying, weather: WeatherService = WeatherService(),
         timers: ClockTimers = ClockTimers(), assistants: Assistants = Assistants(), motion: MotionArtwork = MotionArtwork(),
         notices: Notices = Notices(), calls: Calls = Calls(), shelf: FileShelf = FileShelf(),
         meetings: Meetings = Meetings(), transcriber: Transcriber = Transcriber()) {
        self.settings = settings
        self.media = media
        self.weather = weather
        self.timers = timers
        self.assistants = assistants
        self.motion = motion
        self.notices = notices
        self.calls = calls
        self.shelf = shelf
        self.meetings = meetings
        self.transcriber = transcriber
        for publisher in [settings.objectWillChange, media.objectWillChange, weather.objectWillChange,
                          timers.objectWillChange, assistants.objectWillChange, notices.objectWillChange, calls.objectWillChange, shelf.objectWillChange,
                          meetings.objectWillChange, transcriber.objectWillChange] {
            publisher
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &bag)
        }
        $hoveredBall.sink { [weak self] side in
            guard let self = self else { return }
            self.notices.hold(ObjectIdentifier(self), side == .left)
        }
        .store(in: &bag)
        notices.$current
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.autoPreview($0) }
            .store(in: &bag)
        watchMotion()
    }

    deinit { notices.hold(ObjectIdentifier(self), false) }

    /// La caratula se anima solo con la isla abierta en la musica.
    private func watchMotion() {
        $expanded.combineLatest($page, $locked, settings.$islandMotion)
            .combineLatest(media.$track)
            .map { [media, settings] state, track -> Track? in
                let (expanded, page, locked, on) = state
                guard expanded, page == .music, !locked, on, settings.mediaPlayer, let track = track,
                      !NowPlaying.isVideo(app: track.app, artwork: media.artwork?.size) else { return nil }
                return track
            }
            .removeDuplicates { $0?.id == $1?.id }
            .sink { [weak self] track in
                guard let self = self else { return }
                self.motion.watch(ObjectIdentifier(self), track)
            }
            .store(in: &bag)
    }

    /// Isla de otra pantalla: muestra los mismos avisos que la primera, pero se abre por su cuenta.
    convenience init(mirroring first: IslandModel) {
        self.init(settings: first.settings, media: first.media, weather: first.weather, timers: first.timers, assistants: first.assistants, motion: first.motion, notices: first.notices, calls: first.calls, shelf: first.shelf, meetings: first.meetings, transcriber: first.transcriber)
        first.$hud.sink { [weak self] in self?.hud = $0 }.store(in: &bag)
        first.$output.sink { [weak self] in self?.output = $0 }.store(in: &bag)
        first.$focus.sink { [weak self] in self?.focus = $0 }.store(in: &bag)
        first.$front.sink { [weak self] in self?.front = $0 }.store(in: &bag)
        first.$locked.sink { [weak self] in self?.locked = $0 }.store(in: &bag)
        first.$hidden.sink { [weak self] in self?.hidden = $0 }.store(in: &bag)
    }

    /// La persona ya esta mirando esa app. Con la Mac bloqueada no se ve ninguna.
    func inFront(_ app: String?) -> Bool {
        guard settings.hideFrontApp, !locked, let app = app else { return false }
        return app == front
    }

    var musicActive: Bool {
        guard settings.mediaPlayer, let track = media.track, !inFront(NowPlaying.players[track.app] ?? track.app) else { return false }
        return track.playing || media.recentlyPaused || !settings.collapseOnPause
    }

    /// Asistente a la vista, en la isla o al costado.
    private var assistantTurn: AssistantTurn? {
        guard settings.assistants else { return nil }
        // Con varios a la vez cada uno conserva su lugar: primero Claude, despues por sesion.
        if settings.activities, let first = Self.steady(sideTurns).first { return first }
        guard let turn = AssistantTurn.pick(assistants.turns.filter { !inFront($0.app) }), !turn.isDone || settings.assistantDone else { return nil }
        return turn
    }

    /// Otro asistente que trabaja a la vez: va en un circulo libre al costado.
    private var otherAssistant: AssistantTurn? {
        guard settings.assistants, settings.activities else { return nil }
        let turns = Self.steady(sideTurns)
        return turns.count > 1 ? turns[1] : nil
    }

    /// Asistentes que se pueden ver, uno por agente: dos sesiones de Claude se verian iguales.
    private var sideTurns: [AssistantTurn] {
        let visible = assistants.turns.filter { !inFront($0.app) && (!$0.isDone || settings.assistantDone) }
        return Dictionary(grouping: visible, by: \.kind.family).values.compactMap(AssistantTurn.pick)
    }

    /// Orden que no cambia aunque empiecen turnos nuevos: Claude primero, despues por sesion. Con uno solo, nada.
    static func steady(_ turns: [AssistantTurn]) -> [AssistantTurn] {
        guard turns.count > 1 else { return [] }
        return turns.sorted { a, b in
            a.kind.isClaude != b.kind.isClaude ? a.kind.isClaude : a.id < b.id
        }
    }

    /// Asistente en cada costado. Si hay dos a los costados, Claude va a la derecha.
    private func sideAssistant(_ side: BallSide) -> AssistantTurn? {
        let now = places
        var left = now.left == .assistant ? assistantTurn : nil
        var right = now.right == .assistant ? assistantTurn : nil
        if let other = otherAssistant, let free = freeSideForOther {
            if free == .right { right = other } else { left = other }
        }
        if let l = left, let r = right, l.kind.isClaude, !r.kind.isClaude { (left, right) = (r, l) }
        return side == .right ? right : left
    }

    private var timer: ClockTimer? {
        guard settings.timerActivity, !inFront(ClockTimers.app) else { return nil }
        return timers.current
    }

    /// Actividades activas. Sin varias actividades solo queda la de la isla, y nunca un temporizador.
    private var active: Set<ActivityKind> {
        var kinds = Set<ActivityKind>()
        if musicActive { kinds.insert(.music) }
        if assistantTurn != nil { kinds.insert(.assistant) }
        if timer != nil, settings.activities { kinds.insert(.timer) }
        return kinds
    }

    private var places: (island: ActivityKind?, right: ActivityKind?, left: ActivityKind?) {
        settings.activityOrder.places(active)
    }

    /// Actividad que ocupa la isla cerrada.
    var main: ActivityKind? { places.island }

    /// Asistente que ocupa la isla.
    var assistant: AssistantTurn? { main == .assistant ? assistantTurn : nil }

    /// Temporizador que ocupa la isla.
    var mainTimer: ClockTimer? { main == .timer ? timer : nil }

    /// Hay otra actividad para traer a la isla. Durante una llamada la isla es de la llamada.
    var canMove: Bool { !expanded && activeCall == nil && settings.activities && active.count > 1 }

    /// Llamada entrante. Con la Mac bloqueada tambien se ve.
    var ringingCall: Call? {
        guard settings.calls, let call = calls.call, call.stage == .ringing, tour == nil else { return nil }
        return call
    }

    /// Llamada en curso, que ocupa la isla. Como las demas actividades, se esconde con su app adelante si asi se eligio.
    var activeCall: Call? {
        // Mientras se transcribe siempre se ve, aunque su app este adelante.
        guard settings.calls, let call = calls.call, call.stage == .active, transcriber.isRunning || !inFront(call.app) else { return nil }
        return call
    }

    /// Deslizar a un lado lleva la actividad de la isla hacia ese lado.
    func move(toward side: BallSide) {
        guard canMove, let next = settings.activityOrder.moving(toward: side, active) else { return }
        settings.activityOrder = next
        haptic()
    }

    /// Deslizar sobre un circulo hacia la isla trae esa actividad a la isla.
    func pull(_ side: BallSide, _ action: SwipeAction) {
        guard action == (side == .left ? .right : .left) else { return }
        // El segundo asistente no tiene lugar propio: deslizarlo no mueve nada.
        guard (side == .right ? places.right : places.left) != nil else { return }
        switch ball(side) {
        case .music, .timer, .assistant: move(toward: side)
        default: return
        }
    }

    var state: IslandState {
        if expanded { return .expanded }
        if ringingCall != nil { return .ringing }
        if let hud = hud { return hud.isMode ? .mode : .hud }
        if tour != nil { return .tour }
        if activeCall != nil { return .call }
        switch main {
        // Los numeros del temporizador necesitan el ancho del asistente para no quedar bajo el notch.
        case .assistant, .timer: return .assistant
        case .music: return .compact
        case nil: return .idle
        }
    }

    var islandSize: CGSize { size(state) }

    func size(_ state: IslandState) -> CGSize {
        var size = plainSize(state)
        // El recorrido se suma debajo del contenido.
        if tour != nil, state == .tour || state == .expanded { size.height += TourLayout.height }
        return size
    }

    private func plainSize(_ state: IslandState) -> CGSize {
        if state == .expanded, visiblePage == .question, let turn = asking {
            return CGSize(width: NoticeLayout.width, height: noticeTop + QuestionLayout.height(turn.question) + 12)
        }
        if state == .expanded, visiblePage == .notice, let notice = notices.last {
            return CGSize(width: NoticeLayout.width, height: noticeTop + NoticeLayout.total(notice) + 14)
        }
        if state == .expanded, visiblePage == .call {
            return CGSize(width: CallLayout.width, height: noticeTop + CallLayout.panel + TranscriptLook.space(transcriptState) + 14)
        }
        if state == .ringing {
            return CGSize(width: CallLayout.width, height: noticeTop + CallLayout.row + 12)
        }
        guard hasNotch else {
            if state == .expanded { return PillLayout.expanded }
            return CGSize(width: (PillLayout.width(state) * notchSize.height / 25).rounded(), height: notchSize.height)
        }
        switch state {
        case .idle: return notchSize
        case .compact: return IslandLayout.compact(notch: notchSize)
        case .hud: return IslandLayout.hud(notch: notchSize)
        case .mode: return IslandLayout.mode(notch: notchSize)
        case .assistant, .call: return IslandLayout.assistant(notch: notchSize)
        case .ringing: return CGSize(width: CallLayout.width, height: noticeTop + CallLayout.row + 12)
        case .tour: return CGSize(width: max(TourLayout.width, notchSize.width + 74), height: notchSize.height)
        case .expanded: return IslandLayout.expanded(notch: notchSize)
        }
    }

    /// Espacio sobre la vista previa de una notificacion.
    var noticeTop: CGFloat { hasNotch ? notchSize.height + 6 : 14 }

    /// Sin notch y sin nada que mostrar, no hay isla.
    var visible: Bool { hasNotch || state != .idle || notice != nil || filesNear || showsShelf || imminentMeeting != nil }

    var unit: CGFloat { hasNotch ? 1 : notchSize.height / BallLayout.size }
    /// Icons in the capsule, a bit larger than the rest of its content.
    var iconUnit: CGFloat { hasNotch ? 1 : unit * PillLayout.iconBoost }
    var topGap: CGFloat { hasNotch ? 0 : PillLayout.top }
    /// Espacio hasta los circulos, sin achicar.
    var ballGap: CGFloat { hasNotch ? BallLayout.gap : PillLayout.gap / unit }

    /// Notificacion en el circulo. Con la Mac bloqueada no se muestra.
    private var notice: Notice? {
        guard settings.notices, !expanded, !locked, tour == nil, ringingCall == nil else { return nil }
        return notices.current.flatMap { inFront($0.app) ? nil : $0 }
    }

    /// Actividad al costado. Con la isla abierta se esconde.
    func ball(_ side: BallSide) -> BallItem? {
        if side == .left, let notice = notice { return .notice(notice) }
        if let item = activityBall(side) { return item }
        if side == meetingSide, let meeting = imminentMeeting {
            return .meeting(minutes: meeting.minutesLeft(meetings.now), video: meeting.link?.service != nil)
        }
        // El estante espera en la izquierda, si nadie mas la usa.
        guard side == .left, showsShelf, !expanded, tour == nil, ringingCall == nil else { return nil }
        return .shelf(count: shelf.items.count)
    }

    /// Costado del aviso de una cita: la derecha si esta libre, asi el estante conserva la izquierda.
    private var meetingSide: BallSide? {
        guard imminentMeeting != nil, !expanded, tour == nil, ringingCall == nil else { return nil }
        return [BallSide.right, .left].first { activityBall($0) == nil }
    }

    private func activityBall(_ side: BallSide) -> BallItem? {
        guard settings.activities, !expanded, tour == nil, ringingCall == nil else { return nil }
        let now = places
        // Durante una llamada, lo que estaba en la isla pasa a la derecha y lo de la derecha, a la izquierda.
        if activeCall != nil { return item(side == .right ? now.island : now.right) }
        // El cambio de salida va a la izquierda por unos segundos, junto a un asistente.
        if side == .left, assistantTurn != nil, let output = output { return .output(symbol: output) }
        let kind = side == .right ? now.right : now.left
        if kind != .assistant, let item = item(kind) { return item }
        // Con dos asistentes a la vez, el segundo va al primer costado libre: la derecha, o si no la izquierda.
        // Una notificacion ocupa la izquierda un momento y despues vuelve.
        return sideAssistant(side).map { .assistant($0, icon: settings.icon($0.kind), showsWaiting: settings.assistantWaiting) }
    }

    private func item(_ kind: ActivityKind?) -> BallItem? {
        switch kind {
        case .music: return settings.musicActivity ? .music : nil
        case .timer: return timer.map(BallItem.timer)
        case .assistant: return assistantTurn.map { .assistant($0, icon: settings.icon($0.kind), showsWaiting: settings.assistantWaiting) }
        case nil: return nil
        }
    }

    /// Costado donde va el segundo asistente, si hay alguno libre.
    private var freeSideForOther: BallSide? {
        let now = places
        func taken(_ kind: ActivityKind?) -> Bool {
            switch kind {
            case .music: return settings.musicActivity
            case .timer: return timer != nil
            case .assistant: return assistantTurn != nil
            case nil: return false
            }
        }
        if !taken(now.right) { return .right }
        if !taken(now.left), output == nil || assistantTurn == nil { return .left }
        return nil
    }

    /// Cuanto crece la isla por tener el mouse encima.
    var scale: CGFloat {
        hovering && !expanded && ringingCall == nil && (main != nil || hud != nil || activeCall != nil) ? IslandLayout.hoverScale : 1
    }

    /// Mientras suena un temporizador o una llamada, la vibracion se repite hasta descartarlo o contestar.
    func ring(_ on: Bool) {
        guard on != (ringing != nil) else { return }
        ringing?.invalidate()
        ringing = !on ? nil : Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            // Quien la enciende ya miro los ajustes de vibracion.
            self?.haptic()
        }
        ringing?.fire()
    }

    /// Detiene el sonido del temporizador. Si no encuentra el aviso de Reloj, abre Reloj.
    var silenceClock: () -> Void = {
        DispatchQueue.global(qos: .userInitiated).async {
            if !ClockTimers.silence() { DispatchQueue.main.async { ClockTimers.openClock() } }
        }
    }

    func openBallApp(_ side: BallSide) {
        guard let item = ball(side) else { return }
        // El temporizador que suena se silencia con un clic, este o no encendido abrir la app.
        if case .timer(let timer) = item, timer.isRinging {
            silenceClock()
            return haptic()
        }
        if case .notice(let notice) = item { return tap(notice) }
        if case .shelf = item {
            showShelf()
            return haptic()
        }
        if case .meeting = item {
            showMeeting()
            return haptic()
        }
        if case .assistant(let turn, _, let showsWaiting) = item, turn.waiting, showsWaiting { return showQuestion() }
        guard settings.activityOpensApp else { return }
        switch item {
        case .notice, .shelf, .meeting: return
        case .assistant(let turn, _, _):
            guard let app = turn.app else { return }
            AppLauncher.open(app)
        case .timer: ClockTimers.openClock()
        case .music: media.openPlayer()
        case .output: return
        }
        haptic()
    }

    private func tap(_ notice: Notice) {
        // Sin texto no hay nada que mostrar.
        guard settings.noticeTap == .preview, notice.hasText else {
            haptic()
            return notices.open(notice)
        }
        hovering = false
        hoveredBall = nil
        page = .notice
        expanded = true
        notices.dismiss()
        haptic()
    }

    /// Con el ajuste encendido, la notificacion abre la isla con su mensaje en cuanto se lee el texto.
    /// Una que llega con la vista previa ya abierta la reemplaza.
    func autoPreview(_ notice: Notice?) {
        guard let notice = notice, notice.hasText, notice.id != previewed, settings.notices, settings.noticeAutoPreview,
              !hidden, !locked, tour == nil, !inFront(notice.app) else { return }
        let previewing = expanded && page == .notice && previewWork != nil
        guard !expanded || previewing else { return }
        previewed = notice.id
        hovering = false
        hoveredBall = nil
        page = .notice
        expanded = true
        notices.dismiss()
        closePreview(after: settings.noticeSeconds)
    }

    /// Abierta sola: la cierra su tiempo y no el mouse que pasa lejos.
    var autoPreviewing: Bool { previewWork != nil }

    /// Se cierra pasado ese tiempo, salvo con el mouse encima o una respuesta a medio escribir.
    private func closePreview(after seconds: Double) {
        previewWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.expanded, self.page == .notice else {
                self.previewWork = nil
                return
            }
            if self.pointerInside || self.replying { return self.closePreview(after: 0.5) }
            self.close()
        }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Desde la vista previa.
    /// Lo que se escribe para responder la notificacion abierta.
    let reply = ReplyDraft()

    /// Mientras se escribe una respuesta la isla no se cierra sola.
    var replying: Bool { expanded && visiblePage == .notice && (!reply.isEmpty || reply.status == .sending) }

    func sendReply() {
        guard let notice = notices.last, notice.canReply, !reply.isEmpty, reply.status != .sending else { return }
        reply.status = .sending
        MessageReply.send(reply.text, to: notice.title) { [weak self] sent in
            guard let self = self else { return }
            if sent {
                self.reply.clear()
                self.close()
                self.haptic()
            } else {
                self.reply.status = .failed
            }
        }
    }

    func openNotice() {
        guard let notice = notices.last else { return }
        close()
        notices.open(notice)
    }

    /// Con un asistente en la isla, el cambio de salida va al costado en lugar del aviso.
    func showOutput(_ symbol: String, for seconds: Double) -> Bool {
        guard assistantTurn != nil, settings.activities, settings.outputActivity, !expanded, allows(.accessories) else { return false }
        output = symbol
        // Lo que hubiera era del dispositivo anterior.
        if hud?.listening != nil || hud?.title == "Volumen" { hud = nil }
        outputWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.output = nil }
        outputWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        return true
    }

    /// Asistente que espera una respuesta, mostrado en la isla o al costado.
    var asking: AssistantTurn? {
        guard let turn = assistantTurn, turn.waiting, settings.assistantWaiting else { return nil }
        return turn
    }

    /// Un clic en la isla: si el asistente pregunta, se ve la pregunta.
    func click() {
        // Mientras suena, la isla tiene sus propios botones.
        if !expanded, ringingCall != nil { return }
        if !expanded, activeCall == nil, main == .assistant, asking != nil { return showQuestion() }
        if !expanded, activeCall == nil, mainTimer?.isRinging == true {
            silenceClock()
            return haptic()
        }
        open()
    }

    // MARK: Estante

    /// Hay archivos para mostrar. Con la Mac bloqueada no se ven.
    private var showsShelf: Bool { settings.shelf && !locked && !shelf.isEmpty }

    /// Se pueden soltar archivos en la isla.
    var acceptsFiles: Bool { settings.shelf && !hidden && !locked && ringingCall == nil }

    private func showShelf() {
        hovering = false
        hoveredBall = nil
        page = .shelf
        expanded = true
    }

    /// Un arrastre de archivos llego cerca. Una respuesta a medio escribir no se pierde.
    func openForDrop() {
        guard acceptsFiles, !replying, !(expanded && visiblePage == .shelf) else { return }
        // Deja de ser una vista previa que se cierra sola.
        previewWork?.cancel()
        previewWork = nil
        showShelf()
        haptic()
    }

    /// Algo retiene la isla abierta: un arrastre desde ella, un menu.
    var held: Bool { !holds.isEmpty }

    func hold(_ reason: HoldReason, _ on: Bool) {
        if on { holds.insert(reason) } else if holds.contains(reason) { holds.remove(reason) }
    }

    func previewFile(_ id: UUID) {
        guard let url = shelf.file(id) else { return }
        let files = shelf.files
        ShelfPreview.shared.toggle(files, at: files.firstIndex(of: url) ?? 0)
    }

    func openFile(_ id: UUID) {
        guard let url = shelf.file(id) else { return }
        close()
        NSWorkspace.shared.open(url)
    }

    func revealFile(_ id: UUID) {
        guard let url = shelf.file(id) else { return }
        close()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Quita del estante. Una transcripcion se borra, asi que antes pregunta.
    func removeFiles(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        if ids.contains(where: shelf.isTranscript) { removing = ids } else { shelf.discard(ids) }
        haptic()
    }

    func confirmRemoval(_ yes: Bool) {
        let ids = removing
        removing = []
        if yes { shelf.discard(ids) }
        haptic()
    }

    func exportTranscript(_ id: UUID) {
        guard let url = shelf.file(id) else { return }
        close()
        TranscriptExport.save(url)
    }

    func sendToNotes(_ id: UUID) {
        guard let url = shelf.file(id) else { return }
        close()
        TranscriptExport.sendToNotes(url) { [weak self] in self?.show(HUD(symbol: "note.text", detail: "En Notas"), in: .overlays, for: 3) }
    }

    func shareFiles(_ files: [URL]) { strip.view?.share(files) }

    // MARK: Proxima reunion

    /// Las citas son privadas: con la Mac bloqueada no se ven.
    private var showsMeetings: Bool { settings.meetings && !locked }

    /// La que avisa al costado.
    private var imminentMeeting: Meeting? { showsMeetings ? meetings.imminent : nil }

    /// La que se ve en la isla abierta: la misma que avisa, si hay una.
    var nextMeeting: Meeting? { showsMeetings ? meetings.imminent ?? meetings.current : nil }

    /// Abre el enlace con la app que le toca. Las pruebas lo cambian.
    var openLink: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var openCalendar: () -> Void = { AppLauncher.open("com.apple.iCal") }

    private func showMeeting() {
        hovering = false
        hoveredBall = nil
        page = .meeting
        expanded = true
    }

    /// El boton de la pagina.
    func enterMeeting() {
        guard let meeting = nextMeeting else { return }
        close()
        if let link = meeting.link {
            meetings.join(meeting.id)
            openLink(link.url)
        } else {
            openCalendar()
        }
        haptic()
    }

    // MARK: Llamadas

    func acceptCall() {
        calls.accept()
        haptic()
    }

    func declineCall() {
        calls.decline()
        haptic()
    }

    func openCall() {
        close()
        calls.open()
    }

    func hangUp() {
        calls.hangUp()
        haptic()
    }

    func toggleMute() {
        calls.toggleMute()
        haptic()
    }

    /// Los botones de la llamada en la isla abierta.
    var callButtons: [CallPanelButton] {
        var buttons = CallPanelButton.list(calls.reading, muted: calls.muted, camera: settings.callCamera, share: settings.callShare)
        if settings.callTranscribe {
            let place = buttons.firstIndex { if case .open = $0 { return true } else { return false } } ?? buttons.count
            buttons.insert(.transcribe(transcriber.isRunning), at: place)
        }
        return buttons
    }

    /// Lo que cuenta la pagina de la llamada sobre la transcripcion.
    var transcriptState: Transcriber.State { settings.callTranscribe ? transcriber.state : .off }

    /// Donde esta la marca de transcribir en la isla cerrada, desde su borde izquierdo. Un clic ahi la detiene.
    var transcriptMark: ClosedRange<CGFloat>? {
        guard state == .call, transcriptState == .running else { return nil }
        let icon = ((hasNotch ? 9 : 11) + 20) * unit
        return icon + 1...icon + (TranscriptLook.mark + 9) * unit
    }

    func stopTranscript() {
        transcriber.stop()
        haptic()
    }

    func press(_ button: CallPanelButton) {
        switch button {
        case .mute: toggleMute()
        case .camera:
            calls.toggleCamera()
            haptic()
        case .share(let on):
            // Se elige que compartir en la app, asi que la isla se aparta.
            if !on { close() }
            calls.toggleShare()
            haptic()
        case .transcribe:
            transcriber.press()
            haptic()
        case .open: openCall()
        case .hangUp: hangUp()
        }
    }

    func showQuestion() {
        hovering = false
        hoveredBall = nil
        page = .question
        expanded = true
        haptic()
    }

    /// Desde la pregunta: lleva a la app donde espera el asistente.
    func answerInApp() {
        let app = asking?.app ?? assistantTurn?.app
        close()
        if let app = app { AppLauncher.open(app) }
    }

    func open() {
        guard !expanded, ringingCall == nil else { return }
        hovering = false
        hoveredBall = nil
        // Sin musica, la isla abre en el clima. Durante una llamada, en la llamada.
        // Con archivos en el estante abre ahi: es lo que se vino a buscar.
        page = activeCall != nil ? .call : imminentMeeting != nil ? .meeting : showsShelf ? .shelf : settings.weather && (media.track == nil || !settings.mediaPlayer) ? .weather : .music
        if page == .weather { weather.refreshIfOld() }
        if settings.meetings { meetings.refreshIfOld() }
        expanded = true
        haptic()
        learned(.open)
    }

    func startTour() {
        tourWork?.cancel()
        expanded = false
        tour = Tour(pages: settings.weather && settings.mediaPlayer)
    }

    func endTour() {
        tourWork?.cancel()
        tour = nil
    }

    private func learned(_ gesture: Tour.Gesture) {
        guard var next = tour, !next.isDone else { return }
        next.did(gesture)
        tour = next
        guard next.isDone else { return }
        let work = DispatchWorkItem { [weak self] in self?.tour = nil }
        tourWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func close() {
        previewWork?.cancel()
        previewWork = nil
        if reply.status != .sending { reply.clear() }
        if !removing.isEmpty { removing = [] }
        // Un pedido sin contestar no queda esperando.
        switch transcriber.state {
        case .reminding, .needsModel, .failed: transcriber.cancel()
        default: break
        }
        expanded = false
    }

    /// Gesto de dos dedos sobre la isla.
    func perform(_ action: SwipeAction) {
        switch action {
        case .down: open()
        case .up: close()
        case .left, .right:
            if expanded { return flipPage(forward: action == .left) }
            // En el recorrido el gesto cuenta aunque no haya nada que mover.
            if canMove { move(toward: action == .left ? .left : .right) } else if tour != nil { haptic() }
            learned(.move)
        }
    }

    /// Rueda de un mouse sobre la isla. Abierta, cualquier giro pasa de pagina, porque la rueda
    /// casi siempre es vertical; cerrada, hacia abajo abre y a los lados mueve la actividad.
    func wheel(_ action: SwipeAction) {
        if expanded { return flipPage(forward: action == .down || action == .left) }
        perform(action)
    }

    /// Paginas por las que se pasa al deslizar. El estante solo cuenta con archivos, o si ya esta a la vista.
    private var pages: [IslandPage] {
        var pages: [IslandPage] = []
        // Sin clima, la musica se ve aunque el reproductor este apagado.
        if settings.mediaPlayer || !settings.weather { pages.append(.music) }
        if settings.weather { pages.append(.weather) }
        if showsShelf || visiblePage == .shelf { pages.append(.shelf) }
        if nextMeeting != nil { pages.append(.meeting) }
        return pages
    }

    /// Con la isla abierta, deslizar pasa a la pagina de al lado. Despues de la ultima vuelve a la primera.
    private func flipPage(forward: Bool) {
        let pages = self.pages
        guard pages.count > 1 else { return }
        let index = pages.firstIndex(of: visiblePage).map { ($0 + (forward ? 1 : pages.count - 1)) % pages.count }
        page = pages[index ?? 0]
        if page == .weather { weather.refreshIfOld() }
        haptic()
        learned(.page)
    }

    /// Con el clima apagado queda la musica, aunque la isla este abierta en el clima.
    var visiblePage: IslandPage {
        if page == .notice { return notices.last != nil && !locked ? .notice : .music }
        if page == .question { return asking != nil && !locked ? .question : .music }
        if page == .call { return activeCall != nil ? .call : .music }
        if page == .meeting { return nextMeeting != nil ? .meeting : .music }
        if page == .shelf { return settings.shelf && !locked ? .shelf : .music }
        return settings.weather ? page : .music
    }

    func allows(_ group: NoticeGroup) -> Bool {
        guard focused else { return true }
        switch group {
        case .battery: return settings.focusAllowsBattery
        case .accessories: return settings.focusAllowsAccessories
        case .overlays: return settings.focusAllowsOverlays
        case .focus: return true
        }
    }

    func show(_ newHUD: HUD, in group: NoticeGroup, for seconds: Double) {
        guard allows(group) else { return }
        Log.app.notice("hud \(newHUD.symbol ?? newHUD.title, privacy: .public)")
        hud = newHUD
        hudWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hud = nil }
        hudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func haptic() {
        guard settings.hapticFeedback else { return }
        settings.hapticStrength.play()
    }
}

extension HapticStrength {
    func play() {
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch self {
        case .soft: pattern = .alignment
        case .medium: pattern = .generic
        case .hard: pattern = .levelChange
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
