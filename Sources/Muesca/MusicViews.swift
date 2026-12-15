import AppKit
import CoreAudio
import SwiftUI

extension NowPlaying {
    /// Color de la cancion para las ondas y los avisos; blanco sin caratula.
    var tint: Color { artworkColor.map { Color(nsColor: $0) } ?? .white }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image = image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.white.opacity(0.12)
                    Image(systemName: "music.note").font(.system(size: size * 0.45))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// Ondas pintadas con los colores de la caratula.
struct Waveform: View {
    static let bar: CGFloat = 2
    static let gap: CGFloat = 2

    let active: Bool
    var image: NSImage?
    var bars = 6

    private var width: CGFloat { CGFloat(bars) * (Self.bar + Self.gap) - Self.gap }

    var body: some View {
        GeometryReader { geo in
            // La cancion nueva entra encima de la anterior, sin pasar por blanco.
            ZStack { colors }
                .animation(.easeInOut(duration: 0.6), value: image.map(ObjectIdentifier.init))
                .mask { shape(height: geo.size.height) }
        }
        .frame(width: width)
    }

    @ViewBuilder
    private var colors: some View {
        if let image = image {
            Image(nsImage: image).resizable()
                .blur(radius: 4, opaque: true)
                .saturation(1.2)
                .brightness(0.12)
                .id(ObjectIdentifier(image))
                .transition(.opacity)
        } else {
            Color.white
        }
    }

    private func shape(height: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: Self.gap) {
                ForEach(0..<bars, id: \.self) { i in
                    let wave = active ? LiveWaves.shared.level(i, of: bars) ?? abs(sin(t * (3.1 + Double(i) * 0.9) + Double(i))) : 0
                    Capsule().frame(width: Self.bar, height: active ? Self.bar + (height - Self.bar) * wave : Self.bar)
                }
            }
            .frame(width: width, height: height)
        }
    }
}

final class MarqueeClock: ObservableObject {
    private(set) var start = Date()
    private(set) var text = ""

    func elapsed(for text: String, at date: Date) -> Double {
        if text != self.text {
            self.text = text
            start = date
        }
        return date.timeIntervalSince(start)
    }
}

/// Texto que se desplaza cuando no cabe.
struct Marquee: View {
    static let gap: CGFloat = 50
    private static let pause = 2.0
    private static let speed = 30.0

    let text: String
    let font: NSFont
    var centered = false
    @StateObject private var clock = MarqueeClock()

    static func width(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }

    static func offset(elapsed: Double, textWidth: CGFloat, width: CGFloat) -> CGFloat {
        guard textWidth > width else { return 0 }
        let travel = Double(textWidth + gap)
        let phase = elapsed.truncatingRemainder(dividingBy: pause + travel / speed)
        return phase <= pause ? 0 : -CGFloat((phase - pause) * speed)
    }

    var body: some View {
        let textWidth = Self.width(text, font)
        GeometryReader { geo in
            if textWidth <= geo.size.width {
                label.frame(width: geo.size.width, height: geo.size.height,
                            alignment: centered ? .center : .leading)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let offset = Marquee.offset(elapsed: clock.elapsed(for: text, at: context.date),
                                                textWidth: textWidth, width: geo.size.width)
                    HStack(spacing: 0) {
                        label
                        Text("\u{00B7}").font(Font(font)).frame(width: Marquee.gap)
                        label
                    }
                    .offset(x: offset)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                    .clipped()
                    .mask {
                        // Quieto, el comienzo del texto se lee completo.
                        LinearGradient(stops: [
                            .init(color: offset < 0 ? .clear : .black, location: 0),
                            .init(color: .black, location: 0.05),
                            .init(color: .black, location: 0.92),
                            .init(color: .clear, location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
                }
            }
        }
        .frame(height: ceil(font.ascender - font.descender))
    }

    private var label: some View {
        Text(text).font(Font(font)).lineLimit(1).fixedSize()
    }
}

/// Posicion mientras se arrastra la barra; el salto se manda al soltar.
/// No se usa @State porque su macro no viene en Command Line Tools.
final class Scrub: ObservableObject {
    @Published var position: Double?
}

struct ProgressBar: View {
    let position: Double
    let duration: Double
    let onDrag: (Double) -> Void
    let onRelease: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let fraction = duration > 0 ? min(max(position / duration, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.13))
                Rectangle().fill(.white.opacity(0.5)).frame(width: geo.size.width * fraction)
            }
            .frame(height: 6)
            .clipShape(Capsule())
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { onDrag(seconds($0.location.x, geo.size.width)) }
                    .onEnded { onRelease(seconds($0.location.x, geo.size.width)) }
            )
        }
        .frame(height: 18)
    }

    private func seconds(_ x: CGFloat, _ width: CGFloat) -> Double {
        Double(min(max(x / max(width, 1), 0), 1)) * duration
    }
}

