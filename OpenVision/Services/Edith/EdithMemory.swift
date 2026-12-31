import Foundation
import UIKit
import Vision

struct EdithSighting: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var place: String
    var objects: [String]
    var text: String
    var jpeg: Data?
    var source: String?
    var captureID: String?
}

struct EdithOwnedObject: Codable, Identifiable {
    var id = UUID()
    var name: String
    var prints: [[Float]]
    var samples: [Data]
}

private struct EdithMemoryArchive: Codable {
    var version: Int = 2
    var sightings: [EdithSighting] = []
    var objects: [EdithOwnedObject] = []
    var photoReminder: EdithPhotoReminder?
    var photoReminders: [EdithPhotoReminder] = []

    init() {}

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        version = try box.decodeIfPresent(Int.self, forKey: .version) ?? 1
        sightings = try box.decodeIfPresent([EdithSighting].self, forKey: .sightings) ?? []
        objects = try box.decodeIfPresent([EdithOwnedObject].self, forKey: .objects) ?? []
        photoReminder = try box.decodeIfPresent(EdithPhotoReminder.self, forKey: .photoReminder)
        photoReminders = try box.decodeIfPresent([EdithPhotoReminder].self, forKey: .photoReminders) ?? []
    }
}

struct EdithPhotoReminder: Codable {
    var id = UUID()
    var date: Date
    var text: String
    var jpeg: Data
}

@MainActor
final class EdithMemory: ObservableObject {
    static let shared = EdithMemory()
    @Published private var archive = EdithMemoryArchive()
    private var locked = false
    private let file = URL.applicationSupportDirectory.appendingPathComponent("edith-v3/memory.json")

    private init() {
        do {
            var dir = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try dir.setResourceValues(flags)
            if FileManager.default.fileExists(atPath: file.path) {
                archive = try JSONDecoder().decode(EdithMemoryArchive.self, from: Data(contentsOf: file))
                if archive.photoReminders.isEmpty, let one = archive.photoReminder {
                    archive.photoReminders = [one]
                }
            }
        } catch {
            locked = true
        }
    }

    var sightings: [EdithSighting] { archive.sightings }
    var objects: [EdithOwnedObject] { archive.objects }
    var photoReminder: EdithPhotoReminder? { archive.photoReminders.first ?? archive.photoReminder }
    var photoReminders: [EdithPhotoReminder] { archive.photoReminders }

    func rememberSighting(place: String, objects: [String], text: String, jpeg: Data?) throws {
        if EdithLife.prive { throw CocoaError(.fileWriteNoPermission) }
        var next = archive
        guard next.sightings.count < 80 else { throw CocoaError(.fileWriteOutOfSpace) }
        next.sightings.insert(EdithSighting(place: place, objects: objects, text: text, jpeg: jpeg, source: "inventaire visuel"), at: 0)
        try persist(next)
    }

    func lastAppearance(_ query: String) -> String {
        let needle = EdithDesk.normalize(query)
        guard !needle.isEmpty else { return "Précise l’objet à retrouver." }
        let visual = archive.sightings.sorted { $0.date > $1.date }.first { sighting in
            let blob = EdithDesk.normalize((sighting.objects + [sighting.text, sighting.place]).joined(separator: " "))
            return needle.split(separator: " ").allSatisfy { blob.contains($0) }
        }
        let note = EdithDesk.shared.matches(query).first
        if let visual, note == nil || visual.date >= (note?.date ?? .distantPast) {
            let preuve = visual.jpeg == nil ? "sans photo conservée" : "avec photo locale"
            let source = visual.source ?? "inventaire visuel"
            return "Dernière observation le \(visual.date.formatted(date: .numeric, time: .shortened)), lieu \(visual.place), \(preuve). Source : \(source). Ce n’est pas une position actuelle."
        }
        if let note {
            return "Dernière mention le \(note.date.formatted(date: .numeric, time: .shortened)) : \(String(note.text.prefix(180))). Source : souvenir texte. Ce n’est pas une position actuelle."
        }
        return "Aucune observation conservée pour « \(query) ». Je n’invente pas où il se trouve maintenant."
    }

