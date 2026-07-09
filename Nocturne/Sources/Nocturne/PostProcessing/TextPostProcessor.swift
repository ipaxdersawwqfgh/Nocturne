import Foundation

/// Post-procesado del texto transcrito (equivalente local al LLM en la nube de Wispr Flow).
protocol TextPostProcessor {
    func process(_ text: String) async -> String
}

/// Sin limpieza: devuelve la transcripción cruda del ASR.
struct PassthroughCleaner: TextPostProcessor {
    func process(_ text: String) async -> String { text }
}
