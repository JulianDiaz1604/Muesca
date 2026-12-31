import AVFoundation
import CoreAudio

/// El sonido de una llamada, en dos partes separadas. Todo llega en el hilo principal.
protocol CallAudio: AnyObject {
    var onChunk: ((Speaker, AudioChunk) -> Void)? { get set }
    /// Algo impide seguir.
    var onProblem: ((String) -> Void)? { get set }
    /// Pide el microfono si todavia no se decidio.
    func permission() async -> Bool
    /// Nulo si empezo a escuchar las dos partes, o por que no se pudo.
    func start(_ source: CallSource) -> String?
    func stop()
}

/// Junta el sonido en tramos cortos. No lo escribe en ningun lado.
private final class ChunkCollector {
    private static let seconds = 0.1
    private let lock = NSLock()
    private var samples: [Float] = []
    private var rate = 0.0
    private var closed = false
    private let send: (AudioChunk) -> Void

    init(send: @escaping (AudioChunk) -> Void) { self.send = send }

    func add(_ data: UnsafeBufferPointer<Float>, step: Int, rate: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed, rate > 0 else { return }
        if rate != self.rate { samples = [] }
        self.rate = rate
        for i in stride(from: 0, to: data.count, by: max(step, 1)) { samples.append(data[i]) }
        guard Double(samples.count) >= rate * Self.seconds else { return }
        let chunk = AudioChunk(samples: samples, rate: rate, date: Date().addingTimeInterval(-Double(samples.count) / rate))
        samples = []
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isClosed else { return }
            self.send(chunk)
        }
    }

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    func close() {
        lock.lock()
        closed = true
        samples = []
        lock.unlock()
    }
}

/// El microfono y la salida de la app de la llamada.
final class SystemCallAudio: CallAudio {
    var onChunk: ((Speaker, AudioChunk) -> Void)?
    var onProblem: ((String) -> Void)?

    private var source: CallSource?
    private var mic: AVAudioEngine?
    private var tap: LiveWaves?
    private var collectors: [Speaker: ChunkCollector] = [:]
    private var processes: Set<AudioObjectID> = []
    private var devices: [AudioDeviceID] = []
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var failures = 0

    static let deafOthers = "No se pudo escuchar a los demás, así que no se transcribe. Revisa el permiso de Muesca en Privacidad y seguridad, Grabación de audio del sistema."
    static let deafMic = "No se pudo abrir el micrófono."
    static let denied = "Muesca no tiene permiso para usar el micrófono. Actívalo en Privacidad y seguridad, Micrófono."

    func permission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start(_ source: CallSource) -> String? {
        stop()
        guard #available(macOS 14.2, *) else { return "Transcribir necesita macOS 14.2 o posterior." }
        self.source = source
        devices = Self.current
        guard openTap() else {
            stop()
            return Self.deafOthers
        }
        guard openMic() else {
            stop()
            return Self.deafMic
        }
        // Core Audio no siempre avisa cuando cambia un dispositivo o la app abre otro proceso.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        return nil
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        closeMic()
        closeTap()
        source = nil
        failures = 0
    }

    private static var current: [AudioDeviceID] {
        [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice].map { selector in
            var id = AudioDeviceID(0)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            var address = Audio.address(selector, kAudioObjectPropertyScopeGlobal)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
            return id
        }
    }

    private func check() {
        guard let source = source else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { onProblem?(Self.denied); return }
        let now = Self.current
        let found = Set(MicUse.processes(of: source))
        let isMicLost = mic == nil || now[0] != devices[0]
        let isTapLost = tap == nil || now[1] != devices[1] || !found.isEmpty && found != processes
        devices = now
        var fine = true
        if isMicLost { fine = openMic() }
        if isTapLost, !openTap() { fine = false }
        failures = fine ? 0 : failures + 1
        // Al cambiar de audifonos puede tardar unos segundos.
        if failures > 4 { onProblem?(mic == nil ? Self.deafMic : Self.deafOthers) }
    }

    // MARK: Los demas

    private func openTap() -> Bool {
        closeTap()
        guard let source = source else { return false }
        let found = MicUse.processes(of: source)
        let collector = ChunkCollector { [weak self] in self?.onChunk?(.others, $0) }
        let tap = LiveWaves { collector.add($0, step: $1, rate: $2) }
        guard tap.listen(only: found) else { return false }
        processes = Set(found)
        collectors[.others] = collector
        self.tap = tap
        return true
    }

    private func closeTap() {
        collectors.removeValue(forKey: .others)?.close()
        _ = tap?.listen(only: [])
        tap = nil
        processes = []
    }

    // MARK: Tu voz

    private func openMic() -> Bool {
        closeMic()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return false }
        let collector = ChunkCollector { [weak self] in self?.onChunk?(.me, $0) }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            collector.add(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)), step: 1, rate: format.sampleRate)
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return false
        }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            // Se vuelve a abrir en la proxima revision, con el formato nuevo.
            self?.closeMic()
        }
        collectors[.me] = collector
        mic = engine
        return true
    }

    private func closeMic() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        collectors.removeValue(forKey: .me)?.close()
        guard let engine = mic else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        mic = nil
    }
}
