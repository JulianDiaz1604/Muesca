import SwiftUI

/// Lo que se muestra al costado de la isla.
enum BallItem: Equatable {
    case timer(ClockTimer)
    /// La musica, cuando un asistente ocupa la isla.
    case music
    /// Recien se cambio la salida de sonido.
    case output(symbol: String)
    /// Llego una notificacion.
    case notice(Notice)
    /// El asistente, cuando la musica ocupa la isla.
    case assistant(AssistantTurn, icon: AssistantIconStyle?, showsWaiting: Bool)
    /// Hay archivos en el estante.
    case shelf(count: Int)
    /// Una cita esta por empezar. Cero minutos es ahora.
    case meeting(minutes: Int, video: Bool)

    /// El temporizador y las notificaciones van en un circulo; el resto, en una capsula.
    /// Agent and notification icons grow in the capsule; music and timers keep their size.
    var isBoosted: Bool {
        switch self {
        case .notice, .assistant, .shelf: return true
        default: return false
        }
    }

    var width: CGFloat {
        switch self {
        case .timer, .notice: return BallLayout.size
        case .music, .output, .assistant, .shelf: return 43
        case .meeting: return 72
        }
    }
}

enum BallSide {
    case left, right
    var sign: CGFloat { self == .right ? 1 : -1 }
}

/// Medidas del circulo que acompana a la isla.
enum BallLayout {
    static let size: CGFloat = 34
    static let gap: CGFloat = 7.5
    /// Cuanto se estira la isla hacia el circulo con el mouse sobre el, y desde que punto.
    static let lean: CGFloat = 1.0125

    static func leanAnchor(_ side: BallSide?) -> UnitPoint { UnitPoint(x: side == .left ? 0.865 : 0.135, y: 0) }

    /// Centro, desde la esquina de la isla de ese lado.
    static func center(notchHeight: CGFloat, width: CGFloat = size, gap: CGFloat = gap) -> CGPoint {
        CGPoint(x: gap + width / 2, y: notchHeight - size / 2)
    }
}

/// El circulo negro se despega de la isla como una gota, y vuelve a entrar al irse.
struct Drop: View, Animatable {
    /// De 0 (dentro de la isla) a 1 (en su lugar). El rebote puede pasarse un poco.
    var progress: CGFloat
    var width: CGFloat = BallLayout.size
    let height: CGFloat
    var side = BallSide.right
    var gap = BallLayout.gap
    /// La isla es una capsula: su borde es redondo.
    var round = false

    private static let inset: CGFloat = 60

    /// Donde va el centro mientras sale, desde el borde de la isla.
    static func center(_ end: CGFloat, _ progress: CGFloat, width: CGFloat) -> CGFloat {
        let start = -width / 2 - 4
        return start + (end - start) * progress
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, width) }
        set { progress = newValue.first; width = newValue.second }
    }

    var body: some View {
        let center = BallLayout.center(notchHeight: height, width: width, gap: gap)
        let total = Self.inset + center.x + width / 2 + 20
        Canvas { context, _ in
            let x = Self.inset + Self.center(center.x, progress, width: width)
            let frame = CGRect(x: x - width / 2, y: center.y - BallLayout.size / 2, width: width, height: BallLayout.size)
            let ball = Path(roundedRect: frame, cornerRadius: BallLayout.size / 2, style: width > BallLayout.size ? .continuous : .circular)
            guard progress < 0.97 else { return context.fill(ball, with: .color(.black)) }
            // Adentro de la isla no se ve.
            guard progress > 0.01 else { return }
            // Al desenfocar y recortar por transparencia, dos formas cercanas se unen.
            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
            context.addFilter(.blur(radius: 5))
            context.drawLayer { layer in
                layer.fill(ball, with: .color(.black))
                // El borde de la isla; el resto lo tapa la isla misma.
                let edge = CGRect(x: 0, y: round ? 1 : 6, width: Self.inset, height: height - (round ? 2 : 8))
                layer.fill(round ? Path(roundedRect: edge, cornerRadius: edge.height / 2) : Path(edge), with: .color(.black))
            }
        }
        .frame(width: total, height: height + 20)
        // Del otro lado es lo mismo, en espejo sobre el borde de la isla.
        .scaleEffect(x: side.sign, anchor: UnitPoint(x: Self.inset / total, y: 0))
        .offset(x: -Self.inset)
    }
}

private struct BallContent: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .blur(radius: max(0, 8 * (1 - progress)))
            .opacity(min(1, max(0, progress * 2 - 1)))
    }
}

/// Una actividad al costado de la isla. Va pegada a la esquina de arriba de ese lado.
struct ActivityBall: View {
    let item: BallItem?
    var side = BallSide.right
    let notchHeight: CGFloat
    var gap = BallLayout.gap
    var round = false
    var artwork: NSImage?
    /// Momento fijo para las imagenes; sin el, el anillo avanza solo.
    var now: Date?
    /// Los audifonos del cambio de salida giran en 3D, como en el aviso de conexion.
    var headphones3D = false
    /// Al irse se sigue viendo lo ultimo que mostraba.
    @StateObject private var last = LastItem()

    private var shown: Bool { item != nil }

    /// Modelo que gira en el costado, o nulo para el icono plano.
    static func spinning(_ symbol: String, headphones3D: Bool) -> HeadphoneModel? {
        headphones3D ? HeadphoneModel(symbol: symbol) : nil
    }

