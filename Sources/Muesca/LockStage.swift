import AppKit
import CoreImage
import SwiftUI
import Vision

/// Estado de la pantalla de bloqueo. Cada bloqueo empieza con la tarjeta sola.
final class LockModel: ObservableObject {
    let island: IslandModel
    let lyrics: LyricsService
    var motion: MotionArtwork { island.motion }
    /// Caratula grande, en lugar del fondo de pantalla.
    @Published var open = false
    @Published var showsLyrics = false
    /// Caratula en toda la pantalla.
    @Published var full = false
    /// Ancho de la pantalla dividido por su alto.
    var aspect: CGFloat = 1.6 { didSet { motion.frames.aspect = aspect } }
    @Published var mac: MacBattery?
    @Published var headphones: HUDLevel?
    /// Figura principal de la caratula, recortada, para dibujarla delante del reloj.
    @Published var figure: NSImage?
    /// Los dos fondos de la caratula: solo sus colores, y la imagen seguida en espejo a los lados.
    @Published private(set) var blurred: NSImage?
    @Published private(set) var sides: NSImage?

    init(island: IslandModel, lyrics: LyricsService = LyricsService()) {
        self.island = island
        self.lyrics = lyrics
    }

    var settings: Prefs { island.settings }
    var media: NowPlaying { island.media }
    var hasLyrics: Bool { settings.lockLyrics && !lyrics.lines.isEmpty }
    /// La caratula grande necesita una cancion con imagen.
    var canOpen: Bool { media.track != nil && media.artwork != nil && !media.showsVideo }
    var isOpen: Bool { open && canOpen }
    var lyricsOpen: Bool { isOpen && showsLyrics && hasLyrics && !full }
    /// La caratula animada va de fondo, oscurecida, y a pantalla completa con todo su brillo.
    var motionOpen: Bool { settings.lockMotion && isOpen && !lyricsOpen }

    /// Letra y pantalla completa se turnan: elegir una deja la otra.
    func toggleLyrics() {
        showsLyrics = full || !showsLyrics
        full = false
    }

    func reset() {
        open = false
        showsLyrics = false
        full = false
        figure = nil
        blurred = nil
        sides = nil
        lyrics.clear()
        motion.show(false)
        motion.clear()
    }

    /// Prepara los fondos de la caratula nueva fuera del hilo principal.
    func prepare(_ image: NSImage?) {
        figure = nil
        guard let image = image else { return }
        let depth = settings.lockDepth
        let aspect = aspect
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let blurred = ArtworkLayers.blurred(image)
            let show: (@escaping (LockModel) -> Void) -> Void = { change in
                DispatchQueue.main.async {
                    guard let self = self, self.media.artwork === image else { return }
                    change(self)
                }
            }
            show { $0.blurred = blurred }
            let sides = ArtworkLayers.sides(image, aspect: aspect)
            show { $0.sides = sides }
            guard depth else { return }
            let figure = ArtworkLayers.figure(image)
            show { $0.figure = figure }
        }
    }
}

enum ArtworkLayers {
    private static let context = CIContext()

