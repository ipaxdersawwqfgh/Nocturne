import Foundation

/// Limpieza conservadora por reglas, sin modelo: quita muletillas obvias (es/en),
/// colapsa espacios y capitaliza la primera letra. Latencia cero.
struct RulesCleaner: TextPostProcessor {
    private static let fillers = try! NSRegularExpression(
        pattern: "(?i)(?<![\\p{L}\\p{N}])(um+|uh+|uhm+|ehm+|eh+|mmm+|hmm+)(?![\\p{L}\\p{N}])[,.]?\\s*"
    )

    func process(_ text: String) async -> String { Self.clean(text) }

    /// Tartamudeos de dictado: palabra corta repetida seguida («que que», «de de», «un un»).
    /// Solo palabras ≤5 letras: los dobles intencionados largos son raros en dictado.
    private static let stutters = try! NSRegularExpression(
        pattern: "(?i)(?<![\\p{L}\\p{N}])(\\p{L}{1,5})(\\s+\\1)+(?![\\p{L}\\p{N}])"
    )

    /// «¿vale?» como coletilla: relleno puro del dictado (la forma afirmativa
    /// «vale la pena», «un vale de descuento» NO se toca). Si tras la coletilla
    /// empieza frase nueva (mayúscula), se cierra con punto.
    private static let valeTagBeforeSentence = try! NSRegularExpression(
        pattern: "(?i)[,;\\s]*¿vale\\?(?=\\s*\\p{Lu})"
    )
    private static let valeTag = try! NSRegularExpression(
        pattern: "(?i)[,;\\s]*¿vale\\?"
    )
    /// «, vale,» intercalado como interjección de relleno.
    private static let valeInterjection = try! NSRegularExpression(
        pattern: "(?i),\\s*vale\\s*,"
    )
    /// «Vale, » arrancando el texto o una frase: asentimiento de relleno.
    private static let valeLead = try! NSRegularExpression(
        pattern: "(?i)(?:^|(?<=[.!?]\\s))vale[,.]\\s+"
    )

    static func clean(_ text: String) -> String {
        var s = fillers.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: ""
        )
        s = stutters.stringByReplacingMatches(
            in: s,
            range: NSRange(s.startIndex..., in: s),
            withTemplate: "$1"
        )
        for (regex, template) in [
            (valeTagBeforeSentence, "."), (valeTag, ""), (valeInterjection, ","), (valeLead, ""),
        ] {
            s = regex.stringByReplacingMatches(
                in: s,
                range: NSRange(s.startIndex..., in: s),
                withTemplate: template
            )
        }
        s = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+([,.;:!?])", with: "$1", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = s.first, first.isLowercase {
            s = first.uppercased() + s.dropFirst()
        }
        return s
    }
}
