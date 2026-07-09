import Foundation

/// Generación vía Ollama (servidor local en 127.0.0.1:11434) con un modelo más potente
/// que el on-device de Apple (p. ej. qwen3:4b). Sigue siendo 100% local: la única
/// conexión es a tu propio Mac. Si Ollama no está corriendo o falla, degrada
/// automáticamente a Apple Intelligence para no dejarte sin respuesta.
struct OllamaGenerator: AIGenerator {
    static let endpoint = URL(string: "http://127.0.0.1:11434/api/generate")!

    private struct Response: Decodable {
        let response: String
    }

    func run(_ instruction: String, task: AITask, contextApp: String?) async throws -> String {
        var system = task == .improvePrompt
            ? FoundationModelsGenerator.improvePromptInstructions
            : FoundationModelsGenerator.answerInstructions
        
        if let app = contextApp {
            system += "\n\nThe user is currently interacting with the application: '\(app)'. Format your output suitably (e.g. raw code if it's an IDE)."
        }

        let payload: [String: Any] = [
            "model": SettingsStore.shared.ollamaModel,
            "system": system,
            "prompt": String(instruction.prefix(6_000)),
            "stream": false,
            // qwen3 es un modelo "pensante": desactivar el razonamiento visible
            // (la salida se pega tal cual; no queremos <think>…</think>).
            "think": false,
            "keep_alive": "10m", // cargado entre usos cercanos, pero liberando RAM pronto (Mac de 8 GB)
            "options": [
                "temperature": task == .answer ? 0.2 : 0.6,
                "num_predict": 600, // Reduced from 1200 to prevent endless generation lagging the system
            ],
        ]

        do {
            var request = URLRequest(url: Self.endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 180 // un 4B en un M3 de 8 GB puede tardar en respuestas largas
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw AIGeneratorError.unavailable
            }
            var text = try JSONDecoder().decode(Response.self, from: data).response
            text = Self.stripThinking(text)
            return FoundationModelsGenerator.stripWrapping(text)
        } catch {
            // Ollama apagado, modelo no descargado, timeout… → respaldo con Apple Intelligence.
            guard FoundationModelsGenerator.isAvailable else { throw error }
            return try await FoundationModelsGenerator().run(instruction, task: task, contextApp: contextApp)
        }
    }

    /// Por si el modelo devuelve razonamiento pese a `think: false` (versiones viejas de Ollama).
    static func stripThinking(_ text: String) -> String {
        guard let start = text.range(of: "<think>"),
              let end = text.range(of: "</think>") else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var s = text
        s.removeSubrange(start.lowerBound..<end.upperBound)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
