import Foundation
import Combine

/// Una regla de expansión de texto para frases repetitivas.
struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var trigger: String     // El atajo o palabra clave (ej. "my email")
    var text: String        // El texto largo a insertar (ej. "you@example.com")
}

/// Almacén de Snippets: similar al VocabularyStore, expande abreviaturas o plantillas
/// de texto completo de forma local y determinista.
@MainActor
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore()

    @Published var snippets: [Snippet] {
        didSet { persist() }
    }

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Nocturne/snippets.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([Snippet].self, from: data) {
            snippets = decoded
        } else {
            // Unos por defecto para que no salga vacío en el primer arranque
            snippets = [
                Snippet(trigger: "my email address", text: "you@example.com"),
                Snippet(trigger: "my referral link", text: "Hey, use my referral link to get 1 month off Nocturne! https://example.com"),
                Snippet(trigger: "organize thoughts prompt", text: "Organize these unstructured thoughts into a clear, polished version without changing the core meaning.")
            ]
            persist()
        }
    }

    func add() {
        snippets.insert(Snippet(trigger: "", text: ""), at: 0)
    }

    func delete(_ snippet: Snippet) {
        snippets.removeAll { $0.id == snippet.id }
    }

    /// Reemplaza los disparadores (triggers) en el texto dictado por sus expansiones completas.
    func apply(_ text: String) -> String {
        guard !snippets.isEmpty else { return text }
        var result = text
        // Ordenar por longitud de trigger descendente para evitar que sub-coincidencias expandan antes
        let sortedSnippets = snippets.sorted { $0.trigger.count > $1.trigger.count }
        
        for snippet in sortedSnippets {
            let trigger = snippet.trigger.trimmingCharacters(in: .whitespaces)
            guard !trigger.isEmpty else { continue }
            
            // Buscar la palabra clave de forma insensible a mayúsculas
            let pattern = "(?i)\\b\(NSRegularExpression.escapedPattern(for: trigger))\\b"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..., in: result)
                let template = NSRegularExpression.escapedTemplate(for: snippet.text)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
            }
        }
        return result
    }

    private func persist() {
        let valid = snippets.filter { !$0.trigger.trimmingCharacters(in: .whitespaces).isEmpty }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(valid)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Fallo silencioso
        }
    }
}
