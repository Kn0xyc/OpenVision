import Foundation

struct EdithVoiceRequest {
    let route: EdithEndpoint
    let value: String
    init?(_ phrase: String) {
        let fixed: [String: EdithEndpoint] = ["lis mes suggestions": .suggestions,
            "liste les connecteurs": .connectors, "liste les profils": .agents]
        if let item = fixed[phrase] { route = item; value = ""; return }
        let prefixes: [(String, EdithEndpoint)] = [("meteo a ", .weather), ("quel temps fait il a ", .weather),
            ("recherche sur le web ", .search), ("localise la ville de ", .geocode)]
        if phrase == "meteo" || phrase == "quel temps fait il" || phrase == "quelle meteo" {
            route = .weather
            value = UserDefaults.standard.string(forKey: "edith.city") ?? ""
            return
        }
        guard let (prefix, item) = prefixes.first(where: { phrase.hasPrefix($0.0) }) else { return nil }
        route = item
        value = String(phrase.dropFirst(prefix.count))
        guard !value.isEmpty else { return nil }
        if item == .weather || item == .geocode {
            UserDefaults.standard.set(value, forKey: "edith.city")
        }
    }

    @MainActor func run() async throws -> String {
        let relay = EdithRelay.shared
        guard EdithPlugins.shared.enabled(route) else { throw RelayProblem("Plugin désactivé.") }
        if route == .weather && !EdithPlugins.shared.enabled(.geocode) {
            throw RelayProblem("Le géocodage est coupé. Nomme une ville seulement après avoir réactivé « Localiser un lieu », ou enregistre d’abord une ville.")
        }
        if (route == .weather || route == .geocode) && value.isEmpty {
            throw RelayProblem("Aucune ville enregistrée. Dis « Météo à » suivi d’une ville. Je n’active pas la localisation.")
        }
        if !relay.available { await relay.refresh() }
        typealias Row = [String: Any]
        func rows(_ data: Data) throws -> [Row] {
            let json = try JSONSerialization.jsonObject(with: data)
            let object = json as? Row
            return (json as? [Row]) ?? (object?["hits"] as? [Row]) ?? (object?["results"] as? [Row]) ?? []
        }
        switch route {
        case .search:
            let data = try await relay.call(.search, body: ["query": value, "personal": false])
            let results = try rows(data).prefix(3).compactMap { row -> String? in
                guard let title = row["title"] as? String, !title.isEmpty else { return nil }
                let snippet = (row["snippet"] as? String) ?? (row["extrait"] as? String) ?? ""
                let link = (row["url"] as? String) ?? (row["link"] as? String) ?? ""
                let safeLink = link.hasPrefix("https://") ? link : ""
                return [title, snippet, safeLink].filter { !$0.isEmpty }.joined(separator: " — ")
            }
            return results.isEmpty ? "Aucun résultat." : results.joined(separator: ". ")
        case .weather, .geocode:
            let data = try await relay.call(.geocode, query: [URLQueryItem(name: "q", value: value)])
            let found = try rows(data)
            guard let first = found.first else { throw RelayProblem("Lieu introuvable.") }
            if found.count > 1 {
                let names = found.prefix(3).compactMap { $0["display_name"] as? String }
                if route == .geocode || route == .weather {
                    let listed = names.joined(separator: " ; ")
                    if route == .geocode { return "Plusieurs lieux : \(listed). Précise la ville ou le pays." }
                    throw RelayProblem("Plusieurs lieux possibles : \(listed). Précise la ville.")
                }
            }
            let name = first["display_name"] as? String ?? value
            if route == .geocode { return name }
            guard let x = first["lat"], let y = first["lon"],
                  let lat = Double(String(describing: x)), let lon = Double(String(describing: y)),
                  (-90...90).contains(lat), (-180...180).contains(lon) else { throw RelayProblem("Lieu imprécis.") }
            let weather = try await relay.call(.weather, query: [
                URLQueryItem(name: "lat", value: String(lat)), URLQueryItem(name: "lon", value: String(lon))])
            let json = try JSONSerialization.jsonObject(with: weather) as? Row
            let current = (json?["current"] as? Row) ?? (json?["current_weather"] as? Row)
            guard let degrees = (current?["temperature_2m"] ?? current?["temperature"]) as? NSNumber else {
                throw RelayProblem("Température indisponible.")
            }
            return "\(name). \(degrees.stringValue) degrés."
        default:
            let result = try await relay.display(route)
            return result.isEmpty ? "Aucun résultat." : result
        }
    }
}
