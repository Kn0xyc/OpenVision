import Foundation
import UIKit
import CoreLocation
import NaturalLanguage

@MainActor
final class EdithCatalog: ObservableObject {
    static let shared = EdithCatalog()

    var kitchenSteps: [String] = []
    var kitchenIndex = 0
    var petanqueMe = 0
    var petanqueThem = 0
    var lastSuggestion = ""
    var suggestionMuted = false
    var suggestionsToday = 0
    var lastSuggestionAt = Date.distantPast
    var pendingMeal: String?
    var pendingBox: String?
    var lastPostcard: URL?
    var discoveries: [String] = []
    var suitcaseItems: [String] = []
    var suitcaseDays: Int?
    var suitcaseOccasion = ""
    var lastWeekendChoice = UserDefaults.standard.string(forKey: "edith.weekend.last") ?? ""
    var priceNotes: [String] = UserDefaults.standard.stringArray(forKey: "edith.prices") ?? []
    var basket: [String] = UserDefaults.standard.stringArray(forKey: "edith.basket") ?? []
    var treasure: [String] = []
    var treasureIndex = 0
    var soundNotes: [String] = UserDefaults.standard.stringArray(forKey: "edith.sounds") ?? []

    private init() {
        kitchenSteps = UserDefaults.standard.stringArray(forKey: "edith.kitchen.steps") ?? []
        kitchenIndex = UserDefaults.standard.integer(forKey: "edith.kitchen.index")
    }

    func persistKitchen() {
        UserDefaults.standard.set(kitchenSteps, forKey: "edith.kitchen.steps")
        UserDefaults.standard.set(kitchenIndex, forKey: "edith.kitchen.index")
    }

    static var conduite: Bool {
        get { UserDefaults.standard.bool(forKey: "edith.conduite") }
        set { UserDefaults.standard.set(newValue, forKey: "edith.conduite") }
    }

    static var onceBrief: Bool {
        get { UserDefaults.standard.bool(forKey: "edith.onceBrief") }
        set { UserDefaults.standard.set(newValue, forKey: "edith.onceBrief") }
    }

    func canSuggest() -> Bool {
        if suggestionMuted { return false }
        if EdithLife.discret || EdithLife.prive || Self.conduite { return false }
        if EdithLife.initiative < 20 { return false }
        if EdithLife.curiosite < 15 { return false }
        if EdithLife.concentration { return false }
        let day = Calendar.current.startOfDay(for: Date())
        if lastSuggestionAt < day { suggestionsToday = 0 }
        if suggestionsToday >= 3 { return false }
        if Date().timeIntervalSince(lastSuggestionAt) < 3600 { return false }
        return true
    }

    func noteSuggestion(_ text: String) {
        lastSuggestion = text
        suggestionsToday += 1
        lastSuggestionAt = Date()
    }

    static func csvCell(_ raw: String) -> String {
        var value = raw.replacingOccurrences(of: "\"", with: "'")
        if let first = value.first, "=+-@".contains(first) { value = "'" + value }
        return "\"\(value)\""
    }

    static func dateKind(_ text: String) -> String {
        let key = EdithDesk.normalize(text)
        if key.contains("a consommer jusqu") || key.contains("dlc") {
            return "Date lue présentée comme date limite. Je ne la transforme pas en date indicative."
        }
        if key.contains("a consommer de preference") || key.contains("ddm") || key.contains("best before") {
            return "Date lue présentée comme date indicative. Ce n’est pas une date limite."
        }
        return "Aucune date limite ou indicative clairement distinguée. Je n’invente pas le type de date."
    }

    static func nature(_ labels: String, text: String) -> String {
        let blob = EdithDesk.normalize(labels + " " + text)
        let kinds = ["tree", "arbre", "plant", "flower", "fleur", "bird", "oiseau", "insect", "mushroom", "champignon", "rock", "roche", "leaf", "feuille"]
        let hit = kinds.filter { blob.contains($0) }
        if hit.isEmpty {
            return "Aucune identification naturelle assez nette. Je n’affirme ni le nom, ni la comestibilité, ni l’innocuité."
        }
        return "Indices visuels : \(hit.joined(separator: ", ")). Identification incertaine. Je ne conclus ni à la comestibilité ni à l’innocuité."
    }

