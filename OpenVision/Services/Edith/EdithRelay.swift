import Foundation
import CoreFoundation
import Combine

enum EdithEndpoint: String, CaseIterable {
    case vision, compare, search, documents, suggestions, connectors, agents, privacy, weather, geocode
    case export = "memory/export"

    var title: String {
        switch self {
        case .vision: return "Analyser une vue"
        case .compare: return "Comparer deux vues"
        case .search: return "Recherche web"
        case .documents: return "Documents"
        case .suggestions: return "Suggestions"
        case .connectors: return "Connecteurs"
        case .agents: return "Profils Hermes"
        case .privacy: return "Masquer les données sensibles"
        case .weather: return "Météo"
        case .geocode: return "Localiser un lieu"
        case .export: return "Exporter la mémoire"
        }
    }

    var symbol: String {
        switch self {
        case .vision: return "viewfinder"
        case .compare: return "rectangle.split.2x1"
        case .search: return "globe"
        case .documents: return "doc.text"
        case .suggestions: return "lightbulb"
        case .connectors: return "link"
        case .agents: return "person.2"
        case .privacy: return "lock.shield"
        case .weather: return "cloud.sun"
        case .geocode: return "map"
        case .export: return "square.and.arrow.up"
        }
    }

    static func spoken(_ phrase: String) -> Self? {
        switch phrase {
        case "analyse cette vue", "analyse cette image", "ouvre la vision": return .vision
        case "compare les deux vues", "compare les deux photos": return .compare
        case "ouvre la recherche web": return .search
        case "ouvre mes documents": return .documents
        case "montre mes suggestions": return .suggestions
        case "affiche les connecteurs": return .connectors
        case "affiche les profils": return .agents
        case "ouvre la confidentialite": return .privacy
        case "ouvre la meteo": return .weather
        case "localise un lieu": return .geocode
        case "exporte ma memoire": return .export
        default: return nil
        }
    }
}

struct RelayProblem: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
    static func http(_ status: Int) -> Self {
        switch status {
        case 400: return Self("Demande refusée. Vérifie le format et retire les secrets.")
        case 401: return Self("Clé mobile refusée. Vérifie la connexion Hermes.")
        case 403: return Self("Requête protégée. Aucune nouvelle tentative automatique.")
        case 404: return Self("Fonction indisponible sur ce relais ou document introuvable.")
        case 409: return Self("Mémoire pleine. La limite est de 100 souvenirs.")
        case 413: return Self("Fichier trop volumineux. Réduis la taille des images.")
        case 415: return Self("Format non pris en charge.")
        case 429: return Self("Relais occupé. Patiente avant de réessayer.")
        case 502, 503: return Self("Service temporairement indisponible.")
        default: return Self("Erreur HTTP \(status).")
        }
    }
}

private final class EdithNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class EdithRelay: ObservableObject {
    static let shared = EdithRelay()
    private var session = URLSession(configuration: .ephemeral, delegate: EdithNoRedirect(), delegateQueue: nil)

