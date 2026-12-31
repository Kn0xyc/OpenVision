import Foundation
import UIKit
import Vision
import Photos
import MapKit
import CoreLocation
import CryptoKit

struct EdithRegion: Identifiable {
    var id = UUID()
    var index: Int
    var side: String
    var jpeg: Data
    var text: String
    var labels: String
    var fallback = false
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
    var albumSessionID = UUID()
    var savedAlbumHashes: Set<String> = []
    var albumMisses = 0
    var borrowedPhotos: [Data] = []
    var csvURL = URL.applicationSupportDirectory.appendingPathComponent("edith-v3/inventaire.csv")
    var usedHalfFallback = false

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

    static var curiosite: Int {
        get {
            let value = UserDefaults.standard.object(forKey: "edith.curiosite") as? Int
            return value ?? 35
        }
        set { UserDefaults.standard.set(min(100, max(0, newValue)), forKey: "edith.curiosite") }
    }

    static var critique: Int {
        get {
            let value = UserDefaults.standard.object(forKey: "edith.critique") as? Int
            return value ?? 85
        }
        set { UserDefaults.standard.set(min(100, max(0, newValue)), forKey: "edith.critique") }
    }

    static var concentration: Bool {
        get { UserDefaults.standard.bool(forKey: "edith.concentration") }
        set { UserDefaults.standard.set(newValue, forKey: "edith.concentration") }
    }

    static var exploration: Bool {
        get { UserDefaults.standard.bool(forKey: "edith.exploration") }
        set { UserDefaults.standard.set(newValue, forKey: "edith.exploration") }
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
        else if key.contains("autre") {
            guard regions.count == 2 else { return nil }
            selected = selected == 0 ? 1 : 0
        }
        else { return nil }
        return regions.indices.contains(selected) ? regions[selected] : nil
    }

    func keptQuery() -> String {
        guard let kept else { return "" }
        let raw = kept.fallback ? kept.text : (kept.labels.isEmpty ? kept.text : kept.labels)
        let folded = EdithDesk.normalize(raw)
        let pieces = folded.split(separator: " ")
        var tokens: [String] = []
        for piece in pieces {
            let word = String(piece)
            if word.count > 2 && word != "moitie" && word != "vue" && word != "objet" && word != "isole" {
                tokens.append(word)
            }
        }
        return tokens.prefix(4).joined(separator: " ")
    }

    func localOpinion() -> String {
        guard !regions.isEmpty else { return "Aucune région à commenter." }
        let named = regions.map { region -> String in
            let name = region.fallback ? "découpage \(region.side)" : (region.labels.isEmpty ? "zone \(region.index)" : region.labels)
            let text = region.text.isEmpty ? "sans texte lu" : String(region.text.prefix(40))
            return "\(name) (\(text))"
        }
        if usedHalfFallback {
            return "Je ne peux pas juger deux objets séparés. " + named.joined(separator: " ; ") + "."
        }
        let distinct = Set(regions.map { $0.labels.isEmpty ? $0.text : $0.labels }.filter { !$0.isEmpty })
        if distinct.count >= 2 {
            return "Deux zones distinctes sur la même photo : " + named.joined(separator: " ; ") + ". Ce n’est pas une identification certaine."
        }
        return "Lecture locale, sans certitude d’identification : " + named.joined(separator: " ; ") + "."
    }