final class Hover: ObservableObject {
    @Published var inside = false
}

struct ControlButton: View {
    /// Distancia entre los centros de los botones.
    static let width: CGFloat = 71.25

    let symbol: String
    let size: CGFloat
    let dimmed: Bool
    var tint = Color.white
    let label: String
    var width = Self.width
    let action: () -> Void
    @StateObject private var hover = Hover()

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint.opacity(dimmed ? 0.4 : 1))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: width, height: 28)
                .background {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(.white.opacity(hover.inside ? 0.1 : 0))
                        .frame(width: 47, height: 45)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .onHover { hover.inside = $0 }
        .animation(.easeOut(duration: 0.15), value: hover.inside)
    }
}

/// Reproductor abierto. Pensado para un ancho de 344 puntos.
struct MusicView: View {
    @ObservedObject var media: NowPlaying
    @ObservedObject var settings: Prefs
    /// Tarjeta de la pantalla de bloqueo: caratula mas grande, y textos y ondas mas claros.
    var card = false
    /// Solo los textos y los controles, con la caratula grande aparte.
    var compact = false
    /// Isla abierta en una pantalla sin notch, de 320 puntos de ancho.
    var narrow = false
    /// Para animar la caratula; nulo la deja fija.
    var motion: MotionArtwork?
    var glassArtwork = false
    var onArtwork: (() -> Void)?
    @StateObject private var scrub = Scrub()

