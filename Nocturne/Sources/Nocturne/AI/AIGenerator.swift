import Foundation

enum AIGeneratorError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        switch self {
        case .unavailable: return "El motor de IA no está disponible (¿Apple Intelligence activado?)."
        }
    }
}

/// Qué hace la IA con lo que dictaste.
enum AITask: String, CaseIterable {
    /// Dictas una idea en bruto → pega un PROMPT mejorado (no la respuesta).
    case improvePrompt
    /// Dictas una pregunta/petición → pega la RESPUESTA.
    case answer

    var label: String {
        switch self {
        case .improvePrompt: return "Mejorar prompt"
        case .answer: return "Responder pregunta"
        }
    }
}

/// Protocolo separado del post-procesado para poder enchufar otros motores (Ollama…).
protocol AIGenerator {
    func run(_ instruction: String, task: AITask, contextApp: String?) async throws -> String
}
