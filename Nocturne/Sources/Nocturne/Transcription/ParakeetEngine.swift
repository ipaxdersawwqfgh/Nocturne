import Foundation
import FluidAudio

/// Parakeet TDT 0.6B v3 (25 idiomas, incl. español, con autodetección) vía CoreML
/// en el Neural Engine, usando el SDK FluidAudio. Los modelos se descargan de
/// HuggingFace la primera vez y quedan cacheados en disco; después, 100% offline.
final class ParakeetEngine: TranscriptionEngine {
    private var manager: AsrManager?

    func prepare() async throws {
        guard manager == nil else { return }
        let models = try await AsrModels.downloadAndLoad(version: .v3)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.manager = manager
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let manager else { throw TranscriptionError.notReady }
        // Estado del decodificador nuevo por dictado: cada enunciado es independiente.
        var decoderState = TdtDecoderState.make()
        let result = try await manager.transcribe(samples, decoderState: &decoderState)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