    nonisolated static func boxOverlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let union = a.union(b)
        let area = union.width * union.height
        return area > 0 ? (inter.width * inter.height) / area : 0
    }

    nonisolated static func mergeBoxes(_ boxes: [CGRect]) -> [CGRect] {
        var kept: [CGRect] = []
        for box in boxes.sorted(by: { ($0.width * $0.height) > ($1.width * $1.height) }) {
            if box.width < 0.08 || box.height < 0.08 { continue }
            if kept.contains(where: { boxOverlap($0, box) > 0.45 }) { continue }
            kept.append(box)
        }
        return kept.sorted { $0.minX < $1.minX }
    }

    nonisolated static func split(_ data: Data) async -> [EdithRegion] {
        let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
        let rectangles = VNDetectRectanglesRequest()
        rectangles.minimumSize = 0.08
        rectangles.maximumObservations = 6
        try? VNImageRequestHandler(data: data, options: [:]).perform([saliency, rectangles])
        guard let image = UIImage(data: data), let cg = image.cgImage else { return [] }
        var boxes = (saliency.results?.first?.salientObjects ?? []).map(\.boundingBox)
        boxes += (rectangles.results ?? []).map(\.boundingBox)
        boxes = mergeBoxes(boxes)
        let usedFallback = boxes.count < 2
        if usedFallback {
            boxes = [
                CGRect(x: 0, y: 0, width: 0.48, height: 1),
                CGRect(x: 0.52, y: 0, width: 0.48, height: 1)
            ]
        }
        var regions: [EdithRegion] = []
        for (offset, box) in boxes.prefix(4).enumerated() {
            guard let crop = crop(cg, box: box), let jpeg = UIImage(cgImage: crop).jpegData(compressionQuality: 0.86) else { continue }
            let text = await EdithField.screenText(jpeg)
            let labels = await EdithDesk.categories(jpeg)
            let mid = box.midX
            let side = boxes.count == 2 ? (offset == 0 ? "gauche" : "droite") : (mid < 0.4 ? "gauche" : (mid > 0.6 ? "droite" : "centre"))
            let spokenLabels = usedFallback ? (labels.isEmpty ? "moitié de vue, pas un objet isolé" : labels + ", moitié de vue") : labels
            regions.append(EdithRegion(index: offset + 1, side: side, jpeg: jpeg, text: text, labels: spokenLabels, fallback: usedFallback))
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
        let query = keptQuery()
        let previous = EdithMemory.shared.sightings.first { sighting in
            guard Calendar.current.isDate(sighting.date, inSameDayAs: yesterday) else { return false }
            if query.isEmpty { return true }
            let blob = EdithDesk.normalize((sighting.objects + [sighting.text, sighting.place]).joined(separator: " "))
            return query.split(separator: " ").allSatisfy { blob.contains($0) }
        }
        guard let previous else {
            return query.isEmpty
                ? "Aucune vue d’hier conservée. Je n’invente pas la comparaison."
                : "Aucune preuve datée d’hier pour cet objet. Je n’invente pas la comparaison."
        }
        let selectedText = regions.indices.contains(selected) ? regions[selected].text : ""
        let now = current.isEmpty ? (kept?.text ?? selectedText) : current
        guard !now.isEmpty else { return "Aucune lecture actuelle à comparer." }
        return "Comparaison avec la vue du \(previous.date.formatted(date: .numeric, time: .shortened)), source inventaire visuel. " + EdithDesk.differences(previous.text, now)
    }

    static func parseTimers(in key: String) -> [(Int, String)] {
        let chunks = key.components(separatedBy: " et ")
        var found: [(Int, String)] = []
        for chunk in (chunks.count > 1 ? chunks : [key]) {
            guard let value = minutes(in: chunk) else { continue }
            var label = "cuisine"
            if let range = chunk.range(of: " pour ") {
                label = String(chunk[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            if found.contains(where: { $0.0 == value && $0.1 == label }) { continue }
            found.append((value, label.isEmpty ? "cuisine" : label))
        }
        return found
    }

    func startAlbum(minutes: Int) {
        albumActive = true
        albumPaused = false
        albumUntil = Date().addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        albumFrames = []
        pendingAlbum = []
        borrowedPhotos = []
        albumMisses = 0
        albumSessionID = UUID()
        savedAlbumHashes = []
    }

    func stopAlbum(clearFrames: Bool) {
        albumActive = false
        albumPaused = false
        albumUntil = nil
        albumMisses = 0
        if clearFrames {
            albumFrames = []
            pendingAlbum = []
            borrowedPhotos = []
        }
    }

    static func albumScore(_ jpeg: Data) -> Int {
        let report = EdithQuality.assess(jpeg)
        var score = report.sharpness + min(report.contrast, 30)
        if report.usable { score += 40 }
        if report.brightness < 32 || report.brightness > 230 { score -= 25 }
        return score
    }

    static func jpegHash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func minutes(in key: String) -> Int? {
        if let match = key.range(of: #"\d+"#, options: .regularExpression), let value = Int(key[match]), (1...180).contains(value) {
            return value
        }
        let words = [("cent vingt", 120), ("quatre vingt dix", 90), ("quatre-vingt-dix", 90), ("cinquante cinq", 55), ("cinquante-cinq", 55), ("quarante", 40), ("soixante", 60), ("trente", 30), ("quinze", 15), ("douze", 12), ("vingt", 20), ("dix", 10), ("neuf", 9), ("huit", 8), ("sept", 7), ("six", 6), ("cinq", 5), ("quatre", 4), ("trois", 3), ("deux", 2)]
        return words.first(where: { key.contains($0.0) })?.1
    }

    static func peopleCount(in key: String) -> Int? {
        var digits: [Int] = []
        var current = ""
        for character in key {
            if character.isNumber { current.append(character) }
            else if !current.isEmpty {
                if let value = Int(current), (1...12).contains(value) { digits.append(value) }
                current = ""
            }
        }
        if let value = Int(current), (1...12).contains(value) { digits.append(value) }
        if !digits.isEmpty { return key.contains("passe de") ? digits.last : digits.first }
        let words = [("douze", 12), ("dix", 10), ("neuf", 9), ("huit", 8), ("sept", 7), ("six", 6), ("cinq", 5), ("quatre", 4), ("trois", 3), ("deux", 2)]
        let hits = words.compactMap { word, value -> (Int, Int)? in
            guard let range = key.range(of: word) else { return nil }
            return (key.distance(from: key.startIndex, to: range.lowerBound), value)
        }.sorted { $0.0 < $1.0 }
        if key.contains("passe de") { return hits.last?.1 }
        return hits.first?.1
    }

    static func photoCount(in key: String) -> Int? {
        if key.contains("photo") || key.contains("meilleur") || key.contains("album") {
            if let match = key.range(of: #"\d+"#, options: .regularExpression), let value = Int(key[match]), (1...12).contains(value) {
                return value
            }
            let words = [("douze", 12), ("dix", 10), ("neuf", 9), ("huit", 8), ("sept", 7), ("six", 6), ("cinq", 5), ("quatre", 4), ("trois", 3), ("deux", 2), ("une", 1)]
            return words.first(where: { key.contains($0.0) })?.1
        }
        return nil
    }

    static func dropIndex(in key: String) -> Int? {
        let ordinals = [("premiere", 0), ("premier", 0), ("deuxieme", 1), ("seconde", 1), ("troisieme", 2), ("quatrieme", 3), ("cinquieme", 4), ("sixieme", 5), ("septieme", 6), ("huitieme", 7), ("neuvieme", 8), ("dixieme", 9)]
        if let hit = ordinals.first(where: { key.contains($0.0) }) { return hit.1 }
        if let match = key.range(of: #"\d+"#, options: .regularExpression), let value = Int(key[match]), value >= 1 {
            return value - 1
        }
        return nil
    }

    func noteAlbumFrame(_ jpeg: Data) {
        guard albumActive, !albumPaused else { return }
        if let until = albumUntil, Date() > until { return }
        let hash = Self.jpegHash(jpeg)
        if albumFrames.contains(where: { Self.jpegHash($0.1) == hash }) { return }
        albumFrames.append((Date(), jpeg, Self.albumScore(jpeg)))
        albumMisses = 0
        if albumFrames.count > 40 { albumFrames.removeFirst(albumFrames.count - 40) }
    }

    func proposeAlbum(count: Int = 5, source: String = "session") -> String {
        var ranked: [Data] = []
        var seen = Set<String>()
        if source == "session" {
            for item in albumFrames.sorted(by: { $0.2 > $1.2 }) {
                let hash = Self.jpegHash(item.1)
                guard seen.insert(hash).inserted else { continue }
                ranked.append(item.1)
                if ranked.count == count { break }
            }
        } else if source == "souvenirs" {
            for jpeg in EdithMemory.shared.sightings.compactMap(\.jpeg) {
                let hash = Self.jpegHash(jpeg)
                guard seen.insert(hash).inserted else { continue }
                ranked.append(jpeg)
                if ranked.count == count { break }
            }
        } else if source == "photos" {
            for jpeg in borrowedPhotos.sorted(by: { Self.albumScore($0) > Self.albumScore($1) }) {
                let hash = Self.jpegHash(jpeg)
                guard seen.insert(hash).inserted else { continue }
                ranked.append(jpeg)
                if ranked.count == count { break }
            }
        }
        pendingAlbum = ranked
        if ranked.isEmpty {
            if source == "session" {
                return "La session n’a capturé aucun instant. Dis « Utilise les souvenirs » ou « Utilise les photos autorisées » si tu veux une autre source. Je ne mélange pas une session vide avec tes souvenirs."
            }
            if source == "photos" {
                return "Aucune photo autorisée dans cette source. La session album n’a pas été mélangée."
            }
            return "Aucun média de cette source. Je n’invente pas les photos manquantes."
        }
        return "Album proposé : \(ranked.count) photo(s) locales, classées par netteté, sans doublon. Dis « Retire la première », « Garde cet album » ou « Fais un petit film ». Rien n’est publié."
    }

    func dropAlbumItem(_ index: Int) -> String {
        guard pendingAlbum.indices.contains(index) else {
            return "Cette photo n’est pas dans l’album proposé. Il y a \(pendingAlbum.count) photo(s)."
        }
        pendingAlbum.remove(at: index)
        return "Photo \(index + 1) retirée. Il reste \(pendingAlbum.count) photo(s)."
    }

    func keepAlbum() -> String {
        guard !pendingAlbum.isEmpty else { return "Aucun album en attente." }
        if EdithLife.prive { return "Mode privé. L’album reste en session seulement." }
        var saved = 0
        var failed = 0
        var remaining: [Data] = []
        for jpeg in pendingAlbum {
            let hash = Self.jpegHash(jpeg)
            if savedAlbumHashes.contains(hash) {
                saved += 1
                continue
            }
            do {
                try EdithMemory.shared.rememberSighting(place: "album", objects: ["album"], text: "Album local", jpeg: jpeg)
                savedAlbumHashes.insert(hash)
                saved += 1
            } catch {
                failed += 1
                remaining.append(jpeg)
            }
        }
        if failed > 0 {
            pendingAlbum = remaining
            return "Sauvegarde incomplète : \(saved) photo(s) écrite(s), \(failed) échec(s). L’album reste en attente. Aucune publication."
        }
        pendingAlbum = []
        albumActive = false
        return "\(saved) photo(s) gardées sur l’iPhone. Aucune publication."
    }

    static func banknote(_ text: String) -> String {
        let folded = EdithDesk.normalize(text)
        let values = ["500", "200", "100", "50", "20", "10", "5"]
        guard folded.contains("euro") || folded.contains("eur") else {
            return "Aucun billet identifié avec assez d’indices. Je n’affirme ni la valeur ni l’authenticité."
        }
        let tokens = Set(folded.split(whereSeparator: { !$0.isNumber }).map(String.init))
        if let value = values.first(where: { tokens.contains($0) }) {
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

    func dinnerRecipeText(ingredients: [String]) -> String {
        let query = (noOven ? "sans four " : "") + ingredients.joined(separator: " ")
        return DocumentStore.shared.search(query, k: 1).first?.text ?? ""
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

    struct WalkChoice: Equatable {
        var name: String
        var oneWayMinutes: Int
        var roundTrip: Int { oneWayMinutes * 2 }
    }

    static func fitWalk(minutes: Int, choices: [WalkChoice]) -> [WalkChoice] {
        choices.filter { $0.roundTrip <= minutes }.sorted { $0.roundTrip < $1.roundTrip }
    }

    static func spokenWalk(minutes: Int, found: Int, fitted: [WalkChoice]) -> String {
        if found == 0 {
            return "Aucun lieu trouvé pour \(minutes) minutes. Je n’invente pas d’itinéraire."
        }
        if fitted.isEmpty {
            return "Aucun parcours aller-retour ne tient dans \(minutes) minutes parmi \(found) lieu(x) trouvé(s). Je n’annonce pas une durée tenue."
        }
        let shown = Array(fitted.prefix(2))
        let lines = shown.map { "\($0.name), aller-retour environ \($0.roundTrip) min (\($0.oneWayMinutes) min aller)" }
        return "Pour \(minutes) minutes aller-retour, \(shown.count) choix sur \(fitted.count) adapté(s) : "
            + lines.joined(separator: " ; ")
            + ". Source : Plans. Plans reçoit une position approximative pour cette recherche. Dis « Raconte-moi ce bâtiment », « Moins souvent », « Retiens ce restaurant pour samedi » ou « Arrête la balade »."
    }

    static func walkQuery(in key: String) -> String {
        if key.contains("monument") { return "monument" }
        if key.contains("musee") || key.contains("musée") { return "musée" }
        if key.contains("restaurant") || key.contains("cafe") || key.contains("café") { return "café" }
        if key.contains("jardin") { return "jardin" }
        return "parc"
    }

    func walkIdeas(minutes: Int, query: String = "parc") async -> String {
        if EdithPrivacy.offline { return EdithPrivacy.refuseRemote("La proposition de balade") }
        let (location, place) = await LocationHelper.shared.currentPlace()
        guard let location else { return "Position non autorisée ou trop ancienne. Je n’invente pas de parcours." }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 2500, longitudinalMeters: 2500)
        do {
            let response = try await MKLocalSearch(request: request).start()
            var choices: [WalkChoice] = []
            for item in response.mapItems.prefix(6) {
                guard let eta = await walkingMinutes(from: location, to: item) else { continue }
                choices.append(WalkChoice(name: item.name ?? "lieu", oneWayMinutes: eta))
            }
            let fitted = Self.fitWalk(minutes: minutes, choices: choices)
            pendingRestaurant = fitted.first?.name
            walkActive = !fitted.isEmpty
            if fitted.isEmpty && choices.isEmpty {
                return "Aucun lieu « \(query) » trouvé près de \(place ?? "ta position approximative"). Je n’invente pas d’itinéraire. Plans a reçu une position approximative."
            }
            return Self.spokenWalk(minutes: minutes, found: max(response.mapItems.count, choices.count), fitted: fitted)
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
        return Self.writeInventoryCSV(rows: rows, to: csvURL)
    }

    static func writeInventoryCSV(rows: [String], to url: URL) -> String {
        if rows.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) {
                return "Aucun inventaire à exporter. Le CSV précédent est conservé."
            }
            return "Aucun inventaire à exporter. Aucun CSV n’a été créé."
        }
        let csv = "date,lieu,objets\n" + rows.joined(separator: "\n")
        guard let data = csv.data(using: .utf8) else { return "CSV non écrit. Encodage impossible." }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            let written = try Data(contentsOf: url)
            guard written == data else { return "CSV incomplet. Le fichier précédent n’est pas considéré comme à jour." }
            return "CSV local prêt, \(rows.count) ligne(s). Les formules éventuelles sont échappées."
        } catch {
            return "CSV non écrit. Le fichier précédent est conservé s’il existait."
        }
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
            do {
                try EdithDesk.shared.remember("Stationnement : \(label)")
            } catch {
                return "Stationnement gardé pour cette session seulement. La note n’a pas été enregistrée."
            }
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

    func rememberPlace(_ name: String, day: String = "") -> String {
        let askedRestaurant = name.isEmpty
        let place = name.isEmpty ? (pendingRestaurant ?? "") : name
        if askedRestaurant, place.isEmpty || !["restaurant", "brasserie", "cafe", "bistro"].contains(where: { EdithDesk.normalize(place).contains($0) }) {
            return "Nomme le restaurant à retenir. Le parcours proposé n’est pas une enseigne. Je n’invente pas le nom."
        }
        guard !place.isEmpty else { return "Nomme le restaurant ou le lieu à retenir. Je n’invente pas l’enseigne." }
        if EdithLife.prive { return "Mode privé. Le lieu n’est pas enregistré." }
        let when = day.isEmpty ? "" : " pour \(day)"
        do {
            try EdithDesk.shared.remember("Lieu retenu : \(place)\(when)")
            return "Lieu retenu localement : \(place)\(when). Aucune coordonnée n’a été partagée."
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
