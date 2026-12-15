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
    static let orange = Color(red: 1, green: 0.6, blue: 0.1)
}

/// Ondas de quien habla, como en las llamadas de macOS: verde si hablas tu, naranja si habla el otro lado.
/// Sin sonido quedan quietas y bajitas. Con `still` no escuchan, para las imagenes de las pruebas.
struct CallWaves: View {
    var muted = false
    var still = false
    var bars = 5
    var height: CGFloat = 14

    private static let quiet = 0.06

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { _ in
            let mine = (0..<bars).map { muted || still ? 0 : CallLevels.shared.mine($0, of: bars) }
            let theirs = (0..<bars).map { still ? 0 : CallLevels.shared.theirs($0, of: bars) }
            let mineLouder = mine.reduce(0, +) >= theirs.reduce(0, +)
            let levels = mineLouder ? mine : theirs
            let silent = levels.reduce(0, +) / Double(bars) < Self.quiet
            HStack(spacing: Waveform.gap) {
                ForEach(0..<bars, id: \.self) { i in
                    Capsule().frame(width: Waveform.bar, height: Waveform.bar + (height - Waveform.bar) * (silent ? 0.12 : levels[i]))
                }
            }
            .foregroundStyle(silent ? Color.white.opacity(0.45) : mineLouder ? CallLayout.green : CallLayout.orange)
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
    var now: Date?
    @Environment(\.islandUnit) private var unit

    var body: some View {
        HStack {
            CallIcon(call: call, muted: muted, size: 20 * unit)
            Spacer()
            if waves {
                CallWaves(muted: muted, still: now != nil, height: 14 * unit)
            } else {
                CallClock(started: call.started, now: now, size: 13 * unit)
                    .foregroundStyle(muted ? CallLayout.red : CallLayout.green)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Llamada de \(call.name)\(muted ? ", micrófono silenciado" : "")")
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
                    CallWaves(muted: muted, still: now != nil, height: 18)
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

/// La llamada en la isla abierta: silenciar, abrir la app y colgar.
struct CallPanelView: View {
    let call: Call
    let muted: Bool
    var waves = false
    let toggleMute: () -> Void
    let hangUp: () -> Void
    let open: () -> Void
    var now: Date?

    var body: some View {
        VStack(spacing: CallLayout.controlsGap) {
            CallerRow(call: call, muted: muted, waves: waves, now: now, open: open).frame(height: CallLayout.row)
            HStack(spacing: 10) {
                control(muted ? "mic.slash.fill" : "mic.fill", muted ? "Silenciado" : "Silenciar", active: muted, action: toggleMute)
                control("arrow.up.forward.app", "Abrir", active: false, action: open)
                Spacer(minLength: 0)
                CallRoundButton(symbol: "phone.down.fill", color: CallLayout.red, label: "Colgar", size: CallLayout.controls, action: hangUp)
            }
            .frame(height: CallLayout.controls)
        }
        .padding(.horizontal, CallLayout.side)
        .frame(height: CallLayout.panel, alignment: .top)
    }

    private func control(_ symbol: String, _ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                Text(label).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: CallLayout.controls)
            .foregroundStyle(active ? Color.black : Color.white)
            .background(active ? Color.white : Color.white.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
