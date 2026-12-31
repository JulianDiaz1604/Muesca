import SwiftUI

struct NotchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        // Cuerpo con esquinas continuas, como las del sistema.
        let body = UnevenRoundedRectangle(bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, style: .continuous)
            .path(in: r.insetBy(dx: top, dy: 0))

        // Las alas que unen la isla con el borde de la pantalla. Entran 1 punto en el cuerpo.
        var wings = Path()
        for (edge, side) in [(r.minX, CGFloat(1)), (r.maxX, CGFloat(-1))] {
            let wall = edge + top * side
            wings.move(to: CGPoint(x: edge, y: r.minY))
            wings.addQuadCurve(to: CGPoint(x: wall, y: r.minY + top), control: CGPoint(x: wall, y: r.minY))
            wings.addLine(to: CGPoint(x: wall + side, y: r.minY + top))
            wings.addLine(to: CGPoint(x: wall + side, y: r.minY))
            wings.closeSubpath()
        }
        return body.union(wings)
    }
}

/// Desenfoca y aplasta el contenido contra el borde de arriba, para que baje junto con la isla.
private struct Unfold: ViewModifier, Animatable {
    /// De 0 (oculto) a 1 (en su lugar). El rebote puede pasarse un poco de 1.
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: 0.88 + 0.12 * progress, y: 0.22 + 0.78 * progress, anchor: .top)
            .blur(radius: max(0, 12 * (1 - progress)))
            .opacity(min(1, max(0, progress)))
    }
}

private struct Blurred: ViewModifier {
    let amount: Double

    func body(content: Content) -> some View {
        content.blur(radius: 8 * amount).opacity(1 - amount)
    }
}

struct IslandView: View {
    // Cada movimiento tiene su ritmo. Al cerrar no rebota, para no quedar mas chica que el notch.
    static let opening = Animation.spring(response: 0.40, dampingFraction: 0.70)
    static let closing = Animation.spring(response: 0.44, dampingFraction: 1)
    static let hover = Animation.spring(response: 0.44, dampingFraction: 0.56)
    static let unhover = Animation.spring(response: 0.52, dampingFraction: 0.80)
    static let notice = Animation.spring(response: 0.54, dampingFraction: 0.88)

    /// Cambio de pagina: la anterior se va antes de que entre la otra.
    private static let blurred = AnyTransition.modifier(active: Blurred(amount: 1), identity: Blurred(amount: 0))
    private static let leave = blurred.animation(.easeOut(duration: 0.15))
    private static let enter = blurred.animation(.easeOut(duration: 0.25).delay(0.1))

    @ObservedObject var model: IslandModel
    @ObservedObject var media: NowPlaying
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let size = model.islandSize
        let radius: CGFloat = !model.hasNotch ? min(size.height / 2, model.expanded ? 46 : 24) : model.expanded ? 29 : 14
        let flare: CGFloat = model.expanded ? 18 : 11.5

