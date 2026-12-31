import AVFoundation
import Speech

/// Texto de un tramo de audio. Los tiempos cuentan desde el primer sonido entregado.
struct SpeechResult: Equatable {
    let start: Double
    let end: Double
    let text: String
    let isFinal: Bool
}

enum SpeechReadiness: Equatable {
    case ready
    /// Hay que descargar el modelo del idioma.
    case needsModel
    case unsupported
}

/// Un reconocimiento en curso. Se usa desde el hilo principal.
protocol SpeechStream: AnyObject {
    func feed(_ chunk: AudioChunk)
    /// Termina de reconocer lo entregado.
    func finish() async
    func cancel()
}

/// Reconoce voz solo en esta Mac. Los resultados llegan en el hilo principal.
protocol SpeechEngine: AnyObject {
    func languages() async -> [String]
    /// El idioma elegido, o el del sistema si esta vacio. Si falta su region, otra del mismo idioma. Nulo si no se puede reconocer.
    func resolve(_ choice: String) async -> String?
    func readiness(_ language: String) async -> SpeechReadiness
    func download(_ language: String, progress: @escaping (Double) -> Void) async throws
    func open(_ language: String, heard: @escaping (SpeechResult) -> Void, failed: @escaping () -> Void) async throws -> SpeechStream
}

enum SpeechLanguage {
    private static let spanish = Locale(identifier: "es")

    /// "español (México)".
    static func name(_ id: String) -> String { spanish.localizedString(forIdentifier: id) ?? id }

    /// "español".
    static func short(_ id: String) -> String {
        Locale(identifier: id).language.languageCode.flatMap { spanish.localizedString(forLanguageCode: $0.identifier) } ?? id
    }

    /// El primero de los idiomas del sistema que se pueda reconocer.
    static func automatic(_ preferred: [String], in supported: [String]) -> String? {
        for id in preferred {
            if let same = supported.first(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) { return same }
            let code = Locale(identifier: id).language.languageCode
            // Otra region del mismo idioma sirve. Para el espanol de America, mejor una de America.
            let near = supported.filter { Locale(identifier: $0).language.languageCode == code }
            if let found = near.first(where: { ["es-MX", "en-US", "pt-BR", "fr-FR", "de-DE", "zh-CN"].contains($0) }) ?? near.first { return found }
        }
        return nil
    }
}

/// Pasa el sonido al formato que pide el reconocedor. Cambia de conversor si cambia la entrada.
final class AudioFitter {
    let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(format: AVAudioFormat) { self.format = format }

    func fit(_ chunk: AudioChunk) -> AVAudioPCMBuffer? {
        guard !chunk.samples.isEmpty, let input = AVAudioFormat(standardFormatWithSampleRate: chunk.rate, channels: 1),
              let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(chunk.samples.count)),
              let data = source.floatChannelData else { return nil }
        source.frameLength = source.frameCapacity
        chunk.samples.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!, count: $0.count) }
        if converter?.inputFormat != input {
            converter = AVAudioConverter(from: input, to: format)
            // Sin relleno: cada tramo sigue al anterior sin adelantarse.
            converter?.primeMethod = .none
        }
        let room = AVAudioFrameCount(chunk.seconds * format.sampleRate) + 64
        guard let converter = converter, let target = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return nil }
        var given = false
        var problem: NSError?
        converter.convert(to: target, error: &problem) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : source
        }
        return problem == nil && target.frameLength > 0 ? target : nil
    }
}

/// El reconocedor de macOS 26, SpeechTranscriber. Nunca manda audio afuera.
/// El anterior no sirve: atiende un solo pedido a la vez, y aqui se escuchan dos lados.
final class SystemSpeech: SpeechEngine {
    enum Problem: Error { case unavailable }

