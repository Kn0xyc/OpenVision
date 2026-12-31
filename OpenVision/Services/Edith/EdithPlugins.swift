import Foundation
import Combine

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
