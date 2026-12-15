import SwiftUI

/// Dibujo animado de un asistente: trabaja, espera una respuesta o ya termino.
struct AssistantIcon: View {
    enum Mood { case working, waiting, still }

    static let coral = Color(red: 0.85, green: 0.47, blue: 0.34)
    /// Nulo para Codex.
    let style: AssistantIconStyle?
    var mood = Mood.still
    @Environment(\.islandIconUnit) private var unit

    /// Lado de un pixel, en medios puntos para que no se vea desparejo.
    private func pixel(_ side: CGFloat) -> CGFloat { (side * unit * 2).rounded() / 2 }

    var body: some View {
        switch style {
        case .critter: frames(every: mood == .waiting ? 0.3 : 0.14) { pixels(Self.critter(frame: $0, mood: mood), side: pixel(1.5)) }
        case .robot: frames(every: 0.2) { pixels(Self.robot(frame: $0, mood: mood), side: pixel(2)) }
        case .burst: frames(every: 1 / 20) { burst(time: Double($0) / 20) }
        case .dots: frames(every: 1 / 20) { dots(time: Double($0) / 20) }
        case .grok: frames(every: 1 / 20) { grok(time: Double($0) / 20) }
        case nil: Image(systemName: "terminal.fill").font(.system(size: 17 * unit)).frame(width: 24 * unit, alignment: .leading)
        }
    }

    private func frames<Content: View>(every interval: TimeInterval, @ViewBuilder _ content: @escaping (Int) -> Content) -> some View {
        TimelineView(.animation(minimumInterval: interval, paused: mood == .still)) { context in
            // Quieto, siempre el mismo cuadro.
            content(mood == .still ? 0 : Int(context.date.timeIntervalSinceReferenceDate / interval))
        }
    }

    /// Cuatro patas que caminan mientras trabaja. Si espera, levanta un brazo.
    static func critter(frame: Int, mood: Mood) -> [String] {
        let blink = mood != .still && frame % 24 == 0
        let eyes = blink ? "..############.." : "..##.######.##.."
        let up = mood == .waiting && frame % 2 == 0
        let step = mood == .working ? frame % 2 : -1
        return ["..############..",
                up ? "..##############" : "..############..",
                up ? eyes.dropLast(2) + "##" : eyes,
                eyes,
                up ? "##############.." : "################",
                up ? "##############.." : "################",
                "..############..",
                "..############..",
                "...#.#....#.#...",
                step == 0 ? "...#......#....." : step == 1 ? ".....#......#..." : "...#.#....#.#..."]
    }

    /// Cabeza de robot con una antena que titila.
    static func robot(frame: Int, mood: Mood) -> [String] {
        let blink = mood != .still && frame % 16 == 0
        let eyes = blink ? ".##########." : ".##.####.##."
        return [mood == .still || frame % 2 == 0 ? ".....##....." : "............",
                "..########..", ".##########.", eyes, eyes, ".##########.", "..###..###.."]
    }

    private func pixels(_ rows: [String], side: CGFloat) -> some View {
        Canvas { context, _ in
            var path = Path()
            for (y, row) in rows.enumerated() {
                for (x, pixel) in row.enumerated() where pixel == "#" {
                    path.addRect(CGRect(x: CGFloat(x) * side, y: CGFloat(y) * side, width: side, height: side))
                }
            }
            context.fill(path, with: .color(Self.coral), style: FillStyle(antialiased: false))
        }
        .frame(width: CGFloat(rows.first?.count ?? 0) * side, height: CGFloat(rows.count) * side)
    }

    /// Direccion en grados, largo y grosor de cada rayo. Son desparejos, como hechos a mano.
    private static let rays: [(angle: Double, length: Double, width: Double)] = [
        (-97, 1, 2.5), (-66, 0.88, 1.9), (-35, 0.94, 2.4), (3, 0.92, 1.6), (27, 0.9, 1.9), (53, 0.88, 1.4),
        (73, 0.92, 2.1), (110, 0.9, 1.9), (143, 0.88, 1.6), (167, 0.94, 1.8), (197, 0.98, 1.5), (229, 0.93, 2.2)
    ]

