import Foundation
import FoundationModels

/// Mantiene una sesión del limpiador PRE-CALENTADA lista para usar, y repone otra en
/// segundo plano tras cada uso. Así el prefill de las instrucciones (~500 tokens en el
/// ANE) sale del camino crítico del dictado: cuando llega el texto a limpiar, la sesión
/// ya tiene las instrucciones procesadas y solo hay que generar la corrección.
///
/// Se usa UNA sesión por dictado (y se descarta) para que el transcript acumulado no
/// engorde el contexto ni ralentice generaciones sucesivas.
@MainActor
final class CleanerSession {
    static let shared = CleanerSession()
    private var warmed: LanguageModelSession?

    private init() {}

    /// Prepara la primera sesión (llamar al arrancar, en segundo plano).
    func prewarm() {
        guard FoundationModelsCleaner.isAvailable else { return }
        if warmed == nil {
            warmed = makeWarmedSession()
        }
    }

    /// Devuelve una sesión lista y encola la reposición de la siguiente.
    func take() -> LanguageModelSession {
        let session = warmed ?? LanguageModelSession(instructions: FoundationModelsCleaner.instructions)
        // Reponer para el próximo dictado (su prewarm corre en background del sistema).
        warmed = makeWarmedSession()
        return session
    }

    private func makeWarmedSession() -> LanguageModelSession {
        let session = LanguageModelSession(instructions: FoundationModelsCleaner.instructions)
        session.prewarm()
        return session
    }
}
