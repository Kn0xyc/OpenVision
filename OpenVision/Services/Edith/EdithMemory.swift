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
}

struct EdithOwnedObject: Codable, Identifiable {
    var id = UUID()
    var name: String
    var prints: [[Float]]
    var samples: [Data]
}

private struct EdithMemoryArchive: Codable {
    var sightings: [EdithSighting] = []
    var objects: [EdithOwnedObject] = []
    var photoReminder: EdithPhotoReminder?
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
            }
        } catch {
            locked = true
        }
    }

    var sightings: [EdithSighting] { archive.sightings }
    var objects: [EdithOwnedObject] { archive.objects }
    var photoReminder: EdithPhotoReminder? { archive.photoReminder }

    func rememberSighting(place: String, objects: [String], text: String, jpeg: Data?) throws {
        var next = archive
        guard next.sightings.count < 80 else { throw CocoaError(.fileWriteOutOfSpace) }
        next.sightings.insert(EdithSighting(place: place, objects: objects, text: text, jpeg: jpeg), at: 0)
        try persist(next)
    }

    func lastAppearance(_ query: String) -> String {
        let needle = EdithDesk.normalize(query)
        guard !needle.isEmpty else { return "Précise l’objet à retrouver." }
        let visual = archive.sightings.first { sighting in
            let blob = EdithDesk.normalize((sighting.objects + [sighting.text, sighting.place]).joined(separator: " "))
            return needle.split(separator: " ").allSatisfy { blob.contains($0) }
        }
        let note = EdithDesk.shared.matches(query).first
        if let visual, note == nil || visual.date >= (note?.date ?? .distantPast) {
            let preuve = visual.jpeg == nil ? "sans photo conservée" : "avec photo locale"
            return "Dernière observation le \(visual.date.formatted(date: .numeric, time: .shortened)), lieu \(visual.place), \(preuve). Source : inventaire visuel. Ce n’est pas une position actuelle."
        }
        if let note {
            return "Dernière mention le \(note.date.formatted(date: .numeric, time: .shortened)) : \(String(note.text.prefix(180))). Source : souvenir texte. Ce n’est pas une position actuelle."
        }
        return "Aucune observation conservée pour « \(query) ». Je n’invente pas où il se trouve maintenant."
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
        next.photoReminder = EdithPhotoReminder(date: date, text: text, jpeg: jpeg)
        try persist(next)
    }

    func clearReminder() {
        var next = archive
        next.photoReminder = nil
        try? persist(next)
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
