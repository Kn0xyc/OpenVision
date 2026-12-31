import Foundation

struct EdithAutomation: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var trigger: String
    var steps: [String]
    var enabled = false
    var confirmed = false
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
        "etat des plugins", "que peux tu faire sans reseau"
    ]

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
        items.append(pending)
        persist()
        self.pending = nil
        return "Automatisation « \(pending.name) » activée. Elle n’exécute que les étapes locales validées."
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
