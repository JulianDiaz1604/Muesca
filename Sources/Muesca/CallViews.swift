import SwiftUI

/// Medidas de las vistas de llamada.
enum CallLayout {
    static let width = NoticeLayout.width
    static let side: CGFloat = 20
    static let icon: CGFloat = 34
    static let gap: CGFloat = 11
    /// Boton redondo de aceptar, rechazar y colgar.
    static let button: CGFloat = 34
    /// La fila de quien llama.
    static let row: CGFloat = 40
    /// La isla abierta: la fila y los controles debajo.
    static let controls: CGFloat = 34
    static let controlsGap: CGFloat = 14
    static var panel: CGFloat { row + controlsGap + controls }

    static let green = Color(red: 0.2, green: 0.84, blue: 0.35)
    static let red = Color(red: 1, green: 0.27, blue: 0.23)
    static let orange = Color(red: 1, green: 0.52, blue: 0.12)
}

/// Medidas de la onda de la llamada: tu voz a la izquierda y la de los demas a la derecha.
enum CallWave {
    /// Donde esta el pico de cada lado, desde la orilla hacia el centro.
    private static let peak = 0.62
    /// Parte de cada barra que queda blanca: el color asoma arriba y abajo.
    static let core = 0.45

    static func isMine(_ bar: Int, of bars: Int) -> Bool { bar < bars / 2 }

    /// Lugar de una barra en su lado: 0 en la orilla y 1 en el centro de la onda.
    private static func place(_ bar: Int, of bars: Int) -> Double {
        let half = bars / 2, index = isMine(bar, of: bars) ? bar : bars - 1 - bar
        return half > 1 ? Double(index) / Double(half - 1) : peak
    }

    /// Cuanto puede crecer una barra: mucho en el pico de su lado y casi nada en la orilla.
    static func reach(_ bar: Int, of bars: Int) -> Double {
        let away = place(bar, of: bars) - peak
        return exp(-pow(away / (away < 0 ? 0.27 : 0.3), 2))
    }

    /// Banda que mueve la barra, con decimales: la voz esta en los medios, que van en el pico; los agudos van lejos de el.
    /// A cada lado del pico toca una distinta, asi las barras vecinas no suben iguales.
    static func band(_ bar: Int, of bars: Int) -> Double {
        let away = (place(bar, of: bars) - peak) / peak
        return min(max(2 + (away < 0 ? -away * 3 : -away * 3.2), 0), Double(WaveAnalyzer.bands - 1))
    }

    /// Lo que suena entre dos bandas vecinas.
    private static func level(_ band: Double, _ levels: (Int) -> Double) -> Double {
        let low = Int(band), high = min(low + 1, WaveAnalyzer.bands - 1), part = band - Double(low)
        return levels(low) * (1 - part) + levels(high) * part
    }

    /// Altura de cada barra, de 0 a 1.
    static func heights(_ bars: Int, mine: (Int) -> Double, theirs: (Int) -> Double) -> [Double] {
        (0..<bars).map { bar in
            let band = band(bar, of: bars)
            return reach(bar, of: bars) * min(max(level(band, isMine(bar, of: bars) ? mine : theirs), 0), 1)
        }
    }
}