    static func architecture(_ labels: String, text: String) -> String {
        let blob = (labels + " " + text).trimmingCharacters(in: .whitespaces)
        if blob.isEmpty {
            return "Aucun indice architectural lisible. Je n’invente pas le style."
        }
        return "Indices visibles : \(String(blob.prefix(140))). Style possible seulement, à confirmer. Aucune histoire du lieu n’est inventée."
    }

    static func chess(_ text: String, labels: String) -> String {
        let blob = EdithDesk.normalize(text + " " + labels)
        if blob.contains("chess") || blob.contains("echiquier") || blob.contains("echecs") {
            return "Un échiquier est possible. Les pièces masquées et le joueur au trait ne sont pas vérifiés. Je ne propose aucun coup."
        }
        return "Je ne vois pas un échiquier assez lisible. Aucun coup n’est suggéré."
    }

    static func priceRead(_ text: String) -> String {
        let pattern = #"(\d+([.,]\d{1,2})?)\s?(€|eur|euros)"#
        guard let match = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else {
            return "Aucun prix lisible. Je n’invente ni tarif, ni promotion, ni valeur d’occasion."
        }
        return "Prix lu : \(text[match]). Ce n’est pas une comparaison au kilo ni une offre constatée ailleurs."
    }

    func rememberPrice(_ text: String) -> String {
        let spoken = Self.priceRead(text)
        guard spoken.hasPrefix("Prix lu") else { return spoken }
        let month = DateFormatter()
        month.locale = Locale(identifier: "fr_FR")
        month.dateFormat = "LLLL"
        let line = "\(Date().formatted(date: .numeric, time: .omitted)) · \(month.string(from: Date())) · \(spoken)"
        priceNotes.insert(line, at: 0)
        if priceNotes.count > 20 { priceNotes = Array(priceNotes.prefix(20)) }
        UserDefaults.standard.set(priceNotes, forKey: "edith.prices")
        return spoken + " Note locale conservée. Aucune veille automatique."
    }

