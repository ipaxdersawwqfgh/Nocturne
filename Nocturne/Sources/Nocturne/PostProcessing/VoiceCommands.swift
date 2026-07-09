import Foundation

/// Comandos de formato dictados («punto y aparte», «nueva línea», «dos puntos»…)
/// convertidos a sus signos de forma determinista, ANTES de la limpieza.
///
/// Solo comandos multi-palabra inequívocos: «coma» o «punto» sueltos corromperían
/// frases normales («está en coma», «el punto de venta») — de las comas y puntos
/// normales ya se encarga la limpieza IA. Solo se aplican en dictado normal
/// (no en modo asistente ni verbatim).
enum VoiceCommands {
    /// Orden importa: las frases largas primero («punto y aparte» antes que «punto y coma»).
    /// El reemplazo ya incluye el espaciado correcto.
    private static let commands: [(pattern: String, replacement: String)] = [
        // Español — estructura
        ("punto y aparte", ".\n"),
        ("punto y seguido", ". "),
        ("punto y coma", "; "),
        ("dos puntos", ": "),
        ("puntos suspensivos", "… "),
        ("nueva línea", "\n"),
        ("salto de línea", "\n"),
        ("nuevo párrafo", "\n\n"),
        ("signo de interrogación", "? "),
        ("signo de exclamación", "! "),
        ("abre paréntesis", " ("),
        ("cierra paréntesis", ") "),
        ("abre comillas", " \""),
        ("cierra comillas", "\" "),
        // Español — correos y webs
        ("arroba", "@"),
        ("punto com", ".com"),
        ("punto es", ".es"),
        ("punto net", ".net"),
        ("punto org", ".org"),
        // Inglés
        ("new line", "\n"),
        ("new paragraph", "\n\n"),
        ("question mark", "? "),
        ("exclamation mark", "! "),
        ("semicolon", "; "),
        ("dot com", ".com"),
    ]

    private static let compiled: [(NSRegularExpression, String)] = commands.compactMap { cmd in
        // El comando con los espacios/comas-del-ASR alrededor:
        // «hola punto y aparte qué tal» → «hola.\nQué tal» (el cleaner capitaliza).
        let escaped = NSRegularExpression.escapedPattern(for: cmd.pattern)
        let pattern = "(?i)[ ,.]*(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])[ ,.]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        return (regex, NSRegularExpression.escapedTemplate(for: cmd.replacement))
    }

    static func apply(_ text: String) -> String {
        var s = text
        for (regex, replacement) in compiled {
            s = regex.stringByReplacingMatches(
                in: s, range: NSRange(s.startIndex..., in: s), withTemplate: replacement
            )
        }
        // Arreglos de espaciado tras las sustituciones.
        s = s.replacingOccurrences(of: " \n", with: "\n")
        s = s.replacingOccurrences(of: "\n ", with: "\n")
        s = s.replacingOccurrences(of: "  ", with: " ")
        s = s.replacingOccurrences(of: " @", with: "@")
        s = s.replacingOccurrences(of: "@ ", with: "@")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
