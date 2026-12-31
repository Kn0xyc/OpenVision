import Foundation
import UIKit
import EventKit
import MediaPlayer
import UserNotifications
import MapKit
import Contacts

extension VoiceAgentViewModel {
    func cancelComplement() {
        complementTasks.forEach { $0.cancel() }
        complementTasks = []
        captionOriginal = ""
        captionTranslated = ""
        if EdithPace.shared.active { _ = EdithPace.shared.stop() }
        if EdithLife.shared.albumActive { EdithLife.shared.stopAlbum(clearFrames: false) }
    }

    func handleInterpreterTurn(_ command: String, prepared: EdithPhrase.Prepared) async -> Bool {
        let talk = EdithTalk.shared
        guard talk.interpreting, !talk.incomingOnly else { return false }
        let key = prepared.key
        if key.hasPrefix("arrete") || key.hasPrefix("termine") || ["annule", "coupe le micro"].contains(key) { return false }
        let spoken = EdithDesk.normalize(lastSpeech)
        if !spoken.isEmpty, spoken == key || (key.count > 12 && spoken.contains(key)) {
            speakResponse("Je ne retraduis pas ma propre voix.")
            return true
        }
        speakResponse(await talk.translateTurn(command))
        return true
    }

    func handleComplement(_ key: String, original: String) async -> Bool {
        if !EdithTalk.shared.pendingPhones.isEmpty, key != "je confirme l appel" {
            if let chosen = choosePhone(key) {
                EdithTalk.shared.pendingCall = chosen
                EdithTalk.shared.pendingPhones = []
                speakResponse("Numéro retenu : \(chosen). Relis-le, puis dis « Je confirme l’appel ». Aucun appel n’est lancé tout seul.")
                return true
            }
            if key.contains("numero") || key.contains("premier") || key.contains("deuxieme") || key.filter(\.isNumber).count >= 4 {
                speakResponse("Dis le premier, le deuxième, ou répète le numéro. Aucun appel n’est lancé.")
                return true
            }
        }
        if EdithCatalog.conduite, visualBlockedInDrive(key) {
            speakResponse("Mode conduite. Je reporte les tâches visuelles. Dis « Quitte le mode conduite ».")
            return true
        }
        if EdithTalk.shared.awaitingRecipient, key != "je confirme le message", !key.hasPrefix("annule") {
            let spoken = await resolveRecipient(original)
            if EdithTalk.shared.pendingRecipient != nil { EdithTalk.shared.awaitingRecipient = false }
            speakResponse(spoken)
            return true
        }
        if await handleLife(key, original: original) { return true }
        if await handleCatalog(key, original: original) { return true }
        if await handleTalk(key, original: original) { return true }
        if await handleMemory(key, original: original) { return true }
        if await handleInspectPlus(key, original: original) { return true }
        if await handleDaily(key, original: original) { return true }
        if await handleGuide(key, original: original) { return true }
        return false
    }

    private func handleGuide(_ key: String, original: String) async -> Bool {
        if !EdithTalk.shared.pendingPhones.isEmpty, key != "je confirme l appel" {
            if let chosen = choosePhone(key) {
                EdithTalk.shared.pendingCall = chosen
                EdithTalk.shared.pendingPhones = []
                speakResponse("Numéro retenu : \(chosen). Relis-le, puis dis « Je confirme l’appel ». Aucun appel n’est lancé tout seul.")
                return true
            }
        }
        if ["guide moi pour lire cet ecran", "guide moi pour lire", "cadre cet ecran", "aide moi a cadrer"].contains(key) {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue pour guider le cadrage."); return true }
            let quality = EdithQuality.assess(image)
            speakResponse(EdithQuality.framingAdvice(quality))
            return true
        }
        if ["prends la des que c est net", "prends la des que cest net", "capture quand c est net"].contains(key) {
            speakResponse("Je surveille la netteté. Reste stable.")
            guard let best = await sharpestFrame() else { speakResponse("Aucune vue nette. Je n’invente pas un texte invisible."); return true }
            let facts = await EdithQuality.facts(best)
            lastFacts = [facts]
            EdithDesk.shared.lastRead = facts.text
            speakResponse(facts.text.isEmpty ? "Vue retenue, mais aucun texte lisible." : "Vue nette retenue. " + String(facts.text.prefix(280)))
            return true
        }
        if ["lis les lignes qui apparaissent", "lis les nouvelles lignes"].contains(key) {
            startContinuousRead()
            return true
        }
        if key == "arrete la lecture continue" {
            cancelComplement()
            speakResponse("Lecture continue arrêtée.")
            return true
        }
        if ["trouve la date limite et le total ttc", "trouve la date limite", "trouve le total ttc"].contains(key)
            || key.hasPrefix("trouve la ") || key.hasPrefix("trouve le ") {
            speakResponse(EdithGuide.findFacts(original, pages: readingPages()))
            return true
        }
        if ["analyse cette capture d ecran", "analyse cette capture", "lis cette capture"].contains(key) {
            guard let jpeg = EdithShare.shared.jpeg else {
                speakResponse("Aucune capture partagée. Depuis Photos ou Fichiers, ouvre l’image avec Édith.")
                return true
            }
            let text = await EdithField.screenText(jpeg)
            EdithDesk.shared.lastRead = text
            speakResponse(text.isEmpty ? "Capture reçue, mais aucun texte lisible. Je n’ai pas photographié l’écran." : "Capture partagée. " + String(text.prefix(320)))
            return true
        }
        if ["lis cet avis dans sa langue", "lis dans sa langue"].contains(key) {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let (text, lang) = await EdithGuide.languageRead(image)
            guard !text.isEmpty else { speakResponse("Aucun texte lisible."); return true }
            if lang.hasPrefix("fr") {
                speakResponse("Langue détectée : français. " + String(text.prefix(280)))
            } else {
                let translated = await EdithTalk.translate(text, from: lang, to: "fr")
                speakResponse("Langue détectée : \(lang). \(translated)")
            }
            return true
        }
        if ["relis ma note et epelle les doutes", "relis ma note"].contains(key) {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            speakResponse(await EdithGuide.handwriting(image))
            return true
        }
        if ["prepare un appel au numero affiche", "lis le numero affiche"].contains(key) {
            guard let image = await currentOrShare() else { speakResponse("Aucune vue."); return true }
            let text = await EdithField.screenText(image)
            let numbers = EdithGuide.phones(in: text)
            if numbers.isEmpty { speakResponse("Aucun numéro lisible."); return true }
            if numbers.count > 1 {
                EdithTalk.shared.pendingCall = nil
                EdithTalk.shared.pendingPhones = numbers
                speakResponse("Plusieurs numéros : " + numbers.enumerated().map { "\($0.offset + 1), \($0.element)" }.joined(separator: " ; ") + ". Dis le premier, le deuxième, ou répète le numéro.")
                return true
            }
            EdithTalk.shared.pendingCall = numbers[0]
            speakResponse("Numéro lu : \(numbers[0]). Dis « Je confirme l’appel » pour ouvrir le composeur. Aucun appel n’est lancé tout seul.")
            return true
        }
        if key == "je confirme l appel", let number = EdithTalk.shared.pendingCall {
            EdithTalk.shared.pendingCall = nil
            let digits = number.filter { $0.isNumber || $0 == "+" }
            if let url = URL(string: "tel://\(digits)") {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                speakResponse("Composeur ouvert pour \(number). Vérifie avant d’appeler.")
            } else {
                speakResponse("Numéro inutilisable.")
            }
            return true
        }
        if key.contains("zoome sur") || key.contains("sur la meme photo") {
            guard let jpeg = lastFacts.last?.jpeg ?? reportImages.last ?? EdithShare.shared.jpeg else {
                speakResponse("Aucune photo déjà prise. Je ne reprends pas d’image sans ta demande.")
                return true
            }
            let needle = EdithGuide.zoomNeedle(in: original)
            guard let crop = EdithGuide.crop(jpeg, matching: needle) ?? (needle == "reference" ? EdithGuide.crop(jpeg, matching: "ref") : nil) else {
                speakResponse("« \(needle) » introuvable sur la photo déjà prise. Aucune nouvelle capture.")
                return true
            }
            let text = await EdithField.screenText(crop)
            speakResponse(text.isEmpty ? "Recadrage de la même photo, texte encore illisible." : "Lecture du recadrage original, sans nouvelle prise. " + String(text.prefix(240)))
            return true
        }
        if key.contains("identifie ce paquet") || key.contains("identifie cet emballage") || key.contains("identifie ce produit") {
            guard let image = await detailedFrame() else { speakResponse("Aucune vue du paquet."); return true }
            let codes = await EdithField.codesOnly(image)
            let front = await EdithField.screenText(image)
            guard let code = codes.first(where: { $0.filter(\.isNumber).count >= 8 }) else {
                speakResponse(front.isEmpty ? "Aucun code-barres ni face avant lisible. Je n’invente pas le produit." : "Face avant lue, mais aucun code-barres. " + String(front.prefix(160)))
                return true
            }
            let identified = await EdithField.identify(code)
            let check = identified.contains("Produit possible") ? " " + EdithField.crossCheck(product: identified, front: front) : ""
            speakResponse(identified + check)
            return true
        }
        if key.contains("cable") && key.contains("couleur") {
            guard let image = await detailedFrame() else { speakResponse("Aucune vue."); return true }
            speakResponse(EdithField.colorName(image) + " Si deux câbles se croisent, centre celui que tu vises.")
            return true
        }
        return false
    }