        VStack(spacing: 0) {
            // El fondo es siempre la misma vista y solo cambia de tamano. El contenido
            // se funde aparte: si el negro fuera parte de el, se veria el escritorio detras.
            background(size: size, flare: flare, radius: radius)
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .top) {
                    ZStack(alignment: .top) { content(size: size) }
                        .frame(width: size.width, height: size.height, alignment: .top)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: model.hasNotch ? 0 : radius, bottomLeadingRadius: radius,
                                                          bottomTrailingRadius: radius, topTrailingRadius: model.hasNotch ? 0 : radius, style: .continuous))
                }
                // Detras de la isla, para que salga de ella, y con su misma escala.
                .background(alignment: .topTrailing) {
                    ActivityBall(item: model.ball(.right), notchHeight: model.notchSize.height / model.unit, gap: model.ballGap,
                                 round: !model.hasNotch, artwork: media.artwork, now: model.still ? Date() : nil)
                        .scaleEffect(model.unit, anchor: .topLeading)
                }
                .background(alignment: .topLeading) {
                    ActivityBall(item: model.ball(.left), side: .left, notchHeight: model.notchSize.height / model.unit, gap: model.ballGap,
                                 round: !model.hasNotch, artwork: media.artwork, now: model.still ? Date() : nil,
                                 headphones3D: model.settings.headphones3D)
                        .scaleEffect(model.unit, anchor: .topLeading)
                }
                .scaleEffect(model.hoveredBall == nil ? 1 : BallLayout.lean, anchor: BallLayout.leanAnchor(model.hoveredBall))
                .scaleEffect(model.scale, anchor: .top)
                .opacity(model.visible ? 1 : 0)
                .padding(.top, model.topGap)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .environment(\.islandUnit, model.unit)
        .environment(\.islandIconUnit, model.iconUnit)
        // La de mas adentro gana: abrir y cerrar mandan sobre el resto.
        .animation(model.expanded ? Self.opening : Self.closing, value: model.expanded)
        .animation(model.scale > 1 ? Self.hover : Self.unhover, value: model.scale)
        .animation(Self.unhover, value: model.hoveredBall)
        .animation(Self.notice, value: size)
        .animation(Self.notice, value: model.hud?.kind)
        .animation(Self.notice, value: model.tour)
    }

    @ViewBuilder
    private func background(size: CGSize, flare: CGFloat, radius: CGFloat) -> some View {
        if model.hasNotch {
            let shape = NotchShape(top: flare, bottom: radius)
            ZStack {
                if !model.settings.islandGlass {
                    shape.fill(.black)
                } else if #available(macOS 26, *), !reduceTransparency {
                    // El vidrio esta siempre, asi crece y encoge con la isla. Cerrada lo tapa el
                    // negro, que se va apenas empieza a abrir y vuelve enseguida al cerrar.
                    glass(shape)
                    shape.fill(.black)
                        .animation(model.expanded ? .linear(duration: 0.1).delay(0.06) : .easeOut(duration: 0.1)) {
                            $0.opacity(model.expanded ? 0 : 1)
                        }
                } else {
                    shape.fill(.black)
                        .overlay { glow(shape).opacity(model.expanded ? 1 : 0) }
                }
            }
                .shadow(color: .black.opacity(model.scale > 1 ? 0.35 : 0), radius: 8, y: 4)
                .padding(.horizontal, -flare)
        } else {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(.black)
                .overlay { glow(shape).opacity(model.expanded ? 1 : 0) }
                .shadow(color: .black.opacity(model.scale > 1 ? 0.35 : 0), radius: 8, y: 4)
        }
    }

    /// Cada contenido conserva su medida final, asi no se reacomoda mientras la isla crece.
    @ViewBuilder
    private func content(size: CGSize) -> some View {
        if model.expanded {
            let size = model.size(.expanded)
            ZStack(alignment: .top) {
                if model.visiblePage == .weather {
                    // Sus partes aparecen una por una.
                    WeatherView(forecast: model.weather.forecast, detailed: model.settings.weatherDetailed, animated: !model.still)
                        .transition(.asymmetric(insertion: .identity, removal: Self.leave))
                } else if model.visiblePage == .shelf {
                    ShelfView(shelf: model.shelf, strip: model.strip, model: model, width: size.width - (model.hasNotch ? 36 : 44))
                        .padding(.top, model.hasNotch ? model.notchSize.height + 5 : 24)
                        .transition(.asymmetric(insertion: Self.enter, removal: Self.leave))
                } else if model.visiblePage == .meeting, let meeting = model.nextMeeting {
                    MeetingView(meeting: meeting, now: model.still ? model.meetings.now : nil, enter: model.enterMeeting)
                        .padding(.top, model.hasNotch ? model.notchSize.height + 9 : 24)
                        .padding(.horizontal, model.hasNotch ? 20 : 28)
                        .padding(.bottom, model.hasNotch ? 16 : 22)
                        .transition(.asymmetric(insertion: Self.enter, removal: Self.leave))
                } else if model.visiblePage == .question, let turn = model.asking {
                    QuestionView(turn: turn, icon: model.settings.icon(turn.kind), open: model.answerInApp)
                        .padding(.top, model.noticeTop)
                        .transition(.asymmetric(insertion: Self.enter, removal: Self.leave))
                } else if model.visiblePage == .call, let call = model.activeCall {
                    CallPanelView(call: call, muted: model.calls.muted, waves: model.settings.callWaves, buttons: model.callButtons, press: model.press,
                                  open: model.openCall, now: model.still ? call.started.addingTimeInterval(83) : nil,
                                  transcriber: model.settings.callTranscribe ? model.transcriber : nil, transcript: model.transcriptState)
                        .onAppear { model.calls.watch(ObjectIdentifier(model), true) }
                        .onDisappear { model.calls.watch(ObjectIdentifier(model), false) }
                        .padding(.top, model.noticeTop)
                        .transition(.asymmetric(insertion: Self.enter, removal: Self.leave))
                } else if model.visiblePage == .notice, let notice = model.notices.last {
                    NoticeView(notice: notice, open: model.openNotice, draft: model.reply, send: model.sendReply)
                        .padding(.top, model.noticeTop)
                        .transition(.asymmetric(insertion: Self.enter, removal: Self.leave))
                } else {
                    MusicView(media: media, settings: model.settings, narrow: !model.hasNotch, motion: model.motion)
                        .padding(.top, 21)
                        .padding(.horizontal, 18)
                        .transition(.asymmetric(insertion: Self.enter, removal: Self.leave))
                }
            }
                .animation(.default, value: model.visiblePage)
                .frame(width: size.width, height: size.height, alignment: .top)
                .overlay(alignment: .bottom) { tourHint(expanded: true) }
                .transition(.modifier(active: Unfold(progress: 0), identity: Unfold(progress: 1)))
        } else if let call = model.ringingCall {
            CallRingingView(call: call, accept: model.acceptCall, decline: model.declineCall, open: model.openCall,
                            now: model.still ? Date() : nil)
                .padding(.top, model.noticeTop)
                .frame(width: size.width, height: size.height, alignment: .top)
                .transition(.blurReplace)
        } else if let hud = model.hud {
            Group {
                if hud.isMode {
                    ModeHUDView(hud: hud).frame(width: model.size(.mode).width)
                } else {
                    HUDView(hud: hud, tint: hudTint, batteryStyle: model.settings.batteryStyle,
                            headphones3D: model.settings.headphones3D)
                        .frame(width: model.size(.hud).width)
                }
            }
                .frame(maxHeight: .infinity)
                .id(hud.kind)
                .transition(.blurReplace)
        } else if model.tour != nil {
            VStack(spacing: 0) {
                Group { if model.musicActive { compact } else { Color.clear } }.frame(height: model.notchSize.height)
                    // Lejos de las esquinas, que en la capsula son mas redondas.
                    .padding(.horizontal, model.hasNotch ? 0 : 9)
                tourHint(expanded: false)
            }
            .frame(width: model.size(.tour).width)
            .transition(.blurReplace)
        } else if let call = model.activeCall {
            CallCompact(call: call, muted: model.calls.muted, waves: model.settings.callWaves, transcribing: model.transcriptState == .running,
                        now: model.still ? call.started.addingTimeInterval(83) : nil)
                .padding(.leading, model.hasNotch ? 9 : 11 * model.unit)
                .padding(.trailing, model.hasNotch ? 11 : 13 * model.unit)
                .frame(width: model.size(.call).width, height: model.notchSize.height)
                .frame(maxHeight: .infinity)
                .transition(.blurReplace)
        } else if let turn = model.assistant {
            AssistantView(turn: turn, icon: model.settings.icon(turn.kind), showsTokens: model.settings.assistantTokens,
                          showsWaiting: model.settings.assistantWaiting,
                          now: model.still ? Date() : nil)
                .frame(width: size.width)
                .frame(maxHeight: .infinity)
                .transition(.blurReplace)
        } else if let timer = model.mainTimer {
            TimerCompact(timer: timer, now: model.still ? Date() : nil)
                .padding(.leading, model.hasNotch ? 9 : 11 * model.unit)
                .padding(.trailing, model.hasNotch ? 11 : 13 * model.unit)
                .frame(width: model.size(.assistant).width, height: model.notchSize.height)
                .frame(maxHeight: .infinity)
                .transition(.blurReplace)
        } else if model.main == .music {
            compact
                .frame(width: model.size(.compact).width)
                .frame(maxHeight: .infinity)
                .transition(.blurReplace)
        }
    }

    @ViewBuilder
    private func tourHint(expanded: Bool) -> some View {
        if let tour = model.tour {
            TourHint(hint: tour.hint(expanded: expanded, page: model.visiblePage, pointer: model.pointer), done: tour.isDone, skip: model.endTour)
        }
    }

    @available(macOS 26, *)
    private func glass(_ shape: NotchShape) -> some View {
        ZStack {
            if model.settings.islandBlur {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                // Sobresale por arriba para que ahi no se vea su borde.
                LensGlass(look: .subtle, radius: shape.bottom).padding(.top, -60).padding(.horizontal, shape.top).clipShape(shape)
            }
            shape.fill(LinearGradient(stops: GlassTint.stops(model.settings.islandTint), startPoint: .top, endPoint: .bottom))
        }
    }

    /// Sin vidrio, la isla abierta se aclara hacia abajo y termina en un borde fino.
    private func glow(_ shape: some Shape) -> some View {
        ZStack {
            shape.fill(LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .white.opacity(0.1), location: 1)],
                                      startPoint: .top, endPoint: .bottom))
            shape.stroke(LinearGradient(stops: [.init(color: .clear, location: 0.9), .init(color: .white.opacity(0.22), location: 1)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .clipShape(shape)
        }
    }

    private var hudTint: Color {
        guard model.settings.matchSongColor, media.track?.playing == true else { return .white }
        return media.tint
    }

    private var compact: some View {
        HStack {
            Artwork(image: media.artwork, size: model.hasNotch ? 22 : 21 * model.unit)
            Spacer()
            Waveform(active: media.track?.playing == true, image: media.waves, bars: 5)
                .frame(height: model.hasNotch ? 12 : 13 * model.unit)
        }
        .padding(.leading, model.hasNotch ? 9 : 11 * model.unit)
        .padding(.trailing, model.hasNotch ? 11 : 13 * model.unit)
        .frame(height: model.notchSize.height)
    }
}

