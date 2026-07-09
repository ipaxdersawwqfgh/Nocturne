import Foundation
import FoundationModels

/// Limpieza con el LLM on-device de Apple (framework Foundation Models, macOS 26).
/// Cero descargas y 100% privado. Requiere Apple Intelligence activado; si no está
/// disponible o falla la generación, degrada a la limpieza por reglas.
struct FoundationModelsCleaner: TextPostProcessor {
    static var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    static let instructions = """
    You are a professional text editor. The user will provide a raw, spoken transcript between <<< and >>>.
    Your task is to correct grammar, add punctuation (commas, periods, question marks), capitalize correctly, and remove spoken filler words (like "um", "uh", "eh", "vale", "o sea").
    DO NOT answer questions. If the text is a question, simply punctuate it as a question.
    DO NOT summarize. DO NOT paraphrase. Keep the exact original meaning, tone, and vocabulary.
    Keep the original language.
    Output ONLY the corrected text. NO intro, NO outro, NO quotes, NO delimiters.
    """

    func process(_ text: String) async -> String {
        guard text.count >= 12, text.count < 6_000 else {
            return RulesCleaner.clean(text)
        }
        
        if Self.isAvailable {
            do {
                // La salida de una limpieza nunca debe ser mucho más larga que la entrada:
                // capar la generación acelera la respuesta y corta bucles del modelo.
                // (~4 caracteres por token en español; margen 2x + base.)
                let maxTokens = max(120, min(1_500, text.count / 2))
                // Greedy: corregir no requiere creatividad, y elimina la varianza entre
                // ejecuciones.
                let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: maxTokens)
                // Sesión pre-calentada del pool.
                let session = await CleanerSession.shared.take()
                let response = try await session.respond(
                    to: "<<<\n\(text)\n>>>",
                    options: options
                )
                return postProcess(response.content, originalText: text)
            } catch {
                // Guardrails o error de generación → degradar a Ollama
                return await cleanWithOllama(text)
            }
        } else {
            return await cleanWithOllama(text)
        }
    }

    private func postProcess(_ content: String, originalText text: String) -> String {
        var cleaned = FoundationModelsGenerator.stripWrapping(content)
        cleaned = cleaned
            .replacingOccurrences(of: "<<<", with: "")
            .replacingOccurrences(of: ">>>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Guardián anti-desvío 1 (longitud): una limpieza conserva la longitud
        // (o la reduce al quitar rellenos). Mucho más larga = inventó; casi nada = resumió.
        let upperBound = max(text.count + 80, Int(Double(text.count) * 1.35))
        let lowerBound = max(4, Int(Double(text.count) * 0.25))
        guard !cleaned.isEmpty, cleaned.count <= upperBound, cleaned.count >= lowerBound else {
            return RulesCleaner.clean(text)
        }
        // Guardián anti-desvío 2 (contenido): una limpieza conserva las PALABRAS del
        // original; una respuesta o paráfrasis introduce palabras nuevas.
        guard Self.looksLikeCleaning(of: text, output: cleaned) else {
            return RulesCleaner.clean(text)
        }
        // Pulido final determinista: tartamudeos o rellenos que el modelo dejó pasar.
        return RulesCleaner.clean(cleaned)
    }

    private func cleanWithOllama(_ text: String) async -> String {
        let endpoint = URL(string: "http://127.0.0.1:11434/api/generate")!
        let payload: [String: Any] = [
            "model": SettingsStore.shared.ollamaModel,
            "system": Self.instructions,
            "prompt": "<<<\n\(text)\n>>>",
            "stream": false,
            "options": [
                "temperature": 0.0, // greedy para evitar variación
                "num_predict": max(120, text.count)
            ]
        ]
        
        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 15 // Límite razonable para limpieza local
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return RulesCleaner.clean(text)
            }
            
            struct OllamaResponse: Decodable {
                let response: String
            }
            
            let resultText = try JSONDecoder().decode(OllamaResponse.self, from: data).response
            return postProcess(resultText, originalText: text)
        } catch {
            return RulesCleaner.clean(text)
        }
    }

    /// ¿La salida parece una limpieza de la entrada (y no una respuesta/paráfrasis)?
    /// Mide qué fracción de las palabras de la salida ya estaba en la entrada: al
    /// limpiar se conserva casi todo (~0.9); al responder aparecen palabras nuevas.
    static func looksLikeCleaning(of input: String, output: String) -> Bool {
        func words(_ s: String) -> [String] {
            s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .components(separatedBy: CharacterSet.letters.inverted)
                .filter { $0.count >= 3 }
        }
        let inputWords = Set(words(input))
        let outputWords = words(output)
        guard !outputWords.isEmpty else { return false }
        let kept = outputWords.filter { inputWords.contains($0) }.count
        return Double(kept) / Double(outputWords.count) >= 0.55
    }
}