    /// Copia chica y muy desenfocada, repetida en espejo para que no tenga bordes. Al agrandarla
    /// queda suave y cuesta poco moverla.
    static func blurred(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = 160 / CGFloat(max(cg.width, 1))
        let small = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let size = small.extent.size
        let across = small.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -2 * size.width, y: 0)).composited(over: small)
        let tile = across.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -2 * size.height)).composited(over: across)
        let output = tile.clampedToExtent().applyingGaussianBlur(sigma: 9)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25]).cropped(to: tile.extent)
        return context.createCGImage(output, from: tile.extent).map { NSImage(cgImage: $0, size: tile.extent.size) }
    }

    /// La caratula seguida en espejo hasta llenar una pantalla de esa proporcion.
    static func sides(_ image: NSImage, aspect: CGFloat) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(800 / CGFloat(max(cg.width, 1)), 1)
        return sides(CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: scale, y: scale)), aspect: aspect)
            .map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    /// El desenfoque empieza en cero junto a la caratula y crece hacia los bordes, asi no se ve la union.
    static func sides(_ small: CIImage, aspect: CGFloat) -> CGImage? {
        let size = small.extent.size
        let right = small.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -2 * size.width, y: 0))
        let left = small.transformed(by: CGAffineTransform(scaleX: -1, y: 1))
        let row = small.composited(over: left).composited(over: right)
        let reach = max((size.height * aspect - size.width) / 2, 0)
        let visible = row.extent.intersection(CGRect(x: -reach, y: 0, width: size.width + 2 * reach, height: size.height)).integral
        let ramp = size.width * 0.16
        let mask = fade(from: 0, to: -ramp).applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: fade(from: size.width, to: size.width + ramp)])
        let output = row.clampedToExtent().applyingFilter("CIMaskedVariableBlur", parameters: ["inputMask": mask.cropped(to: row.extent), kCIInputRadiusKey: size.width / 70])
        return context.createCGImage(output, from: visible)
    }

    /// De negro a blanco, en horizontal.
    private static func fade(from start: CGFloat, to end: CGFloat) -> CIImage {
        CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: start, y: 0), "inputPoint1": CIVector(x: end, y: 0),
                                                        "inputColor0": CIColor.black, "inputColor1": CIColor.white])!.outputImage!
    }

    /// Recorta la figura principal. Nulo si no hay, o si taparia demasiado la hora.
    static func figure(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg)
        guard (try? handler.perform([request])) != nil, let result = request.results?.first,
              let mask = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) else { return nil }
        let shape = CIImage(cvPixelBuffer: mask)
        guard let cover = coverage(shape, in: LockLayout.clockInArtwork(shape.extent)), allows(coverage: cover) else { return nil }
        let cut = CIImage(cgImage: cg).applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: shape])
        return context.createCGImage(cut, from: cut.extent).map { NSImage(cgImage: $0, size: image.size) }
    }

    static func allows(coverage: Double) -> Bool { coverage > 0.01 && coverage < 0.15 }

    private static func coverage(_ mask: CIImage, in rect: CGRect) -> Double? {
        guard let average = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: mask, kCIInputExtentKey: CIVector(cgRect: rect)])?.outputImage
        else { return nil }
        var pixel = [Float](repeating: 0, count: 4)
        context.render(average, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return Double(pixel[0])
    }
}

/// Medidas de la pantalla de bloqueo, tomadas en una de 1800 por 1169 puntos.
struct LockLayout {
    let size: CGSize
    var unit: CGFloat { size.height / 1169 }

    var dateY: CGFloat { 125 * unit }
    var clockY: CGFloat { 220 * unit }
    var widgetsY: CGFloat { 328 * unit }
    var cover: CGFloat { 496 * unit }
    var coverRadius: CGFloat { 16 * unit }
    var centerY: CGFloat { 586 * unit }
    /// Con la letra, la caratula y la tarjeta se corren a la izquierda.
    var lyricsShift: CGFloat { size.width * 0.24 }
    var lyricsX: CGFloat { size.width / 2 + 17 * unit }
    var lyricsWidth: CGFloat { min(545 * unit, size.width - lyricsX - 40) }
    var lyricsHeight: CGFloat { 800 * unit }

    /// Centro de la tarjeta. `position` va de 0, abajo, a 1, arriba.
    func cardY(open: Bool, position: Double) -> CGFloat {
        open ? 944 * unit : (792 + (Prefs.lockPositionDefault - position) * 440) * unit
    }

    /// Ventana de la tarjeta, con margen para su sombra. Va en puntos enteros porque macOS redondea
    /// las ventanas, y una posicion con decimales nunca coincide con la real.
    func cardFrame(on screen: CGRect, open: Bool, lyrics: Bool, position: Double) -> CGRect {
        let margin: CGFloat = 49
        let width = LockCard.size.width + margin * 2, height = LockCard.size.height + margin * 2
        let x = size.width / 2 - (lyrics ? lyricsShift : 0)
        return CGRect(x: (screen.minX + x - width / 2).rounded(), y: (screen.maxY - cardY(open: open, position: position) - height / 2).rounded(),
                      width: width, height: height)
    }