    /// Cuanto se inclina el destello, en grados. Va y vuelve cada segundo y medio.
    static func tilt(at time: Double) -> Double { 9 * sin(time * 2 * .pi / 1.5) }

    /// Cuanto se estira un rayo, de 0 a 1. Salta uno por vez, lejos del anterior.
    static func stretch(ray: Int, at time: Double) -> Double {
        let turn = time / 0.75
        guard Int(turn.rounded(.down)) * 5 % 12 == ray else { return 0 }
        return max(0, sin((turn - turn.rounded(.down)) * 2 * .pi))
    }

    /// Rayos que se hamacan, y de a uno se estiran.
    private func burst(time: Double) -> some View {
        Canvas { context, size in
            let working = mood == .working
            let radius = size.width / 2
            context.translateBy(x: radius, y: radius)
            for (index, ray) in Self.rays.enumerated() {
                let end = radius * ray.length * (working ? 0.86 + 0.16 * Self.stretch(ray: index, at: time) : 0.92)
                let half = ray.width * unit / 2
                // Cada rayo se ensancha hacia afuera.
                var path = Path()
                path.move(to: CGPoint(x: 0, y: -0.5))
                path.addLine(to: CGPoint(x: end - half, y: -half))
                path.addQuadCurve(to: CGPoint(x: end - half, y: half), control: CGPoint(x: end + half, y: 0))
                path.addLine(to: CGPoint(x: 0, y: 0.5))
                path.closeSubpath()
                let angle = (ray.angle + (working ? Self.tilt(at: time) : 0)) * .pi / 180
                context.fill(path.applying(CGAffineTransform(rotationAngle: angle)), with: .color(Self.coral))
            }
        }
        .frame(width: 22 * unit, height: 22 * unit)
    }

    /// Seis direcciones, en grados y en el orden en que salen. Cada vuelta dura dos segundos.
    private static let directions: [Double] = [30, 150, 90, 210, 330, 270]
    /// Distancia al centro y tamano de un punto a lo largo de su salida, de diez en diez por ciento.
    private static let distances: [Double] = [0, 0.24, 0.52, 0.74, 0.87, 0.97, 1, 0.97, 0.81, 0.5, 0]
    private static let sizes: [Double] = [0, 0.38, 0.66, 0.89, 0.97, 1, 0.97, 0.85, 0.68, 0.45, 0]

    /// Donde esta un punto y cuanto mide, de 0 a 1. Nulo mientras espera su turno.
    static func dot(_ index: Int, at time: Double) -> (distance: Double, size: Double)? {
        let turn = time / 2 - Double(index) / 6
        // Cada punto se ve media vuelta, asi que siempre hay unos tres.
        let life = (turn - turn.rounded(.down)) * 2
        guard life > 0, life < 1 else { return nil }
        let step = Int(life * 10)
        let rest = life * 10 - Double(step)
        func value(_ table: [Double]) -> Double { table[step] + (table[step + 1] - table[step]) * rest }
        return (value(distances), value(sizes))
    }

    /// Puntos que salen del centro, crecen y vuelven, cada uno hacia otro lado.
    private func dots(time: Double) -> some View {
        Canvas { context, size in
            // Quieto, un momento en el que tres forman un triangulo.
            let now = mood == .working ? time : 0.53
            for (index, degrees) in Self.directions.enumerated() {
                guard let dot = Self.dot(index, at: now) else { continue }
                let angle = degrees * .pi / 180
                let side = 4.8 * unit * dot.size
                let x = size.width / 2 + cos(angle) * 7.6 * unit * dot.distance
                let y = size.height / 2 - sin(angle) * 7.6 * unit * dot.distance
                context.fill(Path(ellipseIn: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)), with: .color(Self.coral))
            }
        }
        .frame(width: 22 * unit, height: 22 * unit)
    }
}