struct HUDView: View {
    let hud: HUD
    var tint = Color.white
    var batteryStyle = BatteryStyle.modern
    var headphones3D = false
    @Environment(\.islandUnit) private var unit

    /// Solo en el aviso de conexion; la barra de volumen conserva el icono plano.
    private var model: HeadphoneModel? { headphones3D && hud.value == nil ? HeadphoneModel(symbol: hud.symbol) : nil }

    var body: some View {
        HStack(spacing: 0) {
            if let model = model {
                SpinningHeadphones(model: model, size: 30 * unit).frame(width: 24 * unit)
            } else if let symbol = hud.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 16 * unit, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24 * unit, alignment: .leading)
            } else {
                Text(hud.title).font(.system(size: 14 * unit, weight: .medium)).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.leading, (unit < 1 ? 11 : 14) * unit)
        .padding(.trailing, 14 * unit)
    }

    /// La barra de nivel es mas corta en la capsula.
    private var bar: CGFloat { unit < 1 ? 64 * unit : 78 }

    @ViewBuilder
    private var trailing: some View {
        if let value = hud.value {
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Rectangle().fill(tint).frame(width: bar * min(max(value, 0), 1))
            }
            .frame(width: bar, height: 7 * unit)
            .clipShape(Capsule())
            .animation(.spring(response: 0.25, dampingFraction: 0.85), value: value)
        } else if let charge = hud.charge {
            HStack(spacing: 5 * unit) {
                Text(hud.detail ?? "").font(.system(size: 14 * unit, weight: .medium).monospacedDigit())
                BatteryIcon(level: charge, style: batteryStyle).shrunk(width: 36.5, height: 17)
            }
            .foregroundStyle(BatteryIcon.green)
        } else if !hud.levels.isEmpty {
            HStack(spacing: 9 * unit) {
                ForEach(hud.levels, id: \.symbol) { level in
                    HStack(spacing: 3 * unit) {
                        Image(systemName: level.symbol).font(.system(size: 11 * unit, weight: .medium))
                        Text("\(level.percent)%").font(.system(size: 12 * unit, weight: .medium).monospacedDigit())
                    }
                }
            }
            .fixedSize()
        } else {
            // El notch tapa el centro: el texto solo puede usar el lado derecho.
            Text(hud.detail ?? "").font(.system(size: 14 * unit, weight: .medium)).lineLimit(1)
                .frame(maxWidth: unit < 1 ? 150 * unit : 84, alignment: .trailing)
        }
    }
}