    var body: some View {
        let current = item ?? last.item
        let center = BallLayout.center(notchHeight: notchHeight, width: current.width, gap: gap)
        let progress: CGFloat = shown ? 1 : 0
        ZStack(alignment: .topLeading) {
            Drop(progress: progress, width: current.width, height: notchHeight, side: side, gap: gap, round: round)
            // Esta siempre, para que entre junto con el circulo en lugar de aparecer ya en su lugar.
            content(current)
                // The ball is already scaled as a whole: its icons must not shrink twice.
                .environment(\.islandUnit, 1)
                .environment(\.islandIconUnit, 1)
                .scaleEffect(round && current.isBoosted ? PillLayout.iconBoost : 1)
                .frame(width: current.width, height: BallLayout.size)
                .offset(x: side.sign * Drop.center(center.x, progress, width: current.width) - current.width / 2,
                        y: center.y - BallLayout.size / 2)
                .modifier(BallContent(progress: progress))
                .accessibilityHidden(!shown)
        }
        .frame(width: 0, height: 0, alignment: .topLeading)
        .animation(.spring(response: 0.42, dampingFraction: shown ? 0.72 : 1), value: shown)
        .animation(IslandView.notice, value: current.width)
        .onChange(of: item, initial: true) { _, new in if let new = new { last.item = new } }
    }

    @ViewBuilder
    private func content(_ item: BallItem) -> some View {
        switch item {
        case .timer(let timer): TimerRing(timer: timer, now: now, running: shown)
        case .music: Artwork(image: artwork, size: 22)
        case .shelf(let count): ShelfCount(count: count)
        case .meeting(let minutes, let video): MeetingCountdown(minutes: minutes, video: video)
        case .notice(let notice):
            NoticeIcon(notice: notice, size: 24)
                .accessibilityLabel("Notificación de \(AppIcon.name(notice.app))")
        case .output(let symbol):
            if let model = Self.spinning(symbol, headphones3D: headphones3D) {
                SpinningHeadphones(model: model, size: 26)
            } else {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
            }
        case .assistant(let turn, let icon, let showsWaiting):
            // Al costado: el icono mientras trabaja, una pregunta si espera y la marca al terminar.
            if turn.isDone {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(AssistantView.green)
                    .accessibilityLabel("El asistente terminó")
            } else if turn.waiting && showsWaiting && turn.kind == .grok {
                GrokQuestion(active: now == nil, size: 19)
                    .accessibilityLabel("El asistente espera tu respuesta")
            } else if turn.waiting && showsWaiting {
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(AssistantIcon.coral)
                    .symbolEffect(.pulse, options: .repeating, isActive: now == nil)
                    .accessibilityLabel("El asistente espera tu respuesta")
            } else {
                AssistantIcon(style: icon, mood: now != nil ? .still : .working)
                    .accessibilityLabel("Asistente")
            }
        }
    }
}

private final class LastItem: ObservableObject {
    @Published var item = BallItem.timer(ClockTimer(id: "", duration: 1, state: .paused(remaining: 1)))
}

/// Temporizador dentro de la isla: el anillo a la izquierda y lo que falta a la derecha.
struct TimerCompact: View {
    let timer: ClockTimer
    var now: Date?

    var body: some View {
        HStack {
            TimerRing(timer: timer, now: now).frame(width: 22, height: 22)
            Spacer()
            if let now = now { label(now) } else { TimelineView(.periodic(from: .now, by: 1)) { label($0.date) } }
        }
    }

    private func label(_ date: Date) -> some View {
        Text(timer.isRinging ? "0:00" : ClockTimer.text(timer.remaining(at: date)))
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(timer.isRinging ? Color(red: 1, green: 0.26, blue: 0.23) : Color(red: 1, green: 0.62, blue: 0.04))
    }
}

/// Anillo naranja que baja, con una aguja. Al terminar late en rojo.
struct TimerRing: View {
    let timer: ClockTimer
    var now: Date?
    var running = true

    private static let orange = Color(red: 1, green: 0.62, blue: 0.04)
    private static let red = Color(red: 1, green: 0.26, blue: 0.23)

    var body: some View {
        if let now = now {
            ring(now)
        } else {
            TimelineView(.animation(minimumInterval: interval, paused: !moves)) { ring($0.date) }
        }
    }

    private var moves: Bool {
        guard running else { return false }
        if case .paused = timer.state { return false }
        return true
    }

    /// Los largos avanzan menos por segundo y se dibujan menos seguido.
    private var interval: TimeInterval { timer.isRinging ? 1 / 30 : min(1, max(1 / 30, timer.duration / 1200)) }

    private func ring(_ date: Date) -> some View {
        let fraction = timer.fraction(at: date)
        let style = StrokeStyle(lineWidth: 2.5, lineCap: .round)
        return ZStack {
            if case .rang(let start) = timer.state {
                let phase = date.timeIntervalSince(start) / 1.6 * 2 * .pi
                Circle().stroke(Self.red, style: style).opacity(0.78 - 0.22 * cos(phase))
            } else {
                Circle().stroke(Self.orange.opacity(0.32), style: style)
                Circle().trim(from: 0, to: fraction).stroke(Self.orange, style: style).rotationEffect(.degrees(-90))
                Capsule().fill(Self.orange).frame(width: 2.5, height: 6.5).offset(y: -3.5)
                    .rotationEffect(.degrees(360 * fraction))
            }
        }
        .frame(width: 18.5, height: 18.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(timer.isRinging ? "Temporizador terminado" : "Temporizador")
    }
}