    func findDocument(_ query: String) -> String {
        let needle = EdithDesk.normalize(query)
        guard needle.count >= 3 else { return "Précise le document à retrouver." }
        let visual = archive.sightings.sorted { $0.date > $1.date }.first { sighting in
            EdithDesk.normalize(sighting.text + " " + sighting.objects.joined(separator: " ")).contains(needle)
                || needle.split(separator: " ").allSatisfy { EdithDesk.normalize(sighting.text).contains($0) }
        }
        if let visual {
            let preuve = visual.jpeg == nil ? "sans photo" : "avec la vue conservée"
            return "Document retrouvé le \(visual.date.formatted(date: .numeric, time: .shortened)), \(preuve). " + String(visual.text.prefix(180)) + " Le nom de fichier n’était pas nécessaire."
        }
        if let note = EdithDesk.shared.matches(query).first {
            return "Mention retrouvée le \(note.date.formatted(date: .numeric, time: .shortened)) : \(String(note.text.prefix(180)))."
        }
        return "Aucun document conservé ne correspond à « \(query) ». Je n’invente pas le contenu."
    }

    func learn(name: String, jpeg: Data, print: [Float]) throws -> String {
        var next = archive
        let key = EdithDesk.normalize(name)
        if let index = next.objects.firstIndex(where: { EdithDesk.normalize($0.name) == key }) {
            if next.objects[index].prints.count >= 5 { return "Cinq angles déjà enregistrés pour \(next.objects[index].name)." }
            next.objects[index].prints.append(print)
            if let compact = EdithDesk.jpeg(jpeg, edge: 640) { next.objects[index].samples.append(compact) }
            try persist(next)
            return "Angle \(next.objects[index].prints.count) enregistré pour \(next.objects[index].name). Montre un autre angle ou dis que c’est fini."
        }
        guard next.objects.count < 20 else { throw CocoaError(.fileWriteOutOfSpace) }
        var owned = EdithOwnedObject(name: name, prints: [print], samples: [])
        if let compact = EdithDesk.jpeg(jpeg, edge: 640) { owned.samples = [compact] }
        next.objects.append(owned)
        try persist(next)
        return "\(name) enregistré sur cet iPhone. Montre un autre angle pour renforcer la reconnaissance."
    }

    func correctLatest(_ text: String) -> String {
        guard let id = archive.sightings.first?.id else { return "Aucun souvenir visuel à corriger." }
        return correct(id, text: text)
    }

