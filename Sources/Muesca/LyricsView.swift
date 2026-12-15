import SwiftUI

/// Medidas y tiempos del efecto de la letra.
enum LyricMotion {
    /// La linea sube un poco antes de cantarse.
    static let lead = 0.2
    /// Una palabra sostenida al menos este tiempo se anima letra por letra.
    static let held = 1.0

    static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
    static func smooth(_ x: Double) -> Double { let t = clamp(x); return t * t * (3 - 2 * t) }

    /// Avance de una letra dentro de la palabra, de 0 a 1.
    static func letter(_ index: Int, of count: Int, word: Double) -> Double {
        clamp(word * Double(count) - Double(index))
    }

    /// Borde del barrido: donde termina lo pintado, donde empieza lo apagado y cuanta luz hay al inicio del borde.
    /// Mientras el borde entra por la izquierda solo se ve su parte de adelante, nunca el resto de la palabra.
    static func sweep(_ progress: Double, edge: Double) -> (full: Double, empty: Double, light: Double) {
        let head = clamp(progress) * (1 + edge)
        return (clamp(head - edge), max(head, 0.0001), min(head / max(edge, 0.0001), 1))
    }

    /// Crecimiento de una letra sostenida: sube al cantarse y vuelve despacio.
    static func swell(_ index: Int, of count: Int, word: Double) -> Double {
        let center = (Double(index) + 0.5) / Double(count)
        let distance = word * 1.25 - center
        return distance < 0 ? smooth(1 + distance / 0.3) * (word > 0 ? 1 : 0) : smooth(1 - distance / 0.55)
    }

    /// Las letras de escrituras que se unen, como el arabe, no se separan.
    static func splits(_ word: LyricLine.Word, lasting duration: Double) -> Bool {
        let letters = word.text.trimmingCharacters(in: .whitespaces)
        return duration >= held && (2...12).contains(letters.count)
            && letters.unicodeScalars.allSatisfy { $0.value < 0x0590 }
    }
}

/// Reloj de la letra. El reproductor avisa su posicion cada pocos segundos y con un error que cambia;
/// seguirla al pie de la letra hace que el barrido salte. Este avanza parejo y se corrige de a poco.
final class LyricTimer: ObservableObject {
    /// Una diferencia mayor es un salto de verdad, como mover la barra.
    static let jump = 0.75
    /// Parte de cada segundo que se usa para corregir.
    static let slew = 0.06
    private var last: (position: Double, date: Date)?

    func position(_ target: Double, playing: Bool, at date: Date) -> Double {
        guard playing, let previous = last else { return set(target, date) }
        let elapsed = date.timeIntervalSince(previous.date)
        guard elapsed > 0 else { return elapsed > -0.1 ? previous.position : set(target, date) }
        let expected = previous.position + elapsed
        let error = target - expected
        guard abs(error) < Self.jump else { return set(target, date) }
        let limit = elapsed * Self.slew
        return set(expected + min(max(error, -limit), limit), date)
    }

    private func set(_ position: Double, _ date: Date) -> Double {
        last = (position, date)
        return position
    }
}

/// Alturas de las lineas, para saber cuanto subir.
private final class LyricHeights: ObservableObject {
    @Published var values: [Int: CGFloat] = [:]
}

/// Letra que avanza sola: la linea actual se pinta letra a letra y las demas quedan desenfocadas.
struct LyricsView: View {
    let lines: [LyricLine]
    @ObservedObject var media: NowPlaying
    /// Milisegundos: positivo adelanta la letra.
    let offset: Double
    let unit: CGFloat
    @StateObject private var timer = LyricTimer()

