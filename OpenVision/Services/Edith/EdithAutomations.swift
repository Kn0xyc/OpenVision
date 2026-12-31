import Foundation

struct EdithAutomation: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var trigger: String
    var steps: [String]
    var enabled = false
    var confirmed = false
    var history: [String] = []
    var maxRuns = 3
    var runs = 0

    init(id: UUID = UUID(), name: String, trigger: String, steps: [String], enabled: Bool = false, confirmed: Bool = false, history: [String] = [], maxRuns: Int = 3, runs: Int = 0) {
        self.id = id
        self.name = name
        self.trigger = trigger
        self.steps = steps
        self.enabled = enabled
        self.confirmed = confirmed
        self.history = history
        self.maxRuns = maxRuns
        self.runs = runs
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try box.decode(String.self, forKey: .name)
        trigger = try box.decode(String.self, forKey: .trigger)
        steps = try box.decode([String].self, forKey: .steps)
        enabled = try box.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        confirmed = try box.decodeIfPresent(Bool.self, forKey: .confirmed) ?? false
        history = try box.decodeIfPresent([String].self, forKey: .history) ?? []
        maxRuns = try box.decodeIfPresent(Int.self, forKey: .maxRuns) ?? 3
        runs = try box.decodeIfPresent(Int.self, forKey: .runs) ?? 0
    }
}

@MainActor
final class EdithAutomations: ObservableObject {
    static let shared = EdithAutomations()
    static let allowedSteps = [
        "lis l ecran", "lis ce document", "lis le code",
        "retiens ce qui est sur ce bureau", "inventaire visuel",
        "quelle est cette couleur", "guide moi pour lire cet ecran",
        "montre la photo du rappel", "etat du mode sans reseau",
        "regarde moi ca", "celui de droite", "garde cet album",
        "propose un diner", "sans four", "relis les points urgents",
        "retire la derniere photo", "classe le rapport",
        "reconstitue ma journee", "extrais la palette",
        "etat des plugins", "que peux tu faire sans reseau",
        "memorise cette vue", "inventaire visuel", "je range",
        "lis ce document", "lis le code"
    ]

    func modify(_ name: String, steps: [String]) -> String {
        let key = EdithDesk.normalize(name)
        guard let index = items.firstIndex(where: { $0.name.contains(key) || $0.trigger.contains(key) }) else {
            return "Automatisation introuvable."
        }
        var checked: [String] = []
        for step in steps {
            guard let allowed = Self.allowedSteps.first(where: { step.contains($0) || $0.contains(step) }) else {
                return "Étape refusée : \(step)."
            }
            checked.append(allowed)
        }
        guard !checked.isEmpty else { return "Aucune étape valide." }
        items[index].steps = checked
        items[index].history.append("modifiée")
        persist()
        return "Automatisation « \(items[index].name) » modifiée. Aperçu : \(checked.joined(separator: " puis "))."
    }

    private(set) var items: [EdithAutomation] = []
    var pending: EdithAutomation?
    private let file = URL.applicationSupportDirectory.appendingPathComponent("edith-v3/automations.json")

    private init() {
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([EdithAutomation].self, from: data) {
            items = saved
        }
    }

    func spokenList() -> String {
        if items.isEmpty { return "Aucune automatisation locale. Dis « Quand je dis …, fais … »." }
        return "Automatisations : " + items.map {
            "\($0.name) : « \($0.trigger) » → \($0.steps.joined(separator: " puis ")) (\($0.enabled ? "active" : "suspendue"))"
        }.joined(separator: " ; ")
    }

    func propose(from original: String) -> String? {
        let key = EdithDesk.normalize(original)
        guard key.hasPrefix("quand je dis ") else { return nil }
        guard let range = key.range(of: " fais ") ?? key.range(of: ", fais ") else {
            return "Précise le déclencheur et les étapes. Exemple : Quand je dis range ceci, fais lis l’écran puis retiens ce qui est sur ce bureau."
        }
        let trigger = String(key[key.index(key.startIndex, offsetBy: 13)..<range.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSteps = String(key[range.upperBound...])
            .replacingOccurrences(of: " puis ", with: "|")
            .split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trigger.isEmpty, !rawSteps.isEmpty else { return "Déclencheur ou étapes manquants." }
        if rawSteps.count > 5 { return "Cinq étapes maximum." }
        if EdithRegistry.action(for: trigger) != nil {
            return "Ce déclencheur entre en collision avec une commande existante."
        }
        var steps: [String] = []
        for step in rawSteps {
            guard let allowed = Self.allowedSteps.first(where: { step.contains($0) || $0.contains(step) }) else {
                return "Étape refusée : \(step). Seules les actions locales déjà présentes sont autorisées."
            }
            if allowed == trigger || step.contains(trigger) { return "Boucle refusée." }
            steps.append(allowed)
        }
        let name = trigger
        pending = EdithAutomation(name: name, trigger: trigger, steps: steps)
        return "Aperçu : quand tu dis « \(trigger) », je ferai \(steps.joined(separator: ", puis ")). Dis « Simule l’automatisation » puis « Je confirme l’automatisation ». Aucune action n’est lancée."
    }

    func simulate() -> String {
        guard let pending else { return "Aucune automatisation en aperçu." }
        return "Simulation locale, sans exécution : " + pending.steps.enumerated().map { "étape \($0.offset + 1) \($0.element)" }.joined(separator: " ; ")
    }

    func confirm() -> String {
        guard var pending else { return "Aucune automatisation à confirmer." }
        pending.confirmed = true
        pending.enabled = true
        items.removeAll { $0.trigger == pending.trigger }
        pending.history.append("activée")
        items.append(pending)
        persist()
        self.pending = nil
        return "Automatisation « \(pending.name) » activée. Elle n’exécute que les étapes locales validées."
    }

    func rename(_ from: String, to: String) -> String {
        let key = EdithDesk.normalize(from)
        let name = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = items.firstIndex(where: { $0.name.contains(key) || $0.trigger.contains(key) }) else {
            return "Automatisation introuvable."
        }
        items[index].name = name
        items[index].history.append("renommée")
        persist()
        return "Automatisation renommée en « \(name) »."
    }

    func noteRun(_ trigger: String) -> Bool {
        guard let index = items.firstIndex(where: { $0.trigger == trigger && $0.enabled }) else { return false }
        if items[index].runs >= items[index].maxRuns { return false }
        items[index].runs += 1
        items[index].history.append("exécutée")
        persist()
        return true
    }

    func match(_ key: String) -> EdithAutomation? {
        items.first { $0.enabled && $0.confirmed && $0.trigger == key }
    }

    func suspend(_ name: String) -> String {
        let key = EdithDesk.normalize(name)
        guard let index = items.firstIndex(where: { $0.name.contains(key) || $0.trigger.contains(key) }) else {
            return "Automatisation introuvable."
        }
        items[index].enabled = false
        persist()
        return "Automatisation « \(items[index].name) » suspendue."
    }

    func remove(_ name: String) -> String {
        let key = EdithDesk.normalize(name)
        let before = items.count
        items.removeAll { $0.name.contains(key) || $0.trigger.contains(key) }
        guard items.count < before else { return "Automatisation introuvable." }
        persist()
        return "Automatisation supprimée."
    }

    private func persist() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtection])
    }
}