/// Aviso de concentracion o de modo de escucha. Si cambia el modo, solo se reemplaza lo que cambio.
struct ModeHUDView: View {
    let hud: HUD

    @Environment(\.islandUnit) private var unit

    private var color: Color { hud.symbolColor ?? .white }

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                Image(systemName: hud.symbol ?? "")
                    .font(.system(size: hud.listening == nil ? 20 * unit : 18.5 * unit))
                    .foregroundStyle(color)
                    .id(hud.symbol)
                    .transition(.blurReplace)
            }
            .padding(.leading, hud.listening == nil ? 10 * unit : 12.5 * unit)
            Spacer(minLength: 0)
            if let mode = hud.listening {
                ZStack {
                    ListeningIcon(mode: mode).shrunk(width: 14.4, height: 19.4).id(mode).transition(.blurReplace)
                }
                .padding(.trailing, 15.5 * unit)
            } else {
                Text(hud.detail ?? "")
                    .font(.system(size: 17 * unit))
                    .foregroundStyle(color.opacity(0.8))
                    .contentTransition(.numericText())
                    .fixedSize()
                    .frame(width: 48 * unit)
            }
        }
        .animation(.smooth(duration: 0.35), value: hud)
    }
}

private struct Shrunk: ViewModifier {
    let width, height: CGFloat
    @Environment(\.islandUnit) private var unit