    private func handleMemory(_ key: String, original: String) async -> Bool {
        let memoryKeys = key.hasPrefix("retiens ce qui") || key.hasPrefix("ou ai je vu") || key.hasPrefix("apprends a reconnaitre")
            || key.hasPrefix("oublie ") || key.hasPrefix("est ce m") || key.hasPrefix("retrouve ma") || key.hasPrefix("retrouve la")
            || key.hasPrefix("retrouve le") || key.hasPrefix("cherche ")
        if memoryKeys, !EdithPlugins.shared.enabled("local.memory") {
            speakResponse("Le plugin mémoire visuelle est désactivé.")
            return true
        }
        if ["retiens ce qui est sur ce bureau", "inventaire visuel", "memorise cette vue"].contains(key) {
            guard let image = await detailedFrame() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            let objects = EdithMemory.inventoryObjects(labels: facts.labels, text: facts.text)
            let place = await placeHint()
            do {
                try EdithMemory.shared.rememberSighting(place: place, objects: objects, text: facts.text, jpeg: EdithDesk.jpeg(facts.jpeg, edge: 800))
                let listed = (objects + facts.text.components(separatedBy: .newlines)).filter { !$0.isEmpty }.prefix(3)
                speakResponse(listed.isEmpty
                    ? "Vue enregistrée, mais aucun objet nommé automatiquement. Photo et date conservées."
                    : "Inventaire local. " + listed.joined(separator: ", ") + ". Photo et date conservées sur l’iPhone.")
            } catch {
                speakResponse(EdithLife.prive ? "Mode privé. L’inventaire n’est pas conservé." : "Inventaire non enregistré. Vérifie le stockage.")
            }
            return true
        }
        if key.hasPrefix("retrouve la facture") || key.hasPrefix("retrouve le ") || key.hasPrefix("retrouve la ") {
            let query = EdithPhrase.payload(original: original, after: ["retrouve la ", "retrouve le ", "Retrouve la ", "Retrouve le "])
            speakResponse(EdithMemory.shared.findDocument(query.isEmpty ? original : query))
            return true
        }
        if key.hasPrefix("ou ai je vu") || key.hasPrefix("ou est mon") || key.hasPrefix("ou est ma") {
            let query = EdithPhrase.payload(original: original, after: ["où ai-je vu ", "ou ai je vu ", "où est mon ", "ou est mon ", "où est ma ", "ou est ma "])
            speakResponse(EdithMemory.shared.lastAppearance(query.isEmpty ? original : query))
            return true
        }
        if key.hasPrefix("apprends a reconnaitre") || key.hasPrefix("ajoute un angle") {
            let name = EdithPhrase.payload(original: original, after: ["apprends à reconnaître ", "apprends a reconnaitre ", "ajoute un angle de ", "ajoute un angle "])
            guard !name.isEmpty else { speakResponse("Nomme l’objet personnel."); return true }
            guard let image = await detailedFrame() else {
                speakResponse("Empreinte visuelle indisponible.")
                return true
            }
            let focused = EdithMemory.salientJPEG(image)
            guard let print = await EdithDesk.visualIndex(focused) else {
                speakResponse("Empreinte visuelle indisponible.")
                return true
            }
            do { speakResponse(try EdithMemory.shared.learn(name: name, jpeg: focused, print: print)) }
            catch { speakResponse("Objet non enregistré.") }
            return true
        }
        if key.contains("oublie les souvenirs") && (key.contains("semaine") || key.contains("jours") || key.contains("periode")) {
            let days = key.contains("semaine") ? 7 : (EdithLife.minutes(in: key) ?? 7)
            speakResponse(EdithMemory.shared.forgetOlderThan(days: days))
            return true
        }
        if key.hasPrefix("corrige le souvenir") || key.hasPrefix("corrige ce souvenir") {
            let text = EdithPhrase.payload(original: original, after: ["corrige le souvenir ", "corrige ce souvenir ", "Corrige le souvenir ", "Corrige ce souvenir "])
            speakResponse(EdithMemory.shared.correctLatest(text))
            return true
        }
        if key.hasPrefix("fusionne ") {
            let query = EdithPhrase.payload(original: original, after: ["fusionne ", "Fusionne "])
            speakResponse(EdithMemory.shared.mergeSimilar(query.isEmpty ? original : query))
            return true
        }
        if key.contains("exporte les souvenirs") || key.contains("exporte la memoire") {
            speakResponse(EdithMemory.shared.exportSpoken())
            return true
        }
        if key.hasPrefix("oublie ma ") || key.hasPrefix("oublie mon ") || key.hasPrefix("oublie l objet") {
            let name = EdithPhrase.payload(original: original, after: ["oublie ma ", "oublie mon ", "oublie l’objet ", "oublie l objet "])
            speakResponse(EdithMemory.shared.forget(name.isEmpty ? original : name))
            return true
        }
        if key.hasPrefix("est ce ma ") || key.hasPrefix("retrouve ma ") || key.hasPrefix("est ce mon ") {
            guard let image = await detailedFrame() else {
                speakResponse("Aucune vue comparable.")
                return true
            }
            let focused = EdithMemory.salientJPEG(image)
            guard let print = await EdithDesk.visualIndex(focused) else {
                speakResponse("Aucune vue comparable.")
                return true
            }
            speakResponse(EdithMemory.shared.recognize(print))
            return true
        }
        if key.hasPrefix("cherche ") && (key.contains("pendant que je tourne") || key.contains("carton") || key.contains("bleu")) {
            let query = EdithPhrase.payload(original: original, after: ["cherche "]).replacingOccurrences(of: "pendant que je tourne", with: "")
            startSweep(query.trimmingCharacters(in: .whitespaces))
            return true
        }
        if key == "arrete la recherche" {
            cancelComplement()
            speakResponse("Recherche arrêtée.")
            return true
        }
        if key.contains("rappelle moi cette photo") || key.hasPrefix("a dix huit heures") || key.contains("rappelle moi cette photo") {
            let image: Data?
            if let jpeg = lastFacts.last?.jpeg {
                image = jpeg
            } else {
                image = await detailedFrame()
            }
            guard let image else { speakResponse("Aucune photo à joindre."); return true }
            let hour = EdithGuide.hour(in: key) ?? Calendar.current.component(.hour, from: Date().addingTimeInterval(3600))
            var parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
            parts.hour = hour
            parts.minute = 0
            let date = Calendar.current.date(from: parts) ?? Date().addingTimeInterval(3600)
            do {
                let label = original.trimmingCharacters(in: .whitespacesAndNewlines)
                try EdithMemory.shared.saveReminder(text: label.isEmpty ? "Photo Édith" : label, jpeg: image, date: date)
                let content = UNMutableNotificationContent()
                content.title = "Édith"
                content.body = "Rappel photo. Ouvre Édith et dis « Montre la photo du rappel »."
                content.userInfo = ["edith.photoReminder": true]
                let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date), repeats: false)
                try await UNUserNotificationCenter.current().add(.init(identifier: "edith.photo.reminder.\(UUID().uuidString)", content: content, trigger: trigger))
                speakResponse("Rappel photo enregistré pour \(hour) heures. La photo reste sur l’iPhone. \(EdithMemory.shared.photoReminders.count) rappel(s) conservé(s).")
            } catch {
                speakResponse("Rappel photo impossible.")
            }
            return true
        }
        if ["liste les rappels photo", "quels rappels photo"].contains(key) {
            speakResponse(EdithMemory.shared.spokenReminders())
            return true
        }
        if ["montre la photo du rappel", "ouvre le rappel photo"].contains(key) {
            guard let reminder = EdithMemory.shared.reminder(matching: original) ?? EdithMemory.shared.photoReminder else { speakResponse("Aucun rappel photo conservé."); return true }
            lastFacts = [await EdithQuality.facts(reminder.jpeg)]
            speakResponse("Photo du rappel du \(reminder.date.formatted(date: .numeric, time: .shortened)). " + String((lastFacts.last?.text ?? "").prefix(160)))
            return true
        }
        if key == "active la veille visuelle" {
            UserDefaults.standard.set(true, forKey: "edith.watch")
            speakResponse(glassesManager.isStreaming ? "Veille visuelle active. Une image fixe reste silencieuse." : "Veille enregistrée. Lance la vidéo pour qu’elle observe.")
            return true
        }
        if key == "arrete la veille visuelle" {
            UserDefaults.standard.set(false, forKey: "edith.watch")
            UserDefaults.standard.set(false, forKey: "edith.watch.novelties")
            watchStartScene = nil
            speakResponse("Veille visuelle arrêtée.")
            return true
        }
        if (key.hasPrefix("quand ") || key.hasPrefix("dis moi quand") || key.hasPrefix("previens moi si"))
            && (key.contains("previens") || key.contains("voyant") || key.contains("message") || key.contains("vert") || key.contains("orange") || key.contains("rouge")) {
            startConditionWatch(original)
            return true
        }
        if key == "arrete la surveillance" {
            cancelComplement()
            speakResponse("Surveillance arrêtée.")
            return true
        }
        if key == "signale uniquement les nouveautes" {
            UserDefaults.standard.set(true, forKey: "edith.watch")
            UserDefaults.standard.set(true, forKey: "edith.watch.novelties")
            if let frame = await detailedFrame(), let image = UIImage(data: frame) {
                watchStartScene = Self.grayThumbnail(image)
            }
            watchReturned = false
            speakResponse("Je ne signalerai que les nouveautés. Au retour, je ne récite pas la pièce. Dis « Arrête la veille visuelle » pour quitter.")
            return true
        }
        if key.contains("mode observateur") {
            UserDefaults.standard.set(true, forKey: "edith.watch")
            speakResponse("Mode observateur. Je parle seulement en cas de changement. Dis « Arrête la veille visuelle » pour quitter.")
            return true
        }
        if key.contains("dont on parlait") || key.hasPrefix("retrouve ce dont") {
            speakResponse(journalLookup(original))
            return true
        }
        if key.contains("cette phrase etait de moi") {
            speakResponse(meetingNotes.markLastMine() + " Aucune personne n’est identifiée automatiquement.")
            return true
        }
        if key.contains("qu ai je promis") || key.contains("j avais promis") || key.contains("avais promis") {
            speakResponse(promisesSpoken())
            return true
        }
        return false
    }

    private func handleTalk(_ key: String, original: String) async -> Bool {
        if (key.contains("traduis") || key.contains("interprete") || key.contains("acronyme") || key.contains("suggere une reponse")),
           !EdithPlugins.shared.enabled("local.translate") && key.contains("traduis") {
            speakResponse("Le plugin traduction est désactivé.")
            return true
        }
        if let started = EdithTalk.shared.startPair(original) {
            speakResponse(started)
            return true
        }
        if ["arrete l interprete", "arrete la traduction"].contains(key) {
            speakResponse(EdithTalk.shared.stop())
            return true
        }
        if ["traduis seulement ce qu il dit", "traduis ce qu il dit"].contains(key) {
            EdithTalk.shared.interpreting = true
            EdithTalk.shared.incomingOnly = true
            startIncomingTranslation(captionsOnly: false)
            let glasses = (try? AudioSessionManager.shared.configureForGlasses()) == true && AudioSessionManager.shared.isBluetoothHFPActive
            speakResponse(glasses
                ? "Je traduirai seulement ce qu’il dit, vers les lunettes. Dis « Arrête l’interprète » pour quitter."
                : "Les lunettes ne sont pas la sortie audio. La traduction restera en sous-titres, sans haut-parleur de l’iPhone. Dis « Arrête l’interprète » pour quitter.")
            return true
        }
        if key == "affiche en francais ce qu il dit" {
            EdithTalk.shared.incomingOnly = true
            startIncomingTranslation(captionsOnly: true)
            speakResponse("Sous-titres : original et traduction s’affichent sur l’iPhone.")
            return true
        }
        if key.contains("prepare moi pour la reunion") || key.contains("prepare moi pour") || key.contains("prochaine rencontre") || key.contains("prepare ma prochaine") {
            speakResponse(await meetingPrep(original))
            return true
        }
        if key == "explique le dernier acronyme" || key == "explique cet acronyme" || key.hasPrefix("explique l acronyme") {
            let source = meetingNotes.lastHeard.isEmpty ? (MeetingStore.shared.meetings.first?.segments.last?.text ?? EdithDesk.shared.lastRead) : meetingNotes.lastHeard
            speakResponse(EdithTalk.shared.explainAcronym(in: source))
            return true
        }
        if key.contains("suggere une reponse") {
            let objection = meetingNotes.lastHeard.isEmpty ? original : meetingNotes.lastHeard
            speakResponse(EdithTalk.shared.suggestedReply(objection: objection, dossier: EdithDesk.shared.lastRead))
            return true
        }
        if key == "transforme les decisions en taches" {
            let lines = decisions()
            EdithTalk.shared.pendingDecision = lines
            speakResponse(lines.isEmpty ? "Aucune décision explicite trouvée." : "Tâches proposées : " + lines.joined(separator: " ; ") + ". Dis « Je confirme les tâches » pour les créer une seule fois.")
            return true
        }
        if key == "je confirme les taches" {
            let lines = EdithTalk.shared.pendingDecision
            guard !lines.isEmpty else { speakResponse("Aucune tâche en attente."); return true }
            let store = EKEventStore()
            let existing = await reminders(in: store)
            var created = 0
            var skipped = 0
            for line in lines {
                if existing.contains(where: { EdithDesk.normalize($0) == EdithDesk.normalize(line) }) {
                    skipped += 1
                    continue
                }
                let result = (try? await ReminderTool().execute(args: ["title": line])) ?? ""
                if result.lowercased().contains("added") || result.lowercased().contains("ajout") { created += 1 }
            }
            let after = await reminders(in: store)
            let verified = lines.filter { line in after.contains(where: { EdithDesk.normalize($0).contains(EdithDesk.normalize(line)) }) }.count
            EdithTalk.shared.pendingDecision = []
            speakResponse("Créées : \(created). Déjà présentes : \(skipped). Relues dans Rappels : \(verified). Aucun doublon volontaire.")
            return true
        }
        if ["souffle moi le prochain point", "souffle le prochain point"].contains(key) {
            let steps = EdithDesk.shared.steps
            guard !steps.isEmpty else { speakResponse("Prépare d’abord une liste de points."); return true }
            let index = min(EdithTalk.shared.telepromptIndex, steps.count - 1)
            speakResponse("Point \(index + 1) sur \(steps.count). \(steps[index])")
            EdithTalk.shared.telepromptIndex = min(steps.count - 1, index + 1)
            return true
        }
        if ["passe en mode sans reseau", "mode sans reseau"].contains(key) {
            EdithPrivacy.offline = true
            speakResponse(EdithPrivacy.status())
            return true
        }
        if key == "quitte le mode sans reseau" {
            EdithPrivacy.offline = false
            speakResponse(EdithPrivacy.status())
            return true
        }
        if key == "etat du mode sans reseau" {
            speakResponse(EdithPrivacy.status())
            return true
        }
        return false
    }

    private func handleInspectPlus(_ key: String, original: String) async -> Bool {
        if key.contains("guide moi avec le manuel") {
            let cursor = EdithDesk.shared.cursor
            let pages = EdithScan.shared.pages
            if EdithDesk.shared.steps.isEmpty, pages.isEmpty {
                speakResponse("Aucune liste ni page de manuel. Prépare la liste dans Terrain ou scanne le manuel. Je n’invente pas l’étape.")
                return true
            }
            let step = EdithDesk.shared.steps.isEmpty ? "Page \(min(cursor, max(pages.count - 1, 0)) + 1)" : EdithDesk.shared.currentStep
            let page = pages.indices.contains(cursor) ? pages[cursor] : (pages.first ?? EdithDesk.shared.lastRead)
            speakResponse(step + (page.isEmpty ? " Aucune page de manuel associée." : " Page liée : " + String(page.prefix(180))) + " La reprise utilise l’étape enregistrée.")
            return true
        }
        if key.contains("voyant est orange") || key == "adapte la suite" || key == "je confirme la branche" {
            if key == "je confirme la branche" {
                speakResponse(EdithInspect.shared.confirmBranch())
            } else {
                speakResponse(EdithInspect.shared.branch(from: EdithDesk.shared.lastRead + " " + original, steps: EdithDesk.shared.steps))
            }
            return true
        }
        if ["quelle photo manque pour finir", "quelle photo manque"].contains(key) {
            speakResponse(EdithInspect.shared.spokenMissing())
            return true
        }
        if key.hasPrefix("ajoute la vue ") {
            guard let image = await detailedFrame() else { speakResponse("Aucune vue."); return true }
            speakResponse(EdithInspect.shared.assign(original, jpeg: image))
            return true
        }
        if (key == "termine l inspection" || key == "inspection complete"), EdithInspect.shared.evidenceMode {
            if !EdithInspect.shared.completeAllowed() {
                speakResponse(EdithInspect.shared.spokenMissing() + " Je ne déclare pas l’inspection complète.")
                return true
            }
        }
        if key.contains("compare") && (key.contains("hier") || key.contains("celui d hier") || key.contains("a celui d hier") || key.contains("le a celui")) {
            let selectedText = EdithLife.shared.regions.indices.contains(EdithLife.shared.selected) ? EdithLife.shared.regions[EdithLife.shared.selected].text : ""
            let current = EdithLife.shared.kept?.text ?? (selectedText.isEmpty ? EdithDesk.shared.lastRead : selectedText)
            speakResponse(EdithLife.shared.compareYesterday(current: current))
            return true
        }
        if key.contains("compare cette baie") || (key.hasPrefix("compare avec ") && EdithGuide.weekday(in: key) != nil) {
            let day = EdithGuide.weekday(in: key) ?? 2
            let previous = EdithMemory.shared.sightings.first { Calendar.current.component(.weekday, from: $0.date) == day }
            let current = EdithDesk.shared.lastRead
            speakResponse(EdithInspect.shared.comparative(current: current, previous: previous?.text ?? EdithDesk.shared.reference, currentDate: Date(), previousDate: previous?.date))
            return true
        }
        if key.hasPrefix("ajoute ") && key.contains("liste de courses") == false && ["plaque", "ensemble", "detail", "reference"].contains(where: { key.contains($0) }) {
            guard let image = await detailedFrame() else { speakResponse("Aucune vue."); return true }
            speakResponse(EdithInspect.shared.assign(original, jpeg: image))
            return true
        }
        return false
    }

    private func handleLife(_ key: String, original: String) async -> Bool {
        if ["passe en mode concentration", "mode concentration"].contains(key) {
            EdithLife.concentration = true
            speakResponse("Mode concentration. Moins de suggestions. Même identité.")
            return true
        }
        if ["quitte le mode concentration", "arrete le mode concentration"].contains(key) {
            EdithLife.concentration = false
            speakResponse("Mode concentration quitté.")
            return true
        }
        if ["passe en mode exploration", "mode exploration"].contains(key) {
            EdithLife.exploration = true
            speakResponse("Mode exploration. Je peux proposer une aide visuelle si tu le demandes.")
            return true
        }
        if ["quitte le mode exploration"].contains(key) {
            EdithLife.exploration = false
            speakResponse("Mode exploration quitté.")
            return true
        }
        if ["passe en mode discret", "mode discret"].contains(key) {
            EdithLife.discret = true
            speakResponse("Mode discret. Les réponses sont plus courtes. Dis « Détaille » pour le texte complet.")
            return true
        }
        if ["quitte le mode discret", "arrete le mode discret"].contains(key) {
            EdithLife.discret = false
            speakResponse("Mode discret quitté.")
            return true
        }
        if ["desormais reponds moi brievement", "reponds moi brievement"].contains(key) {
            EdithLife.brief = true
            speakResponse("Réponses brèves enregistrées. Dis « Désormais réponds-moi normalement » pour revenir.")
            return true
        }
        if ["desormais reponds moi normalement", "reponds moi normalement"].contains(key) {
            EdithLife.brief = false
            speakResponse("Longueur de réponse rétablie.")
            return true
        }
        if ["passe en mode prive", "mode prive"].contains(key) {
            EdithLife.prive = true
            speakResponse("Mode privé. Les souvenirs facultatifs et l’historique de session ne sont plus écrits.")
            return true
        }
        if ["quitte le mode prive", "arrete le mode prive"].contains(key) {
            EdithLife.prive = false
            speakResponse("Mode privé quitté.")
            return true
        }
        if ["oublie cette conversation", "oublie la conversation"].contains(key) {
            ConversationContext.shared.clear()
            EdithLife.shared.resetScene()
            speakResponse("Conversation en cours oubliée. Les archives déjà enregistrées restent, sauf si tu les effaces à part.")
            return true
        }
        if ["regarde moi ca", "regarde moi ca tu en penses quoi", "tu en penses quoi"].contains(key) || key.hasPrefix("regarde moi") {
            guard let image = await detailedFrame() else { speakResponse("Aucune vue."); return true }
            EdithLife.shared.sourceJPEG = image
            EdithLife.shared.regions = await EdithLife.split(image)
            EdithLife.shared.selected = 0
            EdithLife.shared.usedHalfFallback = EdithLife.shared.regions.contains(where: \.fallback)
            let warn = EdithLife.shared.usedHalfFallback ? " Je n’ai pas isolé deux objets. Les zones gauche et droite sont un découpage, pas une identification. Reprends une photo seulement si tu veux un autre angle." : " Même photo conservée pour la suite."
            speakResponse("Vue locale. " + EdithLife.shared.localOpinion() + " " + EdithLife.shared.spokenRegions() + warn + " Dis « Celui de droite » ou « Le deuxième ».")
            return true
        }
        if ["celui de droite", "celui de gauche", "le deuxieme", "le premier", "et celui de droite", "et celui de gauche", "refais avec l autre", "l autre"].contains(key) {
            if EdithLife.shared.regions.isEmpty { return false }
            guard let region = EdithLife.shared.select(key) else {
                if key.contains("autre") {
                    speakResponse("Il faut exactement deux régions pour « l’autre ». " + EdithLife.shared.spokenRegions())
                } else {
                    speakResponse("Plusieurs régions de ce côté. Dis « Le premier » ou « Le deuxième ». " + EdithLife.shared.spokenRegions())
                }
                return true
            }
            let detail = region.text.isEmpty ? region.labels : String(region.text.prefix(160))
            let crop = region.fallback ? " C’est un découpage de la même photo, pas un objet isolé." : " Même photo, pas de nouvelle prise."
            speakResponse("Région \(region.index), \(region.side). \(detail.isEmpty ? "Aucun nom certain." : detail).\(crop)")
            return true
        }
        if key.contains("garde seulement") {
            guard !EdithLife.shared.regions.isEmpty else { speakResponse("Aucune région extraite. Dis « Regarde-moi ça »."); return true }
            if EdithLife.shared.select(key) == nil {
                speakResponse("Plusieurs régions possibles. Précise le premier ou le deuxième. " + EdithLife.shared.spokenRegions())
                return true
            }
            speakResponse(EdithLife.shared.keepSelected())
            return true
        }
        if ["ou l as tu vu", "ou l as tu vue"].contains(key) {
            let query = EdithLife.shared.keptQuery()
            speakResponse(query.isEmpty ? "Aucune région gardée, ou aucune preuve nominative. Je n’invente pas où elle a été vue." : EdithMemory.shared.lastAppearance(query))
            return true
        }
        if ["dis moi ou mene ce qr", "ou mene ce qr"].contains(key) {
            guard let image = await detailedFrame() else { speakResponse("Aucune vue."); return true }
            let codes = await EdithField.codesOnly(image)
            speakResponse(codes.isEmpty ? "Aucun QR lisible. Aucune adresse n’a été ouverte." : codes.map(EdithField.describeCode).joined(separator: " "))
            return true
        }
        if ["quel billet est ce", "quel billet est-ce"].contains(key) {
            guard let image = await detailedFrame() else { speakResponse("Aucune vue."); return true }
            speakResponse(EdithLife.banknote(await EdithField.screenText(image)))
            return true
        }
        if key.contains("dans le frigo") || key.contains("que preparer") || key.contains("propose un diner") {
            if let count = EdithLife.peopleCount(in: key) { EdithLife.shared.servings = count }
            guard let image = await detailedFrame() else { speakResponse("Aucune vue."); return true }
            let facts = await EdithQuality.facts(image)
            let ingredients = EdithLife.ingredients(from: facts.text, labels: facts.labels)
            let dinner = EdithLife.shared.dinnerSuggestion(ingredients: ingredients)
            let recipe = EdithLife.shared.dinnerRecipeText(ingredients: ingredients)
            if recipe.isEmpty {
                EdithCatalog.shared.kitchenSteps = []
                EdithCatalog.shared.persistKitchen()
            } else {
                EdithCatalog.shared.adoptKitchen(from: recipe)
            }
            var spoken = dinner
            if EdithLife.initiative >= 40 && EdithCatalog.shared.canSuggest() {
                spoken += " Je peux lancer un minuteur si tu veux."
                EdithCatalog.shared.noteSuggestion("dîner proposé, minuteur facultatif")
            }
            speakResponse(spoken)
            return true
        }
        if key.contains("sans four") {
            EdithLife.shared.noOven = true
            speakResponse("Contrainte notée : sans four. Redis la demande de dîner.")
            return true
        }
        if (key.contains("passe de") && key.contains("personnes")) || key.contains("pour cinq personnes") || (key.contains("pour trois") && key.contains("personne")) {
            if let count = EdithLife.peopleCount(in: key) { EdithLife.shared.servings = count }
            speakResponse(EdithLife.shared.dinnerSuggestion(ingredients: EdithLife.shared.lastIngredients))
            return true
        }
        if key.hasPrefix("je n ai pas") {
            let name = EdithPhrase.payload(original: original, after: ["je n’ai pas ", "je n ai pas ", "Je n’ai pas "])
            speakResponse(EdithLife.shared.dropIngredient(name.isEmpty ? original : name))
            return true
        }
        if key.contains("par quoi remplacer") {
            let name = EdithPhrase.payload(original: original, after: ["par quoi remplacer ", "Par quoi remplacer "])
            speakResponse(EdithLife.shared.substitute(name.isEmpty ? original : name))
            return true
        }
        if key.contains("convertis") {
            speakResponse(EdithLife.shared.convert(original))
            return true
        }
        if key.contains("ajoute le reste") {
            let rest = EdithLife.shared.lastIngredients
            guard !rest.isEmpty else { speakResponse("Aucun reste d’ingrédients. Je n’invente pas la liste."); return true }
            EdithTalk.shared.pendingMessage = rest.joined(separator: ", ")
            speakResponse("Proposition : ajouter « \(rest.joined(separator: ", ")) ». Dis « Je confirme l’ajout ».")
            return true
        }
        if ["guide moi a mon rythme", "repete l etape", "repete l'etape"].contains(key) {
            guard let spoken = EdithCatalog.shared.spokenKitchenStep() else { return false }
            speakResponse(spoken)
            EdithCatalog.shared.persistKitchen()
            return true
        }
        if key.contains("passe au point suivant") && !EdithCatalog.shared.kitchenSteps.isEmpty {
            EdithCatalog.shared.kitchenIndex = min(EdithCatalog.shared.kitchenIndex + 1, EdithCatalog.shared.kitchenSteps.count - 1)
            EdithCatalog.shared.persistKitchen()
            let steps = EdithCatalog.shared.kitchenSteps
            speakResponse("Étape \(EdithCatalog.shared.kitchenIndex + 1) sur \(steps.count). \(steps[EdithCatalog.shared.kitchenIndex])")
            return true
        }
        if key.contains("meilleurs moments") {
            let count = EdithLife.photoCount(in: key) ?? 5
            if EdithLife.shared.albumFrames.isEmpty {
                speakResponse("Aucun instant de session à classer. Dis « Immortalise » avec une durée, puis « Garde les meilleurs moments ». Je ne prends pas tes souvenirs à la place.")
                return true
            }
            speakResponse(EdithLife.shared.proposeAlbum(count: count, source: "session"))
            return true
        }
        if (key.contains("minutes") && key.contains("moments")) || key.contains("immortalise") {
            guard let minutes = EdithLife.minutes(in: key) else {
                speakResponse("Combien de minutes ? Dis par exemple sept minutes ou quinze minutes.")
                return true
            }
            EdithLife.shared.startAlbum(minutes: minutes)
            if let first = await detailedFrame() {
                EdithLife.shared.noteAlbumFrame(first)
                startAlbumCapture()
                speakResponse("Session album de \(minutes) minutes. Capteur visuel des lunettes actif. Informe les personnes présentes. Rien n’est publié. Dis « Pause », « Reprends », « Termine » ou « Termine et propose un album ».")
            } else {
                speakResponse("Session de \(minutes) minutes ouverte, mais la capture périodique n’est pas disponible. Dis « Utilise les souvenirs » ou « Utilise les photos autorisées ». Je ne simule pas les instants manquants. Informe les personnes présentes.")
            }
            return true
        }
        if ["termine", "termine l album", "arrete l album"].contains(key), EdithLife.shared.albumActive || !EdithLife.shared.albumFrames.isEmpty {
            EdithLife.shared.stopAlbum(clearFrames: false)
            speakResponse("Capture album arrêtée. \(EdithLife.shared.albumFrames.count) instant(s) conservé(s) en session. Dis « Propose un album ».")
            return true
        }
        if key.contains("utilise les souvenirs") {
            let count = EdithLife.photoCount(in: key) ?? 5
            speakResponse(EdithLife.shared.proposeAlbum(count: count, source: "souvenirs"))
            return true
        }
        if key.contains("utilise les photos autorisees") {
            let photos = await EdithLife.recentPhotos()
            EdithLife.shared.borrowedPhotos = photos
            let count = EdithLife.photoCount(in: key) ?? 5
            speakResponse(photos.isEmpty ? "Photos non autorisées ou absentes. Aucune source n’est inventée." : EdithLife.shared.proposeAlbum(count: count, source: "photos"))
            return true
        }
        if key == "pause", EdithLife.shared.albumActive {
            EdithLife.shared.albumPaused = true
            let left = EdithLife.shared.albumUntil.map { max(0, Int($0.timeIntervalSinceNow / 60)) } ?? 0
            speakResponse("Album en pause. Il reste environ \(left) minute(s). Capteur visuel suspendu.")
            return true
        }
        if key == "reprends", EdithLife.shared.albumActive {
            EdithLife.shared.albumPaused = false
            speakResponse("Album repris. Capteur visuel de nouveau actif. Rien n’est publié.")
            return true
        }
        if key.contains("propose un album") || key.contains("termine et propose") {
            EdithLife.shared.stopAlbum(clearFrames: false)
            let count = EdithLife.photoCount(in: key) ?? 5
            speakResponse(EdithLife.shared.proposeAlbum(count: count, source: "session"))
            return true
        }
        if key.contains("retire la") && key.contains("film") {
            if let index = EdithLife.dropIndex(in: key) {
                speakResponse(EdithLife.shared.dropAlbumItem(index))
            }
            return await makeFilmFromPending()
        }
        if (key.contains("retire la") || key.contains("retire le")), !key.contains("derniere"), !EdithLife.shared.pendingAlbum.isEmpty {
            guard let index = EdithLife.dropIndex(in: key) else {
                speakResponse("Précise la photo à retirer, par exemple la première ou la neuvième.")
                return true
            }
            speakResponse(EdithLife.shared.dropAlbumItem(index))
            return true
        }
        if key == "garde cet album" {
            speakResponse(EdithLife.shared.keepAlbum())
            return true
        }
        if key.contains("fais un petit film") || key == "fais un petit film" {
            return await makeFilmFromPending()
        }
        if key.contains("minutes") && (key.contains("balade") || key.contains("surprends") || key.contains("organise")) || key.contains("surprends moi") || key.contains("organise une balade") {
            guard let minutes = EdithLife.minutes(in: key) else {
                speakResponse("Combien de minutes, quel budget et quelle contrainte ? Dis par exemple 40 minutes. Je n’invente ni horaire ni réservation.")
                return true
            }
            var spoken = await EdithLife.shared.walkIdeas(minutes: minutes, query: EdithLife.walkQuery(in: key))
            if key.contains("gratuit") {
                spoken += " Tarif non vérifié. Je n’annonce pas la gratuité sans source."
            }
            speakResponse(spoken)
            return true
        }
        if key.contains("retiens ce restaurant") {
            let named = EdithPhrase.payload(original: original, after: ["retiens ce restaurant ", "Retiens ce restaurant "])
                .replacingOccurrences(of: "pour samedi", with: "")
                .replacingOccurrences(of: "pour dimanche", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let day = key.contains("samedi") ? "samedi" : (key.contains("dimanche") ? "dimanche" : "")
            speakResponse(EdithLife.shared.rememberPlace(named, day: day))
            return true
        }
        if key.contains("raconte moi ce batiment") || key.contains("raconte ce batiment") {
            if EdithLife.shared.walkLessOften, Date().timeIntervalSince(EdithLife.shared.lastWalkNarration) < 90 {
                speakResponse("Narration déjà récente. Dis « Raconte-moi ce bâtiment » si tu veux quand même l’entendre.")
                return true
            }
            EdithLife.shared.lastWalkNarration = Date()
            speakResponse(await EdithLife.shared.describeBuilding(image: await detailedFrame()))
            return true
        }
        if ["moins souvent"].contains(key) {
            EdithLife.shared.walkLessOften = true
            speakResponse("Narration moins fréquente. Dis-moi quand tu veux que je raconte.")
            return true
        }
        if ["arrete la balade", "stop la balade"].contains(key) || (key == "stop" && EdithLife.shared.walkActive) {
            EdithLife.shared.walkActive = false
            speakResponse("Balade arrêtée. Aucun guidage dangereux n’est poursuivi.")
            return true
        }
        if ["relis les points urgents"].contains(key) {
            let lines = rapportEdith.components(separatedBy: .newlines).filter {
                let folded = EdithDesk.normalize($0)
                return folded.contains("urgent") || folded.contains("erreur") || folded.contains("attention")
            }
            speakResponse(lines.isEmpty ? "Aucun point urgent explicite dans le rapport." : lines.prefix(4).joined(separator: " "))
            return true
        }
        if ["retire la derniere photo"].contains(key) {
            guard !lastFacts.isEmpty else { speakResponse("Aucune photo de rapport à retirer."); return true }
            lastFacts.removeLast()
            if !reportImages.isEmpty { reportImages.removeLast() }
            speakResponse("Dernière photo du rapport retirée. Il reste \(lastFacts.count) vue(s).")
            return true
        }
        if ["classe le rapport", "classe ce rapport"].contains(key) {
            guard !rapportEdith.isEmpty else { speakResponse("Aucun rapport à classer."); return true }
            if EdithLife.prive { speakResponse("Mode privé. Le rapport n’est pas classé."); return true }
            do {
                try EdithDesk.shared.remember(String(rapportEdith.prefix(400)))
                speakResponse("Rapport classé localement. Aucun envoi.")
            } catch {
                speakResponse("Classement impossible.")
            }
            return true
        }
        return false
    }

    func startAlbumCapture() {
        let task = Task { [weak self] in
            while let self, !Task.isCancelled, EdithLife.shared.albumActive {
                if let until = EdithLife.shared.albumUntil, Date() > until {
                    EdithLife.shared.stopAlbum(clearFrames: false)
                    self.speakResponse("La durée de session est écoulée. Dis « Propose un album ».")
                    return
                }
                if !EdithLife.shared.albumPaused {
                    if let frame = await self.detailedFrame() {
                        EdithLife.shared.noteAlbumFrame(frame)
                    } else {
                        EdithLife.shared.albumMisses += 1
                        if EdithLife.shared.albumMisses >= 3 {
                            EdithLife.shared.stopAlbum(clearFrames: false)
                            self.speakResponse("Capture album arrêtée : plus de vue autorisée. Les instants déjà pris restent en session.")
                            return
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
        complementTasks.append(task)
    }

    private func handleDaily(_ key: String, original: String) async -> Bool {
        if key.hasPrefix("lance ") && (key.contains("minute") || key.contains("minuteur")) {
            let parsed = EdithLife.parseTimers(in: key)
            guard !parsed.isEmpty else {
                speakResponse("Précise la durée en minutes.")
                return true
            }
            EdithTalk.shared.pendingTimers.append(contentsOf: parsed)
            let spoken = parsed.map { "\($0.1) \($0.0) min" }.joined(separator: " et ")
            speakResponse("Proposition : \(spoken). Dis « Je confirme le minuteur ». Deux minuteurs nommés peuvent coexister. Rien n’est créé avant confirmation.")
            return true
        }
        if key == "je confirme le minuteur" {
            let pending = EdithTalk.shared.pendingTimers
            guard !pending.isEmpty else {
                speakResponse("Aucun minuteur en attente.")
                return true
            }
            EdithTalk.shared.pendingTimers = []
            var created: [String] = []
            var failed: [String] = []
            for item in pending {
                let result = (try? await TimerTool().execute(args: ["seconds": item.0 * 60, "label": item.1])) ?? ""
                if result.lowercased().contains("timer set") || result.lowercased().contains("noted") {
                    created.append("\(item.1) \(item.0) min")
                } else {
                    failed.append(item.1)
                }
            }
            if created.isEmpty {
                speakResponse("Aucun minuteur créé. Vérifie les notifications.")
            } else if failed.isEmpty {
                speakResponse("Minuteurs créés : \(created.joined(separator: ", ")). Notifications locales seulement. Ils restent dans les limites d’iOS après verrouillage.")
            } else {
                speakResponse("Créés : \(created.joined(separator: ", ")). Non créés : \(failed.joined(separator: ", ")).")
            }
            return true
        }
        if key.hasPrefix("ajoute ") && key.contains("courses") {
            let item = EdithPhrase.payload(original: original, after: ["ajoute ", "Ajoute "]).replacingOccurrences(of: "à ma liste de courses", with: "").replacingOccurrences(of: "a ma liste de courses", with: "")
            speakResponse("Proposition : ajouter « \(item.trimmingCharacters(in: .whitespaces)) ». Dis « Je confirme l’ajout ».")
            EdithTalk.shared.pendingMessage = item.trimmingCharacters(in: .whitespaces)
            return true
        }
        if key == "je confirme l ajout", let item = EdithTalk.shared.pendingMessage, !item.isEmpty {
            EdithTalk.shared.pendingMessage = nil
            let store = EKEventStore()
            let granted = (try? await store.requestFullAccessToReminders()) ?? false
            guard granted else { speakResponse("Accès Rappels refusé."); return true }
            let existing = await reminders(in: store)
            if existing.contains(where: { EdithDesk.normalize($0) == EdithDesk.normalize(item) }) {
                speakResponse("« \(item) » est déjà dans la liste. Aucun doublon.")
                return true
            }
            let reminder = EKReminder(eventStore: store)
            reminder.title = item
            reminder.calendar = store.defaultCalendarForNewReminders()
            do {
                try store.save(reminder, commit: true)
                let after = await reminders(in: store)
                speakResponse(after.contains(where: { EdithDesk.normalize($0).contains(EdithDesk.normalize(item)) })
                    ? "Ajout vérifié dans Rappels : \(item)."
                    : "Enregistrement demandé, mais la liste ne montre pas encore l’article.")
            } catch {
                speakResponse("Ajout impossible.")
            }
            return true
        }
        if key.contains("prepare un message") {
            let text = EdithGuide.messageDraft(from: original)
            guard !text.isEmpty else {
                speakResponse("Dis le contenu du message. Je n’invente pas le texte.")
                return true
            }
            EdithTalk.shared.pendingMessage = text
            EdithTalk.shared.pendingRecipient = nil
            EdithTalk.shared.awaitingRecipient = true
            speakResponse("Message préparé d’après ta demande : « \(text) ». Dis le destinataire, puis « Je confirme le message ». Rien n’est envoyé.")
            return true
        }
        if key == "je confirme le message" {
            guard let body = EdithTalk.shared.pendingMessage, !body.isEmpty else {
                speakResponse("Aucun message préparé.")
                return true
            }
            guard let recipient = EdithTalk.shared.pendingRecipient, !recipient.isEmpty else {
                speakResponse("Nomme d’abord le destinataire. Rien n’est envoyé.")
                return true
            }
            let parts = recipient.split(separator: "|", maxSplits: 1).map(String.init)
            let digits = (parts.count == 2 ? parts[1] : "").filter { $0.isNumber || $0 == "+" }
            let encoded = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? body
            if !digits.isEmpty, let url = URL(string: "sms:\(digits)&body=\(encoded)") {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                speakResponse("Messages ouvert pour \(parts[0]). Relis avant d’envoyer. Je n’annonce pas un envoi.")
            } else {
                speakResponse("Destinataire \(recipient) sans numéro utilisable. Ouvre Messages toi-même. Je n’annonce pas un envoi.")
            }
            EdithTalk.shared.pendingMessage = nil
            EdithTalk.shared.pendingRecipient = nil
            EdithTalk.shared.awaitingRecipient = false
            return true
        }
        if ["mets en pause", "mets en pause puis reprends"].contains(key) {
            let player = MPMusicPlayerController.systemMusicPlayer
            player.pause()
            let paused = player.playbackState == .paused
            if key.contains("reprends") {
                player.play()
                let resumed = player.playbackState == .playing
                speakResponse((paused ? "Lecteur système en pause. " : "Pause non confirmée. ") + (resumed ? "Reprise confirmée." : "Reprise demandée, état non confirmé."))
            } else {
                speakResponse(paused ? "Lecteur système en pause." : "Pause demandée. Le lecteur réellement disponible n’a pas confirmé l’état.")
            }
            return true
        }
        if key == "reprends la lecture media" {
            MPMusicPlayerController.systemMusicPlayer.play()
            speakResponse("Reprise demandée au lecteur système.")
            return true
        }
        if key.contains("guide moi a pied") || key.contains("guide moi vers mon rendez") || key.contains("guide moi vers le rendez") {
            speakResponse(routePrep())
            return true
        }
        if key == "je confirme l itineraire" {
            openRoute()
            return true
        }
        if key.contains("photos de mon intervention") || key.contains("montre les photos") {
            let day = EdithGuide.weekday(in: key)
            let photos = EdithMemory.shared.sightings.filter { sighting in
                guard sighting.jpeg != nil else { return false }
                if let day { return Calendar.current.component(.weekday, from: sighting.date) == day }
                return true
            }.sorted { $0.date > $1.date }
            if photos.isEmpty {
                speakResponse("Aucune photo d’intervention conservée pour cette demande. Seules les captures Édith autorisées sont indexées.")
            } else {
                let latest = photos[0]
                speakResponse("\(photos.count) vue locale. Dernière : \(latest.date.formatted(date: .numeric, time: .shortened)), \(latest.place.isEmpty ? "lieu non noté" : latest.place).")
            }
            return true
        }
        if key.contains("importe les videos") || key.contains("importe les photos de mes lunettes") {
            speakResponse("Le SDK ne donne pas la galerie des lunettes. Importe via Photos. Meta AI n’est pas désappairé.")
            return true
        }
        if key.contains("associe le bouton") {
            UserDefaults.standard.set(true, forKey: "edith.gestures")
            speakResponse("Gestes activés. Le bouton peut répéter si le tactile est disponible. Aucune action sensible n’y est liée. Restaure le réglage dans Plugins.")
            return true
        }
        if key.contains("aide moi a entendre") || key.contains("conversation focus") {
            speakResponse("Le traitement directionnel Meta n’est pas exposé à Édith. Je n’affirme pas améliorer l’écoute de la personne en face.")
            return true
        }
        if key.contains("comment joindre") && key.contains("benevole") {
            speakResponse("Be My Eyes dépend de l’éligibilité et de l’app native. Édith n’appelle pas un bénévole comme support informatique.")
            return true
        }
        if key.contains("lance le chrono") || key.contains("demarre le chrono") || key.contains("lance le chronometre") {
            speakResponse(EdithPace.shared.startChrono())
            return true
        }
        if key.contains("temps intermediaire") {
            speakResponse(EdithPace.shared.lap())
            return true
        }
        if key.contains("arrete le chrono") || key.contains("arrete le chronometre") {
            speakResponse(EdithPace.shared.stopChrono())
            return true
        }
        if key.contains("allure a velo") || key.contains("suivi velo") {
            speakResponse(EdithPace.shared.startRide { [weak self] text in self?.speakResponse(text) })
            return true
        }
        if key.contains("donne mon allure") {
            speakResponse(EdithPace.shared.start { [weak self] text in self?.speakResponse(text) })
            return true
        }
        if key == "arrete l allure" {
            speakResponse(EdithPace.shared.stop())
            return true
        }
        return false
    }

    private func timerMinutes(in key: String) -> Int? {
        if let match = key.range(of: #"\d+"#, options: .regularExpression), let value = Int(key[match]), (1...180).contains(value) {
            return value
        }
        let words = [("douze", 12), ("quinze", 15), ("vingt", 20), ("dix", 10), ("neuf", 9), ("huit", 8), ("sept", 7), ("six", 6), ("cinq", 5), ("quatre", 4), ("trois", 3), ("deux", 2), ("une", 1)]
        for (word, value) in words where key.contains(word) { return value }
        return nil
    }

    private func timerLabel(in original: String) -> String {
        let key = EdithDesk.normalize(original)
        if let range = key.range(of: " pour ") {
            return String(key[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return "cuisine"
    }

    func currentOrShare() async -> Data? {
        if let share = EdithShare.shared.jpeg, EdithShare.shared.receivedAt.map({ Date().timeIntervalSince($0) < 600 }) == true {
            return share
        }
        return await detailedFrame()
    }

    private func sharpestFrame() async -> Data? {
        var best: (Data, Int)?
        for _ in 0..<8 {
            guard !Task.isCancelled, isSessionActive else { return usableSharp(best) }
            if let frame = await detailedFrame() {
                let quality = EdithQuality.assess(frame)
                if best == nil || quality.sharpness > best!.1 { best = (frame, quality.sharpness) }
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return usableSharp(best)
    }

    private func usableSharp(_ best: (Data, Int)?) -> Data? {
        guard let best else { return nil }
        return EdithQuality.assess(best.0).usable ? best.0 : nil
    }

    private func startContinuousRead() {
        cancelComplement()
        speakResponse("Lecture continue. Je ne répéterai pas une ligne déjà lue. Dis « Arrête la lecture continue ».")
        let task = Task { [weak self] in
            var seen = Set<String>()
            while let self, !Task.isCancelled, self.isSessionActive {
                if let frame = await self.detailedFrame() {
                    let text = await EdithField.screenText(frame)
                    let fresh = EdithGuide.newLines(text, seen: &seen)
                    if !fresh.isEmpty { self.speakResponse(fresh.prefix(3).joined(separator: ". ")) }
                }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
        }
        complementTasks.append(task)
    }

    private func startSweep(_ query: String) {
        cancelComplement()
        speakResponse("Je cherche \(query). Tourne lentement. Dis « Arrête la recherche ».")
        let task = Task { [weak self] in
            var lost = false
            while let self, !Task.isCancelled, self.isSessionActive {
                if let frame = await self.detailedFrame() {
                    let spoken = await EdithField.locate(query, in: frame)
                    if spoken.contains("ne vois pas") {
                        if !lost { self.speakResponse("Cible perdue. Continue de tourner."); lost = true }
                    } else {
                        lost = false
                        self.speakResponse(spoken)
                    }
                }
                try? await Task.sleep(nanoseconds: 1_400_000_000)
            }
        }
        complementTasks.append(task)
    }

    private func startConditionWatch(_ phrase: String) {
        cancelComplement()
        speakResponse("Surveillance conditionnelle démarrée. Je confirmerai deux observations avant d’alerter. Une coupure du flux l’invalide. Dis « Arrête la surveillance ».")
        let needle = EdithDesk.normalize(phrase)
        let task = Task { [weak self] in
            var hits = 0
            var baseline = ""
            while let self, !Task.isCancelled, self.isSessionActive {
                if !self.glassesManager.isStreaming {
                    self.speakResponse("Flux perdu. La surveillance est invalidée. Relance-la si tu veux continuer.")
                    return
                }
                if let frame = await self.detailedFrame() {
                    let raw = await EdithField.screenText(frame)
                    let text = EdithDesk.normalize(raw + " " + EdithField.colorName(frame))
                    if baseline.isEmpty { baseline = EdithDesk.normalize(raw) }
                    let matched: Bool
                    if needle.contains("message") {
                        matched = !baseline.isEmpty && EdithDesk.normalize(raw) != baseline && !raw.isEmpty
                    } else {
                        matched = (needle.contains("orange") && text.contains("orange"))
                            || (needle.contains("rouge") && text.contains("rouge"))
                            || (needle.contains("vert") && text.contains("vert"))
                    }
                    hits = matched ? hits + 1 : 0
                    if hits >= 2 {
                        self.speakResponse("Condition observée deux fois localement. Vérifie sur place. Ce n’est pas une alarme de sécurité.")
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
        complementTasks.append(task)
    }

    private func startIncomingTranslation(captionsOnly: Bool) {
        let task = Task { [weak self] in
            var last = ""
            while let self, !Task.isCancelled, EdithTalk.shared.incomingOnly {
                let heard = self.meetingNotes.lastHeard
                let own = EdithDesk.normalize(self.lastSpeech)
                if !heard.isEmpty, heard != last, EdithDesk.normalize(heard) != own {
                    last = heard
                    let detected = EdithTalk.detectedLanguage(heard)
                    let translated: String
                    if detected.hasPrefix("fr") || detected == "und" {
                        translated = detected == "und" ? "Langue incertaine. Original : \(heard)" : heard
                    } else {
                        translated = await EdithTalk.translate(heard, from: detected, to: "fr")
                    }
                    self.captionOriginal = heard
                    self.captionTranslated = translated
                    if !captionsOnly {
                        let glasses = AudioSessionManager.shared.isBluetoothHFPActive
                        if glasses {
                            self.speakResponse(translated)
                        } else {
                            self.captionTranslated = translated
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
        complementTasks.append(task)
    }

    private func readingPages() -> [(Int, String)] {
        if !EdithScan.shared.pages.isEmpty {
            return EdithScan.shared.pages.enumerated().map { ($0.offset + 1, $0.element) }
        }
        if !lastFacts.isEmpty {
            return lastFacts.enumerated().map { ($0.offset + 1, $0.element.text) }
        }
        if !EdithDesk.shared.lastRead.isEmpty { return [(1, EdithDesk.shared.lastRead)] }
        return []
    }

    private func placeHint() async -> String {
        if EdithPrivacy.offline { return "lieu non précisé" }
        let (_, place) = await LocationHelper.shared.currentPlace()
        if let place, !place.isEmpty { return place }
        return "lieu non précisé"
    }

    private func choosePhone(_ key: String) -> String? {
        let pending = EdithTalk.shared.pendingPhones
        if key.contains("premier") { return pending.first }
        if key.contains("deuxieme") || key.contains("second") { return pending.dropFirst().first }
        let digits = key.filter(\.isNumber)
        guard digits.count >= 8 else { return nil }
        return pending.first { $0.filter(\.isNumber) == digits || $0.filter(\.isNumber).hasSuffix(digits) }
    }

    private func journalLookup(_ query: String) -> String {
        let key = EdithDesk.normalize(query)
        let weekday = EdithGuide.weekday(in: key) ?? Calendar.current.component(.weekday, from: Date())
        let hour = EdithGuide.hour(in: key)
        func near(_ date: Date) -> Bool {
            Calendar.current.component(.weekday, from: date) == weekday && (hour == nil || abs(Calendar.current.component(.hour, from: date) - hour!) <= 1)
        }
        if let meeting = MeetingStore.shared.meetings.first(where: { near($0.startedAt) }) {
            return "Réunion du \(meeting.startedAt.formatted(date: .numeric, time: .shortened)). " + String(meeting.transcript.prefix(220))
        }
        if let entry = EdithDesk.shared.entries.first(where: { near($0.date) }) {
            return "Souvenir du \(entry.date.formatted(date: .numeric, time: .shortened)). " + String(entry.text.prefix(220))
        }
        return "Aucune source autorisée pour ce moment. Les suppressions sont respectées."
    }

    func promisesSpoken() -> String {
        let items = MeetingStore.shared.meetings.prefix(4).flatMap { meeting in
            meeting.segments.map(\.text).filter { EdithDesk.normalize($0).contains("je vais") || EdithDesk.normalize($0).contains("je promets") || EdithDesk.normalize($0).contains("on doit") }
        }
        let unique = Array(Set(items)).prefix(5)
        return unique.isEmpty ? "Aucun engagement explicite trouvé dans les réunions conservées." : "Engagements possibles : " + unique.joined(separator: " ; ")
    }

    private func meetingPrep(_ query: String) async -> String {
        let store = EKEventStore()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return "Calendrier non autorisé. Je ne prépare pas la réunion."
        }
        let start = Calendar.current.startOfDay(for: Date())
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: start.addingTimeInterval(86400), calendars: nil))
        let hour = EdithGuide.hour(in: query) ?? Calendar.current.component(.hour, from: Date())
        let matches = events.filter { Calendar.current.component(.hour, from: $0.startDate) == hour }
        if matches.count > 1 {
            return "Plusieurs rendez-vous à \(hour) heures : " + matches.map { $0.title ?? "sans titre" }.joined(separator: " ; ") + ". Précise lequel."
        }
        guard let event = matches.first else {
            return "Aucun rendez-vous trouvé pour cette heure."
        }
        let title = event.title ?? "sans titre"
        let notes = EdithDesk.shared.matches(title).prefix(3)
        if notes.isEmpty {
            return "Rendez-vous : \(title). Aucune note locale liée. Source : calendrier."
        }
        return "Rendez-vous : \(title). Points ouverts : " + notes.map { String($0.text.prefix(80)) }.joined(separator: " ; ") + ". Sources : calendrier et notes locales."
    }

    private func decisions() -> [String] {
        let text = MeetingStore.shared.meetings.prefix(2).map(\.transcript).joined(separator: "\n")
        return text.components(separatedBy: .newlines).compactMap { line -> String? in
            let key = EdithDesk.normalize(line)
            guard key.contains("decide") || key.contains("il faut") || key.contains("on doit") else { return nil }
            var spoken = line.trimmingCharacters(in: .whitespaces)
            if let owner = line.split(separator: " ").first, line.lowercased().contains(" doit") {
                spoken += " Responsable exprimé : \(owner)."
            }
            if line.range(of: #"\d{1,2}[ /.-]\d{1,2}"#, options: .regularExpression) != nil {
                spoken += " Date exprimée dans la ligne."
            }
            return spoken
        }.prefix(5).map { $0 }
    }

    private func reminders(in store: EKEventStore) async -> [String] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: store.predicateForReminders(in: nil)) { items in
                continuation.resume(returning: items?.compactMap(\.title) ?? [])
            }
        }
    }

    private func routePrep() -> String {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return "Calendrier non autorisé. Pas d’itinéraire."
        }
        let store = EKEventStore()
        let now = Date()
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: now.addingTimeInterval(86400), calendars: nil))
        let located = events.filter { !($0.location ?? "").isEmpty }
        if located.count > 1 {
            return "Plusieurs rendez-vous avec adresse : " + located.map { "\($0.title ?? "sans titre") — \($0.location ?? "")" }.joined(separator: " ; ") + ". Précise le lieu. Je n’ouvre pas Plans."
        }
        guard let event = located.first else {
            return "Aucun rendez-vous avec adresse. Je n’invente pas le lieu."
        }
        EdithTalk.shared.pendingMessage = event.location
        return "Lieu proposé : \(event.location ?? ""). Dis « Je confirme l’itinéraire ». Hors réseau, Plans peut échouer."
    }

    private func openRoute() {
        guard let place = EdithTalk.shared.pendingMessage, !place.isEmpty else {
            speakResponse("Aucun lieu confirmé.")
            return
        }
        let encoded = place.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? place
        if let url = URL(string: "http://maps.apple.com/?daddr=\(encoded)&dirflg=w") {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            speakResponse("Plans ouvert vers \(place). Vérifie l’adresse.")
        }
    }

    private func resolveRecipient(_ original: String) async -> String {
        let name = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2 else { return "Nomme le destinataire." }
        let store = CNContactStore()
        let granted = (try? await store.requestAccess(for: .contacts)) ?? false
        guard granted else {
            EdithTalk.shared.pendingRecipient = name
            return "Contacts non autorisés. Destinataire noté : \(name), sans numéro. Dis « Je confirme le message ». Rien n’est envoyé."
        }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor]
        let found = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)) ?? []
        if found.count > 1 {
            let listed = found.prefix(5).map { contact in
                let label = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                let tail = contact.phoneNumbers.first?.value.stringValue.filter(\.isNumber).suffix(2) ?? ""
                return tail.isEmpty ? label : "\(label) finissant par \(tail)"
            }
            return "Plusieurs contacts : " + listed.joined(separator: " ; ") + ". Répète le nom complet ou les deux derniers chiffres. Rien n’est envoyé."
        }
        if let contact = found.first {
            let label = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            let phone = contact.phoneNumbers.first?.value.stringValue ?? ""
            EdithTalk.shared.pendingRecipient = label + "|" + phone
            return "Destinataire retenu : \(label)" + (phone.isEmpty ? ", sans numéro." : ".") + " Relis le message, puis dis « Je confirme le message ». Rien n’est envoyé."
        }
        EdithTalk.shared.pendingRecipient = name
        return "Aucun contact nommé \(name). Destinataire noté sans numéro. Dis « Je confirme le message ». Rien n’est envoyé."
    }

    private func visualBlockedInDrive(_ key: String) -> Bool {
        if ["coupe le micro", "termine la session", "annule", "repete", "silence"].contains(key) { return false }
        return ["regarde", "lis ", "photo", "album", "frigo", "billet", "qr", "scan", "palette", "film", "zoome"].contains { key.contains($0) }
    }

    private func makeFilmFromPending() async -> Bool {
        var frames = EdithLife.shared.pendingAlbum
        if frames.count < 2 {
            frames = EdithLife.shared.albumFrames.sorted { $0.2 > $1.2 }.map(\.1)
        }
        guard frames.count >= 2 else {
            speakResponse("Il faut au moins deux photos de la session ou de l’album proposé. Dis « Utilise les souvenirs » si tu veux une autre source. Je n’invente pas les instants manquants.")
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