/// Onda de la llamada, como en las de macOS: verde tu voz y naranja la de los demas, a la vez y cada una de su lado.
/// En silencio quedan puntos blancos. Con `still` no escucha, para las imagenes de las pruebas.
struct CallWaves: View {
    var muted = false
    var still = false
    var bars = 12
    var height: CGFloat = 14
    var bar: CGFloat = 1.7
    var gap: CGFloat = 1.3
    /// Alturas fijas, para las imagenes de las pruebas.
    var sample: [Double]?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still || sample != nil)) { _ in
            let heights = sample ?? CallWave.heights(bars, mine: { muted || still ? 0 : CallLevels.shared.mine($0) },
                                                     theirs: { still ? 0 : CallLevels.shared.theirs($0) })
            HStack(spacing: gap) {
                ForEach(heights.indices, id: \.self) { i in
                    let extra = (height - bar) * heights[i]
                    Capsule().fill(CallWave.isMine(i, of: heights.count) ? CallLayout.green : CallLayout.orange)
                        .frame(width: bar, height: bar + extra)
                        .overlay { Capsule().fill(.white).frame(height: bar + extra * CallWave.core) }
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }
}

/// Icono propio de un servicio web, con el navegador chiquito en la esquina.
struct ServiceIcon: View {
    let service: String
    let browser: String
    let size: CGFloat

    var body: some View {
        let style = CallApps.webStyle(service)
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(red: style.red, green: style.green, blue: style.blue))
                .overlay(Image(systemName: style.symbol).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white))
                .frame(width: size * 0.84, height: size * 0.84)
                .frame(width: size, height: size)
            AppIcon(app: browser, size: size * 0.46).offset(x: -size * 0.1, y: size * 0.1)
        }
        .frame(width: size, height: size)
    }
}

/// Lo que dura la llamada. Con `now` queda quieto, para las imagenes de las pruebas.
struct CallClock: View {
    let started: Date
    var now: Date?
    var size: CGFloat = 13

    var body: some View {
        if let now = now { label(now) } else { TimelineView(.periodic(from: started, by: 1)) { label($0.date) } }
    }