/// El icono de Grok Build: un cubo visto desde una esquina, con esa esquina hundida hacia adentro.
/// De las tres caras del hueco, dos se ven claras (aqui, recortadas) y una oscura.
/// Se dibuja en 3D para poder girarlo como al principio de su video.
enum GrokMark {
    struct Point3 {
        var x, y, z: Double
        static func + (a: Point3, b: Point3) -> Point3 { Point3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
        static func - (a: Point3, b: Point3) -> Point3 { Point3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
        static func * (a: Point3, k: Double) -> Point3 { Point3(x: a.x * k, y: a.y * k, z: a.z * k) }
        func dot(_ b: Point3) -> Double { x * b.x + y * b.y + z * b.z }
        func cross(_ b: Point3) -> Point3 { Point3(x: y * b.z - z * b.y, y: z * b.x - x * b.z, z: x * b.y - y * b.x) }
    }

    /// Cuanto esta girado el cubo, en grados, sobre un eje inclinado.
    struct Pose: Equatable {
        var angle: Double = 0
    }

    /// Eje del giro: inclinado, para que el cubo se de vuelta y no solo rote en el plano.
    private static let axis: Point3 = {
        let a = Point3(x: 0.35, y: 1, z: -0.55)
        return a * (1 / a.dot(a).squareRoot())
    }()

    /// Mientras trabaja: quieto un momento, despues una vuelta entera que se pasa un poco y vuelve,
    /// como el cubo que cae y se acomoda en su video. Al terminar la vuelta queda igual que al empezar.
    static func pose(at time: Double, period: Double = 2.2) -> Pose {
        let phase = time / period - (time / period).rounded(.down)
        let spin = 0.55
        guard phase < spin else { return Pose() }
        let t = phase / spin
        // Sale rapido y frena pasandose un poco.
        let back = 1.4
        let eased = 1 + (back + 1) * pow(t - 1, 3) + back * pow(t - 1, 2)
        return Pose(angle: 360 * eased)
    }

    private static func rotate(_ p: Point3, by degrees: Double) -> Point3 {
        let a = degrees * .pi / 180
        let k = axis
        return p * cos(a) + k.cross(p) * sin(a) + k * (k.dot(p) * (1 - cos(a)))
    }

    /// Vista isometrica desde la esquina (1, 1, 1): x a la derecha, y hacia abajo en pantalla.
    private static func project(_ p: Point3) -> CGPoint {
        CGPoint(x: (p.x - p.z) / 2.0.squareRoot(), y: -(-p.x + 2 * p.y - p.z) / 6.0.squareRoot())
    }

    private static let view = Point3(x: 1, y: 1, z: 1) * (1 / 3.0.squareRoot())

    /// Lo que mide el hexagono de punta a punta, en el cubo de lado 2.
    private static let height = 8 / 6.0.squareRoot()

    private struct Face {
        let points: [Point3]
        /// Se recorta: es una de las dos caras claras del hueco.
        let cut: Bool
        /// Bordes que se marcan con el color del cubo, para separar el recorte de las aristas.
        let edges: [(Int, Int)]
    }

    /// El cubo con la esquina (1, 1, 1) hundida hasta su reflejo en el plano de sus tres vecinas.
    private static let faces: [Face] = {
        let a = Point3(x: -1, y: 1, z: 1), b = Point3(x: 1, y: 1, z: -1), c = Point3(x: 1, y: -1, z: 1)
        let g = Point3(x: -1, y: -1, z: -1) * (1.0 / 3)
        func p(_ x: Double, _ y: Double, _ z: Double) -> Point3 { Point3(x: x, y: y, z: z) }
        return [
            // Las tres caras que tocan la esquina hundida quedan en triangulo.
            Face(points: [p(-1, 1, -1), a, b], cut: false, edges: []),
            Face(points: [b, c, p(1, -1, -1)], cut: false, edges: []),
            Face(points: [a, p(-1, -1, 1), c], cut: false, edges: []),
            // Las otras tres, enteras.
            Face(points: [p(-1, -1, -1), p(-1, -1, 1), p(-1, 1, 1), p(-1, 1, -1)], cut: false, edges: []),
            Face(points: [p(-1, -1, -1), p(1, -1, -1), p(1, -1, 1), p(-1, -1, 1)], cut: false, edges: []),
            Face(points: [p(-1, -1, -1), p(-1, 1, -1), p(1, 1, -1), p(1, -1, -1)], cut: false, edges: []),
            // El hueco: arriba y a la derecha claras, a la izquierda oscura.
            Face(points: [a, g, b], cut: true, edges: [(0, 1), (2, 0)]),
            Face(points: [b, g, c], cut: true, edges: [(1, 2), (2, 0)]),
            Face(points: [c, g, a], cut: false, edges: []),
        ]
    }()

    static func draw(_ pose: Pose, in context: inout GraphicsContext, rect: CGRect, color: Color) {
        let scale = rect.height / height
        let center = CGPoint(x: rect.midX, y: rect.midY)
        func place(_ p: Point3) -> CGPoint {
            let q = project(p)
            return CGPoint(x: center.x + q.x * scale, y: center.y + q.y * scale)
        }
        let corners = [-1.0, 1].flatMap { x in [-1.0, 1].flatMap { y in [-1.0, 1].map { z in rotate(Point3(x: x, y: y, z: z), by: pose.angle) } } }
        context.clip(to: rounded(hull(corners.map(place)), radius: rect.height * 0.07))
        let gap = rect.height * 0.05

        // De atras hacia adelante; solo las caras que miran a la camara.
        let visible = faces.map { face -> (Face, [Point3], Double)? in
            let points = face.points.map { rotate($0, by: pose.angle) }
            let normal = (points[1] - points[0]).cross(points[2] - points[0])
            guard normal.dot(view) > 1e-6 else { return nil }
            let depth = points.reduce(0) { $0 + $1.dot(view) } / Double(points.count)
            return (face, points, depth)
        }.compactMap { $0 }.sorted { $0.2 < $1.2 }

        for (face, points, _) in visible {
            let screen = points.map(place)
            var shape = Path()
            shape.addLines(screen)
            shape.closeSubpath()
            if face.cut {
                context.blendMode = .destinationOut
                context.fill(shape, with: .color(.black))
                context.blendMode = .normal
                var edges = Path()
                for (from, to) in face.edges {
                    edges.move(to: screen[from])
                    edges.addLine(to: screen[to])
                }
                context.stroke(edges, with: .color(color), style: StrokeStyle(lineWidth: gap * 2, lineCap: .round))
            } else {
                // Un poco mas grande, para que no queden rendijas entre caras vecinas.
                context.fill(shape, with: .color(color))
                context.stroke(shape, with: .color(color), lineWidth: 0.6)
            }
        }
    }

    /// Hexagono quieto, para el icono de la pregunta.
    static func hexagon(in rect: CGRect) -> Path {
        let scale = rect.height / height
        let points = [Point3(x: -1, y: 1, z: -1), Point3(x: 1, y: 1, z: -1), Point3(x: 1, y: -1, z: -1),
                      Point3(x: 1, y: -1, z: 1), Point3(x: -1, y: -1, z: 1), Point3(x: -1, y: 1, z: 1)].map {
            let q = project($0)
            return CGPoint(x: rect.midX + q.x * scale, y: rect.midY + q.y * scale)
        }
        return rounded(hull(points), radius: rect.height * 0.07)
    }

    /// Envolvente convexa, en orden.
    private static func hull(_ points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for p in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 1e-9 { lower.removeLast() }
            lower.append(p)
        }
        for p in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 1e-9 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }

