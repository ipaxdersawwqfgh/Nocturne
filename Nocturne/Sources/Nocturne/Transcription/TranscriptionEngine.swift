import Foundation

enum TranscriptionError: LocalizedError {
    case notReady

    var errorDescription: String? {
        switch self {
        case .notReady: return "El motor de transcripción no está listo todavía."
        }
    }
}

/// Abstracción del motor ASR para poder cambiar Parakeet por WhisperKit u otro en el futuro.
protocol TranscriptionEngine {
    /// Descarga (solo la primera vez) y carga los modelos en memoria.
    func prepare() async throws
    /// `samples`: audio 16 kHz, mono, Float32 en [-1, 1].
    func transcribe(_ samples: [Float]) async throws -> String
}