    var body: some View {
        let playing = media.track?.playing == true
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { context in
            let time = timer.position(media.position(at: context.date), playing: playing, at: context.date) + offset / 1000
            LyricColumn(lines: lines, current: LyricsParser.index(at: time + LyricMotion.lead, in: lines), media: media, timer: timer, offset: offset, unit: unit)
                .equatable()
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0.13), .init(color: .black, location: 0.36),
                                   .init(color: .black, location: 0.76), .init(color: .clear, location: 0.99)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Las lineas cercanas a la actual. Solo se rehace al cambiar de linea, no en cada cuadro.
private struct LyricColumn: View, Equatable {
    let lines: [LyricLine]
    let current: Int?
    let media: NowPlaying
    let timer: LyricTimer
    let offset: Double
    let unit: CGFloat
    @StateObject private var heights = LyricHeights()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let nearby = 5

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.current == b.current && a.offset == b.offset && a.unit == b.unit && a.lines == b.lines
    }

    var body: some View {
        GeometryReader { geo in
            let center = current ?? 0
            let shown = max(0, center - Self.nearby)..<min(lines.count, center + Self.nearby + 1)
            ZStack(alignment: .topLeading) {
                ForEach(Array(shown), id: \.self) { index in
                    LyricRow(line: lines[index], end: end(of: index), state: state(index, current), media: media, timer: timer,
                             offset: offset, unit: unit)
                        .equatable()
                        .frame(width: geo.size.width - 40 * unit, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.values[index] = $0 }
                        .scaleEffect(index == current ? 1.08 : 1, anchor: .leading)
                        .blur(radius: index == current ? 0 : (0.6 + 0.9 * Double(min(abs(index - center), 4))) * unit)
                        .offset(y: geo.size.height * 0.47 + top(of: index, current: center))
                        .animation(reduceMotion ? nil : .spring(response: 0.62, dampingFraction: 0.86)
                            // Cada linea sale apenas despues de la de arriba.
                            .delay(Double(max(0, index - center + 1)) * 0.045), value: current)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    private func state(_ index: Int, _ current: Int?) -> LyricRow.State {
        guard let current = current, index <= current else { return .next }
        return index == current ? .now : .past
    }

    private func end(of index: Int) -> Double {
        lines[index].end ?? (index + 1 < lines.count ? lines[index + 1].start : lines[index].start + 4)
    }

    /// Los puntos de una pausa ocupan lugar solo mientras duran.
    private func height(_ index: Int, _ current: Int) -> CGFloat {
        lines[index].text.isEmpty && index != current ? 0 : (heights.values[index] ?? 46 * unit) + 66 * unit
    }

    /// Borde de arriba de la linea, medido desde el centro de la actual.
    private func top(of index: Int, current: Int) -> CGFloat {
        let start = -(heights.values[current] ?? 46 * unit) / 2
        if index >= current { return (current..<index).reduce(start) { $0 + height($1, current) } }
        return (index..<current).reduce(start) { $0 - height($1, current) }
    }
}

/// Una linea. Solo la actual se redibuja en cada cuadro.
private struct LyricRow: View, Equatable {
    enum State { case past, now, next }

    let line: LyricLine
    let end: Double
    let state: State
    let media: NowPlaying
    let timer: LyricTimer
    let offset: Double
    let unit: CGFloat

    static func == (a: Self, b: Self) -> Bool {
        a.line == b.line && a.end == b.end && a.state == b.state && a.offset == b.offset && a.unit == b.unit
    }

    var body: some View {
        // Siempre la misma estructura: si cambiara al empezar o terminar la linea, el texto parpadearia.
        LyricClock(media: media, timer: timer, offset: offset, running: state == .now) { time in
            content(at: state == .now ? time : state == .past ? .infinity : -.infinity)
        }
    }

    @ViewBuilder
    private func content(at time: Double) -> some View {
        if line.text.isEmpty {
            PauseDots(progress: LyricMotion.clamp((time - line.start) / max(end - line.start, 0.1)),
                      left: end - time, time: time.isFinite ? time : 0, unit: unit)
                .opacity(state == .now ? 1 : 0)
        } else if line.words.isEmpty {
            // Sin tiempos por palabra se ilumina la linea entera.
            Text(line.text).font(font(38)).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.white.opacity(state == .now ? 1 : 0.4))
        } else {
            let split = line.backing ?? line.words.count
            VStack(alignment: .leading, spacing: 4 * unit) {
                flow(0..<split, size: 38, time)
                if split < line.words.count { flow(split..<line.words.count, size: 22, time) }
            }
        }
    }

    private func flow(_ range: Range<Int>, size: CGFloat, _ time: Double) -> some View {
        WordFlow {
            ForEach(range, id: \.self) { index in
                let word = line.words[index]
                let stop = index + 1 < line.words.count ? line.words[index + 1].start : end
                let progress = line.progress(of: index, at: time, lineEnd: end)
                if LyricMotion.splits(word, lasting: stop - word.start) {
                    HeldWord(text: word.text, progress: progress, strength: LyricMotion.clamp(0.5 + (stop - word.start - 1) / 3),
                             lit: state == .now, size: size * unit)
                        .equatable()
                } else {
                    SungText(text: word.text, progress: progress, lit: state == .now, size: size * unit)
                        .equatable()
                        .transformEffect(.init(translationX: 0, y: state == .now ? -0.055 * size * unit * LyricMotion.smooth(progress) : 0))
                }
            }
        }
    }

    private func font(_ size: CGFloat) -> Font { .system(size: size * unit, weight: .bold) }
}

/// Da el momento de la cancion en cada cuadro.
private struct LyricClock<Content: View>: View {
    @ObservedObject var media: NowPlaying
    let timer: LyricTimer
    let offset: Double
    let running: Bool
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        let playing = media.track?.playing == true
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !playing || !running)) { context in
            content(running ? timer.position(media.position(at: context.date), playing: playing, at: context.date) + offset / 1000 : 0)
        }
    }
}

/// Texto que se ilumina de izquierda a derecha con un borde suave.
private struct SungText: View, Equatable {
    let text: String
    let progress: Double
    let lit: Bool
    let size: CGFloat

