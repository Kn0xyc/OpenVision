import Foundation

/// Prépare une transcription française sans détruire une référence, une IP ou un numéro dicté.
enum EdithPhrase {
    struct Prepared {
        let original: String
        let key: String
        let negated: Bool
    }

    static func prepare(_ text: String) -> Prepared {
        let original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = EdithDesk.normalize(original)
        for wake in ["edith", "ok vision", "ok edith", "dis edith"] {
            if key == wake { key = ""; break }
            if key.hasPrefix(wake + " ") {
                key = String(key.dropFirst(wake.count + 1))
                break
            }
        }
        let fillers: Set<String> = ["euh", "heu", "hum", "hmm", "ben", "bah", "euhm"]
        var tokens = key.split(separator: " ").map(String.init).filter { !fillers.contains($0) }
        tokens = collapseRepeats(tokens)
        key = collapsePhrase(tokens.joined(separator: " "))
        let words = Set(key.split(separator: " ").map(String.init))
        let negated = !words.isDisjoint(with: ["non", "ne", "pas", "jamais", "sans"])
            || key.hasPrefix("n ")
        return Prepared(original: original, key: key, negated: negated)
    }

    /// Contenu dicté après un préfixe, en conservant la casse, les points et les chiffres.
    static func payload(original: String, after prefixes: [String]) -> String {
        let folded = original.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                      locale: Locale(identifier: "fr_FR"))
        for prefix in prefixes {
            let needle = prefix.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                        locale: Locale(identifier: "fr_FR"))
            if let range = folded.range(of: needle) {
                let start = original.index(original.startIndex,
                                           offsetBy: folded.distance(from: folded.startIndex, to: range.upperBound))
                return original[start...].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    static func matches(_ key: String, _ aliases: [String]) -> Bool {
        aliases.contains(key)
    }

    private static func collapseRepeats(_ tokens: [String]) -> [String] {
        var out: [String] = []
        for token in tokens where out.last != token { out.append(token) }
        return out
    }

    private static func collapsePhrase(_ text: String) -> String {
        let parts = text.split(separator: " ").map(String.init)
        guard parts.count >= 4, parts.count.isMultiple(of: 2) else { return text }
        let mid = parts.count / 2
        if Array(parts[..<mid]) == Array(parts[mid...]) {
            return parts[..<mid].joined(separator: " ")
        }
        return text
    }
}
