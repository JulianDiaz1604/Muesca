import SwiftUI

/// Medidas y simbolo de la transcripcion.
enum TranscriptLook {
    static let symbol = "captions.bubble.fill"
    /// Marca en la isla cerrada.
    static let mark: CGFloat = 17

    static func height(_ state: Transcriber.State) -> CGFloat {
        switch state {
        case .off: return 0
        case .reminding, .needsModel: return 74
        case .failed: return 48
        // Con lugar para un aviso de dos lineas.
        case .running: return 42
        case .preparing, .finishing: return 34
        }
    }

    /// Lo que suma a la pagina de la llamada.
    static func space(_ state: Transcriber.State) -> CGFloat { state == .off ? 0 : height(state) + CallLayout.controlsGap }
}

/// Se esta transcribiendo. El simbolo lo dice sin depender del color.
struct TranscriptMark: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: TranscriptLook.symbol)
            .font(.system(size: size * 0.56, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size * 1.1, height: size)
            .background(CallLayout.red, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
            .help("Transcribiendo. Un clic la detiene.")
    }
}

struct TranscriptButton: View {
    let title: String
    var color = Color.white.opacity(0.14)
    var ink = Color.white
    var height: CGFloat = 28
    let action: () -> Void

    init(_ title: String, color: Color = .white.opacity(0.14), ink: Color = .white, height: CGFloat = 28, action: @escaping () -> Void) {
        self.title = title
        self.color = color
        self.ink = ink
        self.height = height
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink)
                .padding(.horizontal, 12).frame(height: height)
                .background(color, in: Capsule())
                .contentShape(Capsule())
                .fixedSize()
        }
        .buttonStyle(.plain)
    }
}

/// La transcripcion en la pagina de la llamada: el recordatorio, el avance o que esta en marcha.
struct TranscriptBar: View {
    @ObservedObject var transcriber: Transcriber

    private var language: String { transcriber.language.map(SpeechLanguage.short) ?? "" }

    var body: some View {
        Group {
            switch transcriber.state {
            case .off: EmptyView()
            case .reminding:
                ask("Avisa a los demás que vas a transcribir la llamada.", "Se hace en esta Mac. El audio no se guarda.", "Empezar")
            case .needsModel:
                ask("Falta descargar el idioma: \(language).", "Se descarga una sola vez, en Ajustes, Llamadas.", "Abrir Ajustes")
            case .preparing: line("Preparando la transcripción…", action: "Cancelar", transcriber.cancel)
            case .running:
                line("Transcribiendo en \(language)", transcriber.warning ?? (transcriber.micMuted ? "Tu micrófono está silenciado: no se transcribe." : nil),
                     mark: true, action: "Detener") { transcriber.stop() }
            case .finishing: line("Guardando la transcripción…")
            case .failed(let message): failure(message)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: TranscriptLook.height(transcriber.state))
    }

    private func ask(_ title: String, _ detail: String, _ action: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.65))
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                TranscriptButton("Cancelar", action: transcriber.cancel)
                TranscriptButton(action, color: .white, ink: .black, action: transcriber.accept)
            }
        }
    }

    private func line(_ title: String, _ detail: String? = nil, mark: Bool = false, action: String? = nil, _ run: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 9) {
            if mark { TranscriptMark(size: 20) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                if let detail = detail { Text(detail).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(2).minimumScaleFactor(0.85) }
            }
            Spacer(minLength: 0)
            if let action = action { TranscriptButton(action, action: run) }
        }
    }

    private func failure(_ message: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(CallLayout.orange)
            Text(message).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(4).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            TranscriptButton("Listo", action: transcriber.cancel)
        }
    }
}

/// Una transcripcion en el estante. No muestra el texto: la isla se ve por encima de todo.
struct TranscriptIcon: View {
    let daysLeft: Int?

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.14))
            .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
            .overlay { Image(systemName: TranscriptLook.symbol).font(.system(size: 19, weight: .medium)).offset(y: daysLeft == nil ? 0 : -7) }
            .overlay(alignment: .bottom) {
                if let days = daysLeft {
                    Text(days == 1 ? "1 día" : "\(days) días").font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75)).padding(.bottom, 5)
                }
            }
            .frame(width: 46, height: 48)
    }
}

/// Los idiomas que esta Mac reconoce. Se buscan al mostrar la tarjeta.
final class TranscriptLanguages: ObservableObject {
    @Published private(set) var all: [String]
    @Published private(set) var automatic: String?

    init(all: [String] = [], automatic: String? = nil) {
        self.all = all
        self.automatic = automatic
    }

    func load() {
        guard all.isEmpty else { return }
        Task { @MainActor [weak self] in
            let engine = SystemSpeech()
            let found = await engine.languages()
            self?.automatic = SpeechLanguage.automatic(Locale.preferredLanguages, in: found)
            self?.all = found
        }
    }

    var options: [(String, String)] {
        [("", automatic.map { "Automático: \(SpeechLanguage.short($0))" } ?? "Automático")] + all.map { ($0, SpeechLanguage.name($0)) }
    }
}

/// El modelo del idioma elegido. Es uno para toda la app: la descarga sigue aunque se cierre Ajustes.
final class SpeechModel: ObservableObject {
    enum State: Equatable {
        case unknown, ready, missing, downloading(Double), failed, unsupported
    }

    static let shared = SpeechModel()

