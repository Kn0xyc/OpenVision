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
    var lastIngredients: [String] = []
    var servings = 2
    var walkActive = false
    var walkLessOften = false
    var lastWalkNarration = Date.distantPast
    var filmURL: URL?
    var parked: (Date, String)?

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

    static var humour: Int {
        get {
            let value = UserDefaults.standard.object(forKey: "edith.humour") as? Int
            return value ?? 20
        }
        set { UserDefaults.standard.set(min(100, max(0, newValue)), forKey: "edith.humour") }
    }

    static var initiative: Int {
        get {
            let value = UserDefaults.standard.object(forKey: "edith.initiative") as? Int
            return value ?? 40
        }
        set { UserDefaults.standard.set(min(100, max(0, newValue)), forKey: "edith.initiative") }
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
        if key.contains("droite") {
            let matches = regions.enumerated().filter { $0.element.side == "droite" }
            if matches.count > 1 { return nil }
            selected = matches.first?.offset ?? (regions.count - 1)
        } else if key.contains("gauche") {
            let matches = regions.enumerated().filter { $0.element.side == "gauche" }
            if matches.count > 1 { return nil }
            selected = matches.first?.offset ?? 0
        }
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
                CGRect(x: 0, y: 0, width: 0.48, height: 1),
                CGRect(x: 0.52, y: 0, width: 0.48, height: 1)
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
        return "Album proposé : \(picked.count) photo(s) locales, classées par netteté. Dis « Retire la troisième », « Garde cet album » ou « Fais un petit film ». Rien n’est publié."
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
        lastIngredients = ingredients
        guard !ingredients.isEmpty else {
            return "Je ne vois pas assez d’ingrédients confirmés. Le frigo entier n’est pas supposé visible."
        }
        let query = (noOven ? "sans four " : "") + ingredients.joined(separator: " ")
        let hits = DocumentStore.shared.search(query, k: 3)
        let portions = " Pour \(servings) personnes, les quantités restent celles de la recette tant qu’elles ne sont pas lues."
        if hits.isEmpty {
            return "Ingrédients vus ou lus : " + ingredients.joined(separator: ", ") + "." + portions + " Aucune recette locale importée ne correspond. Je n’invente pas un plat."
        }
        return "Ingrédients retenus : " + ingredients.joined(separator: ", ")
            + (noOven ? ". Contrainte : sans four." : ".")
            + portions
            + " Pistes locales : " + hits.map { "\($0.documentTitle) — \(String($0.text.prefix(80)))" }.joined(separator: " ; ")
    }

    func dropIngredient(_ name: String) -> String {
        let key = EdithDesk.normalize(name)
        lastIngredients.removeAll { EdithDesk.normalize($0).contains(key) || key.contains(EdithDesk.normalize($0)) }
        return dinnerSuggestion(ingredients: lastIngredients)
    }

    func substitute(_ name: String) -> String {
        let table = ["beurre": "huile ou margarine, selon la recette", "lait": "boisson végétale si la recette le permet", "creme": "yaourt ou lait, selon l’usage"]
        let key = EdithDesk.normalize(name)
        guard let hit = table.first(where: { key.contains($0.key) }) else {
            return "Pas de substitution locale sûre pour « \(name) ». Je n’invente pas un équivalent."
        }
        return "Substitution possible pour \(hit.key) : \(hit.value). À confirmer selon le plat."
    }

    func convert(_ phrase: String) -> String {
        let key = EdithDesk.normalize(phrase)
        if key.contains("tasse") && (key.contains("farine") || key.contains("flour")) {
            return "Environ 120 grammes de farine par tasse, approximation culinaire. Ce n’est pas une pesée."
        }
        if key.contains("tasse") && key.contains("eau") {
            return "Une tasse d’eau fait environ 240 millilitres, donc environ 240 grammes."
        }
        return "La conversion volume/masse dépend du produit. Nomme l’ingrédient. Je n’invente pas le poids."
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
            walkActive = true
            var routes: [String] = []
            for item in response.mapItems.prefix(2) {
                let eta = await walkingMinutes(from: location, to: item)
                let label = item.name ?? "lieu"
                routes.append(eta.map { "\(label), environ \($0) min à pied" } ?? label)
            }
            return "Pour environ \(minutes) minutes, deux pistes proches : " + routes.joined(separator: " ; ")
                + ". Source : Plans. Dis « Raconte-moi ce bâtiment », « Moins souvent », « Retiens ce restaurant pour samedi » ou « Arrête la balade ». Aucune coordonnée n’est partagée."
        } catch {
            return "Plans n’a pas répondu. Aucun parcours inventé."
        }
    }

    func walkingMinutes(from: CLLocation, to item: MKMapItem) async -> Int? {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.coordinate))
        request.destination = item
        request.transportType = .walking
        let eta: MKDirections.ETAResponse? = await withCheckedContinuation { continuation in
            MKDirections(request: request).calculateETA { response, _ in
                continuation.resume(returning: response)
            }
        }
        guard let eta else { return nil }
        return max(1, Int((eta.expectedTravelTime / 60).rounded()))
    }

    func describeBuilding(image: Data?) async -> String {
        let (location, place) = await LocationHelper.shared.currentPlace()
        var parts: [String] = []
        if let place, !place.isEmpty { parts.append("Lieu approximatif : \(place).") }
        if let image {
            let text = await EdithField.screenText(image)
            let labels = await EdithDesk.categories(image)
            if !text.isEmpty { parts.append("Texte lu : \(String(text.prefix(120))).") }
            if !labels.isEmpty { parts.append("Indices visuels : \(labels).") }
        }
        if parts.isEmpty {
            return "Je n’ai ni position autorisée ni vue exploitable. Je n’identifie pas le bâtiment."
        }
        parts.append("Identification incertaine. Aucune anecdote historique n’est inventée.")
        if location == nil { parts.append("Position indisponible.") }
        return parts.joined(separator: " ")
    }

    func reconstructDay() -> String {
        let start = Calendar.current.startOfDay(for: Date())
        var lines: [String] = []
        for meeting in MeetingStore.shared.meetings where meeting.startedAt >= start {
            lines.append("Réunion \(meeting.startedAt.formatted(date: .omitted, time: .shortened)) : \(meeting.title)")
        }
        for sighting in EdithMemory.shared.sightings where sighting.date >= start {
            lines.append("Vue \(sighting.date.formatted(date: .omitted, time: .shortened)) : \(sighting.place)")
        }
        for entry in EdithDesk.shared.entries where entry.date >= start {
            lines.append("Note \(entry.date.formatted(date: .omitted, time: .shortened)) : \(String(entry.text.prefix(80)))")
        }
        if lines.isEmpty { return "Aucune source locale aujourd’hui. Les trous de chronologie restent des trous." }
        return "Journée locale, sources citées. " + lines.prefix(8).joined(separator: " ")
    }

    func inventoryCSV() -> String {
        let rows = EdithMemory.shared.sightings.prefix(40).map { sighting in
            let objects = sighting.objects.joined(separator: " ")
            return [EdithCatalog.csvCell(sighting.date.ISO8601Format()), EdithCatalog.csvCell(sighting.place), EdithCatalog.csvCell(objects)].joined(separator: ",")
        }
        let csv = "date,lieu,objets\n" + rows.joined(separator: "\n")
        let url = URL.applicationSupportDirectory.appendingPathComponent("edith-v3/inventaire.csv")
        try? csv.data(using: .utf8)?.write(to: url, options: [.atomic, .completeFileProtection])
        return rows.isEmpty ? "Aucun inventaire à exporter." : "CSV local prêt, \(rows.count) ligne(s). Les formules éventuelles sont échappées."
    }

    static func palette(_ data: Data) -> String {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return "Palette indisponible." }
        let w = 12, h = 12
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return "Palette indisponible."
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var samples: [String] = []
        for point in [(2, 2), (9, 2), (6, 6), (2, 9), (9, 9)] {
            let i = (point.1 * w + point.0) * 4
            samples.append(String(format: "#%02X%02X%02X", pixels[i], pixels[i + 1], pixels[i + 2]))
        }
        return "Palette approximative selon la lumière : " + samples.joined(separator: ", ") + ". Ce n’est pas un rendu étalonné."
    }

    func rememberParking() async -> String {
        let (_, place) = await LocationHelper.shared.currentPlace()
        let label = place ?? "lieu non précisé"
        parked = (Date(), label)
        if !EdithLife.prive {
            try? EdithDesk.shared.remember("Stationnement : \(label)")
        }
        return "Stationnement noté localement : \(label). Aucune coordonnée n’est partagée."
    }

    func whereParked() -> String {
        if let parked {
            return "Dernier stationnement noté le \(parked.0.formatted(date: .numeric, time: .shortened)), \(parked.1). Ce n’est pas un guidage véhicule."
        }
        if let entry = EdithDesk.shared.entries.first(where: { EdithDesk.normalize($0.text).contains("stationnement") }) {
            return "Dernière note : \(entry.text). Ce n’est pas une position actuelle certaine."
        }
        return "Aucun stationnement conservé. Dis « Je me suis garé ici »."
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
