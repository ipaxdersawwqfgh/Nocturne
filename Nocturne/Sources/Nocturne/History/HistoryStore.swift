import Foundation
import Combine

struct DictationRecord: Codable, Identifiable, Equatable {
    enum Mode: String, Codable {
        case dictation
        case ai       // legado (entradas antiguas)
        case prompt   // mejorar prompt
        case answer   // responder pregunta

        var label: String {
            switch self {
            case .dictation: return "Dictado"
            case .ai: return "IA"
            case .prompt: return "Prompt"
            case .answer: return "Respuesta"
            }
        }

        var symbol: String {
            switch self {
            case .dictation: return "mic.fill"
            case .ai: return "sparkles"
            case .prompt: return "wand.and.stars"
            case .answer: return "questionmark.bubble.fill"
            }
        }

        /// ¿La entrada tiene dos partes (lo que dijiste + lo que devolvió la IA)?
        var isAI: Bool { self != .dictation }
    }

    let id: UUID
    let date: Date
    let mode: Mode
    let raw: String      // transcripción cruda del ASR
    let final: String    // texto insertado (limpio o generado)
    let latencyMs: Int   // ASR + limpieza/generación
    let app: String?     // app en primer plano al insertar
    let durationSeconds: Double? // duración de la grabación de voz
}

/// Historial de dictados. Siempre vive en memoria; solo persiste a disco
/// (~/Library/Application Support/Nocturne/history.json) si el ajuste está activo.
/// Nunca sale del Mac.
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var records: [DictationRecord] = []

    private let maxRecords = 500
    private var persistTask: Task<Void, Never>?
    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Nocturne/history.json")
    }()

    private init() {
        load()
    }

    func add(mode: DictationRecord.Mode, raw: String, final: String, latencyMs: Int, app: String?, durationSeconds: Double?) {
        let record = DictationRecord(
            id: UUID(), date: Date(), mode: mode,
            raw: raw, final: final, latencyMs: latencyMs, app: app,
            durationSeconds: durationSeconds
        )
        records.insert(record, at: 0)
        if records.count > maxRecords {
            records.removeLast(records.count - maxRecords)
        }
        persistIfEnabled()
    }

    func delete(_ record: DictationRecord) {
        records.removeAll { $0.id == record.id }
        persistIfEnabled()
    }

    func clearAll() {
        records.removeAll()
        persistTask?.cancel()
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Escritura con debounce (1 s) y fuera del hilo principal: dictados seguidos
    /// producen una sola escritura, y serializar 500 entradas nunca bloquea la UI.
    private func persistIfEnabled() {
        guard SettingsStore.shared.saveHistory else { return }
        persistTask?.cancel()
        let snapshot = records
        let url = fileURL
        persistTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(snapshot)
                try data.write(to: url, options: .atomic)
                // Solo legible por tu usuario.
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o600], ofItemAtPath: url.path
                )
            } catch {
                // El historial nunca debe tumbar un dictado; fallo silencioso.
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        records = (try? decoder.decode([DictationRecord].self, from: data)) ?? []
    }
}
