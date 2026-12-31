import Foundation
import Combine
import UIKit

struct EdithShortcutPlugin: Identifiable, Codable, Equatable {
    let id: String
    let phrase: String
    var shortcut: String
    var enabled: Bool

    var tesla: Bool { id.hasPrefix("tesla.") }
    var spoken: String { tesla ? phrase : "Lance le plugin " + phrase }
    var ready: Bool { enabled && !shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var url: URL? {
        guard ready else { return nil }
        var link = URLComponents(string: "shortcuts://run-shortcut")
        link?.queryItems = [URLQueryItem(name: "name", value: shortcut)]
        return link?.url
    }

    static let presets: [Self] = [
        ("prepare", "Prépare ma Tesla", "Tesla Préparation"),
        ("cool", "Active la climatisation de la Tesla", "Tesla Climatisation"),
        ("stopClimate", "Arrête la climatisation de la Tesla", "Tesla Arrêt climatisation"),
        ("charge", "Démarre la recharge de la Tesla", "Tesla Recharge"),
        ("stopCharge", "Arrête la recharge de la Tesla", "Tesla Arrêt recharge"),
        ("lock", "Verrouille la Tesla", "Tesla Verrouillage"),
        ("flash", "Fais clignoter les phares de la Tesla", "Tesla Phares"),
        ("trunk", "Ouvre le coffre de la Tesla", "Tesla Coffre"),
        ("sentry", "Active le mode sentinelle de la Tesla", "Tesla Sentinelle")
    ].map { Self(id: "tesla." + $0.0, phrase: $0.1, shortcut: $0.2, enabled: false) }
}

@MainActor
final class EdithPlugins: ObservableObject {
    static let shared = EdithPlugins()
    private let defaults: UserDefaults
    @Published private var disabled: Set<String>
    @Published private(set) var actions: [EdithShortcutPlugin]
    @Published var tesla: Bool { didSet { defaults.set(tesla, forKey: "edith.plugins.tesla") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        disabled = Set(defaults.stringArray(forKey: "edith.plugins.disabled") ?? [])
        tesla = defaults.bool(forKey: "edith.plugins.tesla")
        let data = defaults.data(forKey: "edith.plugins.actions") ?? Data()
        let saved = (try? JSONDecoder().decode([EdithShortcutPlugin].self, from: data)) ?? []
        actions = EdithShortcutPlugin.presets.map { preset in
            saved.first(where: { $0.id == preset.id }) ?? preset
        } + saved.filter { !$0.tesla }
    }

    func enabled(_ key: String) -> Bool { !disabled.contains(key) }
    func enabled(_ route: EdithEndpoint) -> Bool { enabled("relay." + route.rawValue) }
    func enabled(_ item: EdithDestination) -> Bool { enabled("app." + item.name) }
    func set(_ key: String, _ value: Bool) {
        if value { disabled.remove(key) } else { disabled.insert(key) }
        defaults.set(Array(disabled), forKey: "edith.plugins.disabled")
    }

    func voiceSetting(_ phrase: String) -> String? {
        let weatherOn = phrase == "active la meteo" || phrase == "active le plugin meteo"
        let weatherOff = phrase == "desactive la meteo" || phrase == "desactive le plugin meteo"
        if weatherOn || weatherOff {
            guard UIApplication.shared.applicationState == .active else {
                return "Ouvre Édith pour modifier les plugins."
            }
            set("relay.weather", weatherOn)
            return weatherOn
                ? "Plugin météo activé. La localisation n’est pas accordée par ce geste. Si le géocodage est coupé, donne une ville déjà enregistrée."
                : "Plugin météo désactivé."
        }
        let on = phrase.hasPrefix("active le plugin ")
        guard on || phrase.hasPrefix("desactive le plugin ") else { return nil }
        let name = phrase.split(separator: " ").dropFirst(3).joined(separator: " ")
        guard UIApplication.shared.applicationState == .active else {
            return "Ouvre Édith pour modifier les plugins."
        }
        if name.contains("tesla") || name.contains("rapport") || name.contains("confidential")
            || name.contains("produit") || name.contains("chatgpt") {
            return "Ce réglage de confidentialité se change uniquement sur l’iPhone."
        }
        if let app = EdithDestination.all.first(where: { EdithDesk.normalize($0.name) == name }) {
            set("app." + app.name, on)
        } else if let route = EdithEndpoint.allCases.first(where: { EdithDesk.normalize($0.title) == name }) {
            if route == .privacy && on {
                return "Le masquage des données sensibles s’active uniquement sur l’iPhone."
            }
            set("relay." + route.rawValue, on)
        } else {
            return "Vérifie le nom dans Plugins. Tesla, les autorisations et les raccourcis se configurent sur l’iPhone."
        }
        return on ? "Plugin activé." : "Plugin désactivé."
    }

    func match(_ normalized: String) -> EdithShortcutPlugin? {
        actions.first { EdithDesk.normalize($0.spoken) == normalized }
    }

    func allowed(_ action: EdithShortcutPlugin) -> Bool {
        action.ready && (!action.tesla || tesla) && actions.contains(action)
    }

    @discardableResult
    func save(_ item: EdithShortcutPlugin) -> Bool {
        let phrase = EdithDesk.normalize(item.phrase)
        guard !phrase.isEmpty, !item.shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !actions.contains(where: { $0.id != item.id && EdithDesk.normalize($0.spoken) == EdithDesk.normalize(item.spoken) }) else { return false }
        if let index = actions.firstIndex(where: { $0.id == item.id }) {
            actions[index] = item
        } else if !item.tesla { actions.append(item) } else { return false }
        persist()
        return true
    }

    func remove(_ item: EdithShortcutPlugin) {
        guard !item.tesla else { return }
        actions.removeAll { $0.id == item.id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(actions) { defaults.set(data, forKey: "edith.plugins.actions") }
    }
}