    var body: some View {
        let base = Text(text).font(.system(size: size, weight: .bold))
        base.foregroundStyle(.white.opacity(0.4))
            .overlay {
                base.foregroundStyle(.white).mask {
                    GeometryReader { geo in
                        // El borde mide siempre lo mismo, sea corta o larga la palabra.
                        let edge = size * 0.45 / max(geo.size.width, 1)
                        let sweep = LyricMotion.sweep(progress, edge: edge)
                        // El degradado llega mas alla de la palabra para que el borde salga entero por la derecha.
                        let reach = 1 + edge
                        LinearGradient(stops: [.init(color: .white.opacity(sweep.light), location: sweep.full / reach),
                                               .init(color: .clear, location: sweep.empty / reach)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * reach)
                    }
                    // Lo que sube o sobresale de la caja tambien se pinta.
                    .padding(.vertical, -size * 0.2)
                }
                .opacity(lit ? 1 : 0)
            }
    }
}

/// Palabra sostenida: cada letra crece, sube y brilla mientras se canta.
private struct HeldWord: View, Equatable {
    let text: String
    let progress: Double
    let strength: Double
    let lit: Bool
    let size: CGFloat

    var body: some View {
        let letters = Array(text).map(String.init)
        let count = text.trimmingCharacters(in: .whitespaces).count
        HStack(spacing: 0) {
            ForEach(letters.indices, id: \.self) { index in
                let swell = lit && index < count ? LyricMotion.swell(index, of: count, word: progress) * strength : 0
                let sung = LyricMotion.letter(index, of: count, word: progress)
                SungText(text: letters[index], progress: sung, lit: lit, size: size)
                    .equatable()
                    .scaleEffect(1 + 0.13 * swell, anchor: .bottom)
                    .transformEffect(.init(translationX: 0, y: lit ? -size * (0.055 * LyricMotion.smooth(sung) + 0.06 * swell) : 0))
                    .shadow(color: .white.opacity(0.7 * swell * sung), radius: size * 0.22)
            }
        }
    }
}

/// Tres puntos que se llenan durante una pausa de la voz.
private struct PauseDots: View {
    let progress: Double
    let left: Double
    let time: Double
    let unit: CGFloat

    var body: some View {
        let leaving = LyricMotion.smooth(left / 0.5)
        HStack(spacing: 11 * unit) {
            ForEach(0..<3, id: \.self) { index in
                Circle().fill(.white.opacity(0.3 + 0.7 * LyricMotion.letter(index, of: 3, word: progress)))
                    .frame(width: 15 * unit, height: 15 * unit)
            }
        }
        .scaleEffect((1 + 0.1 * sin(time * 2.1)) * leaving)
        .opacity(leaving)
        .frame(height: 46 * unit)
    }
}

/// Acomoda las palabras en renglones, como un texto normal.
struct WordFlow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            // Medio punto de margen, porque el ancho final viene redondeado.
            if x > 0, x + size.width > width + 0.5 { x = 0; y += row; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width
            row = max(row, size.height)
            widest = max(widest, x)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
}
