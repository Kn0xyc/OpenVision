import Foundation
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif

@MainActor
final class EdithTalk: ObservableObject {
    static let shared = EdithTalk()
    var interpreting = false
    var incomingOnly = false
    var source = "fr"
    var target = "it"
    var lastIncoming = ""
    var pendingDecision: [String] = []
    var pendingCall: String?
    var pendingPhones: [String] = []
    var pendingMessage: String?
    var pendingTimers: [(Int, String)] = []
    var telepromptIndex = 0

    func startPair(_ phrase: String) -> String? {
        let key = EdithDesk.normalize(phrase)
        guard key.contains("traduis entre") || key.contains("interprete") else { return nil }
        let langs = languages(in: key)
        guard langs.count >= 2 else { return "Précise deux langues, par exemple français et italien." }
        source = langs[0]
        target = langs[1]
        interpreting = true
        incomingOnly = false
        return "Interprète local entre \(name(source)) et \(name(target)). Parle, je traduis dans l’autre langue. Dis « Arrête l’interprète » pour quitter. Les packs de langues doivent être installés sur l’iPhone."
    }

    func stop() -> String {
        interpreting = false
        incomingOnly = false
        pendingCall = nil
        pendingPhones = []
        pendingMessage = nil
        pendingTimers = []
        return "Interprète arrêté."
    }

    func translateTurn(_ text: String) async -> String {
        let detected = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? source
        let from: String
        let to: String
        if detected.hasPrefix(source) {
            from = source; to = target
        } else if detected.hasPrefix(target) {
            from = target; to = source
        } else {
            return "Langue détectée : \(detected). Elle n’appartient pas à la paire \(name(source)) / \(name(target)). Je ne retraduis pas."
        }
        let translated = await Self.translate(Self.applyGlossary(text), from: from, to: to)
        return "\(name(from)) vers \(name(to)). \(translated)"
    }

    func explainAcronym(in text: String) -> String {
        let tokens = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard let acronym = tokens.last(where: { $0.count >= 2 && $0 == $0.uppercased() && $0.rangeOfCharacter(from: .letters) != nil }) else {
            return "Aucun acronyme dans la dernière phrase conservée."
        }
        let known: [String: String] = [
            "VLAN": "réseau local virtuel",
            "DHCP": "attribution automatique d’adresses",
            "DNS": "résolution de noms",
            "TTC": "toutes taxes comprises",
            "HT": "hors taxes",
            "QR": "code graphique à lecture rapide",
            "OCR": "reconnaissance optique de caractères",
            "PDF": "format de document portable",
            "VPN": "réseau privé virtuel",
            "SSID": "nom d’un réseau Wi-Fi",
            "POE": "alimentation par Ethernet",
            "SFP": "module fibre enfichable",
            "IP": "adresse de protocole Internet",
            "USB": "bus série universel"
        ]
        if let meaning = known[acronym] {
            return "\(acronym) : \(meaning). Explication locale, à confirmer selon le contexte."
        }
        return "\(acronym) : le contexte local ne suffit pas. Plusieurs sens restent possibles. Aucun service distant n’a été appelé."
    }

    func suggestedReply(objection: String, dossier: String) -> String {
        let base = dossier.isEmpty ? "Je n’ai pas de dossier sélectionné." : "D’après le dossier local : \(String(dossier.prefix(160)))."
        let heard = objection.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = heard.isEmpty ? "Je n’ai pas d’objection récente à reformuler." : "Tu peux répondre : « Sur ce point, \(String(heard.prefix(80))), je vérifie et je te confirme. »"
        return "Suggestion courte, non envoyée. \(base) \(reply)"
    }

    static func detectedLanguage(_ text: String) -> String {
        NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "und"
    }

    static func rememberTerm(_ term: String, meaning: String) -> String {
        let key = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 2, value.count >= 2 else { return "Précise le terme et son sens." }
        var glossary = UserDefaults.standard.dictionary(forKey: "edith.glossary") as? [String: String] ?? [:]
        glossary[key] = value
        UserDefaults.standard.set(glossary, forKey: "edith.glossary")
        return "Glossaire local : \(key) veut dire \(value)."
    }

    static func applyGlossary(_ text: String) -> String {
        let glossary = UserDefaults.standard.dictionary(forKey: "edith.glossary") as? [String: String] ?? [:]
        var value = text
        for (term, meaning) in glossary where !term.isEmpty {
            value = value.replacingOccurrences(of: term, with: "\(term) (\(meaning))", options: [.caseInsensitive])
        }
        return value
    }

    static func translate(_ text: String, from: String, to: String) async -> String {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            do {
                let session = TranslationSession(installedSource: Locale.Language(identifier: from),
                                                 target: Locale.Language(identifier: to))
                let response = try await session.translate(String(text.prefix(400)))
                return response.targetText
            } catch {
                return "Traduction hors ligne indisponible pour \(from) vers \(to). Installe les langues sur l’iPhone. Texte original conservé : \(String(text.prefix(180)))"
            }
        }
        #endif
        return "Traduction locale indisponible. Texte original : \(String(text.prefix(180)))"
    }

    private func languages(in key: String) -> [String] {
        let table = [
            ("francais", "fr"), ("italien", "it"), ("anglais", "en"),
            ("espagnol", "es"), ("allemand", "de"), ("portugais", "pt")
        ]
        return table.compactMap { key.contains($0.0) ? $0.1 : nil }
    }

    private func name(_ code: String) -> String {
        ["fr": "français", "it": "italien", "en": "anglais", "es": "espagnol", "de": "allemand", "pt": "portugais"][code] ?? code
    }
}