    func noteBasket(_ item: String) -> String {
        let clean = item.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "Aucun article lisible. Je n’invente pas le panier." }
        if basket.contains(where: { EdithDesk.normalize($0) == EdithDesk.normalize(clean) }) {
            return "« \(clean) » est déjà dans le panier privé. Aucun achat."
        }
        basket.append(clean)
        UserDefaults.standard.set(basket, forKey: "edith.basket")
        return "Panier privé : " + basket.joined(separator: ", ") + ". Aucun achat."
    }

    func dropBasket() -> String {
        guard !basket.isEmpty else { return "Le panier privé est déjà vide." }
        let removed = basket.removeLast()
        UserDefaults.standard.set(basket, forKey: "edith.basket")
        return "Retiré : \(removed). Panier : " + (basket.isEmpty ? "vide" : basket.joined(separator: ", ")) + "."
    }

    func priceHistory(month: String) -> String {
        let hits = priceNotes.filter { EdithDesk.normalize($0).contains(EdithDesk.normalize(month)) || month.isEmpty }
        if hits.isEmpty { return "Aucun prix conservé pour cette demande. Je n’invente pas un tarif ancien." }
        return "Prix locaux : " + hits.prefix(4).joined(separator: " ; ")
    }

    func startTreasure() -> String {
        let objects = EdithMemory.shared.sightings.prefix(3).flatMap(\.objects).filter { !$0.isEmpty }
        guard objects.count >= 2 else { return "Il faut au moins deux objets déjà mémorisés. Je n’invente pas une chasse." }
        treasure = Array(objects.prefix(3))
        treasureIndex = 0
        return "Chasse locale : retrouve \(treasure[0]). Indices issus de tes souvenirs, sans badge."
    }

    func nextTreasure() -> String {
        guard !treasure.isEmpty else { return "Aucune chasse en cours." }
        treasureIndex += 1
        if treasureIndex >= treasure.count {
            treasure = []
            return "Chasse terminée. Aucun point ni badge."
        }
        return "Ensuite : \(treasure[treasureIndex])."
    }

    func assemblyGuide() -> String {
        let source = EdithDesk.shared.lastRead
        guard !source.isEmpty else { return "Aucune notice lue. Importe ou lis le document de montage." }
        let steps = Self.cookingSteps(from: source)
        if steps.isEmpty { return "Notice lue, mais aucune étape numérotée. " + String(source.prefix(160)) }
        return "Montage, étape 1 sur \(steps.count) : \(steps[0]). Dis « Passe au point suivant »."
    }

    static func fitCheck(original: String) -> String {
        let numbers = original.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        if numbers.count < 3 {
            return "Il manque des mesures. Donne la longueur, la largeur et la hauteur du colis, puis le passage utile. Je ne déduis pas une cote réelle à partir des pixels."
        }
        if numbers.count >= 4 {
            let parcel = Array(numbers.prefix(3))
            let passage = numbers[3]
            let longest = parcel.max() ?? 0
            if longest > passage {
                return "Le plus grand côté entendu, \(longest), dépasse le passage \(passage). Je ne certifie pas le véhicule. Aucune cote n’est tirée des pixels."
            }
            return "Les trois cotes entendues tiennent sous le passage \(passage), sans marge de tolérance. Je ne certifie pas la voiture. Aucune cote n’est tirée des pixels."
        }
        return "Mesures entendues : \(numbers.prefix(3).map(String.init).joined(separator: " × ")). Il manque le passage utile. Je ne certifie pas que l’objet rentre."
    }

    func yearRecap() -> String {
        let year = Calendar.current.component(.year, from: Date())
        let views = EdithMemory.shared.sightings.filter { Calendar.current.component(.year, from: $0.date) == year }.count
        let notes = EdithDesk.shared.entries.filter { Calendar.current.component(.year, from: $0.date) == year }.count
        let meetings = MeetingStore.shared.meetings.filter { Calendar.current.component(.year, from: $0.startedAt) == year }.count
        return "Bilan \(year), sources locales seulement : \(views) vue(s), \(notes) note(s), \(meetings) réunion(s). Les périodes sans source restent vides."
    }

    func beforeAfter() -> String {
        let photos = EdithMemory.shared.sightings.filter { $0.jpeg != nil }
        guard photos.count >= 2 else { return "Il faut deux vues conservées. Je n’invente pas l’avant ou l’après." }
        let latest = photos[0]
        let previous = photos[1]
        return "Avant : \(previous.date.formatted(date: .numeric, time: .shortened)), \(previous.place). Après : \(latest.date.formatted(date: .numeric, time: .shortened)), \(latest.place). "
            + EdithDesk.differences(previous.text, latest.text)
    }

    func lastLook() -> String {
        guard let latest = EdithMemory.shared.sightings.first else {
            return "Aucune vue récente. Je n’affirme pas qu’un objet est resté ou parti."
        }
        let objects = latest.objects.isEmpty ? "aucun objet nommé" : latest.objects.joined(separator: ", ")
        return "Dernière vue le \(latest.date.formatted(date: .numeric, time: .shortened)), \(latest.place) : \(objects). Si un objet n’y figure pas, je dis que je ne l’ai pas retrouvé, pas qu’il est absent."
    }

    func postcard(from jpeg: Data, title: String) -> String {
        guard let image = UIImage(data: jpeg) else { return "Carte impossible. L’image n’est pas lisible." }
        let size = CGSize(width: 1200, height: 800)
        let rendered = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(x: 40, y: 40, width: 1120, height: 620))
            let caption = title.isEmpty ? "Édith · \(Date().formatted(date: .abbreviated, time: .omitted))" : title
            (caption as NSString).draw(at: CGPoint(x: 48, y: 690), withAttributes: [
                .font: UIFont.systemFont(ofSize: 36, weight: .semibold),
                .foregroundColor: UIColor.white
            ])
        }
        guard let data = rendered.jpegData(compressionQuality: 0.88) else { return "Carte non écrite." }
        let url = URL.applicationSupportDirectory.appendingPathComponent("edith-v3/carte.jpg")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            lastPostcard = url
            return "Carte locale créée, sans envoi. L’original n’est pas modifié."
        } catch {
            return "Carte non écrite. Vérifie le stockage."
        }
    }

    func inspiration(from jpeg: Data) -> String {
        EdithLife.palette(jpeg) + " Planche locale seulement. Aucune image n’est générée."
    }

    func visualPrompt(labels: String, text: String) -> String {
        let scene = [labels, String(text.prefix(80))].filter { !$0.isEmpty }.joined(separator: ". ")
        if scene.isEmpty { return "Aucun fait visuel à exporter. Je n’invente pas un prompt." }
        return "Prompt local, sans génération : scène factuelle — \(scene). À relire avant tout usage."
    }

    func story(labels: String, text: String) -> String {
        let facts = [labels, String(text.prefix(100))].filter { !$0.isEmpty }
        if facts.isEmpty { return "Aucun fait visible. Je n’invente pas une histoire." }
        return "Récit factuel : " + facts.joined(separator: ". ") + ". Aucun nom de personne ni de lieu n’est ajouté sans preuve."
    }

    func outfit(labels: String) -> String {
        if labels.isEmpty { return "Aucun vêtement assez lisible. Je ne juge pas le corps et je n’invente pas une tenue." }
        return "Indices visibles : \(labels). Association possible de couleurs à partir de la palette, sans jugement corporel."
    }

    static func days(in key: String) -> Int? {
        if let match = key.range(of: #"\d+"#, options: .regularExpression), let value = Int(key[match]), (1...30).contains(value) {
            return value
        }
        let words = [("quatorze", 14), ("douze", 12), ("dix", 10), ("neuf", 9), ("huit", 8), ("sept", 7), ("six", 6), ("cinq", 5), ("quatre", 4), ("trois", 3), ("deux", 2), ("un", 1)]
        return words.first(where: { key.contains($0.0) })?.1
    }

    static func budget(in key: String) -> Int? {
        if let match = key.range(of: #"\d+"#, options: .regularExpression), let value = Int(key[match]), (1...5000).contains(value) {
            return value
        }
        return nil
    }

    func suitcasePlan(days: Int?, occasion: String, weather: String?) -> String {
        guard let days else {
            return "Pour combien de jours ? Dis par exemple « deux jours » ou « sept jours ». Je n’invente pas la durée."
        }
        suitcaseDays = days
        suitcaseOccasion = occasion
        var items = ["sous-vêtements", "brosse à dents", "chargeur"]
        if days >= 2 { items.append("tenue de rechange") }
        if days >= 7 { items += ["lessive de voyage", "seconde paire de chaussures"] }
        if occasion.contains("mariage") || occasion.contains("soiree") { items.append("tenue habillée") }
        if occasion.contains("randonnee") || occasion.contains("marche") { items.append("chaussures de marche") }
        suitcaseItems = items
        var parts = ["Liste pour \(days) jour(s) : " + items.joined(separator: ", ") + "."]
        if let weather, !weather.isEmpty {
            parts.append("Météo déjà connue : \(weather).")
        } else {
            parts.append("Météo inconnue. Dis la ville ou le temps prévu. Je n’invente pas la température.")
        }
        parts.append("Dis « Ajoute … à la valise » ou « Retire … de la valise ».")
        return parts.joined(separator: " ")
    }

    func suitcaseAdd(_ item: String) -> String {
        let clean = item.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "Nomme l’article à ajouter." }
        if suitcaseItems.contains(where: { EdithDesk.normalize($0) == EdithDesk.normalize(clean) }) {
            return "« \(clean) » est déjà dans la valise."
        }
        suitcaseItems.append(clean)
        return "Ajouté : \(clean). Liste : " + suitcaseItems.joined(separator: ", ")
    }

    func suitcaseRemove(_ item: String) -> String {
        let key = EdithDesk.normalize(item)
        let before = suitcaseItems.count
        suitcaseItems.removeAll { EdithDesk.normalize($0).contains(key) || key.contains(EdithDesk.normalize($0)) }
        guard suitcaseItems.count < before else { return "Article introuvable dans la valise." }
        return "Retiré. Liste : " + (suitcaseItems.isEmpty ? "vide" : suitcaseItems.joined(separator: ", "))
    }

    func giftIdea(query: String) -> String {
        let key = EdithDesk.normalize(query)
        let budget = Self.budget(in: key)
        let liked = EdithDesk.shared.entries.filter { EdithDesk.normalize($0.text).contains("aime") }
        if liked.isEmpty && budget == nil {
            return "Il manque le goût confirmé et le budget. Dis ce que la personne aime et le plafond. Je n’invente ni préférence ni prix."
        }
        if liked.isEmpty {
            return "Budget entendu : \(budget!) euros. Aucune préférence confirmée. Nomme ce que la personne a aimé. Je n’invente pas un cadeau."
        }
        let recall = liked.prefix(3).map { String($0.text.prefix(100)) }.joined(separator: " ; ")
        let taste = liked.compactMap { entry -> String? in
            let text = EdithDesk.normalize(entry.text)
            let nouns = ["lampe", "livre", "plante", "tasse", "montre", "sac", "bijou", "jeu", "disque", "tableau"]
            return nouns.first(where: { text.contains($0) })
        }.first
        if let budget {
            let kind = taste ?? "objet du goût rappelé"
            let scale = budget <= 25 ? "petit \(kind), format accessible" : (budget >= 70 ? "\(kind) plus consistant" : "\(kind) de milieu de gamme")
            return "Préférences rappelées : \(recall). Proposition sous \(budget) euros : \(scale). Aucun prix de magasin n’est inventé."
        }
        return "Préférences rappelées : \(recall). Indique un budget pour adapter la proposition. Je n’invente pas le prix."
    }

    func weekendIdea(query: String) -> String {
        let key = EdithDesk.normalize(query)
        let day = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"].first(where: { key.contains($0) })
        let next = EdithDesk.shared.nextEvent()
        if day == nil && next.isEmpty {
            return "Quel jour, quel budget et quelle contrainte ? Je n’invente ni horaire ni réservation."
        }
        var parts: [String] = []
        if let day { parts.append("Jour demandé : \(day).") }
        if next.isEmpty {
            parts.append("Calendrier non autorisé ou vide pour ce jour.")
        } else {
            parts.append(next)
        }
        if let budget = Self.budget(in: key) {
            parts.append("Plafond entendu : \(budget) euros.")
            if lastWeekendChoice.contains("balade") {
                parts.append(budget < 20 ? "Choix précédent : balade. Cette fois, une activité locale peu coûteuse, sans horaire inventé." : "Choix précédent : balade. Cette fois, une sortie différente dans le plafond, sans réservation.")
            } else {
                parts.append(budget < 20 ? "Proposition : balade ou visite libre, sans tarif inventé." : "Proposition : sortie locale dans le plafond, sans horaire inventé.")
            }
        } else {
            parts.append("Budget non précisé.")
            parts.append(lastWeekendChoice.isEmpty ? "Dis un budget pour varier la proposition." : "Dernier choix noté : \(lastWeekendChoice).")
        }
        parts.append("Aucune réservation n’est faite.")
        lastWeekendChoice = parts.joined(separator: " ")
        UserDefaults.standard.set(lastWeekendChoice, forKey: "edith.weekend.last")
        return parts.joined(separator: " ")
    }

    static func cookingSteps(from recipe: String) -> [String] {
        let lines = recipe.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let numbered = lines.filter { $0.range(of: #"^\d+[\).:-]"#, options: .regularExpression) != nil }
        if numbered.count >= 2 { return numbered }
        let sentences = recipe.components(separatedBy: CharacterSet(charactersIn: ".!?")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 18 }
        return Array(sentences.prefix(8))
    }

    func adoptKitchen(from recipe: String) {
        let steps = Self.cookingSteps(from: recipe)
        kitchenSteps = steps
        kitchenIndex = 0
        persistKitchen()
    }

    func cancelKitchen() {
        kitchenSteps = []
        kitchenIndex = 0
        persistKitchen()
    }

    func spokenKitchenStep() -> String? {
        guard !kitchenSteps.isEmpty else { return nil }
        let index = min(kitchenIndex, kitchenSteps.count - 1)
        return "Étape \(index + 1) sur \(kitchenSteps.count). \(kitchenSteps[index])"
    }

    func discussReasoning(_ turns: [String]) -> String {
        let facts = turns.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !facts.isEmpty else { return "Aucun échange récent à discuter. Je n’invente pas un raisonnement." }
        let last = facts.suffix(3).joined(separator: " ")
        let challenged = challenge(last)
        return "À partir des derniers propos, sans source externe. " + challenged
    }

    func speechOutline() -> String {
        let notes = EdithDesk.shared.entries.prefix(3).map { String($0.text.prefix(80)) }
        if notes.isEmpty { return "Aucun fait local pour un discours. Dicte les idées à retenir." }
        return "Trame locale : " + notes.joined(separator: " ; ") + ". Aucune citation inventée."
    }

    func forgotten() -> String {
        let open = MeetingStore.shared.meetings.prefix(2).map(\.title)
        if open.isEmpty { return "Aucune réunion locale récente. Je n’invente pas un oubli." }
        return "À relire : " + open.joined(separator: " ; ") + ". Dis « Qu’ai-je promis cette semaine » pour les engagements."
    }

    func challenge(_ text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "Aucun texte à analyser. Je n’invente pas de contradiction." }
        let sentences = clean.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let pairs = [("ouvert", "ferme"), ("allume", "eteint"), ("present", "absent"), ("oui", "non"), ("conforme", "non conforme"), ("disponible", "indisponible"), ("autorise", "interdit")]
        var hits: [String] = []
        for (index, sentence) in sentences.enumerated() {
            let folded = EdithDesk.normalize(sentence)
            for pair in pairs where folded.contains(pair.0) && folded.contains(pair.1) {
                hits.append("Phrase \(index + 1) : « \(sentence) » contient \(pair.0) et \(pair.1).")
            }
        }
        for i in 0..<sentences.count {
            for j in (i + 1)..<sentences.count {
                let a = EdithDesk.normalize(sentences[i])
                let b = EdithDesk.normalize(sentences[j])
                for pair in pairs {
                    if (a.contains(pair.0) && b.contains(pair.1)) || (a.contains(pair.1) && b.contains(pair.0)) {
                        hits.append("Contradiction entre phrase \(i + 1) « \(sentences[i]) » et phrase \(j + 1) « \(sentences[j]) ».")
                    }
                }
            }
        }
        let cited = sentences.prefix(6).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: " ")
        let caution = EdithLife.critique >= 70 ? " Esprit critique élevé : je ne transforme pas une formulation en preuve." : ""
        if hits.isEmpty {
            return "Passages lus : \(cited). Aucune contradiction explicite trouvée dans tout le texte. Limite : analyse locale de formulations, pas une expertise." + caution
        }
        return "Passages lus : \(cited). " + hits.prefix(4).joined(separator: " ") + " Limite : je ne certifie pas la cause." + caution
    }

    func interventionPrep() -> String {
        let docs = DocumentStore.shared.search("intervention manuel", k: 3)
        if docs.isEmpty { return "Aucun document autorisé trouvé pour l’intervention. Je n’ouvre rien d’autre." }
        return "Documents locaux : " + docs.map(\.documentTitle).joined(separator: ", ") + "."
    }

    func skyFallback() -> String {
        "Direction et heure seules ne suffisent pas à nommer une étoile. Ouvre une carte du ciel sur l’iPhone. Je n’invente pas le nom."
    }

    func musicHonest() -> String {
        "L’identification d’un morceau n’est pas disponible depuis Édith. Shazam des lunettes n’est pas exposé ici. Je n’invente pas le titre."
    }

    func soundHonest(_ what: String) -> String {
        "\(what) n’est pas classé localement. Ce n’est pas un détecteur de sécurité. Aucun échantillon n’est enregistré sans demande."
    }

    func keepSoundNote(_ text: String) -> String {
        if EdithLife.prive { return "Mode privé. La note sonore n’est pas gardée." }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return "Dicte la note sonore à garder." }
        soundNotes.insert(line, at: 0)
        UserDefaults.standard.set(soundNotes, forKey: "edith.sounds")
        return "Note sonore gardée à part des photos. Dis « Oublie la note sonore » pour l’effacer seule."
    }

    func forgetSoundNote() -> String {
        guard !soundNotes.isEmpty else { return "Aucune note sonore." }
        soundNotes.removeFirst()
        UserDefaults.standard.set(soundNotes, forKey: "edith.sounds")
        return "Note sonore oubliée. Les photos n’ont pas été touchées."
    }

    enum LanguageSource: String {
        case dictee, voix, ocr
    }

    static func detectLanguage(_ text: String, source: LanguageSource) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            switch source {
            case .voix: return "Aucune parole récente à analyser. Je n’utilise pas un ancien texte OCR."
            case .dictee: return "Aucune dictée à analyser."
            case .ocr: return "Aucun texte OCR à analyser."
            }
        }
        if clean.count < 8 {
            return "Entrée trop courte pour une langue fiable. Source : \(source.rawValue)."
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(clean)
        guard let lang = recognizer.dominantLanguage else {
            return "Langue non déterminée. Source : \(source.rawValue)."
        }
        let names = ["fr": "français", "it": "italien", "en": "anglais", "es": "espagnol", "de": "allemand"]
        let label = names[lang.rawValue] ?? lang.rawValue
        return "Langue probable : \(label). Source : \(source.rawValue). Ce n’est pas une identification certaine."
    }

    func score(_ side: String) -> String {
        if side.contains("nous") || side.contains("moi") { petanqueMe += 1 }
        else { petanqueThem += 1 }
        return "Score local : nous \(petanqueMe), eux \(petanqueThem)."
    }

    func keepDiscovery(_ text: String) -> String {
        let line = text.isEmpty ? "Découverte sans détail" : text
        if EdithLife.prive { return "Mode privé. La découverte n’est pas gardée." }
        discoveries.insert(line, at: 0)
        do {
            try EdithDesk.shared.remember("Découverte : \(line)")
            return "Découverte gardée localement. Aucun badge."
        } catch {
            discoveries.removeFirst()
            return "Découverte non enregistrée. Déverrouille l’iPhone."
        }
    }

    func teach(from labels: String, text: String) -> String {
        if labels.isEmpty && text.isEmpty { return "Rien d’assez lisible à expliquer. Je n’invente pas le nom de l’objet." }
        return "Explication générale à partir des indices : \(labels.isEmpty ? String(text.prefix(120)) : labels). Ce n’est pas une identification certaine du cas réel."
    }

    func quizTomorrow(_ question: String) -> String {
        if EdithLife.prive { return "Mode privé. Aucune révision n’est planifiée." }
        do {
            try EdithDesk.shared.remember("Révision demain : \(question)")
            return "Révision notée pour demain, localement. Aucune notification n’est promise sans autorisation."
        } catch {
            return "Révision non enregistrée. Déverrouille l’iPhone."
        }
    }

    static func kiloCompare(_ text: String) -> String {
        let key = EdithDesk.normalize(text)
        let hasWeight = key.contains("kg") || key.contains("kilo") || key.range(of: #"\d+\s?g\b"#, options: .regularExpression) != nil
        if !hasWeight { return "Le poids n’est pas lisible. Je ne compare pas au kilo." }
        return "Poids lu avec le prix. Je ne calcule un prix au kilo que si les deux sont lisibles, et je n’invente pas l’autre produit."
    }

    static func compatibility(phrase: String, lastRead: String) -> String {
        let source = (phrase + " " + lastRead).trimmingCharacters(in: .whitespaces)
        let pieces = source.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        var refs: [String] = []
        for piece in pieces {
            let word = String(piece)
            if word.count >= 4 && word.contains(where: \.isNumber) {
                refs.append(word)
            }
        }
        if refs.count < 2 {
            return "Il faut deux références. Lis la tienne puis l’autre. Je n’invente pas la compatibilité."
        }
        if EdithDesk.normalize(refs[0]) == EdithDesk.normalize(refs[1]) {
            return "Les deux lectures portent la même référence \(refs[0]). Ce n’est pas une certification."
        }
        return "Références lues : \(refs[0]) et \(refs[1]). Elles diffèrent. La compatibilité n’est pas affirmée."
    }

    func mealPropose(_ text: String, labels: String) -> String {
        let desc = [labels, String(text.prefix(80))].filter { !$0.isEmpty }.joined(separator: ". ")
        guard !desc.isEmpty else { return "Aucun plat assez lisible. Aucune quantité ni valeur nutritionnelle n’est déduite." }
        pendingMeal = desc
        return "Description proposée : \(desc). Dis « Je confirme le journal ». Aucune calorie n’est affirmée."
    }

    func mealConfirm() -> String {
        guard let pendingMeal else { return "Aucun plat en attente." }
        self.pendingMeal = nil
        if EdithLife.prive { return "Mode privé. Le journal n’est pas écrit." }
        do {
            try EdithDesk.shared.remember("Journal repas : \(pendingMeal)")
            return "Plat noté dans le journal local. Quantités non certifiées."
        } catch {
            return "Journal non écrit."
        }
    }

    func boxPlace(_ name: String) -> String {
        pendingBox = name
        return "Carton retenu en session : \(name). Dis « Je range ça » avec une vue, ou confirme le nom."
    }
}
