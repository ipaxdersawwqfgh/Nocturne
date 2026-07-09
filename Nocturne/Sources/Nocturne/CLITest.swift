import Foundation

/// Smoke test de M1: graba N segundos del micrófono, transcribe y muestra el resultado.
/// Uso: `swift run Nocturne --cli [segundos]` (por defecto 5 s).
enum CLITest {
    /// Prueba del limpiador sin micrófono: `Nocturne --clean "transcripción sucia"`.
    static func runClean(arguments: [String]) {
        let text = arguments.joined(separator: " ")
        guard !text.isEmpty else {
            print("Uso: Nocturne --clean \"texto\"")
            return
        }
        var finished = false
        Task {
            defer { finished = true }
            let start = ContinuousClock.now
            let cleaned = await FoundationModelsCleaner().process(text)
            print("⏱️  \(start.duration(to: .now))")
            print("---\n\(cleaned)\n---")
        }
        while !finished {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    /// Prueba del modo IA sin micrófono:
    ///   `Nocturne --ai "pregunta"`      → responde
    ///   `Nocturne --prompt "idea"`      → mejora el prompt
    static func runAI(arguments: [String], task: AITask) {
        let instruction = arguments.joined(separator: " ")
        guard !instruction.isEmpty else {
            print("Uso: Nocturne --ai|--prompt \"texto\"")
            return
        }
        var finished = false
        Task {
            defer { finished = true }
            print("✨ \(task.label) con \(SettingsStore.shared.aiEngine.label)…")
            let start = ContinuousClock.now
            do {
                let output = try await SettingsStore.shared.makeGenerator().run(instruction, task: task, contextApp: nil)
                print("⏱️  \(start.duration(to: .now))")
                print("---\n\(output)\n---")
            } catch {
                print("❌ Error: \(error)")
            }
        }
        while !finished {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    static func run(arguments: [String]) {
        let seconds = arguments.compactMap(Double.init).first ?? 5
        var finished = false

        Task {
            defer { finished = true }
            do {
                print("Cargando Parakeet v3 (la primera vez descarga los modelos desde HuggingFace)…")
                let engine = ParakeetEngine()
                try await engine.prepare()
                print("Modelo listo.")

                let recorder = AudioRecorder()
                try recorder.start()
                print("🎙️  Grabando \(Int(seconds)) s — habla ahora…")
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                let samples = recorder.stop()
                print("⏳ Transcribiendo \(String(format: "%.1f", Double(samples.count) / 16_000)) s de audio…")

                let start = ContinuousClock.now
                let raw = try await engine.transcribe(samples)
                let elapsed = start.duration(to: .now)

                print("📝 Crudo  → \(raw)")
                let cleaned = await SettingsStore.shared.makeProcessor().process(raw)
                print("✨ Limpio → \(cleaned)")
                print("⏱️  Latencia ASR: \(elapsed)")
            } catch {
                print("❌ Error: \(error)")
            }
        }

        // Mantener vivo el run loop principal (necesario para TCC/audio) hasta terminar.
        while !finished {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }
}
