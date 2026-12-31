import Accelerate
import AppKit
import CoreAudio

/// Convierte el sonido en la altura de cada barra. No guarda audio: de cada tramo solo quedan seis numeros.
final class WaveAnalyzer {
    static let bands = 6
    private static let size = 1024
    /// Limites de las bandas en Hz, del bajo a los agudos.
    private static let edges: [Double] = [40, 120, 280, 650, 1500, 3600, 9000]
    /// Decibeles entre una barra en el minimo y una llena.
    private static let range: Float = 26
    private static let silence: Float = -75

    private let rate: Double
    private let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))
    private var window = [Float](repeating: 0, count: size)
    private var samples: [Float] = []
    private var peaks = [Float](repeating: -50, count: bands)
    private(set) var levels = [Float](repeating: 0, count: bands)
    /// Segundos seguidos sin ningun sonido.
    private(set) var quiet = 0.0

    init(rate: Double) {
        self.rate = rate
        samples.reserveCapacity(Self.size * 4)
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
    }

    deinit { if let setup = setup { vDSP_destroy_fftsetup(setup) } }

    /// La banda que le toca a una barra de varias.
    static func band(_ bar: Int, of bars: Int) -> Int {
        let band = bars > 1 ? Int((Double(bar) * Double(bands - 1) / Double(bars - 1)).rounded()) : 0
        return min(max(band, 0), bands - 1)
    }

    func feed(_ new: UnsafeBufferPointer<Float>, step: Int = 1) {
        for i in stride(from: 0, to: new.count, by: max(step, 1)) { samples.append(new[i]) }
        while samples.count >= Self.size {
            measure()
            samples.removeFirst(Self.size)
        }
    }

    private func measure() {
        guard let setup = setup else { return }
        let half = Self.size / 2
        let seconds = Double(Self.size) / rate
        var input = [Float](repeating: 0, count: Self.size)
        samples.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress!, 1, window, 1, &input, 1, vDSP_Length(Self.size)) }
        var real = [Float](repeating: 0, count: half), imaginary = real, power = real
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                input.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, 10, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        var heard = false
        for band in 0..<Self.bands {
            let low = max(1, Int(Self.edges[band] / rate * Double(Self.size)))
            let high = min(half - 1, max(low, Int(Self.edges[band + 1] / rate * Double(Self.size)) - 1))
            let sum = power[low...high].reduce(0, +) / Float(Self.size * Self.size)
            let loud = 10 * log10(max(sum, 1e-12))
            if loud > Self.silence { heard = true }
            // Cada barra se mide contra lo mas fuerte que sono hace poco en su banda, asi se mueve
            // igual con musica suave o fuerte.
            peaks[band] = max(loud, peaks[band] - Float(4 * seconds), Self.silence + Self.range)
            let target = min(max(1 - (peaks[band] - loud) / Self.range, 0), 1)
            // Sube de golpe y baja de a poco.
            let speed = target > levels[band] ? 0.03 : 0.14
            levels[band] += (target - levels[band]) * Float(1 - exp(-seconds / speed))
        }
        quiet = heard ? 0 : quiet + seconds
    }
}

