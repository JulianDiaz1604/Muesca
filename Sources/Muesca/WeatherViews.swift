import SwiftUI

/// Medidas de la pagina del clima, dentro de la isla o en la vista previa de Ajustes.
/// Las alturas son el centro de cada linea, desde el borde de arriba.
private struct WeatherMetrics {
    var margin: CGFloat
    var city: CGFloat
    var citySize: CGFloat
    var small: CGFloat

    static let island = WeatherMetrics(margin: 22.5, city: 44, citySize: 13, small: 11)
    static let preview = WeatherMetrics(margin: 19, city: 28, citySize: 15, small: 12)
}

/// Para que cada parte aparezca a su tiempo. No se usa @State porque su macro no viene en Command Line Tools.
final class Reveal: ObservableObject {
    @Published var shown = false
}

private struct Appear: ViewModifier {
    let shown: Bool
    let delay: Double

    func body(content: Content) -> some View {
        content
            .blur(radius: shown ? 0 : 6)
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.3).delay(delay), value: shown)
    }
}

private extension View {
    /// Ubica una linea por su centro, desde el borde de arriba.
    func line(at center: CGFloat, _ alignment: Alignment = .leading) -> some View {
        fixedSize().frame(maxWidth: .infinity, alignment: alignment).frame(height: 0).offset(y: center)
    }
}

/// Pagina del clima, simple o detallada. `preview` usa las medidas de la tarjeta de Ajustes.
struct WeatherView: View {
    let forecast: Forecast?
    let detailed: Bool
    var preview = false
    /// Las partes aparecen una por una al mostrar la pagina.
    var animated = true
    var now = Date()
    @StateObject private var reveal = Reveal()

    private var m: WeatherMetrics { preview ? .preview : .island }
    private var shown: Bool { reveal.shown || !animated }