    func languages() async -> [String] {
        guard #available(macOS 26, *), SpeechTranscriber.isAvailable else { return [] }
        let found = Set(await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) })
        return found.sorted { SpeechLanguage.name($0).localizedCompare(SpeechLanguage.name($1)) == .orderedAscending }
    }

    func resolve(_ choice: String) async -> String? {
        SpeechLanguage.automatic(choice.isEmpty ? Locale.preferredLanguages : [choice], in: await languages())
    }

    func readiness(_ language: String) async -> SpeechReadiness {
        guard #available(macOS 26, *), await languages().contains(language) else { return .unsupported }
        return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == language } ? .ready : .needsModel
    }

    func download(_ language: String, progress: @escaping (Double) -> Void) async throws {
        guard #available(macOS 26, *) else { throw Problem.unavailable }
        try await Self.install(AnalyzerStream.module(language), language, progress)
    }

    /// Reserva el idioma para Muesca, y lo descarga si hace falta.
    @available(macOS 26, *)
    fileprivate static func install(_ module: SpeechTranscriber, _ language: String, _ progress: @escaping (Double) -> Void) async throws {
        // macOS limita cuantos idiomas reserva cada app: se suelta uno que ya no se usa.
        let reserved = await AssetInventory.reservedLocales
        if reserved.count >= AssetInventory.maximumReservedLocales, let old = reserved.first(where: { $0.identifier(.bcp47) != language }) {
            await AssetInventory.release(reservedLocale: old)
        }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return }
        let watch = request.progress.observe(\.fractionCompleted) { value, _ in
            let fraction = value.fractionCompleted
            DispatchQueue.main.async { progress(fraction) }
        }
        defer { watch.invalidate() }
        try await request.downloadAndInstall()
    }

    func open(_ language: String, heard: @escaping (SpeechResult) -> Void, failed: @escaping () -> Void) async throws -> SpeechStream {
        guard #available(macOS 26, *) else { throw Problem.unavailable }
        return try await AnalyzerStream.open(language, heard: heard, failed: failed)
    }
}

/// SpeechAnalyzer con SpeechTranscriber: pensado para conversaciones largas, siempre en la Mac y sin pedir permiso.
@available(macOS 26, *)
private final class AnalyzerStream: SpeechStream {
    private let analyzer: SpeechAnalyzer
    private let fitter: AudioFitter
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var reading: Task<Void, Never>?

    static func module(_ language: String) -> SpeechTranscriber {
        SpeechTranscriber(locale: Locale(identifier: language), transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    static func open(_ language: String, heard: @escaping (SpeechResult) -> Void, failed: @escaping () -> Void) async throws -> SpeechStream {
        let module = module(language)
        if await AssetInventory.status(forModules: [module]) != .installed { try await SystemSpeech.install(module, language) { _ in } }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw SystemSpeech.Problem.unavailable }
        let analyzer = SpeechAnalyzer(modules: [module])
        let (sequence, input) = AsyncStream<AnalyzerInput>.makeStream()
        let stream = AnalyzerStream(analyzer, AudioFitter(format: format), input)
        stream.reading = Task {
            do {
                for try await result in module.results {
                    let found = SpeechResult(start: result.range.start.seconds, end: result.range.end.seconds,
                                             text: String(result.text.characters), isFinal: result.isFinal)
                    await MainActor.run { heard(found) }
                }
            } catch {
                if !Task.isCancelled { await MainActor.run { failed() } }
            }
        }
        try await analyzer.start(inputSequence: sequence)
        return stream
    }

    private init(_ analyzer: SpeechAnalyzer, _ fitter: AudioFitter, _ input: AsyncStream<AnalyzerInput>.Continuation) {
        self.analyzer = analyzer
        self.fitter = fitter
        self.input = input
    }

    func feed(_ chunk: AudioChunk) {
        if let buffer = fitter.fit(chunk) { input.yield(AnalyzerInput(buffer: buffer)) }
    }

    func finish() async {
        input.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await reading?.value
    }

    func cancel() {
        input.finish()
        reading?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
