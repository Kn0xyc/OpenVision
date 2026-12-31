import Foundation
import UIKit
import Vision
import Photos
import MapKit
import CoreLocation

struct EdithRegion: Identifiable {
    var id = UUID()
    var index: Int
    var side: String
    var jpeg: Data
    var text: String
    var labels: String
}

@MainActor
final class EdithLife: ObservableObject {
    static let shared = EdithLife()

    var regions: [EdithRegion] = []
    var selected = 0
    var kept: EdithRegion?
    var sourceJPEG: Data?
    var albumActive = false
    var albumPaused = false
    var albumUntil: Date?
    var albumFrames: [(Date, Data, Int)] = []
    var pendingAlbum: [Data] = []
    var pendingRestaurant: String?
    var noOven = false

    static var discret: Bool {
        get { UserDefaults.standard.bool(forKey: "edith.discret") }
        set { UserDefaults.standard.set(newValue, forKey: "edith.discret") }
    }

    static var prive: Bool {
        get { UserDefaults.standard.bool(forKey: "edith.prive") }
        set { UserDefaults.standard.set(newValue, forKey: "edith.prive") }
    }

    static var brief: Bool {
        get { UserDefaults.standard.bool(forKey: "edith.brief") }
        set { UserDefaults.standard.set(newValue, forKey: "edith.brief") }
    }

    static func shorten(_ text: String) -> String {
        let first = text.split(whereSeparator: { ".!?".contains($0) }).first.map(String.init) ?? text
        let clean = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? String(text.prefix(140)) : String(clean.prefix(180))
    }

    func resetScene() {
        regions = []
        selected = 0
        sourceJPEG = nil
    }

    func spokenRegions() -> String {
        guard !regions.isEmpty else { return "Aucune région extraite. Dis « Regarde-moi ça »." }
        return regions.map { region in
            let name = region.labels.isEmpty ? (region.text.isEmpty ? "zone sans nom" : String(region.text.prefix(40))) : region.labels
            return "\(region.index), \(region.side) : \(name)"
        }.joined(separator: ". ")
    }

    func select(_ key: String) -> EdithRegion? {
        guard !regions.isEmpty else { return nil }
        if key.contains("droite") { selected = regions.firstIndex(where: { $0.side == "droite" }) ?? (regions.count - 1) }
        else if key.contains("gauche") { selected = regions.firstIndex(where: { $0.side == "gauche" }) ?? 0 }
        else if key.contains("deuxieme") || key.contains("second") { selected = min(1, regions.count - 1) }
        else if key.contains("premier") { selected = 0 }
        else { return nil }
        return regions.indices.contains(selected) ? regions[selected] : nil
    }

    nonisolated static func split(_ data: Data) async -> [EdithRegion] {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        guard let image = UIImage(data: data), let cg = image.cgImage else { return [] }
        var boxes = (request.results?.first?.salientObjects ?? []).map(\.boundingBox)
        if boxes.count < 2 {
            boxes = [
                CGRect(x: 0, y: 0, width: 0.5, height: 1),
                CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
            ]
        }
        boxes.sort { $0.minX < $1.minX }
        var regions: [EdithRegion] = []
        for (offset, box) in boxes.prefix(4).enumerated() {
            guard let crop = crop(cg, box: box), let jpeg = UIImage(cgImage: crop).jpegData(compressionQuality: 0.86) else { continue }
            let text = await EdithField.screenText(jpeg)
            let labels = await EdithDesk.categories(jpeg)
            let mid = box.midX
            let side = boxes.count == 2 ? (offset == 0 ? "gauche" : "droite") : (mid < 0.4 ? "gauche" : (mid > 0.6 ? "droite" : "centre"))
            regions.append(EdithRegion(index: offset + 1, side: side, jpeg: jpeg, text: text, labels: labels))
        }
        return regions
    }

