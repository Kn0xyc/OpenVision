import Foundation

@MainActor
final class EdithInspect: ObservableObject {
    static let shared = EdithInspect()
    static let required = ["plaque", "ensemble", "détail", "référence"]

    var slots: [String: Data] = [:]
    var pendingBranch: String?
    var evidenceMode = false
    private let file = URL.applicationSupportDirectory.appendingPathComponent("edith-v3/inspect.json")

    private struct Archive: Codable {
        var names: [String]
        var images: [Data]
        var evidenceMode: Bool
    }

    init() {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(Archive.self, from: data) else { return }
        evidenceMode = saved.evidenceMode
        for (name, image) in zip(saved.names, saved.images) { slots[name] = image }
    }

    func missing() -> [String] {
        Self.required.filter { slots[$0] == nil }
    }

    func spokenMissing() -> String {
        evidenceMode = true
        persist()
        let left = missing()
        if left.isEmpty { return "Les quatre vues obligatoires sont présentes : plaque, ensemble, détail et référence." }
        return "Photos manquantes : " + left.joined(separator: ", ") + ". L’inspection n’est pas complète."
    }

    func assign(_ name: String, jpeg: Data) -> String {
        evidenceMode = true
        let key = Self.required.first { EdithDesk.normalize(name).contains(EdithDesk.normalize($0)) }
        guard let key else { return "Précise plaque, ensemble, détail ou référence." }
        slots[key] = jpeg
        persist()
        return "Vue \(key) enregistrée. " + spokenMissing()
    }

    func completeAllowed() -> Bool { missing().isEmpty }

    func reset() {
        slots = [:]
        pendingBranch = nil
        evidenceMode = false
        persist()
    }

    private func persist() {
        let archive = Archive(names: Array(slots.keys), images: Array(slots.values), evidenceMode: evidenceMode)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(archive).write(to: file, options: [.atomic, .completeFileProtection])
    }

    func branch(from reading: String, steps: [String]) -> String {
        let key = EdithDesk.normalize(reading)
        let hits = steps.filter { step in
            let folded = EdithDesk.normalize(step)
            return ["orange", "rouge", "alarme", "defaut", "voyant"].contains { key.contains($0) && folded.contains($0) }
                || folded.contains(key) && key.count > 4
        }
        if hits.isEmpty {
            pendingBranch = nil
            return "Aucune branche locale ne correspond à cette lecture. Je n’invente pas de procédure et je ne touche pas au matériel."
        }
        pendingBranch = hits[0]
        return "Branche proposée, à confirmer : \(hits[0]). Dis « Je confirme la branche ». Aucun changement sur le matériel."
    }

    func confirmBranch() -> String {
        guard let branch = pendingBranch else { return "Aucune branche en attente." }
        pendingBranch = nil
        return "Branche confirmée localement : \(branch). Applique-la toi-même si c’est sûr. Édith n’agit pas sur l’équipement."
    }

    func comparative(current: String, previous: String, currentDate: Date?, previousDate: Date?) -> String {
        guard !current.isEmpty, !previous.isEmpty else {
            return "Il faut deux lectures datées. Je n’invente pas d’écart."
        }
        let diff = EdithDesk.differences(previous, current)
        let left = currentDate?.formatted(date: .numeric, time: .shortened) ?? "vue actuelle"
        let right = previousDate?.formatted(date: .numeric, time: .shortened) ?? "vue précédente"
        return "Comparaison locale. Vue A \(left). Vue B \(right). Les différences d’angle ou de netteté peuvent créer de faux écarts. \(diff)"
    }
}