    func rebuildSessionForTests(_ configuration: URLSessionConfiguration) {
        session = URLSession(configuration: configuration, delegate: EdithNoRedirect(), delegateQueue: nil)
    }
    @Published private(set) var version = ""
    @Published private(set) var speech = false
    @Published private(set) var memoryAnnounced = false
    @Published private(set) var status = "Relais à vérifier"
    @Published private(set) var suggestions = ""
    @Published private(set) var checking = false
    private var verifiedBase: URL?
    private var lastCheck = Date.distantPast
    private var base: URL? {
        let config = SettingsManager.shared.settings
        guard config.hermesAuthMode == .apiKey, !config.hermesAPIKey.isEmpty,
              let url = HermesService.apiBase(from: config.hermesServerURL),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return nil }
        return url
    }
    var available: Bool { base != nil && base == verifiedBase && version.hasPrefix("4.") }
    var canSpeak: Bool { available && speech }

    func refresh(force: Bool = false) async {
        if EdithPrivacy.offline {
            status = EdithPrivacy.refuseRemote("Le relais")
            return
        }
        guard !checking else { return }
        guard let address = base else {
            verifiedBase = nil
            version = ""
            speech = false
            memoryAnnounced = false
            suggestions = ""
            status = "Configure la clé mobile et l’adresse HTTPS dans Hermes."
            return
        }
        if !force && verifiedBase == address && Date().timeIntervalSince(lastCheck) < 30 { return }
        checking = true
        defer { checking = false }
        if verifiedBase != address { verifiedBase = nil; suggestions = "" }
        do {
            let data = try await request("capabilities")
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  HermesService.parseCapabilities(data) != nil else { throw RelayProblem("Relais non reconnu.") }
            version = obj["version"] as? String ?? ""
            speech = obj["speech"] as? String == "piper-fr"
            memoryAnnounced = obj["memory"] != nil
            verifiedBase = address
            lastCheck = Date()
            status = available ? "Édith \(version) · " + (speech ? "Piper annoncé" : "Voix Apple")
                : "Relais \(version.isEmpty ? "sans version" : version) · services V4 indisponibles"
            if available && EdithPlugins.shared.enabled(.suggestions) {
                do { suggestions = try await display(.suggestions) }
                catch { suggestions = "Suggestions indisponibles." }
            } else { suggestions = "" }
        } catch {
            verifiedBase = nil
            speech = false
            memoryAnnounced = false
            suggestions = ""
            status = error.localizedDescription
        }
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                         query: [URLQueryItem] = []) async throws -> Data {
        if EdithPrivacy.offline { throw RelayProblem(EdithPrivacy.refuseRemote("Le relais")) }
        guard let root = base, var parts = URLComponents(url: root.appendingPathComponent(path),
              resolvingAgainstBaseURL: false) else { throw RelayProblem("Connexion HTTPS requise.") }
        if !query.isEmpty { parts.queryItems = query }
        guard !HermesService.sessionKey.hasSuffix(":device") || path == "capabilities" else {
            throw RelayProblem("Identifiant de l’iPhone indisponible. Déverrouille-le puis réessaie.")
        }
        guard let url = parts.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: path == "capabilities" ? 12 : 90)
        let token = SettingsManager.shared.settings.hermesAPIKey
        req.httpMethod = method
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.setValue(HermesService.sessionKey, forHTTPHeaderField: "X-Hermes-Session-Key")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: req)
        guard root == base, token == SettingsManager.shared.settings.hermesAPIKey else { throw CancellationError() }
        if EdithPrivacy.offline { throw RelayProblem(EdithPrivacy.refuseRemote("Le relais")) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else { throw RelayProblem.http(status) }
        guard data.count <= 12 * 1024 * 1024 else { throw RelayProblem("Réponse trop lourde.") }
        return data
    }

    func call(_ route: EdithEndpoint, body: [String: Any]? = nil, query: [URLQueryItem] = [],
              document: String? = nil, delete: Bool = false) async throws -> Data {
        guard EdithPlugins.shared.enabled(route) else { throw RelayProblem("Outil désactivé dans Plugins.") }
        guard available else { throw RelayProblem("Vérifie le relais V4.") }
        var path = "edith/" + route.rawValue
        if let document {
            guard route == .documents, Self.validID(document) else { throw RelayProblem("Identifiant de document invalide.") }
            path += "/" + document
        } else if delete { throw RelayProblem("Document manquant.") }
        let data = try await request(path, method: delete ? "DELETE" : (body == nil ? "GET" : "POST"), body: body, query: query)
        guard EdithPlugins.shared.enabled(route) else { throw RelayProblem("Outil désactivé pendant la requête. Résultat ignoré.") }
        return data
    }

    nonisolated static func spokenHTTP(_ status: Int) -> String {
        switch status {
        case 400: return "Requête refusée (400)."
        case 401: return "Clé mobile refusée (401)."
        case 403: return "Accès refusé (403). Aucune retransmission."
        case 404: return "Route absente (404)."
        case 409: return "Conflit (409)."
        case 413: return "Contenu trop lourd (413)."
        case 415: return "Format refusé (415)."
        case 429: return "Trop de demandes (429). Réessaie plus tard."
        case 502, 503: return "Relais indisponible (\(status))."
        default: return "Erreur relais \(status)."
        }
    }

    nonisolated static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    func display(_ route: EdithEndpoint, body: [String: Any]? = nil) async throws -> String {
        let data = try await call(route, body: body)
        let obj = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        return Self.describe(obj)
    }

    func updateSuggestions(_ enabled: Bool?) async throws {
        if let enabled { _ = try await call(.suggestions, body: ["enabled": enabled]) }
        suggestions = try await display(.suggestions)
    }

    nonisolated static func describe(_ value: Any, depth: Int = 0) -> String {
        guard depth < 8 else { return "…" }
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "Oui" : "Non" }
            return number.stringValue
        }
        if let list = value as? [Any] {
            return list.isEmpty ? "Aucun élément" : list.prefix(60).map { describe($0, depth: depth+1) }.joined(separator: "\n\n")
        }
        guard let obj = value as? [String: Any] else { return "—" }
        if obj["usable"] as? Bool == false, let advice = obj["advice"] as? String, !advice.isEmpty { return advice }
        let labels = ["brightness":"Luminosité", "contrast":"Contraste", "blur":"Indice de flou", "width":"Largeur", "height":"Hauteur",
                      "ocr_before":"Texte possible avant", "ocr_after":"Texte possible après", "pixel_difference":"Écart mesuré",
                      "observed":"Observations", "hypothesis":"Hypothèses", "state":"État", "profiles":"Profils", "ocr_engine":"Moteur de lecture",
                      "max_iterations":"Itérations maximum", "max_parallel":"Parallélisme maximum", "max_seconds":"Durée maximale (s)",
                      "title":"Titre", "snippet":"Extrait", "engine":"Moteur", "query":"Recherche", "hits":"Résultats", "changed":"Changement détecté","ocr":"Lecture possible","confidence":"Confiance","description":"Description",
                      "advice":"Conseil","before":"Avant","after":"Après","enabled":"Activé","push":"Notifications push",
                      "status":"État","name":"Nom","items":"Éléments","suggestions":"Suggestions","redacted":"Texte masqué",
                      "agents":"Profils","connectors":"Connecteurs","quality":"Qualité","usable":"Exploitable","score":"Score",
                      "temperature_2m":"Température","relative_humidity_2m":"Humidité","wind_speed_10m":"Vent","time":"Date"]
        var prefix = ""
        if let confidence = obj["confidence"] as? Double, confidence < 0.8 {
            prefix = "Lecture incertaine · vérifie le texte sur l’original.\n\n"
        }
        return prefix + obj.keys.sorted().compactMap { key -> String? in
            guard !["jpeg","token","key","api_key","password","secret","authorization","base64"].contains(key.lowercased()), let item = obj[key] else { return nil }
            let title = labels[key] ?? key.replacingOccurrences(of: "_", with: " ").capitalized
            return title + " · " + describe(item, depth: depth+1)
        }.joined(separator: "\n")
    }
}