    func correct(_ id: UUID, text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "Dis la correction. Je n’invente pas le souvenir." }
        guard let index = archive.sightings.firstIndex(where: { $0.id == id }) else { return "Souvenir introuvable." }
        var next = archive
        next.sightings[index].text = clean
        next.sightings[index].source = "correction"
        do {
            try persist(next)
            return "Souvenir corrigé. La photo d’origine est conservée."
        } catch {
            return "Correction non enregistrée. Déverrouille l’iPhone."
        }
    }

    func forgetSighting(_ id: UUID) -> String {
        var next = archive
        let before = next.sightings.count
        next.sightings.removeAll { $0.id == id }
        guard next.sightings.count < before else { return "Souvenir introuvable." }
        do {
            try persist(next)
            return "Souvenir visuel oublié, avec sa photo et sa miniature locales. Les fichiers déjà exportés restent où tu les as enregistrés. Copie serveur non confirmée."
        } catch {
            return "Oubli impossible. Déverrouille l’iPhone."
        }
    }

    func forgetOlderThan(days: Int) -> String {
        guard days > 0 else { return "Précise une période en jours." }
        let limit = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        var next = archive
        let before = next.sightings.count
        next.sightings.removeAll { $0.date < limit }
        let removed = before - next.sightings.count
        guard removed > 0 else { return "Aucun souvenir visuel plus ancien que \(days) jour(s)." }
        do {
            try persist(next)
            return "\(removed) souvenir(s) visuel(s) oublié(s) pour la période demandée, photos et miniatures locales comprises. Les exports déjà copiés restent. Copie serveur non confirmée."
        } catch {
            return "Oubli impossible. Déverrouille l’iPhone."
        }
    }

    func mergeSimilar(_ query: String) -> String {
        let needle = EdithDesk.normalize(query)
        guard !needle.isEmpty else { return "Précise les souvenirs à fusionner." }
        var next = archive
        let matches = next.sightings.enumerated().filter { _, sighting in
            EdithDesk.normalize((sighting.objects + [sighting.text, sighting.place]).joined(separator: " ")).contains(needle)
        }
        guard matches.count >= 2, let keep = matches.first else { return "Il faut au moins deux souvenirs proches pour fusionner." }
        var merged = keep.element
        for item in matches.dropFirst().map(\.element) {
            for object in item.objects where !merged.objects.contains(object) { merged.objects.append(object) }
            if merged.jpeg == nil { merged.jpeg = item.jpeg }
            if item.date > merged.date { merged.date = item.date; merged.place = item.place }
        }
        let drop = Set(matches.dropFirst().map(\.element.id))
        next.sightings.removeAll { drop.contains($0.id) }
        if let index = next.sightings.firstIndex(where: { $0.id == merged.id }) {
            next.sightings[index] = merged
        }
        do {
            try persist(next)
            return "Souvenirs fusionnés pour « \(query) ». La dernière date et la photo conservée restent la preuve."
        } catch {
            return "Fusion impossible."
        }
    }

    func exportSpoken() -> String {
        let lines = archive.sightings.prefix(20).map {
            "\($0.date.ISO8601Format()) · \($0.place) · \($0.objects.joined(separator: ", "))"
        }
        if lines.isEmpty { return "Aucun souvenir visuel à exporter." }
        return "Export local, sans photo : " + lines.joined(separator: " ; ")
    }

    func forget(_ name: String) -> String {
        var next = archive
        let key = EdithDesk.normalize(name)
        let before = next.objects.count
        next.objects.removeAll { EdithDesk.normalize($0.name).contains(key) || key.contains(EdithDesk.normalize($0.name)) }
        guard next.objects.count < before else { return "Aucun objet personnel correspondant." }
        do {
            try persist(next)
            return "Objet oublié sur cet iPhone."
        } catch {
            return "Oubli impossible. Déverrouille l’iPhone."
        }
    }

    func recognize(_ print: [Float]) -> String {
        guard !archive.objects.isEmpty else { return "Aucun objet personnel enregistré." }
        var scored: [(String, Float)] = []
        for object in archive.objects {
            let distance = object.prints.compactMap { Self.distance(print, $0) }.min() ?? Float.greatestFiniteMagnitude
            scored.append((object.name, distance))
        }
        scored.sort { $0.1 < $1.1 }
        guard let best = scored.first else { return "Comparaison impossible." }
        if scored.count > 1, scored[1].1 - best.1 < 8 {
            return "Deux objets personnels se ressemblent trop dans cette vue. Reprends un angle plus net. Je ne tranche pas."
        }
        if best.1 > 28 {
            return "Aucun objet personnel reconnu avec assez de ressemblance. Distance locale \(Int(best.1)). Ce n’est pas une identification certaine."
        }
        return "Ressemblance locale avec \(best.0), à confirmer. Ce n’est pas une preuve d’identité."
    }

    func saveReminder(text: String, jpeg: Data, date: Date) throws {
        var next = archive
        let item = EdithPhotoReminder(date: date, text: text, jpeg: jpeg)
        next.photoReminder = item
        next.photoReminders.insert(item, at: 0)
        if next.photoReminders.count > 12 { next.photoReminders = Array(next.photoReminders.prefix(12)) }
        try persist(next)
    }

    func reminder(matching query: String) -> EdithPhotoReminder? {
        let key = EdithDesk.normalize(query)
        if key.isEmpty { return photoReminder }
        return photoReminders.first { EdithDesk.normalize($0.text).contains(key) } ?? photoReminder
    }

    static func inventoryObjects(labels: String, text: String) -> [String] {
        var items = labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for line in text.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            if (2...40).contains(clean.count), !items.contains(clean) { items.append(clean) }
        }
        return items
    }

    nonisolated static func salientJPEG(_ data: Data) -> Data {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        guard let image = UIImage(data: data), let cg = image.cgImage,
              let box = request.results?.first?.salientObjects?.first?.boundingBox else { return data }
        let width = CGFloat(cg.width), height = CGFloat(cg.height)
        let rect = CGRect(
            x: max(0, box.minX * width),
            y: max(0, (1 - box.maxY) * height),
            width: min(width, box.width * width),
            height: min(height, box.height * height)
        ).integral
        guard rect.width > 12, rect.height > 12, let cropped = cg.cropping(to: rect),
              let jpeg = UIImage(cgImage: cropped).jpegData(compressionQuality: 0.86) else { return data }
        return jpeg
    }

    func clearReminder() {
        var next = archive
        next.photoReminder = nil
        next.photoReminders = []
        try? persist(next)
    }

    func spokenReminders() -> String {
        let items = photoReminders
        if items.isEmpty { return "Aucun rappel photo conservé." }
        return "Rappels photo : " + items.prefix(6).map {
            "\($0.text) le \($0.date.formatted(date: .numeric, time: .shortened))"
        }.joined(separator: " ; ") + ". Dis « Montre la photo du rappel »."
    }

    private func persist(_ next: EdithMemoryArchive) throws {
        guard !locked else { throw CocoaError(.fileReadNoPermission) }
        try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
        archive = next
    }

    nonisolated static func distance(_ a: [Float], _ b: [Float]) -> Float? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        var sum: Float = 0
        for i in a.indices {
            let delta = a[i] - b[i]
            sum += delta * delta
        }
        return sum.isFinite ? sum : nil
    }
}
