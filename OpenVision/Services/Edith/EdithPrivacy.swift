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

    static func status() -> String {
        offline
            ? "Mode sans réseau actif. Dictée, OCR, aide et fonctions locales restent disponibles. Aucun repli distant."
            : "Mode sans réseau inactif. Les services distants restent soumis à leurs consentements."
    }
}
