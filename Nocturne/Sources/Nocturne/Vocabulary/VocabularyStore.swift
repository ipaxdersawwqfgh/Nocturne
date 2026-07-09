import Foundation
import Combine

/// Una regla de sustitución del vocabulario personalizado.
struct VocabRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var from: String        // lo que suele transcribirse mal (p. ej. "jon", "get user data")
    var to: String          // la forma correcta (p. ej. "John", "getUserData")
    var wholeWord: Bool = true
    var caseSensitive: Bool = false
}

/// Diccionario del usuario: sustituciones deterministas que se aplican al texto final
/// (tras la limpieza) antes de insertarlo. Arregla nombres propios, jerga, identificadores
/// técnicos y términos que el ASR transcribe mal de forma recurrente. 100% local.
@MainActor
final class VocabularyStore: ObservableObject {
    static let shared = VocabularyStore()

    @Published var rules: [VocabRule] {
        didSet { persist(); rebuild() }
    }

    private var compiled: [(regex: NSRegularExpression, to: String)] = []
    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Nocturne/vocabulary.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([VocabRule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
        rebuild()
    }

    func add() {
        rules.insert(VocabRule(from: "", to: ""), at: 0)
    }

    func delete(_ rule: VocabRule) {
        rules.removeAll { $0.id == rule.id }
    }

    /// Aplica todas las reglas al texto. Barato: nada que hacer si no hay reglas.
    func apply(_ text: String) -> String {
        guard !compiled.isEmpty else { return text }
        var result = text
        for (regex, replacement) in compiled {
            let range = NSRange(result.startIndex..., in: result)
            // Escapar `$` y `\` del reemplazo para que sea literal (no plantilla regex).
            let template = NSRegularExpression.escapedTemplate(for: replacement)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }

    private func rebuild() {
        compiled = rules.compactMap { rule in
            let from = rule.from.trimmingCharacters(in: .whitespaces)
            guard !from.isEmpty else { return nil }
            var pattern = NSRegularExpression.escapedPattern(for: from)
            if rule.wholeWord {
                // Límites por letra/dígito Unicode (funciona con acentos, camelCase, etc.).
                pattern = "(?<![\\p{L}\\p{N}])\(pattern)(?![\\p{L}\\p{N}])"
            }
            var options: NSRegularExpression.Options = []
            if !rule.caseSensitive { options.insert(.caseInsensitive) }
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
            return (regex, rule.to)
        }
    }

    private func persist() {
        let valid = rules.filter { !$0.from.trimmingCharacters(in: .whitespaces).isEmpty }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(valid)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // El vocabulario no debe tumbar nada; fallo silencioso.
        }
    }
}