    var body: some View {
        Group {
            if let forecast = forecast {
                if detailed { details(forecast) } else { simple(forecast) }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "cloud.fill").font(.title2)
                    Text("Todavía no hay datos del clima").font(.system(size: 12))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(Appear(shown: shown, delay: 0.1))
            }
        }
        .foregroundStyle(.white)
        .onAppear { reveal.shown = true }
    }

    // MARK: Simple

    private func simple(_ f: Forecast) -> some View {
        let hours = f.upcoming(preview ? 5 : 6, after: now)
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Text(place(f)).font(.system(size: m.citySize, weight: .semibold)).line(at: m.city)
                Text(Temperature.text(f.temperature)).font(.system(size: preview ? 44 : 42, weight: .light))
                    .line(at: preview ? 61 : 75)
            }
            .modifier(Appear(shown: shown, delay: 0.1))

            ZStack(alignment: .topLeading) {
                icon(f.code, day: f.isDay, size: preview ? 20 : 17.5).line(at: preview ? 30 : 46, .trailing)
                if preview {
                    Text(Sky.title(f.code, day: f.isDay)).opacity(0.8).line(at: 50, .trailing)
                    Text("UV \(Int(f.uv.rounded()))").opacity(0.65).line(at: 67, .trailing)
                    Text("\(high(f))  \(low(f))").opacity(0.65).line(at: 84, .trailing)
                } else {
                    Text("UV \(Int(f.uv.rounded()))").opacity(0.55).line(at: 68, .trailing)
                }
            }
            .font(.system(size: m.small, weight: .semibold))
            .modifier(Appear(shown: shown, delay: 0.35))

            if preview {
                Rectangle().fill(.white.opacity(0.18)).frame(height: 0.5).offset(y: 124)
            }
            HStack(spacing: 0) {
                ForEach(Array(hours.enumerated()), id: \.element.date) { index, hour in
                    if index > 0, !preview { Spacer(minLength: 0) }
                    ZStack(alignment: .top) {
                        Text(Self.hour(hour.date)).font(.system(size: 11, weight: .semibold)).opacity(0.55)
                            .line(at: preview ? 143 : 113, .center)
                        icon(hour.code, day: hour.isDay, size: 13).line(at: preview ? 163 : 133.5, .center)
                        Text(Temperature.text(hour.temperature)).font(.system(size: 12.5, weight: .semibold))
                            .line(at: preview ? 184 : 153.5, .center)
                    }
                    .frame(maxWidth: preview ? .infinity : 20)
                    .modifier(Appear(shown: shown, delay: 0.25 + 0.06 * Double(index)))
                }
            }
        }
        .padding(.horizontal, m.margin)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Detallada

    private func details(_ f: Forecast) -> some View {
        let hours = f.upcoming(6, after: now)
        let top: CGFloat = preview ? 25 : 33.5
        let bottom: CGFloat = preview ? 186 : 153.5
        return HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if preview { Text(place(f)).font(.system(size: m.citySize, weight: .semibold)).opacity(0.85).line(at: 42) }
                HStack(spacing: 8) {
                    Text(Temperature.text(f.temperature)).font(.system(size: preview ? 57 : 46, weight: .thin))
                    icon(f.code, day: f.isDay, size: preview ? 18 : 15.5).offset(y: preview ? -17 : -14)
                }
                .line(at: preview ? 87 : 58.7)
                HStack(spacing: 8) {
                    Text(high(f)).opacity(0.85)
                    Text(low(f)).opacity(0.45)
                    Text("UV \(Int(f.uv.rounded()))").opacity(0.6)
                }
                .font(.system(size: m.small, weight: .semibold))
                .line(at: preview ? 129 : 94.5)
                HStack(spacing: 5) {
                    Image(systemName: "wind").font(.system(size: 10, weight: .medium))
                    Text(preview || !isOld(f) ? wind(f) : "\(wind(f)) · \(Self.clock(f.date))")
                        .font(.system(size: m.small - 0.5, weight: .semibold))
                }
                .opacity(0.5)
                .line(at: preview ? 159 : 118)
                TemperatureCurve(values: f.past(24, until: now).map(\.temperature) + [f.temperature])
                    .frame(width: preview ? 147 : 163, height: 15)
                    .offset(y: preview ? 173 : 131)
            }
            .padding(.leading, preview ? 19 : 21)
            .frame(width: preview ? 181 : 195.5, alignment: .topLeading)
            .modifier(Appear(shown: shown, delay: 0.1))

            Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: bottom - top).offset(y: top)
                .modifier(Appear(shown: shown, delay: 0.1))

            ZStack(alignment: .topLeading) {
                ForEach(Array(hours.enumerated()), id: \.element.date) { index, hour in
                    HStack(spacing: 0) {
                        Text(Self.hour(hour.date)).opacity(0.55).frame(width: 36, alignment: .leading)
                        icon(hour.code, day: hour.isDay, size: 12.5).frame(width: 34)
                        Spacer(minLength: 0)
                        Text(Temperature.text(hour.temperature))
                    }
                    .font(.system(size: preview ? 13 : 12, weight: .semibold))
                    .frame(height: 0)
                    .offset(y: (preview ? 38.5 : 59) + 28.7 * CGFloat(index))
                    .modifier(Appear(shown: shown, delay: 0.3 + 0.07 * Double(index)))
                }
            }
            .padding(.leading, preview ? 16 : 14.5)
            .padding(.trailing, preview ? 19 : 20.5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .mask(alignment: .top) {
                // Las horas que no entran se desvanecen abajo.
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: preview ? 0.68 : 0.8),
                                       .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: bottom + 12)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Textos

    private func icon(_ code: Int, day: Bool, size: CGFloat) -> some View {
        Image(systemName: Sky.symbol(code, day: day)).symbolRenderingMode(.multicolor).font(.system(size: size))
            .accessibilityLabel(Sky.title(code, day: day))
    }

    private func isOld(_ f: Forecast) -> Bool { now.timeIntervalSince(f.date) > 3600 }

    /// Sin conexion queda el ultimo dato, y se aclara de que hora es.
    private func place(_ f: Forecast) -> String {
        isOld(f) && !preview ? "\(f.city) · \(Self.clock(f.date))" : f.city
    }

    private func high(_ f: Forecast) -> String { "Máx:\(Temperature.text(f.high))" }
    private func low(_ f: Forecast) -> String { "Mín:\(Temperature.text(f.low))" }

    private func wind(_ f: Forecast) -> String {
        Locale.current.measurementSystem == .metric ? "\(Int(f.wind.rounded())) km/h" : "\(Int((f.wind / 1.609).rounded())) mph"
    }

    private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    private static let hours = formatter("j")
    private static let clocks = formatter("jmm")
    static func hour(_ date: Date) -> String { hours.string(from: date) }
    static func clock(_ date: Date) -> String { clocks.string(from: date) }
}

/// Temperatura de las ultimas horas, con un punto en la actual.
struct TemperatureCurve: View {
    let values: [Double]
    private static let teal = Color(red: 0.32, green: 0.72, blue: 0.76)

    static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1, let low = values.min(), let high = values.max() else { return [] }
        let range = max(high - low, 1)
        return values.enumerated().map { index, value in
            CGPoint(x: size.width * CGFloat(index) / CGFloat(values.count - 1),
                    y: size.height * (1 - CGFloat((value - low) / range)))
        }
    }

    var body: some View {
        GeometryReader { geo in
            let points = Self.points(values, in: geo.size)
            if let first = points.first, let last = points.last {
                let line = Path { $0.addLines(points) }
                Path { path in
                    path.addLines(points)
                    path.addLine(to: CGPoint(x: last.x, y: geo.size.height + 4))
                    path.addLine(to: CGPoint(x: first.x, y: geo.size.height + 4))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [Self.teal.opacity(0.28), Self.teal.opacity(0)], startPoint: .top, endPoint: .bottom))
                line.stroke(Self.teal, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [0.5, 4.5]))
                Circle().fill(.white).frame(width: 5.5, height: 5.5).position(last)
            }
        }
        .accessibilityHidden(true)
    }
}