    private static func rounded(_ points: [CGPoint], radius: CGFloat) -> Path {
        var path = Path()
        let count = points.count
        guard count > 2 else { return path }
        path.move(to: CGPoint(x: (points[0].x + points[count - 1].x) / 2, y: (points[0].y + points[count - 1].y) / 2))
        for index in 0..<count {
            path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % count], radius: radius)
        }
        path.closeSubpath()
        return path
    }
}

extension AssistantIcon {
    /// El cubo de Grok Build, blanco. Mientras trabaja gira como al principio de su video.
    func grok(time: Double) -> some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let rect = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            GrokMark.draw(mood == .working ? GrokMark.pose(at: time) : GrokMark.Pose(), in: &context, rect: rect, color: .white)
        }
        .frame(width: 21 * unit, height: 21 * unit)
        .compositingGroup()
    }
}

/// Grok Build espera una respuesta: el mismo hexagono con un signo de pregunta recortado, que late.
struct GrokQuestion: View {
    var active = true
    var size: CGFloat = 18

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            // Late como respirando, una vez cada segundo y medio.
            let beat = active ? 0.5 - 0.5 * cos(time * 2 * .pi / 1.5) : 0
            Canvas { canvas, area in
                let rect = CGRect(origin: .zero, size: area)
                canvas.fill(GrokMark.hexagon(in: rect), with: .color(.white))
                canvas.blendMode = .destinationOut
                let mark = canvas.resolve(Text("?").font(.system(size: area.height * 0.6, weight: .heavy, design: .rounded)).foregroundStyle(.black))
                canvas.draw(mark, at: CGPoint(x: rect.midX, y: rect.midY + area.height * 0.02))
            }
            .frame(width: size, height: size)
            .compositingGroup()
            .scaleEffect(1 + 0.08 * beat)
            .opacity(1 - 0.25 * beat)
        }
    }
}

