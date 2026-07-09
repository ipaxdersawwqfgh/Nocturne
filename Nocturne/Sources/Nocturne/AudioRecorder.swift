import AVFoundation

enum AudioRecorderError: LocalizedError {
    case noInputDevice
    case converterUnavailable

    var errorDescription: String? {
        switch self {
        case .noInputDevice: return L.string("No microphone detected.")
        case .converterUnavailable: return L.string("Could not create audio converter.")
        }
    }
}

/// Captura del micrófono con AVAudioEngine y conversión en vivo a 16 kHz mono Float32
/// (el formato que exige Parakeet/FluidAudio). Sin ffmpeg: AVAudioConverter hace el resampleo.
final class AudioRecorder {
    static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    /// Tope duro de RAM: ~12 min de audio (16 kHz Float32 ≈ 3.7 MB/min ⇒ ~44 MB).
    /// Más allá se deja de acumular para no reventar la memoria en un Mac de 8 GB.
    private static let maxSamples = 16_000 * 60 * 12

    /// Se llama (en el hilo principal) si el dispositivo de entrada cambia/desaparece
    /// a media grabación, para que el controlador aborte con aviso en vez de grabar mudo.
    var onInterruption: (() -> Void)?

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var cachedInputFormat: AVAudioFormat?
    private var samples: [Float] = []
    private let lock = NSLock()
    private(set) var isRecording = false
    private var configObserver: NSObjectProtocol?

    /// Nivel de entrada normalizado (0…1) para el medidor del HUD. Escrito en el hilo
    /// del tap y leído desde el principal; una lectura desfasada es inofensiva (es un VU).
    private(set) var level: Float = 0

    init() {
        // Detectar desconexión/cambio del micrófono mientras grabamos.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isRecording else { return }
            self.onInterruption?()
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    func start() throws {
        guard !isRecording else { return }
        level = 0
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        // Reservar ~1 min de audio evita realojos del buffer durante la grabación.
        samples.reserveCapacity(16_000 * 60)
        lock.unlock()

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioRecorderError.noInputDevice
        }
        // Reusar el conversor si el formato del micrófono no ha cambiado (evita recrearlo
        // en cada dictado). Solo se rehace si cambias de dispositivo de entrada.
        if converter == nil || !(cachedInputFormat?.isEqual(inputFormat) ?? false) {
            guard let converter = AVAudioConverter(from: inputFormat, to: Self.targetFormat) else {
                throw AudioRecorderError.converterUnavailable
            }
            self.converter = converter
            self.cachedInputFormat = inputFormat
        }

        // Buffers pequeños → el medidor del HUD se actualiza cada ~40 ms (más responsivo).
        input.installTap(onBus: 0, bufferSize: 2_048, format: inputFormat) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRecording = true
    }

    /// Detiene la captura y devuelve todas las muestras acumuladas (16 kHz mono Float32).
    func stop() -> [Float] {
        guard isRecording else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        // El conversor se conserva para reusarlo en el próximo dictado.

        lock.lock()
        let result = samples
        samples.removeAll()
        lock.unlock()
        return result
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = Self.targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.targetFormat, frameCapacity: capacity) else { return }

        var fed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard error == nil, output.frameLength > 0, let channel = output.floatChannelData?[0] else { return }

        let count = Int(output.frameLength)
        // Nivel RMS del chunk → escala perceptual (dB comprimido) para el medidor.
        var sumSquares: Float = 0
        for i in 0..<count { let s = channel[i]; sumSquares += s * s }
        let rms = (sumSquares / Float(count)).squareRoot()
        let db = 20 * log10(max(rms, 1e-7))              // ~-140…0
        let norm = max(0, min(1, (db + 50) / 50))        // -50 dB → 0, 0 dB → 1
        // Suavizado: sube al instante, baja rápido (animación viva, sin parpadeo).
        level = norm > level ? norm : level * 0.65 + norm * 0.35

        lock.lock()
        if samples.count < Self.maxSamples {
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
        }
        lock.unlock()
    }
}
