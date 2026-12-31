import Foundation
import UIKit
import CoreLocation

extension VoiceAgentViewModel {
    func handleCatalog(_ key: String, original: String) async -> Bool {
        if EdithCatalog.conduite, visualBlocked(key) {
            speakResponse("Mode conduite. Je reporte les tâches visuelles. Dis « Quitte le mode conduite ».")
            return true
        }
        if ["passe en mode conduite", "mode conduite"].contains(key) {
            EdithCatalog.conduite = true
            speakResponse("Mode conduite. Réponses courtes, tâches visuelles reportées.")
            return true
        }
        if ["quitte le mode conduite", "arrete le mode conduite"].contains(key) {
            EdithCatalog.conduite = false
            speakResponse("Mode conduite quitté.")
            return true
        }
        if ["fais plus court pour cette fois", "plus court pour cette fois"].contains(key) {
            EdithCatalog.onceBrief = true
            speakResponse("Cette réponse sera plus courte. Le réglage durable reste inchangé.")
            return true
        }
        if key.contains("plus d humour") { EdithLife.humour = min(100, EdithLife.humour + 15); speakResponse("Humour à \(EdithLife.humour) sur 100. Il s’efface en contexte discret."); return true }
        if key.contains("moins d humour") { EdithLife.humour = max(0, EdithLife.humour - 15); speakResponse("Humour à \(EdithLife.humour) sur 100."); return true }
        if key.contains("plus d initiative") { EdithLife.initiative = min(100, EdithLife.initiative + 15); speakResponse("Initiative à \(EdithLife.initiative) sur 100. Cela n’autorise ni captation ni notification."); return true }
        if key.contains("moins d initiative") { EdithLife.initiative = max(0, EdithLife.initiative - 15); speakResponse("Initiative à \(EdithLife.initiative) sur 100."); return true }
        if ["remets la personnalite par defaut", "personnalite par defaut"].contains(key) {
            EdithLife.humour = 20
            EdithLife.initiative = 40
            EdithLife.curiosite = 35
            EdithLife.critique = 85
            speakResponse("Personnalité remise à initiative 40, humour 20, curiosité 35 et esprit critique 85.")
            return true
        }
        if ["dis une remarque legere", "un peu d humour"].contains(key) {
            if EdithLife.discret || EdithCatalog.conduite || EdithLife.humour < 20 {
                speakResponse("Pas de remarque légère dans ce contexte.")
            } else {
                speakResponse("Je reste sur les faits. Une remarque légère n’ajoute aucune information.")
            }
            return true
        }
        if ["plus tard"].contains(key), !EdithCatalog.shared.lastSuggestion.isEmpty {
            speakResponse("Suggestion reportée.")
            return true
        }
        if ["n en parle plus", "ne m en parle plus"].contains(key) {
            EdithCatalog.shared.suggestionMuted = true
            speakResponse("Je ne reprendrai pas cette suggestion.")
            return true
        }
        if ["pourquoi cette suggestion"].contains(key) {
            speakResponse(EdithCatalog.shared.lastSuggestion.isEmpty ? "Aucune suggestion récente." : "Suggestion fondée sur : \(EdithCatalog.shared.lastSuggestion)")
            return true
        }
        if key.contains("album du week") || (key.contains("minutes") && key.contains("seulement")) {
            guard let minutes = EdithLife.minutes(in: key) else {
                speakResponse("Combien de minutes ? Dis par exemple dix minutes. Je n’impose pas une durée.")
                return true
            }
            EdithLife.shared.startAlbum(minutes: minutes)
            if let first = await detailedFrame() {
                EdithLife.shared.noteAlbumFrame(first)
                startAlbumCapture()
                speakResponse("Session album de \(minutes) minutes. Capteur visuel des lunettes actif. Informe les personnes présentes. Rien n’est publié.")
            } else {
                speakResponse("Session de \(minutes) minutes ouverte, capture périodique indisponible. Dis « Utilise les souvenirs » ou « Utilise les photos autorisées ». Je ne simule pas les instants manquants.")
            }
            return true
        }
        if key.contains("trente dernieres secondes") {
            speakResponse("Aucun tampon des trente dernières secondes n’était armé. Je ne filme pas rétroactivement.")
            return true
        }
        if key.contains("raconte moi cette journee") || key.contains("raconte cette journee") {
            speakResponse(EdithLife.shared.reconstructDay())
            return true
        }
        if key.contains("bilan de mon annee") {
            speakResponse(EdithCatalog.shared.yearRecap())
            return true
        }
        if key.contains("montre moi avant") || key.contains("avant et apres") {
            speakResponse(EdithCatalog.shared.beforeAfter())
            return true
        }
        if key.contains("carte postale") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue pour la carte."); return true }
            speakResponse(EdithCatalog.shared.postcard(from: image, title: "Carte Édith"))
            return true
        }
        if key.contains("commentaire audio") {
            speakResponse("Le commentaire audio n’est pas enregistré tout seul. Dicte « Retiens que » suivi du commentaire.")
            return true
        }
        if key.contains("film de mes vacances") || key.contains("fais le film") {
            return await makeLocalFilm()
        }
        if key.contains("explore avec moi") || key.contains("organise une balade") {
            guard let minutes = EdithLife.minutes(in: key) else {
                speakResponse("Combien de minutes as-tu, aller-retour compris ?")
                return true
            }
            speakResponse(await EdithLife.shared.walkIdeas(minutes: minutes, query: EdithLife.walkQuery(in: key)))
            return true
        }
        if key.contains("pourquoi cette rue") || key.contains("ressemblait cette place") {
            speakResponse("Je n’ai pas de source locale d’archives. Je n’invente ni l’origine du nom ni l’aspect ancien.")
            return true
        }
        if key.contains("style architectural") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(EdithCatalog.architecture(facts.labels, text: facts.text))
            return true
        }
        if key.contains("quel est ce sommet") || key.contains("bateau") || key.contains("voiture ancienne") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(facts.labels.isEmpty ? "Aucun indice assez net. Proximité GPS et objet visé restent distincts." : "Indices : \(facts.labels). Identification incertaine.")
            return true
        }
        if key.contains("reconnais cet arbre") || key.contains("quel oiseau") || key.contains("insecte") || key.contains("quel animal") || key.contains("quelle roche") || key.contains("feuilles jaunissent") {
            if key.contains("oiseau") && key.contains("chante") {
                speakResponse(EdithCatalog.shared.soundHonest("Le chant d’oiseau"))
                return true
            }
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            if key.contains("jaunissent") {
                let seen = facts.labels.isEmpty && facts.text.isEmpty ? "Aucun jaunissement assez lisible." : "Indices visibles : \(facts.labels) \(String(facts.text.prefix(80)))."
                speakResponse(seen + " Ce n’est pas un diagnostic de plante.")
                return true
            }
            speakResponse(EdithCatalog.nature(facts.labels, text: facts.text))
            return true
        }
        if key.contains("rappelle moi l arrosage") {
            do {
                try EdithDesk.shared.remember("Rappel arrosage demandé")
                speakResponse("Demande d’arrosage notée localement. Aucune notification n’est planifiée, et aucune plante n’est identifiée.")
            } catch {
                speakResponse("Rappel d’arrosage non enregistré. Déverrouille l’iPhone.")
            }
            return true
        }
        if key.contains("quelle etoile") {
            speakResponse(EdithCatalog.shared.skyFallback())
            return true
        }
        if key.contains("apprends moi quelque chose") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(EdithCatalog.shared.teach(from: facts.labels, text: facts.text))
            return true
        }
        if key.contains("garde cette decouverte") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(EdithCatalog.shared.keepDiscovery(facts.labels.isEmpty ? facts.text : facts.labels))
            return true
        }
        if key.contains("interroge moi demain") {
            speakResponse(EdithCatalog.shared.quizTomorrow(EdithDesk.shared.lastRead.isEmpty ? original : EdithDesk.shared.lastRead))
            return true
        }
        if key.contains("menu pour") {
            guard let days = EdithLife.minutes(in: key) ?? (key.contains("cinq") ? 5 : nil) else {
                speakResponse("Pour combien de jours ? Je n’invente pas le menu.")
                return true
            }
            let hits = DocumentStore.shared.search("menu recette", k: days)
            speakResponse(hits.isEmpty ? "Aucune recette locale pour \(days) jours. Je n’invente pas un menu." : "Pistes locales pour \(days) jours : " + hits.map(\.documentTitle).joined(separator: ", "))
            return true
        }
        if key.contains("approche de sa date") || key.contains("date limite") && key.contains("frigo") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            speakResponse(EdithCatalog.dateKind(await EdithField.screenText(image)))
            return true
        }
        if key.contains("est ce que j en ai deja") || key.contains("quelque chose de similaire") {
            let query = EdithLife.shared.kept?.labels ?? EdithDesk.shared.lastRead
            speakResponse(query.isEmpty ? "Nomme l’objet déjà possédé." : EdithMemory.shared.lastAppearance(query))
            return true
        }
        if key.contains("note mon panier") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let text = await EdithField.screenText(image)
            let price = EdithCatalog.priceRead(text)
            speakResponse(EdithCatalog.shared.noteBasket(price.hasPrefix("Prix lu") ? price : String(text.prefix(80))))
            return true
        }
        if key == "retire le dernier article" || key.contains("retire le dernier article") {
            speakResponse(EdithCatalog.shared.dropBasket())
            return true
        }
        if key.contains("previens moi si le prix baisse") {
            speakResponse("Aucune veille de prix n’est planifiée. Je peux seulement garder le prix lu. Je ne promets pas une alerte.")
            return true
        }
        if key.contains("vaut le coup") || key.contains("moins chere") || key.contains("compare au kilo") || key.contains("valeur d occasion") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let text = await EdithField.screenText(image)
            let noted = EdithCatalog.shared.rememberPrice(text)
            if key.contains("moins chere") {
                speakResponse(noted + " Aucune autre offre n’a été cherchée. Je n’annonce pas un prix plus bas.")
            } else if key.contains("compare au kilo") {
                speakResponse(noted + " " + EdithCatalog.kiloCompare(text))
            } else if key.contains("valeur d occasion") {
                speakResponse(noted.hasPrefix("Prix lu") ? "Annonce lue : \(noted) Ce n’est pas une vente constatée." : noted)
            } else {
                speakResponse(noted + " Aucun avis d’achat n’est donné sans autres sources.")
            }
            return true
        }
        if key.contains("compatible avec le mien") {
            speakResponse(EdithCatalog.compatibility(phrase: original, lastRead: EdithDesk.shared.lastRead))
            return true
        }
        if key.contains("meuble equivalent") {
            let query = EdithLife.shared.kept?.labels ?? EdithDesk.shared.lastRead
            speakResponse(query.isEmpty ? "Nomme le meuble. Je n’invente pas un équivalent." : EdithMemory.shared.lastAppearance(query) + " Une ressemblance visuelle reste une suggestion.")
            return true
        }
        if key.contains("ce meuble rentre") || key.contains("rentre dans ma voiture") {
            speakResponse(EdithCatalog.fitCheck(original: original))
            return true
        }
        if key.contains("ajoute ce plat") || key.contains("journal des repas") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(EdithCatalog.shared.mealPropose(facts.text, labels: facts.labels))
            return true
        }
        if key == "je confirme le journal" {
            speakResponse(EdithCatalog.shared.mealConfirm())
            return true
        }
        if key.contains("range ca dans le carton") || key.hasPrefix("je range") {
            let box = original
            guard let image = await currentOrShare() else {
                speakResponse(EdithCatalog.shared.boxPlace(box))
                return true
            }
            let facts = await EdithQuality.facts(image)
            if EdithLife.prive {
                speakResponse("Mode privé. Le rangement n’est pas mémorisé.")
                return true
            }
            do {
                try EdithMemory.shared.rememberSighting(place: box, objects: EdithMemory.inventoryObjects(labels: facts.labels, text: facts.text), text: facts.text, jpeg: image)
                speakResponse("Rangement noté dans \(box). Ce n’est pas une position actuelle garantie.")
            } catch {
                speakResponse("Rangement non enregistré. Déverrouille l’iPhone.")
            }
            return true
        }
        if key.contains("ou sont mes") || key.contains("laisse dans cette chambre") {
            let query = EdithPhrase.payload(original: original, after: ["où sont mes ", "ou sont mes ", "qu’est-ce que j’ai laissé dans ", "qu est ce que j ai laisse dans "])
            speakResponse(EdithMemory.shared.lastAppearance(query.isEmpty ? original : query))
            return true
        }
        if key.contains("dernier regard") || key.contains("avant de quitter") {
            speakResponse(EdithCatalog.shared.lastLook())
            return true
        }
        if key.contains("quelle ambiance") || key.contains("decris cette ambiance") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(facts.labels.isEmpty ? "Ambiance non décrite faute d’indices." : "Indices d’ambiance : \(facts.labels). Aucun diagnostic de pièce.")
            return true
        }
        if key.contains("propose des harmonies") || key.contains("extrais la palette") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            speakResponse(EdithLife.palette(image))
            return true
        }
        if key.contains("retrouve la notice") {
            let query = EdithDesk.shared.lastRead.isEmpty ? original : EdithDesk.shared.lastRead
            let hits = DocumentStore.shared.search(query, k: 3)
            speakResponse(hits.isEmpty ? "Aucune notice locale. Importe le document." : hits.map { "\($0.documentTitle) — \(String($0.text.prefix(80)))" }.joined(separator: " ; "))
            return true
        }
        if key.contains("elle a aime") || key.contains("il a aime") {
            if EdithLife.prive { speakResponse("Mode privé. La préférence n’est pas notée."); return true }
            do {
                try EdithDesk.shared.remember(original)
                speakResponse("Préférence notée telle que tu l’as dite. Aucun lien n’est inféré.")
            } catch {
                speakResponse("Préférence non enregistrée. Déverrouille l’iPhone.")
            }
            return true
        }
        if key.contains("idee de cadeau") {
            speakResponse(EdithCatalog.shared.giftIdea(query: original))
            return true
        }
        if key.contains("sortie pour") || key.contains("organise une soiree") || key.contains("prepare une sortie") {
            speakResponse(EdithCatalog.shared.weekendIdea(query: original))
            return true
        }
        if key.contains("ecrire un discours") {
            speakResponse(EdithCatalog.shared.speechOutline())
            return true
        }
        if key.contains("resume ce qu on vient de dire") {
            let turns = ConversationContext.shared.turns.suffix(4).map(\.content)
            speakResponse(turns.isEmpty ? "Aucun échange récent à résumer." : turns.joined(separator: " "))
            return true
        }
        if key.contains("raisonnement est il discutable") {
            let turns = ConversationContext.shared.turns.suffix(4).map(\.content)
            speakResponse(EdithCatalog.shared.discussReasoning(turns))
            return true
        }
        if key.contains("qu avons nous oublie") {
            speakResponse(EdithCatalog.shared.forgotten())
            return true
        }
        if key.contains("quels engagements") {
            speakResponse(promisesSpoken())
            return true
        }
        if key.contains("quel est ce morceau") || key.contains("retrouve ce titre") {
            speakResponse(EdithCatalog.shared.musicHonest())
            return true
        }
        if key.contains("ambiance qui va") || key.contains("musique pour ce paysage") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let labels = await EdithDesk.categories(image)
            speakResponse(labels.isEmpty ? "Aucune ambiance déduite." : "Ambiance possible d’après \(labels). Aucune lecture Spotify n’est lancée.")
            return true
        }
        if key.contains("oublie la note sonore") {
            speakResponse(EdithCatalog.shared.forgetSoundNote())
            return true
        }
        if key.contains("garde une note sonore") || key.hasPrefix("note sonore ") {
            let payload = EdithPhrase.payload(original: original, after: ["garde une note sonore ", "note sonore ", "Note sonore "])
            speakResponse(EdithCatalog.shared.keepSoundNote(payload.isEmpty ? original : payload))
            return true
        }
        if key.contains("bip de ma machine") || key.contains("ce bruit revient") {
            speakResponse(EdithCatalog.shared.soundHonest("Ce son"))
            return true
        }
        if key.contains("quelle langue est parlee") {
            speakResponse(EdithCatalog.detectLanguage(meetingNotes.lastHeard, source: .voix))
            return true
        }
        if key.contains("quelle langue") && (key.contains("texte") || key.contains("ocr") || key.contains("lu")) {
            speakResponse(EdithCatalog.detectLanguage(EdithDesk.shared.lastRead, source: .ocr))
            return true
        }
        if key.contains("quelle langue") && key.contains("dictee") {
            let sample = EdithPhrase.payload(original: original, after: ["quelle langue pour cette dictee ", "quelle langue de cette dictee ", "dictee ", "dictée "])
            speakResponse(EdithCatalog.detectLanguage(sample.isEmpty ? original : sample, source: .dictee))
            return true
        }
        if key.contains("point pour nous") || key.contains("point pour eux") || key.contains("score de petanque") {
            speakResponse(EdithCatalog.shared.score(key))
            return true
        }
        if key.contains("analyse cet echiquier") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(EdithCatalog.chess(facts.text, labels: facts.labels))
            return true
        }
        if key.contains("quelle tenue") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            speakResponse(EdithCatalog.shared.outfit(labels: await EdithDesk.categories(image)))
            return true
        }
        if key.contains("fais ma valise") || key.contains("liste de valise") {
            let days = EdithCatalog.days(in: key)
            speakResponse(EdithCatalog.shared.suitcasePlan(days: days, occasion: key, weather: nil))
            return true
        }
        if key.hasPrefix("ajoute ") && key.contains("valise") {
            let item = EdithPhrase.payload(original: original, after: ["ajoute ", "Ajoute "]).replacingOccurrences(of: "à la valise", with: "").replacingOccurrences(of: "a la valise", with: "")
            speakResponse(EdithCatalog.shared.suitcaseAdd(item))
            return true
        }
        if key.hasPrefix("retire ") && key.contains("valise") {
            let item = EdithPhrase.payload(original: original, after: ["retire ", "Retire "]).replacingOccurrences(of: "de la valise", with: "")
            speakResponse(EdithCatalog.shared.suitcaseRemove(item))
            return true
        }
        if key.contains("quelle police") {
            let sample = EdithDesk.shared.lastRead
            speakResponse(sample.isEmpty
                ? "Aucun texte lu récemment. Je n’identifie pas une police sans lettres visibles."
                : "Lettres lues : \(String(sample.prefix(60))). Au mieux une famille approximative. Ce n’est pas une identification de police.")
            return true
        }
        if key.contains("planche d inspiration") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            speakResponse(EdithCatalog.shared.inspiration(from: image))
            return true
        }
        if key.contains("ecris un prompt") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(EdithCatalog.shared.visualPrompt(labels: facts.labels, text: facts.text))
            return true
        }
        if key.contains("raconte une histoire") {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            speakResponse(EdithCatalog.shared.story(labels: facts.labels, text: facts.text))
            return true
        }
        if key.contains("je me suis gare") || key.contains("gare ici") {
            speakResponse(await EdithLife.shared.rememberParking())
            return true
        }
        if key.contains("ou ai je gare") || key.contains("ramene moi a la voiture") || key.contains("gare la tesla") {
            speakResponse(EdithLife.shared.whereParked())
            return true
        }
        if key.contains("prix de septembre") || key.contains("prix de ") {
            let months = ["janvier", "fevrier", "mars", "avril", "mai", "juin", "juillet", "aout", "septembre", "octobre", "novembre", "decembre"]
            let month = months.first(where: { key.contains($0) }) ?? ""
            speakResponse(EdithCatalog.shared.priceHistory(month: month))
            return true
        }
        if key.contains("guide moi pour le montage") || key.contains("guide le montage") {
            speakResponse(EdithCatalog.shared.assemblyGuide())
            return true
        }
        if key.contains("chasse au tresor") || key.contains("commence la chasse") {
            speakResponse(EdithCatalog.shared.startTreasure())
            return true
        }
        if key.contains("objet suivant de la chasse") || key == "trouve suivante" {
            speakResponse(EdithCatalog.shared.nextTreasure())
            return true
        }
        if key.contains("quel etait ce vin") || key.contains("ce canape") || key.contains("ou avons nous vu") || key.contains("cette place la derniere") {
            let query = EdithPhrase.payload(original: original, after: ["quel était ce ", "quel etait ce ", "retrouve ce ", "où avons-nous vu ", "ou avons nous vu ", "comment était ", "comment etait "])
            speakResponse(EdithMemory.shared.lastAppearance(query.isEmpty ? original : query))
            return true
        }
        if key.contains("challenge cette proposition") {
            let source = !rapportEdith.isEmpty ? rapportEdith : EdithDesk.shared.lastRead
            speakResponse(EdithCatalog.shared.challenge(source))
            return true
        }
        if key.contains("prepare mon intervention") {
            speakResponse(EdithCatalog.shared.interventionPrep())
            return true
        }
        if key.contains("reconstitue ma journee") {
            speakResponse(EdithLife.shared.reconstructDay())
            return true
        }
        if key.contains("exporte l inventaire") || key.contains("csv de l inventaire") {
            speakResponse(EdithLife.shared.inventoryCSV())
            return true
        }
        if key.contains("invite un collegue") || key.contains("fige la vue pour") || key.contains("diffuse vers") {
            speakResponse("L’assistance distante privée n’est pas configurée. Aucun flux n’est ouvert.")
            return true
        }
        if key.contains("verrouiller le pc") || key.contains("verrouille le pc") {
            speakResponse(EdithDesktop.contract() + " " + EdithDesktop.simulate(action: "verrouiller le pc", folder: "", allowedFolder: "reunion"))
            return true
        }
        if key.contains("preparer un script") || key.contains("prepare un script") {
            speakResponse(EdithDesktop.contract() + " " + EdithDesktop.simulate(action: "preparer un script", folder: "", allowedFolder: "reunion") + " Aucun script n’est exécuté.")
            return true
        }
        if key.contains("retrouver un fichier") || key.contains("retrouve le fichier") || key.contains("afficher un document") || key.contains("transferer une photo") || key.contains("transfere la photo") {
            let folder = EdithDesktop.folderName(in: original)
            let allowed = UserDefaults.standard.string(forKey: "edith.desktop.folder") ?? "reunion"
            let action = key.contains("photo") ? "transferer une photo" : (key.contains("document") ? "afficher un document" : "retrouver un fichier")
            if folder.isEmpty {
                speakResponse(EdithDesktop.contract() + " Nomme le dossier. Je n’ouvre rien.")
            } else {
                speakResponse(EdithDesktop.contract() + " " + EdithDesktop.simulate(action: action, folder: folder, allowedFolder: allowed))
            }
            return true
        }
        if key.contains("ouvre mon dossier") && key.contains("pc") {
            let folder = EdithDesktop.folderName(in: original)
            let allowed = UserDefaults.standard.string(forKey: "edith.desktop.folder") ?? "reunion"
            if folder.isEmpty {
                speakResponse(EdithDesktop.contract() + " Nomme le dossier. Je n’ouvre rien.")
            } else {
                speakResponse(EdithDesktop.contract() + " " + EdithDesktop.simulate(action: "ouvrir un dossier", folder: folder, allowedFolder: allowed))
            }
            return true
        }
        if key.contains("prends une vue a chaque etape") {
            speakResponse("La capture par étape n’est armée que pendant une inspection déjà commencée. Je ne photographie pas toute seule.")
            return true
        }
        if key.contains("capacites des lunettes") || key.contains("matrice des lunettes") {
            speakResponse(EdithHardware.spokenMatrix())
            return true
        }
        if key.contains("cycle de vie") || key.contains("etat du cycle") {
            speakResponse(EdithHardware.spokenLifecycle())
            return true
        }
        if key.hasPrefix("ajoute au glossaire") || key.contains("veut dire") && key.contains("glossaire") {
            let payload = EdithPhrase.payload(original: original, after: ["ajoute au glossaire ", "Ajoute au glossaire "])
            let parts = payload.components(separatedBy: " veut dire ")
            if parts.count == 2 {
                speakResponse(EdithTalk.rememberTerm(parts[0], meaning: parts[1]))
            } else {
                speakResponse("Dis le terme, puis « veut dire », puis le sens.")
            }
            return true
        }
        if key.contains("exporte la memoire serveur") || key.contains("exporte la mémoire serveur") {
            if EdithPrivacy.offline {
                speakResponse(EdithPrivacy.refuseRemote("L’export serveur"))
                return true
            }
            do {
                let text = try await EdithRelay.shared.display(.export)
                speakResponse(text.lowercased().contains("jpeg") ? "Export serveur reçu. Les photos ne sont pas relues à voix haute." : String(text.prefix(280)))
            } catch {
                speakResponse("Export serveur non confirmé.")
            }
            return true
        }
        if key.contains("oublie aussi la copie serveur") {
            if EdithPrivacy.offline {
                speakResponse(EdithPrivacy.refuseRemote("L’effacement serveur"))
                return true
            }
            let id = original.split(whereSeparator: { !$0.isHexDigit && $0 != "-" }).map(String.init).first(where: { $0.count >= 32 })
            guard let id else {
                speakResponse("Indique l’identifiant du souvenir serveur. Tant que le relais n’a pas confirmé 204, la copie n’est pas considérée comme effacée.")
                return true
            }
            await EdithDesk.shared.memory("DELETE", deleteID: id)
            speakResponse(EdithDesk.shared.message.contains("supprim") ? EdithDesk.shared.message : "Effacement serveur non confirmé. \(EdithDesk.shared.message)")
            return true
        }
        if key.contains("lis mes statistiques") {
            speakResponse("Les statistiques sportives tierces ne sont pas lues. L’allure locale reste disponible si tu la demandes.")
            return true
        }
        return false
    }

    private func visualBlocked(_ key: String) -> Bool {
        ["regarde", "lis", "photo", "album", "frigo", "billet", "qr", "scan", "palette", "film"].contains { key.contains($0) }
    }

    private func makeLocalFilm() async -> Bool {
        var frames = EdithLife.shared.pendingAlbum
        if frames.count < 2 {
            frames = EdithLife.shared.albumFrames.sorted { $0.2 > $1.2 }.map(\.1)
        }
        guard frames.count >= 2 else {
            speakResponse("Il faut au moins deux photos de la session ou de l’album proposé. Je n’invente pas les instants manquants.")
            return true
        }
        guard let url = await EdithFilm.make(from: frames) else {
            speakResponse("Le film n’a pas pu être monté. Les photos restent locales.")
            return true
        }
        EdithLife.shared.filmURL = url
        speakResponse("Film local prêt, \(frames.count) photo(s), sans musique ajoutée et sans publication.")
        return true
    }
}