    nonisolated static func crop(_ image: CGImage, box: CGRect) -> CGImage? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let rect = CGRect(
            x: max(0, box.minX * width),
            y: max(0, (1 - box.maxY) * height),
            width: min(width, box.width * width),
            height: min(height, box.height * height)
        ).integral
        guard rect.width > 8, rect.height > 8 else { return nil }
        return image.cropping(to: rect)
    }

    func keepSelected() -> String {
        guard regions.indices.contains(selected) else { return "Choisis d’abord celui de droite ou celui de gauche." }
        kept = regions[selected]
        if EdithLife.prive {
            return "Région \(regions[selected].index) gardée pour cette session seulement. Le mode privé n’écrit pas de souvenir."
        }
        do {
            try EdithMemory.shared.rememberSighting(
                place: "vue personnelle",
                objects: EdithMemory.inventoryObjects(labels: regions[selected].labels, text: regions[selected].text),
                text: regions[selected].text,
                jpeg: regions[selected].jpeg
            )
            return "Région \(regions[selected].index) gardée avec photo et date. Ce n’est pas une position actuelle."
        } catch {
            return "Région retenue en session, mais le souvenir n’a pas pu être écrit."
        }
    }

    func compareYesterday(current: String) -> String {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        let previous = EdithMemory.shared.sightings.first { Calendar.current.isDate($0.date, inSameDayAs: yesterday) }
        guard let previous else { return "Aucune vue d’hier conservée. Je n’invente pas la comparaison." }
        let now = current.isEmpty ? (kept?.text ?? regions.last?.text ?? "") : current
        guard !now.isEmpty else { return "Aucune lecture actuelle à comparer." }
        return "Comparaison avec la vue du \(previous.date.formatted(date: .numeric, time: .shortened)). " + EdithDesk.differences(previous.text, now)
    }

    func noteAlbumFrame(_ jpeg: Data) {
        guard albumActive, !albumPaused else { return }
        if let until = albumUntil, Date() > until { return }
        let score = EdithQuality.assess(jpeg).sharpness
        albumFrames.append((Date(), jpeg, score))
        if albumFrames.count > 40 { albumFrames.removeFirst(albumFrames.count - 40) }
    }

    func proposeAlbum(count: Int = 5) -> String {
        let ranked = albumFrames.sorted { $0.2 > $1.2 }
        var picked: [Data] = []
        for item in ranked where picked.count < count {
            picked.append(item.1)
        }
        if picked.isEmpty {
            picked = Array(EdithMemory.shared.sightings.compactMap(\.jpeg).prefix(count))
        }
        pendingAlbum = picked
        if picked.isEmpty {
            return "Aucun instant conservé. La capture périodique n’a rien gardé, et aucun média autorisé n’est disponible. Je n’invente pas les photos manquantes."
        }
        return "Album proposé : \(picked.count) photo(s) locales, classées par netteté. Dis « Retire la troisième » ou « Garde cet album ». Rien n’est publié."
    }

    func dropAlbumItem(_ index: Int) -> String {
        guard pendingAlbum.indices.contains(index) else { return "Cette photo n’est pas dans l’album proposé." }
        pendingAlbum.remove(at: index)
        return "Photo \(index + 1) retirée. Il reste \(pendingAlbum.count) photo(s)."
    }

    func keepAlbum() -> String {
        guard !pendingAlbum.isEmpty else { return "Aucun album en attente." }
        if EdithLife.prive { return "Mode privé. L’album reste en session seulement." }
        for jpeg in pendingAlbum {
            try? EdithMemory.shared.rememberSighting(place: "album", objects: ["album"], text: "Album local", jpeg: jpeg)
        }
        let count = pendingAlbum.count
        pendingAlbum = []
        albumActive = false
        return "\(count) photo(s) gardées sur l’iPhone. Aucune publication."
    }

    static func banknote(_ text: String) -> String {
        let folded = EdithDesk.normalize(text)
        let values = ["500", "200", "100", "50", "20", "10", "5"]
        guard folded.contains("euro") || folded.contains("eur") else {
            return "Aucun billet identifié avec assez d’indices. Je n’affirme ni la valeur ni l’authenticité."
        }
        if let value = values.first(where: { folded.contains($0) }) {
            return "Valeur possible : \(value) euros. Devise lue : euro. Ce n’est pas un contrôle d’authenticité."
        }
        return "Un billet en euros est possible, mais la valeur n’est pas lisible. Aucune authenticité n’est affirmée."
    }

    static func ingredients(from text: String, labels: String) -> [String] {
        let food = ["lait", "oeuf", "œuf", "fromage", "tomate", "oignon", "ail", "poulet", "riz", "pate", "pâte", "beurre", "yaourt", "salade", "carotte", "pomme", "pain", "jambon", "courgette", "poivron", "creme", "crème"]
        let blob = EdithDesk.normalize(text + " " + labels)
        return food.filter { blob.contains(EdithDesk.normalize($0)) }
    }

    func dinnerSuggestion(ingredients: [String]) -> String {
        guard !ingredients.isEmpty else {
            return "Je ne vois pas assez d’ingrédients confirmés. Le frigo entier n’est pas supposé visible."
        }
        let query = (noOven ? "sans four " : "") + ingredients.joined(separator: " ")
        let hits = DocumentStore.shared.search(query, k: 3)
        if hits.isEmpty {
            return "Ingrédients vus ou lus : " + ingredients.joined(separator: ", ") + ". Aucune recette locale importée ne correspond. Je n’invente pas un plat."
        }
        return "Ingrédients retenus : " + ingredients.joined(separator: ", ")
            + (noOven ? ". Contrainte : sans four." : ".")
            + " Pistes locales : " + hits.map { "\($0.documentTitle) — \(String($0.text.prefix(80)))" }.joined(separator: " ; ")
    }

    func walkIdeas(minutes: Int) async -> String {
        if EdithPrivacy.offline { return EdithPrivacy.refuseRemote("La proposition de balade") }
        let (location, place) = await LocationHelper.shared.currentPlace()
        guard let location else { return "Position non autorisée ou trop ancienne. Je n’invente pas de parcours." }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "parc"
        request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 2500, longitudinalMeters: 2500)
        do {
            let response = try await MKLocalSearch(request: request).start()
            let names = response.mapItems.prefix(2).compactMap { $0.name }
            if names.isEmpty { return "Aucun parc trouvé près de \(place ?? "ta position approximative"). Je n’invente pas d’itinéraire." }
            pendingRestaurant = names.first
            return "Pour environ \(minutes) minutes, deux pistes proches : " + names.joined(separator: " ; ")
                + ". Source : Plans. Dis « Retiens ce restaurant pour samedi » seulement si c’est bien le lieu voulu. Aucune coordonnée n’est partagée."
        } catch {
            return "Plans n’a pas répondu. Aucun parcours inventé."
        }
    }

    func rememberPlace(_ name: String) -> String {
        let place = name.isEmpty ? (pendingRestaurant ?? "") : name
        guard !place.isEmpty else { return "Nomme le lieu à retenir." }
        if EdithLife.prive { return "Mode privé. Le lieu n’est pas enregistré." }
        do {
            try EdithDesk.shared.remember("Lieu retenu : \(place)")
            return "Lieu retenu localement : \(place). Aucune coordonnée n’a été partagée."
        } catch {
            return "Lieu non enregistré."
        }
    }

    static func recentPhotos(limit: Int = 12) async -> [Data] {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = limit
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var images: [Data] = []
        let manager = PHImageManager.default()
        let request = PHImageRequestOptions()
        request.isSynchronous = true
        request.deliveryMode = .fastFormat
        assets.enumerateObjects { asset, _, stop in
            manager.requestImageDataAndOrientation(for: asset, options: request) { data, _, _, _ in
                if let data { images.append(data) }
            }
            if images.count >= limit { stop.pointee = true }
        }
        return images
    }
}
