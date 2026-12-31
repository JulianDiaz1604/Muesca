import SwiftUI

/// Pagina de la proxima cita, con la isla abierta.
struct MeetingView: View {
    let meeting: Meeting
    /// Momento fijo para las imagenes; sin el, los minutos avanzan solos.
    var now: Date?
    let enter: () -> Void

    var body: some View {
        if let now = now {
            page(now)
        } else {
            TimelineView(.everyMinute) { _ in page(Date()) }
        }
    }

    private func page(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text(MeetingText.relative(meeting, now: now)).fontWeight(.semibold)
                    .contentTransition(.numericText())
                Text(MeetingText.range(meeting, now: now)).foregroundStyle(.white.opacity(0.55))
            }
            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
            .lineLimit(1)
            Text(meeting.title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.top, 4)
                .help(meeting.title)
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                if let link = meeting.link {
                    Image(systemName: link.service == nil ? "link" : "video.fill").font(.system(size: 11, weight: .semibold))
                    Text(link.label).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        .help(link.url.absoluteString)
                }
                Spacer(minLength: 8)
                button
            }
            .foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var button: some View {
        let video = meeting.link?.service != nil
        return Button(action: enter) {
            HStack(spacing: 6) {
                Image(systemName: meeting.link == nil ? "calendar" : video ? "video.fill" : "arrow.up.forward").font(.system(size: 12, weight: .semibold))
                Text(meeting.link == nil ? "Ver en Calendario" : video ? "Entrar" : "Abrir enlace").font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .foregroundStyle(video ? Color.black : Color.white)
            .background(video ? CallLayout.green : Color.white.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityHint(meeting.link.map { "Abre \($0.label)" } ?? "")
    }
}

/// Minutos que faltan, al costado de la isla.
struct MeetingCountdown: View {
    /// Cero cuando ya empezo.
    let minutes: Int
    let video: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: video ? "video.fill" : "calendar").font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(CallLayout.green)
            Text(minutes == 0 ? "ahora" : "\(minutes) min").font(.system(size: 12, weight: .semibold).monospacedDigit())
                .contentTransition(.numericText())
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(minutes == 0 ? "Tu reunión empieza ahora" : "Tu reunión empieza en \(minutes) \(minutes == 1 ? "minuto" : "minutos")")
    }
}
