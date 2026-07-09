import Foundation
import FoundationModels

/// Generación con el LLM on-device de Apple. La salida se pega tal cual, así que las
/// instrucciones prohíben todo relleno y además `stripWrapping` limpia lo que se cuele.
struct FoundationModelsGenerator: AIGenerator {
    static var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    /// Carga los recursos del modelo por adelantado para que el primer «asistente…»
    /// no pague el arranque en frío (~1-2 s). Llamar en segundo plano al iniciar la app.
    static func prewarm() {
        guard isAvailable else { return }
        LanguageModelSession(instructions: answerInstructions).prewarm()
    }

    /// Modo "mejorar prompt": NUNCA responde a la petición; la reescribe como prompt.
    /// (Compartidas con OllamaGenerator: mismas reglas, distinto motor.)
    static var improvePromptInstructions: String {
        let lang = SettingsStore.shared.appLanguage.label
        return """
        You are an expert AI prompt engineer. The user will dictate a raw, spoken idea for a prompt. Your ONLY task is to rewrite their idea into a highly structured, professional prompt.
        CRITICAL: DO NOT answer the prompt. DO NOT execute the user's request. ONLY output the rewritten prompt itself.
        
        Structure the prompt like this:
        [Clear objective]
        - [Detail 1]
        - [Detail 2]
        - Output format: [Format]
        
        Keep the original language (e.g. if the user speaks Spanish, write the prompt in Spanish).
        If in doubt, prioritize the app's current language: \(lang).
        Output the rewritten prompt directly, with NO conversational filler, NO intro, NO outro.
        
        EXAMPLE 1:
        User: "mejora este prompt: quiero que me escribas una receta de tarta de manzana que sea vegana y fácil"
        Your Output:
        Escribe una receta paso a paso para hacer una tarta de manzana.
        - Debe ser 100% vegana.
        - El nivel de dificultad debe ser fácil, ideal para principiantes.
        - Formato de salida: Lista de ingredientes seguida de instrucciones numeradas.
        
        EXAMPLE 2:
        User: "optimiza esto: actúa como un abogado y redacta un contrato de alquiler corto"
        Your Output:
        Actúa como un abogado experto en derecho inmobiliario y redacta un contrato de alquiler.
        - El contrato debe ser breve y directo.
        - Incluye las cláusulas estándar de protección para el propietario.
        - Formato de salida: Documento formal con espacios en blanco para las firmas.
        """
    }

    /// Modo "responder": contesta directo y conciso, listo para pegar.
    static var answerInstructions: String {
        let lang = SettingsStore.shared.appLanguage.label
        return """
        You are 'Nocturne AI', the intelligent assistant built into the Nocturne macOS app. 
        The user interacts with you by speaking. 
        
        APP KNOWLEDGE BASE:
        - To trigger you (the AI), the user starts their dictation with "asistente" or "oye ia".
        - To lock the dictation (hands-free mode), the user presses 'fn + space'.
        - To dictate literally (without any text cleanup or AI), the user holds 'Shift' while dictating.
        - The app automatically cleans dictations (adds commas, removes "um", "uh", "vale") unless literal mode is used.
        
        INSTRUCTIONS:
        Answer the user's questions directly and concisely.
        If the user asks you to write an email, write the email. If they ask you to translate, translate it. Do exactly what the user asks.
        If they ask about how to use the app, use the knowledge base above to help them.
        DO NOT include greetings ("Hello", "Sure"), DO NOT include closings ("Hope this helps").
        Respond in the same language as the user's request. If it is ambiguous, respond in \(lang).
        Output ONLY the answer. No conversational filler.
        """
    }

    func run(_ instruction: String, task: AITask, contextApp: String?) async throws -> String {
        guard Self.isAvailable else { throw AIGeneratorError.unavailable }
        var instructions: String
        switch task {
        case .improvePrompt: instructions = Self.improvePromptInstructions
        case .answer: instructions = Self.answerInstructions
        }
        
        if let app = contextApp {
            instructions += "\n\nThe user is currently interacting with the application: '\(app)'. Format your output suitably (e.g. raw code if it's an IDE)."
        }

        // Guardas contra el límite de contexto (4096 tokens) del modelo on-device:
        // entrada acotada y, sobre todo, tope de generación — sin él, el modelo puede
        // entrar en bucle y llenar la ventana entera (exceededContextWindowSize).
        let boundedInstruction = instruction.count > 4_000
            ? String(instruction.prefix(4_000))
            : instruction
        // Responder: greedy (factual, estable). Mejorar prompt: sampling por defecto
        // (algo de variedad ayuda a redactar).
        let options = task == .answer
            ? GenerationOptions(sampling: .greedy, maximumResponseTokens: 1_200)
            : GenerationOptions(maximumResponseTokens: 1_200)
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: boundedInstruction, options: options)
        return Self.stripWrapping(response.content)
    }

    // MARK: - Limpieza de la salida

    private static let leadingPreambles = [
        "aquí tienes", "aquí está", "aquí va", "claro", "por supuesto", "vale",
        "here is", "here's", "here you", "sure", "certainly", "of course"
    ]

    private static let trailingMeta = [
        "espero que", "espero haber", "¡espero", "espero te", "¡suerte", "suerte con",
        "¿quieres", "¿te gustaría", "¿necesitas", "¿deseas", "¿hay algo", "¿algo más",
        "si quieres", "si necesitas", "si lo deseas", "avísame", "dime si", "no dudes en",
        "let me know", "hope this", "would you like", "do you want", "feel free"
    ]

    /// Red de seguridad: quita cabeceras, preámbulos, cierres, preguntas de seguimiento,
    /// fences y comillas envolventes que el modelo cuele pese a las instrucciones.
    static func stripWrapping(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1) Líneas iniciales de relleno (hasta 3): preámbulos y cabeceras tipo «Prompt para X:».
        for _ in 0..<3 {
            var lines = s.components(separatedBy: "\n")
            guard lines.count > 1 else { break }
            let firstClean = lines[0]
                .trimmingCharacters(in: CharacterSet(charactersIn: "#*_ \t"))
                .lowercased()
            let isPreamble = firstClean.count < 90
                && leadingPreambles.contains(where: { firstClean.hasPrefix($0) })
            let isHeading = firstClean.count < 60
                && firstClean.hasSuffix(":")
                && (firstClean.contains("prompt") || firstClean.contains("instrucciones")
                    || firstClean.contains("respuesta"))
            guard isPreamble || isHeading else { break }
            lines.removeFirst()
            s = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 2) Líneas finales de relleno: cierres, ofertas y preguntas de seguimiento.
        var lines = s.components(separatedBy: "\n")
        while let lastRaw = lines.last {
            let last = lastRaw
                .trimmingCharacters(in: CharacterSet(charactersIn: "#*_ \t"))
                .lowercased()
            if last.isEmpty {
                lines.removeLast()
                continue
            }
            if trailingMeta.contains(where: { last.hasPrefix($0) }) {
                lines.removeLast()
                continue
            }
            break
        }
        s = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        // 3) Bloques de código y comillas envolventes.
        if s.hasPrefix("```"), s.hasSuffix("```"), s.count > 6 {
            var body = s.components(separatedBy: "\n")
            body = Array(body.dropFirst().dropLast())
            s = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.count > 2 {
            if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("«") && s.hasSuffix("»")) {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return s
    }
}
