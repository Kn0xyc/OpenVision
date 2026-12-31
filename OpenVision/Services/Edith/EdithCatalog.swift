import Foundation
import UIKit
import CoreLocation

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

    static func fitCheck(original: String) -> String {
        let numbers = original.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        if numbers.count < 3 {
            return "Il manque des mesures. Donne la longueur, la largeur et la hauteur du colis, puis le passage utile. Je ne déduis pas une cote réelle à partir des pixels."
        }
        return "Mesures entendues : \(numbers.prefix(6).map(String.init).joined(separator: " × ")). Je ne certifie pas que l’objet rentre sans les cotes réelles du véhicule et du passage."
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

    func suitcase(days: Int) -> String {
        return "Pour \(days) jour(s), prévois des vêtements selon la météo seulement si elle est déjà connue. Je n’invente ni température ni contenu de valise non vu."
    }

    func giftIdea() -> String {
        let liked = EdithDesk.shared.entries.first { EdithDesk.normalize($0.text).contains("aime") }
        if let liked {
            return "Préférence notée : \(String(liked.text.prefix(140))). Je n’invente ni prix ni disponibilité."
        }
        return "Aucune préférence confirmée. Nomme la personne et ce qu’elle a aimé. Je n’infère pas un lien intime."
    }

    func weekendIdea() -> String {
        let next = EdithDesk.shared.nextEvent()
        if next.isEmpty { return "Calendrier non autorisé ou vide. Je n’invente ni horaire ni réservation." }
        return next + " Aucune réservation n’est faite."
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
        let facts = text.isEmpty ? "Aucun fait lu." : String(text.prefix(180))
        return "Faits : \(facts). Hypothèses séparées. Points à vérifier sur place. Je ne transforme pas une lecture en conformité."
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

    func languageSpoken(_ text: String) -> String {
        let recognizer = text
        if recognizer.isEmpty { return "Aucun texte ou parole à analyser." }
        return "Texte reçu. La langue parlée n’est affirmée que si la dictée ou l’OCR l’a déjà indiquée."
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
        try? EdithDesk.shared.remember("Découverte : \(line)")
        return "Découverte gardée localement. Aucun badge."
    }

    func teach(from labels: String, text: String) -> String {
        if labels.isEmpty && text.isEmpty { return "Rien d’assez lisible à expliquer. Je n’invente pas le nom de l’objet." }
        return "Explication générale à partir des indices : \(labels.isEmpty ? String(text.prefix(120)) : labels). Ce n’est pas une identification certaine du cas réel."
    }

    func quizTomorrow(_ question: String) -> String {
        if EdithLife.prive { return "Mode privé. Aucune révision n’est planifiée." }
        try? EdithDesk.shared.remember("Révision demain : \(question)")
        return "Révision notée pour demain, localement. Aucune notification n’est promise sans autorisation."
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
