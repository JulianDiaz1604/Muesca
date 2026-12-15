import AVFoundation

/// Cuanto suena tu voz: el microfono, con permiso, solo mientras hay una llamada. No guarda audio.
final class MicLevel {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var analyzer: WaveAnalyzer?
    /// Hay una llamada: el permiso puede llegar despues.
    private var wanted = false

    /// Altura de una barra, de 0 a 1. Cero si no hay sonido.
    func level(_ bar: Int, of bars: Int) -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard let analyzer = analyzer, analyzer.quiet < LiveWaves.patience else { return 0 }
        return Double(analyzer.levels[WaveAnalyzer.band(bar, of: bars)])
    }

    func start() {
        wanted = true
        guard engine == nil else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: open()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Log.app.notice("ondas de llamada: permiso del microfono \(granted ? "dado" : "negado", privacy: .public)")
                DispatchQueue.main.async { [weak self] in
                    guard granted, let self = self, self.wanted, self.engine == nil else { return }
                    self.open()
                }
            }
        default: break
        }
    }

    private func open() {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        let analyzer = WaveAnalyzer(rate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, weak analyzer] buffer, _ in
            guard let self = self, let analyzer = analyzer, let data = buffer.floatChannelData else { return }
            self.lock.lock()
            analyzer.feed(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
            self.lock.unlock()
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            Log.app.error("ondas de llamada: no se pudo abrir el microfono")
            return
        }
        lock.lock()
        self.analyzer = analyzer
        lock.unlock()
        self.engine = engine
        Log.app.notice("ondas de llamada: escuchando el microfono")
    }

    /// Suelta el microfono.
    func stop() {
        wanted = false
        guard let engine = engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        lock.lock()
        analyzer = nil
        lock.unlock()
        Log.app.notice("ondas de llamada: microfono suelto")
    }
}

/// Quien habla en la llamada: tu microfono y el sonido de la app de la llamada.
final class CallLevels {
    static let shared = CallLevels()

    private let mine = MicLevel()
    /// Aparte de las ondas de la musica, que escuchan otra app.
    private let theirs = LiveWaves()
    private var app: String?

    func mine(_ bar: Int, of bars: Int) -> Double { mine.level(bar, of: bars) }
    func theirs(_ bar: Int, of bars: Int) -> Double { theirs.level(bar, of: bars) ?? 0 }

    /// Nulo deja de escuchar las dos.
    func follow(_ app: String?) {
        guard app != self.app else { return }
        self.app = app
        theirs.listen(to: app)
        if app == nil { mine.stop() } else { mine.start() }
    }
}