    @Published private(set) var state = State.unknown
    private(set) var language: String?
    private let engine: SpeechEngine
    /// Cambia con cada eleccion: lo que responde tarde no cuenta.
    private var turn = 0
    private var work: Task<Void, Never>?

    init(engine: SpeechEngine = SystemSpeech()) { self.engine = engine }

    var name: String { language.map(SpeechLanguage.name) ?? "" }

    /// Mira si el idioma esta en la Mac y, si se pide, lo descarga.
    func check(_ choice: String, download: Bool = false) {
        // Volver a abrir Ajustes no interrumpe una descarga.
        if !download, case .downloading = state { return }
        turn += 1
        let turn = self.turn
        work?.cancel()
        work = Task { @MainActor [weak self, engine] in
            let language = await engine.resolve(choice)
            guard self?.turn == turn else { return }
            guard let language = language else {
                self?.state = .unsupported
                return
            }
            let readiness = await engine.readiness(language)
            guard self?.turn == turn else { return }
            self?.language = language
            switch readiness {
            case .ready: self?.state = .ready
            case .unsupported: self?.state = .unsupported
            case .needsModel:
                guard download else {
                    self?.state = .missing
                    return
                }
                self?.state = .downloading(0)
                do {
                    try await engine.download(language) { [weak self] part in
                        guard let self = self, self.turn == turn, case .downloading(let old) = self.state, part > old else { return }
                        self.state = .downloading(min(part, 1))
                    }
                    if self?.turn == turn { self?.state = .ready }
                } catch {
                    if self?.turn == turn { self?.state = .failed }
                }
            }
        }
    }

    /// Para las imagenes de las pruebas.
    func preview(_ state: State, language: String = "es-MX") {
        self.language = language
        self.state = state
    }
}

/// Transcribir llamadas, en Ajustes > Llamadas.
struct TranscriptSettings: View {
    @ObservedObject var settings: Prefs
    @StateObject var languages = TranscriptLanguages()
    @ObservedObject var model = SpeechModel.shared

    var body: some View {
        GroupTitle("Transcripción (experimental)").padding(.top, -5)
        Card {
            SwitchRow(title: "Transcribir llamadas", symbol: TranscriptLook.symbol, isOn: $settings.callTranscribe)
            if settings.callTranscribe {
                if !settings.shelf {
                    RowDivider()
                    HStack(spacing: 12) {
                        Text("Necesita el portapapeles de Muesca: ahí se guarda el texto.")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        TranscriptButton("Encender", height: 26) { settings.shelf = true }
                    }
                    .padding(.vertical, 12)
                }
                RowDivider()
                MenuRow(title: "Idioma", symbol: "globe", selection: $settings.transcriptLanguage, options: options)
                download
                RowDivider()
                MenuRow(title: "Guardar el texto", symbol: "clock", selection: $settings.transcriptDays,
                        options: [(1, "1 día"), (7, "7 días"), (30, "30 días"), (0, "Hasta quitarlo")])
            }
        }
        .onAppear {
            languages.load()
            if settings.callTranscribe { model.check(settings.transcriptLanguage) }
        }
        .onChange(of: settings.callTranscribe) { _, on in if on { model.check(settings.transcriptLanguage) } }
        // Una region que ya no se ofrece pasa a la mas cercana del mismo idioma.
        .onChange(of: languages.all) { _, all in
            let chosen = settings.transcriptLanguage
            guard !chosen.isEmpty, !all.isEmpty, !all.contains(chosen) else { return }
            settings.transcriptLanguage = SpeechLanguage.automatic([chosen], in: all) ?? ""
        }
        // Elegir un idioma ya es pedirlo: se descarga ahi mismo.
        .onChange(of: settings.transcriptLanguage) { _, choice in model.check(choice, download: true) }
        Caption("Agrega un botón a la página de la llamada. Nunca empieza sola: la enciendes tú en cada llamada, y conviene avisar a los demás. La voz se reconoce en esta Mac y el audio no se guarda. El texto queda en Portapapeles, puede tener errores y se borra solo al vencer.")
    }

    private static var unsupported: String {
        if #available(macOS 26, *) { return "Esta Mac no reconoce este idioma. Elige otro." }
        return Transcriber.needsSystem
    }

    /// Como va el idioma elegido.
    @ViewBuilder
    private var download: some View {
        switch model.state {
        case .unknown: EmptyView()
        case .ready: status("Listo para usar en esta Mac.")
        case .missing: status("Falta descargar \(model.name).", "Descargar")
        case .downloading(let part):
            status("Descargando \(model.name), \(Int(part * 100)) %")
            ProgressView(value: part).progressViewStyle(.linear).tint(.white).padding(.bottom, 12)
        case .failed: status("No se pudo descargar \(model.name). Revisa la conexión.", "Reintentar")
        case .unsupported: status(Self.unsupported)
        }
    }

    private func status(_ text: String, _ action: String? = nil) -> some View {
        HStack(spacing: 12) {
            Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let action = action { TranscriptButton(action, height: 26) { model.check(settings.transcriptLanguage, download: true) } }
        }
        .padding(.bottom, 12)
    }

    /// El idioma elegido se ve aunque la lista todavia no haya llegado.
    private var options: [(String, String)] {
        let found = languages.options, chosen = settings.transcriptLanguage
        return found.contains { $0.0 == chosen } ? found : found + [(chosen, SpeechLanguage.name(chosen))]
    }
}