    private func label(_ date: Date) -> some View {
        Text(CallApps.duration(date.timeIntervalSince(started)))
            .font(.system(size: size, weight: .semibold).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// Icono de la app con una marca: verde en la llamada, la camara si esta encendida y rojo si el microfono esta silenciado.
struct CallIcon: View {
    let call: Call
    var muted = false
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let service = call.service {
                ServiceIcon(service: service, browser: call.app, size: size)
            } else {
                AppIcon(app: call.app, size: size)
            }
            badge.offset(x: size * 0.14, y: size * 0.14)
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private var badge: some View {
        let side = max(size * 0.42, 8)
        if muted {
            mark("mic.slash.fill", CallLayout.red, side)
        } else if call.video {
            mark("video.fill", CallLayout.green, side)
        } else if call.stage == .active {
            Circle().fill(CallLayout.green).frame(width: side * 0.75, height: side * 0.75)
                .overlay(Circle().stroke(.black, lineWidth: 1.5))
        }
    }

    private func mark(_ symbol: String, _ color: Color, _ side: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: side * 0.55, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(color, in: Circle())
            .overlay(Circle().stroke(.black, lineWidth: 1.5))
    }
}

/// Llamada en curso en la isla cerrada: la app a la izquierda y el tiempo a la derecha.
struct CallCompact: View {
    let call: Call
    var muted = false
    var waves = false
    var transcribing = false
    var now: Date?
    @Environment(\.islandUnit) private var unit

    var body: some View {
        HStack(spacing: 6 * unit) {
            CallIcon(call: call, muted: muted, size: 20 * unit)
            if transcribing { TranscriptMark(size: TranscriptLook.mark * unit) }
            Spacer()
            if waves {
                CallWaves(muted: muted, still: now != nil, height: 15 * unit, bar: 1.7 * unit, gap: 1.3 * unit)
            } else {
                CallClock(started: call.started, now: now, size: 13 * unit)
                    .foregroundStyle(muted ? CallLayout.red : CallLayout.green)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Llamada de \(call.name)\(muted ? ", micrófono silenciado" : "")\(transcribing ? ", transcribiendo" : "")")
    }
}

/// Boton redondo de color, como los de una llamada.
struct CallRoundButton: View {
    let symbol: String
    let color: Color
    let label: String
    var size = CallLayout.button
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(color, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Quien llama, con el icono que late y el nombre de la app.
private struct CallerRow: View {
    let call: Call
    var muted = false
    var waves = false
    var now: Date?
    let open: () -> Void

    private var title: String { call.caller ?? call.name }

    private var subtitle: String {
        guard call.stage == .active else { return call.caller == nil ? "Llamada entrante" : "Llamada de \(call.name)" }
        return call.caller == nil ? (call.video ? "Videollamada" : "Llamada en curso") : call.name
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: CallLayout.gap) {
                CallIcon(call: call, muted: muted, size: CallLayout.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(NoticeBanner.plain(title)).font(Font(NoticeLayout.titleFont)).lineLimit(1)
                    HStack(spacing: 5) {
                        Text(subtitle)
                        if call.stage == .active {
                            Text("·")
                            CallClock(started: call.started, now: now, size: 12)
                        }
                    }
                    .font(Font(NoticeLayout.font))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                if waves && call.stage == .active {
                    CallWaves(muted: muted, still: now != nil, bars: 22, height: 24, bar: 2, gap: 1.7)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Abre \(call.name)")
    }
}

/// Llamada entrante: la isla crece con quien llama y los botones para contestar.
struct CallRingingView: View {
    let call: Call
    let accept: () -> Void
    let decline: () -> Void
    let open: () -> Void
    var now: Date?

    var body: some View {
        HStack(spacing: 12) {
            CallerRow(call: call, now: now, open: open)
            if call.canAnswer {
                CallRoundButton(symbol: "phone.down.fill", color: CallLayout.red, label: "Rechazar", action: decline)
                CallRoundButton(symbol: "phone.fill", color: CallLayout.green, label: "Aceptar", action: accept)
            }
        }
        .padding(.horizontal, CallLayout.side)
        .frame(height: CallLayout.row)
    }
}

/// La llamada en la isla abierta: los controles que la app permite, y colgar al final.
struct CallPanelView: View {
    let call: Call
    let muted: Bool
    var waves = false
    var buttons: [CallPanelButton] = [.mute(false), .open(call: false), .hangUp]
    let press: (CallPanelButton) -> Void
    let open: () -> Void
    var now: Date?
    /// Nulo si transcribir esta apagado en Ajustes.
    var transcriber: Transcriber?
    /// Llega como valor: si se leyera de `transcriber`, SwiftUI no sabria que cambio y la pagina creceria vacia.
    var transcript = Transcriber.State.off

    var body: some View {
        VStack(spacing: CallLayout.controlsGap) {
            CallerRow(call: call, muted: muted, waves: waves, now: now, open: open).frame(height: CallLayout.row)
            HStack(spacing: 12) {
                ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in
                    if button == .hangUp { Spacer(minLength: 0) }
                    control(button)
                }
                if !buttons.contains(.hangUp) { Spacer(minLength: 0) }
            }
            .frame(height: CallLayout.controls)
            if let transcriber = transcriber, transcript != .off { TranscriptBar(transcriber: transcriber) }
        }
        .padding(.horizontal, CallLayout.side)
        .frame(height: CallLayout.panel + TranscriptLook.space(transcript), alignment: .top)
    }

    @ViewBuilder
    private func control(_ button: CallPanelButton) -> some View {
        if button == .hangUp {
            CallRoundButton(symbol: button.symbol, color: CallLayout.red, label: button.label, size: CallLayout.controls) { press(button) }
                .help(button.label)
        } else {
            Button { press(button) } label: {
                HStack(spacing: 6) {
                    Image(systemName: button.symbol).font(.system(size: 14, weight: .semibold))
                    // Sin los botones de la app hay lugar para decir a donde lleva.
                    if button == .open(call: true) { Text(button.label).font(.system(size: 12, weight: .medium)).lineLimit(1) }
                }
                .padding(.horizontal, button == .open(call: true) ? 12 : 0)
                .frame(minWidth: CallLayout.controls)
                .frame(height: CallLayout.controls)
                .foregroundStyle(button.isActive ? Color.black : Color.white)
                .background(button.isActive ? Color.white : Color.white.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(button.label)
            .accessibilityLabel(button.label)
        }
    }
}