/// Estrella que late mientras el asistente trabaja.
private struct Spinner: View {
    let active: Bool
    @Environment(\.islandUnit) private var unit
    private static let frames = ["·", "✢", "✳\u{FE0E}", "✶", "✻", "✽", "✻", "✶", "✳\u{FE0E}", "✢"]

    var body: some View {
        Group {
            if active {
                TimelineView(.periodic(from: .now, by: 0.13)) { context in
                    star(Self.frames[Int(context.date.timeIntervalSinceReferenceDate / 0.13) % Self.frames.count])
                }
            } else {
                star("✶").opacity(0.6)
            }
        }
        .frame(width: 12 * unit, height: 14 * unit)
        .accessibilityHidden(true)
    }

    private func star(_ text: String) -> some View {
        Text(text).font(.system(size: 13 * unit, weight: .medium)).foregroundStyle(AssistantIcon.coral).fixedSize()
    }
}

/// Asistente en la isla: su icono, y los tokens, el tiempo o la marca cuando termina.
struct AssistantView: View {
    static let green = Color(red: 0.45, green: 0.86, blue: 0.52)
    let turn: AssistantTurn
    /// Nulo para Codex.
    let icon: AssistantIconStyle?
    var showsTokens = true
    var showsWaiting = true
    var now: Date?
    @Environment(\.islandUnit) private var unit
    @Environment(\.islandIconUnit) private var iconUnit

    private var waits: Bool { turn.waiting && showsWaiting }

    private var mood: AssistantIcon.Mood {
        if turn.isDone || now != nil { return .still }
        return waits ? .waiting : .working
    }

    private var name: String {
        switch turn.kind {
        case .code: return "Claude Code"
        case .desktop: return "Claude Desktop"
        case .codex: return "Codex"
        case .grok: return "Grok Build"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4 * unit) {
                AssistantIcon(style: icon, mood: mood).accessibilityLabel(name)
                // El destello y los puntos ya se mueven solos.
                if icon == .critter || icon == .robot { Spinner(active: mood == .working).opacity(waits ? 0 : 1) }
            }
            .id("\(turn.kind)\(icon?.rawValue ?? "")")
            .transition(.blurReplace)
            Spacer(minLength: 0)
            ZStack(alignment: .trailing) { trailing }
                .font(.system(size: 14 * unit, weight: .medium, design: .monospaced))
                .fixedSize()
        }
        .padding(.leading, 11 * unit)
        .padding(.trailing, 11.5 * unit)
        .animation(.smooth(duration: 0.35), value: turn.isDone)
        .animation(.smooth(duration: 0.35), value: waits)
    }

    @ViewBuilder
    private var trailing: some View {
        if turn.isDone {
            Image(systemName: "checkmark")
                .font(.system(size: 14 * iconUnit, weight: .bold))
                .foregroundStyle(Self.green)
                .transition(.blurReplace)
                .accessibilityLabel("Terminó")
        } else if waits, turn.kind == .grok {
            GrokQuestion(active: now == nil, size: 18 * iconUnit)
                .transition(.blurReplace)
                .accessibilityLabel("Espera tu respuesta")
        } else if waits {
            Image(systemName: "questionmark.bubble.fill")
                .font(.system(size: 16 * iconUnit, weight: .medium))
                .foregroundStyle(AssistantIcon.coral)
                .symbolEffect(.pulse, options: .repeating, isActive: now == nil)
                .transition(.blurReplace)
                .accessibilityLabel("Espera tu respuesta")
        } else if showsTokens, turn.tokens > 0 {
            Text(AssistantTurn.short(tokens: turn.tokens))
                .contentTransition(.numericText(value: Double(turn.tokens)))
                .animation(.smooth(duration: 0.4), value: turn.tokens)
                .foregroundStyle(.white.opacity(0.62))
                .transition(.blurReplace)
        } else {
            TimelineView(.periodic(from: turn.start, by: 1)) { context in
                let seconds = (now ?? context.date).timeIntervalSince(turn.start)
                Text(seconds < 1 ? "" : AssistantTurn.short(seconds: seconds.rounded(.down)))
            }
            .foregroundStyle(.white.opacity(0.62))
            .transition(.blurReplace)
        }
    }
}