    var body: some View {
        if let track = media.track, media.showsVideo {
            video(track)
        } else if let track = media.track {
            VStack(spacing: 0) {
                if compact {
                    title(track).padding(.horizontal, 22)
                } else {
                    header(track).padding(.horizontal, card ? 21 : narrow ? 10 : 0).padding(.top, narrow ? 5 : 0)
                }
                progress(track).padding(.top, compact ? 9 : (card ? 13 : narrow ? 18 : 10)).padding(.horizontal, card ? 28 : narrow ? 5 : 0)
                controls(track).padding(.top, compact ? 18 : (card ? 23 : narrow ? 19 : 17))
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.title2)
                Text("Nada sonando").font(.system(size: 12))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Videos del navegador: miniatura ancha y saltos de 5 segundos, sin barra de avance.
    private func video(_ track: Track) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: media.artwork ?? NSImage()).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 92, height: 51)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Marquee(text: track.title, font: .systemFont(ofSize: 13, weight: .semibold))
                    Marquee(text: track.artist, font: .systemFont(ofSize: 13))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .padding(.top, 25)
                .frame(height: 51, alignment: .center)
            }
            HStack(spacing: 4) {
                Image(systemName: "play.rectangle.fill").font(.system(size: 9))
                Text("YouTube").font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(Color(red: 0.78, green: 0.34, blue: 0.34))
            .frame(width: 92, height: 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 5)
            HStack(spacing: 68 - ControlButton.width) {
                control("gobackward.5", size: 18, label: "Retroceder 5 segundos") { media.skip(by: -5) }
                control(track.playing ? "pause.fill" : "play.fill", size: 29,
                        label: track.playing ? "Pausar" : "Reproducir", media.playPause)
                control("goforward.5", size: 18, label: "Adelantar 5 segundos") { media.skip(by: 5) }
            }
            .frame(height: 28)
            .padding(.top, 18)
        }
        .padding(.top, 13.5)
    }

    private var artworkSize: CGFloat { card ? 62 : narrow ? 44 : 56 }

    @ViewBuilder
    private var artwork: some View {
        if glassArtwork, #available(macOS 26, *) {
            Artwork(image: media.artwork, size: artworkSize)
                .opacity(0.72)
                .background { LensGlass(look: .bright, radius: artworkSize * 0.28) }
        } else if let motion = motion {
            MotionCover(motion: motion, image: media.artwork, size: artworkSize, on: settings.islandMotion)
        } else {
            Artwork(image: media.artwork, size: artworkSize)
        }
    }

    /// Titulo y artista centrados, con las ondas a la derecha.
    private func title(_ track: Track) -> some View {
        VStack(spacing: 1) {
            HStack(spacing: 0) {
                Text(track.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                badge(track)
            }
            Text(track.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
        .frame(height: 34)
        .overlay(alignment: .trailing) {
            Waveform(active: track.playing, image: nil).opacity(0.7).frame(height: 14).padding(.trailing, 6)
        }
    }

    private func header(_ track: Track) -> some View {
        HStack(alignment: .bottom, spacing: narrow ? 20 : 16) {
            if let open = onArtwork {
                Button(action: open) { artwork }.buttonStyle(.plain).accessibilityLabel("Ver la carátula grande")
            } else {
                artwork
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
                    Marquee(text: track.title, font: font).frame(maxWidth: Marquee.width(track.title, font))
                    badge(track)
                    Spacer(minLength: 0)
                }
                Marquee(text: track.artist, font: .systemFont(ofSize: 13))
                    .foregroundStyle(.white.opacity(card ? 0.85 : 0.5))
            }
            .padding(.bottom, 1.5)
            Waveform(active: track.playing, image: card ? nil : media.waves)
                .opacity(card ? 0.7 : 1)
                .frame(height: 14)
                .frame(height: narrow ? 40 : 52, alignment: .center)
                .frame(height: narrow ? 44 : 56, alignment: .top)
                .padding(.trailing, narrow ? 0 : 6)
        }
        .frame(height: artworkSize)
    }

    @ViewBuilder
    private func badge(_ track: Track) -> some View {
        if settings.explicitBadge {
            ExplicitBadge(track: track, tint: settings.explicitMatchesSong ? media.tint : .white.opacity(card ? 0.75 : 0.5))
        }
    }

    private func progress(_ track: Track) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let position = scrub.position ?? media.position(at: context.date)
            HStack(spacing: 0) {
                Text(time(position)).frame(width: 33, alignment: .leading).padding(.leading, 3)
                ProgressBar(
                    position: position, duration: track.duration,
                    onDrag: { scrub.position = $0 },
                    onRelease: {
                        media.seek(to: $0)
                        scrub.position = nil
                    }
                )
                Text((card ? "-" : "") + time(track.duration - position)).frame(width: 32, alignment: .trailing).padding(.trailing, 3)
            }
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(card ? 0.65 : 0.5))
        }
    }

    private func controls(_ track: Track) -> some View {
        HStack(spacing: 0) {
            extra(track)
            control("backward.fill", size: 17, label: "Anterior", media.previous)
            control(track.playing ? "pause.fill" : "play.fill", size: 29,
                    label: track.playing ? "Pausar" : "Reproducir", media.playPause)
            control("forward.fill", size: 17, label: "Siguiente", media.next)
            output
        }
        .frame(width: narrow ? 295 : 344, height: 28)
    }

    @ViewBuilder
    private var output: some View {
        let symbol = Audio.currentSymbol
        if settings.headphones3D, settings.playerHeadphones3D, let model = HeadphoneModel(symbol: symbol) {
            Button { OutputMenu.shared.show() } label: {
                SpinningHeadphones(model: model, size: 30, turn: 8).frame(width: buttonWidth, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Salida de audio")
        } else {
            control(symbol, size: 19, dimmed: true, label: "Salida de audio") { OutputMenu.shared.show() }
        }
    }

    @ViewBuilder
    private func extra(_ track: Track) -> some View {
        switch settings.leftButton {
        case .favorite:
            if let favorite = track.favorite {
                ControlButton(symbol: "star.fill", size: 20, dimmed: !favorite,
                              tint: favorite && settings.favoriteMatchesSong ? media.tint : .white,
                              label: favorite ? "Quitar de favoritos" : "Marcar como favorita", width: buttonWidth, action: media.toggleFavorite)
            } else {
                blank
            }
        case .shuffle where track.scripted:
            control("shuffle", size: 15, dimmed: !track.shuffle, label: "Aleatorio", media.toggleShuffle)
        case .repeating where track.scripted:
            control("repeat", size: 15, dimmed: !track.repeating, label: "Repetir", media.toggleRepeat)
        case .shuffle, .repeating, .none:
            blank
        }
    }

    private var blank: some View { Color.clear.frame(width: buttonWidth, height: 28) }

    private func control(_ symbol: String, size: CGFloat, dimmed: Bool = false, label: String,
                         _ action: @escaping () -> Void) -> some View {
        ControlButton(symbol: symbol, size: size, dimmed: dimmed, label: label, width: buttonWidth, action: action)
    }

    private var buttonWidth: CGFloat { narrow ? 59 : card ? 65.5 : ControlButton.width }

    private func time(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Menu para elegir por donde sale el audio.
final class OutputMenu: NSObject {
    static let shared = OutputMenu()

    func show() {
        let menu = NSMenu()
        let current = Audio.device
        for device in Audio.outputDevices {
            let item = menu.addItem(withTitle: device.name, action: #selector(pick(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(device.id)
            item.state = device.id == current ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func pick(_ item: NSMenuItem) {
        Audio.select(AudioDeviceID(item.tag))
    }
}
