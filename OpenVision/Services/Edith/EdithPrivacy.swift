import Foundation

enum EdithPrivacy {
    static var offline: Bool {
        get { UserDefaults.standard.bool(forKey: "edith.offline") }
        set { UserDefaults.standard.set(newValue, forKey: "edith.offline") }
    }

    static func refuseRemote(_ what: String) -> String {
        "Mode sans réseau. \(what) nécessite une connexion. Dis « Quitte le mode sans réseau » pour l’autoriser."
    }

    static func blocked() -> Bool { offline }

    @MainActor
    static func status() -> String {
        var parts: [String] = []
        parts.append(offline
            ? "Mode sans réseau actif. Dictée, OCR, aide et fonctions locales restent disponibles. Aucun repli distant."
            : "Mode sans réseau inactif. Les services distants restent soumis à leurs consentements.")
        if EdithLife.discret { parts.append("Mode discret actif.") }
        if EdithLife.prive { parts.append("Mode privé actif. Les souvenirs facultatifs ne sont pas écrits.") }
        if EdithLife.brief { parts.append("Réponses brèves par défaut.") }
        if EdithCatalog.conduite { parts.append("Mode conduite actif.") }
        parts.append("Initiative \(EdithLife.initiative), humour \(EdithLife.humour).")
        return parts.joined(separator: " ")
    }
}