    /// Zona de la hora dentro de una caratula tan alta como la pantalla.
    static func clockInArtwork(_ art: CGRect) -> CGRect {
        CGRect(x: art.midX - art.width * 0.16, y: art.maxY - art.height * 0.24, width: art.width * 0.32, height: art.height * 0.1)
    }
}

/// Todo lo que no recibe clics: fondo, reloj, datos, caratula grande y letra.
struct LockStage: View {
    @ObservedObject var model: LockModel
    @ObservedObject var island: IslandModel
    @ObservedObject var lyrics: LyricsService
    @ObservedObject var motion: MotionArtwork

    static let change = Animation.spring(response: 0.6, dampingFraction: 0.86)

    var body: some View {
        GeometryReader { geo in
            let layout = LockLayout(size: geo.size)
            ZStack {
                if model.isOpen {
                    LockBackdrop(model: model, motion: motion, layout: layout).transition(.opacity)
                }
                // Con la caratula grande queda solo la hora.
                if !model.isOpen, model.settings.lockWidgets || model.settings.lockFocus {
                    LockWidgets(model: model, island: island, weather: island.weather)
                        .scaleEffect(layout.unit)
                        .position(x: geo.size.width / 2, y: layout.widgetsY)
                        .transition(.opacity)
                }
                cover(layout)
                if model.lyricsOpen {
                    LyricsView(lines: lyrics.lines, media: model.media, offset: model.settings.lyricsOffset, unit: layout.unit)
                        .frame(width: layout.lyricsWidth, height: layout.lyricsHeight)
                        .position(x: layout.lyricsX + layout.lyricsWidth / 2, y: layout.centerY)
                        .transition(.opacity.combined(with: .offset(x: 30)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(Self.change, value: model.isOpen)
        .animation(Self.change, value: model.lyricsOpen)
        .animation(.easeInOut(duration: 0.7), value: model.full)
    }

    /// Sale de la caratula chica de la tarjeta y crece hasta el centro.
    @ViewBuilder
    private func cover(_ layout: LockLayout) -> some View {
        if let image = model.media.artwork, model.isOpen {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: layout.cover, height: layout.cover)
                .clipShape(RoundedRectangle(cornerRadius: layout.coverRadius, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 26, y: 12)
                .id(ObjectIdentifier(image))
                .transition(.opacity)
                .opacity(model.full ? 0 : 1)
                .scaleEffect(model.full ? 1.12 : 1)
                .position(x: layout.size.width / 2 - (model.lyricsOpen ? layout.lyricsShift : 0), y: layout.centerY)
                .animation(.easeInOut(duration: 0.5), value: ObjectIdentifier(image))
                .transition(.modifier(active: Grown(amount: 62 / layout.cover, y: layout.cardY(open: false, position: model.settings.lockPosition) - layout.centerY, opacity: 0),
                                      identity: Grown(amount: 1, y: 0, opacity: 1)))
        }
    }

    private struct Grown: ViewModifier {
        let amount: CGFloat
        let y: CGFloat
        let opacity: Double
        func body(content: Content) -> some View { content.scaleEffect(amount).offset(x: amount < 1 ? -120 : 0, y: y).opacity(opacity) }
    }
}

/// Fondo con los colores de la caratula, y el reloj encima.
private struct LockBackdrop: View {
    @ObservedObject var model: LockModel
    @ObservedObject var motion: MotionArtwork
    let layout: LockLayout

    var body: some View {
        ZStack {
            picture(sharp: true)
            Color.black.opacity(model.full ? 0.12 : 0.42)
            // Bordes apenas mas oscuros, para que la imagen no termine de golpe.
            Rectangle().strokeBorder(.black.opacity(model.full ? 0.15 : showsMotion ? 0.35 : 0), lineWidth: 24 * layout.unit).blur(radius: 26 * layout.unit)
            LockClock(layout: layout, bright: model.full) { picture(sharp: false) }
            if model.full, !showsMotion, model.settings.lockDepth, let figure = model.figure {
                square(figure).transition(.opacity)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .clipped()
    }

    private var showsMotion: Bool { motion.ready && model.motionOpen }

    /// El reloj solo necesita los colores, asi que usa la copia chica del video.
    private func picture(sharp: Bool) -> some View {
        ZStack {
            Color.black
            if let blurred = model.blurred {
                DriftingColors(image: blurred).id(ObjectIdentifier(blurred)).transition(.opacity)
            }
            if model.full, let image = model.media.artwork {
                mirrored(image).id(ObjectIdentifier(image)).transition(.opacity)
            }
            if showsMotion {
                ZStack {
                    MotionSides(frames: motion.frames).frame(width: layout.size.width, height: layout.size.height)
                    if sharp {
                        MotionPlayer(player: motion.player).frame(width: layout.size.height, height: layout.size.height)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .clipped()
        .animation(.easeInOut(duration: 0.6), value: showsMotion)
        .animation(.easeInOut(duration: 0.9), value: model.blurred.map(ObjectIdentifier.init))
    }

    private func square(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            .frame(width: layout.size.height, height: layout.size.height)
            .clipped()
    }

    /// La caratula va entera al centro, y a los lados sigue en espejo y desenfocada.
    private func mirrored(_ image: NSImage) -> some View {
        ZStack {
            if let sides = model.sides {
                Image(nsImage: sides).resizable().interpolation(.high)
                    .frame(width: layout.size.width, height: layout.size.height)
            }
            square(image).mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                       .init(color: .black, location: 0.96), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
    }
}

/// Dos copias desenfocadas que giran despacio en sentidos opuestos.
private struct DriftingColors: View {
    let image: NSImage

    var body: some View {
        GeometryReader { geo in
            let side = hypot(geo.size.width, geo.size.height) * 1.15
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                ZStack {
                    layer(side).rotationEffect(.degrees((t * 4).truncatingRemainder(dividingBy: 360)))
                    layer(side * 1.5).rotationEffect(.degrees(-(t * 2.6).truncatingRemainder(dividingBy: 360)))
                        .offset(x: geo.size.width * 0.22 * sin(t / 11), y: geo.size.height * 0.2 * cos(t / 13))
                        .opacity(0.5)
                }
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
    }

    private func layer(_ side: CGFloat) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).frame(width: side, height: side)
    }
}

/// Fecha y hora con los colores de lo que tienen detras, aclarados.
private struct LockClock<Behind: View>: View {
    let layout: LockLayout
    let bright: Bool
    private let face = ClockFace.current
    private var gain: Double { bright ? 1.67 : 1.3 }

    init(layout: LockLayout, bright: Bool, @ViewBuilder behind: () -> Behind) {
        self.layout = layout
        self.bright = bright
        self.behind = behind()
    }

    private let behind: Behind

    var body: some View {
        TimelineView(.everyMinute) { context in
            ZStack {
                behind
                    .blur(radius: 5)
                    // Juntos multiplican la luz del fondo sin lavar el color.
                    .brightness((gain - 1) / (2 * gain)).contrast(gain)
                    .overlay(Color.white.opacity(bright ? 0.12 : 0.26))
                    .mask { texts(context.date) }
                // Luz fina en el borde de arriba de los numeros.
                texts(context.date).foregroundStyle(.white.opacity(0.4))
                    .mask {
                        Rectangle().overlay { texts(context.date).offset(y: 1.2).blendMode(.destinationOut) }.compositingGroup()
                    }
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }

    private func texts(_ date: Date) -> some View {
        ZStack {
            Text(LockDate.day(date)).font(face.dateFont(31 * layout.unit))
                .position(x: layout.size.width / 2, y: layout.dateY)
            Text(LockDate.time(date)).font(face.timeFont(163 * layout.unit))
                .position(x: layout.size.width / 2, y: layout.clockY)
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }
}

enum LockDate {
    /// La hora en el formato de la region, sin a. m. ni p. m., como el reloj de macOS.
    static func time(_ date: Date, locale: Locale = .autoupdatingCurrent, zone: TimeZone = .autoupdatingCurrent) -> String {
        let format = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: locale) ?? "H:mm"
        let twelve = format.contains("h") || format.contains("K")
        return text(date, twelve ? "h:mm" : "HH:mm", locale, zone)
    }

    static func day(_ date: Date, locale: Locale = .autoupdatingCurrent, zone: TimeZone = .autoupdatingCurrent) -> String {
        text(date, DateFormatter.dateFormat(fromTemplate: "EEEdMMM", options: 0, locale: locale) ?? "EEE d MMM", locale, zone)
            .replacingOccurrences(of: ",", with: "")
    }

    private static func text(_ date: Date, _ format: String, _ locale: Locale, _ zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

/// Clima, baterias y concentracion debajo del reloj. Cada dato aparece solo si se conoce.
struct LockWidgets: View {
    @ObservedObject var model: LockModel
    @ObservedObject var island: IslandModel
    @ObservedObject var weather: WeatherService

    var body: some View {
        HStack(spacing: 27) {
            if model.settings.lockWidgets {
                if model.settings.weather, let forecast = weather.forecast, Date().timeIntervalSince(forecast.date) < 6 * 3600 {
                    item(Sky.symbol(forecast.code, day: forecast.isDay), Temperature.text(forecast.temperature))
                }
                if let mac = model.mac { item(mac.symbol, "\(mac.percent)%") }
                if let level = model.headphones { item(level.symbol, "\(level.percent)%") }
            }
            if model.settings.lockFocus {
                if let focus = island.focus {
                    item(focus.availableSymbol, focus.title)
                } else if island.focused {
                    // Ya estaba activo al abrir Muesca, y no se sabe cual es.
                    item("moon.fill", "Concentración")
                }
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: 6)
        .fixedSize()
    }

    private func item(_ symbol: String, _ text: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).symbolRenderingMode(.hierarchical)
            if let text = text { Text(text).font(.system(size: 20, weight: .semibold).monospacedDigit()) }
        }
    }
}

/// Cerrar, letra y pantalla completa, arriba a la izquierda.
struct LockButtons: View {
    static let height: CGFloat = 46
    @ObservedObject var model: LockModel
    @ObservedObject var lyrics: LyricsService

    var body: some View {
        HStack(spacing: 2) {
            button("xmark", "Cerrar", on: false) { model.open = false; model.full = false }
            if model.hasLyrics {
                button("quote.bubble", "Letra", on: model.lyricsOpen) { model.toggleLyrics() }
            }
            button("tv", "Pantalla completa", on: model.full) { model.full.toggle() }
        }
        .padding(.horizontal, 4).padding(.vertical, 3.5)
        .background { LockGlass(settings: model.settings, radius: 22.25) }
        .animation(.snappy, value: model.hasLyrics)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }

    private func button(_ symbol: String, _ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        LockButton(symbol: symbol, label: label, on: on, action: action)
    }
}

private struct LockButton: View {
    let symbol: String
    let label: String
    let on: Bool
    let action: () -> Void
    @StateObject private var hover = Hover()

    var body: some View {
        Button(action: action) {
            // Contorno cuando esta apagado y relleno cuando esta elegido.
            Image(systemName: symbol).symbolVariant(on ? .fill : .none).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(on || hover.inside ? 1 : 0.85))
                .frame(width: 37.5, height: 37.5)
                .background(.white.opacity(hover.inside ? 0.15 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
        .onHover { hover.inside = $0 }
        .animation(.easeOut(duration: 0.15), value: hover.inside)
    }
}