/// Escucha solo la app que suena, con permiso, mientras haya ondas que mover.
final class LiveWaves {
    static let shared = LiveWaves()
    /// Sin permiso macOS no avisa: entrega silencio. Pasado este tiempo vuelven las ondas animadas.
    static let patience = 1.5

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "muesca.livewaves", qos: .userInteractive)
    private var analyzer: WaveAnalyzer?
    private var bundle: String?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var heard = false
    /// Recibe tambien el sonido, en la cola de audio: datos, canales y muestras por segundo.
    private let sink: ((UnsafeBufferPointer<Float>, Int, Double) -> Void)?

    init(sink: ((UnsafeBufferPointer<Float>, Int, Double) -> Void)? = nil) { self.sink = sink }

    /// Altura de una barra, de 0 a 1. Nulo si no llega sonido y hay que animarlas.
    func level(_ bar: Int, of bars: Int) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let analyzer = analyzer, heard, analyzer.quiet < Self.patience else { return nil }
        return Double(analyzer.levels[WaveAnalyzer.band(bar, of: bars)])
    }

    /// Nulo deja de escuchar.
    func listen(to bundle: String?) {
        guard bundle != self.bundle else { return }
        stop()
        self.bundle = bundle
        if let bundle = bundle, #available(macOS 14.2, *) { start(bundle) }
    }

    /// Solo esos procesos, nunca el resto de la Mac. Falso si no se pudo. Sin ninguno deja de escuchar.
    func listen(only processes: [AudioObjectID]) -> Bool {
        stop()
        guard !processes.isEmpty, #available(macOS 14.2, *) else { return false }
        start(CATapDescription(monoMixdownOfProcesses: processes), count: processes.count)
        return device != kAudioObjectUnknown
    }

    @available(macOS 14.2, *)
    private func start(_ bundle: String) {
        let processes = AudioProcess.all.filter { AudioProcess.belongs($0.bundle, to: bundle) }.map(\.id)
        let mix: CATapDescription
        if processes.isEmpty {
            // El audio de algunos navegadores sale de un proceso del sistema, sin el nombre de la app.
            mix = CATapDescription(monoGlobalTapButExcludeProcesses: AudioProcess.own.map { [$0] } ?? [])
        } else {
            mix = CATapDescription(monoMixdownOfProcesses: processes)
        }
        start(mix, count: processes.count)
    }

    @available(macOS 14.2, *)
    private func start(_ mix: CATapDescription, count: Int) {
        mix.name = "Muesca"
        mix.isPrivate = true
        mix.muteBehavior = .unmuted
        guard check(AudioHardwareCreateProcessTap(mix, &tap), "crear la escucha") else { return stop() }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = Audio.address(kAudioTapPropertyFormat, kAudioObjectPropertyScopeGlobal)
        guard check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format), "leer el formato"), format.mSampleRate > 0 else { return stop() }

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Muesca", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: mix.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]
        ]
        guard check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &device), "crear el dispositivo") else { return stop() }

        let analyzer = WaveAnalyzer(rate: format.mSampleRate)
        lock.lock()
        self.analyzer = analyzer
        lock.unlock()
        let sink = self.sink
        let made = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self, weak analyzer] _, input, _, _, _ in
            guard let self = self, let analyzer = analyzer, let buffer = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).first,
                  let data = buffer.mData else { return }
            let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            sink?(samples, Int(buffer.mNumberChannels), format.mSampleRate)
            self.lock.lock()
            analyzer.feed(samples, step: Int(buffer.mNumberChannels))
            if !self.heard, analyzer.quiet == 0, analyzer.levels.contains(where: { $0 > 0 }) {
                self.heard = true
                Log.app.notice("ondas: llega el sonido")
            }
            self.lock.unlock()
        }
        guard check(made, "preparar la lectura"), check(AudioDeviceStart(device, proc), "empezar a leer") else { return stop() }
        Log.app.notice("ondas: escuchando \(count) procesos")
    }

    private func stop() {
        bundle = nil
        if device != kAudioObjectUnknown {
            if let proc = proc {
                AudioDeviceStop(device, proc)
                AudioDeviceDestroyIOProcID(device, proc)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tap) }
        proc = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        lock.lock()
        analyzer = nil
        heard = false
        lock.unlock()
    }

    private func check(_ status: OSStatus, _ step: String) -> Bool {
        if status != noErr { Log.app.error("ondas: no se pudo \(step, privacy: .public), error \(status)") }
        return status == noErr
    }
}

/// Procesos que usan audio, segun el sistema.
enum AudioProcess {
    static var all: [(id: AudioObjectID, bundle: String)] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = Audio.address(kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.map { ($0, bundle(of: $0)) }
    }

    static var own: AudioObjectID? {
        var address = Audio.address(kAudioHardwarePropertyTranslatePIDToProcessObject, kAudioObjectPropertyScopeGlobal)
        var pid = getpid(), id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &id)
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    /// Los navegadores suenan desde ayudantes, como com.google.Chrome.helper.
    static func belongs(_ process: String, to app: String) -> Bool {
        process == app || process.hasPrefix(app + ".")
    }

    private static func bundle(of id: AudioObjectID) -> String {
        var address = Audio.address(kAudioProcessPropertyBundleID, kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr, let value = name else { return "" }
        return value.takeRetainedValue() as String
    }
}