    func body(content: Content) -> some View {
        if unit == 1 { content } else { content.scaleEffect(unit).frame(width: width * unit, height: height * unit) }
    }
}

extension View {
    /// Achica un dibujo de medidas fijas cuando la isla es una capsula.
    func shrunk(width: CGFloat, height: CGFloat) -> some View { modifier(Shrunk(width: width, height: height)) }
}

/// Bateria con su borne: rellena segun el nivel, o con contorno como en versiones anteriores de macOS.
struct BatteryIcon: View {
    static let green = Color(red: 0.55, green: 0.96, blue: 0.56)
    let level: Double
    var style = BatteryStyle.modern

    private var part: CGFloat { min(max(level, 0), 1) }

    var body: some View {
        HStack(spacing: 1.5) {
            switch style {
            case .modern:
                ZStack(alignment: .leading) {
                    Rectangle().fill(Self.green.opacity(0.35))
                    Rectangle().fill(Self.green).frame(width: 33 * part)
                }
                .frame(width: 33, height: 17)
                .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            case .classic:
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(.white.opacity(0.5), lineWidth: 1.2)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Self.green)
                            .frame(width: max(3, 24.6 * part), height: 8.6)
                            .padding(.leading, 2.2)
                    }
                    .frame(width: 29, height: 13)
            }
            Capsule().fill(style == .modern ? Self.green.opacity(0.5) : .white.opacity(0.5))
                .frame(width: 2, height: style == .modern ? 6 : 5)
        }
    }
}

/// Negro que cubre el vidrio de la isla segun la barra de Ajustes. Arriba siempre es negro,
/// para que se una con el notch.
enum GlassTint {
    struct Values: Equatable {
        var solid, middle, bottom: Double
    }

    static func values(_ amount: Double) -> Values {
        let clear = Values(solid: 0.22, middle: 0.25, bottom: 0)
        let normal = Values(solid: 0.3, middle: 0.75, bottom: 0.3)
        let tinted = Values(solid: 0.4, middle: 0.96, bottom: 0.9)
        let amount = min(max(amount, 0), 1)
        let (from, to, t) = amount < 0.5 ? (clear, normal, amount * 2) : (normal, tinted, amount * 2 - 1)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return Values(solid: mix(from.solid, to.solid), middle: mix(from.middle, to.middle), bottom: mix(from.bottom, to.bottom))
    }

    static func stops(_ amount: Double) -> [Gradient.Stop] {
        let v = values(amount)
        return [.init(color: .black, location: v.solid), .init(color: .black.opacity(v.middle), location: 0.55),
                .init(color: .black.opacity(v.bottom), location: 1)]
    }
}