enum QuestionLayout {
    static let side: CGFloat = 20
    static let icon: CGFloat = 26
    static let gap: CGFloat = 10
    static let lines = 3
    static let row: CGFloat = 28
    static let rowGap: CGFloat = 6
    static let font = NSFont.systemFont(ofSize: 13, weight: .semibold)

    static func rows(_ question: AssistantQuestion?) -> Int { (question?.options.count ?? 0) + 1 }

    /// Alto del contenido, sin los margenes.
    static func height(_ question: AssistantQuestion?, width: CGFloat = NoticeLayout.width) -> CGFloat {
        let room = width - side * 2 - icon - gap
        let line = ceil(NSLayoutManager().defaultLineHeight(for: font))
        let text = ((question?.text ?? "") as NSString).boundingRect(
            with: CGSize(width: room, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: [.font: font])
        let top = max(icon, line * min(max((text.height / line).rounded(), 1), CGFloat(lines)))
        let count = CGFloat(rows(question))
        return top + gap + count * row + (count - 1) * rowGap
    }
}

/// Lo que pregunta el asistente, con sus opciones. Cualquiera lleva a la app donde espera.
struct QuestionView: View {
    let turn: AssistantTurn
    let icon: AssistantIconStyle?
    let open: () -> Void

    private var app: String { turn.app.map(AppIcon.name) ?? (turn.kind == .grok ? "Grok Build" : "Claude") }

    var body: some View {
        VStack(alignment: .leading, spacing: QuestionLayout.gap) {
            HStack(alignment: .top, spacing: QuestionLayout.gap) {
                AssistantIcon(style: icon, mood: .waiting)
                    .frame(width: QuestionLayout.icon, height: QuestionLayout.icon)
                Text(turn.question?.text ?? "\(app) espera tu respuesta")
                    .font(Font(QuestionLayout.font))
                    .lineLimit(QuestionLayout.lines)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: QuestionLayout.icon, alignment: .leading)
            }
            VStack(spacing: QuestionLayout.rowGap) {
                ForEach(Array((turn.question?.options ?? []).enumerated()), id: \.offset) { index, option in
                    row(option, number: index + 1)
                }
                row(turn.question?.options.isEmpty == false ? "Escribir otra respuesta" : "Abrir \(app)", number: nil)
            }
        }
        .padding(.horizontal, QuestionLayout.side)
        .frame(height: QuestionLayout.height(turn.question), alignment: .top)
    }

    private func row(_ label: String, number: Int?) -> some View {
        Button(action: open) {
            HStack(spacing: 8) {
                if let number = number {
                    Text("\(number)").foregroundStyle(.white.opacity(0.5)).monospacedDigit()
                } else {
                    Image(systemName: "arrow.up.forward.app").foregroundStyle(.white.opacity(0.6))
                }
                Text(label).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: QuestionLayout.row)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Abre \(app) para responder")
    }
}
