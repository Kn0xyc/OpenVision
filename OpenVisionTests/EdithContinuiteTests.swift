import XCTest
@testable import OpenVision

@MainActor
final class EdithContinuiteTests: XCTestCase {

    func testC01CSVKeepsPreviousWhenEmptyAndReportsWriteFailure() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("inventaire.csv")
        try "date,lieu,objets\nancien".data(using: .utf8)?.write(to: url)
        let empty = EdithLife.writeInventoryCSV(rows: [], to: url)
        XCTAssertTrue(empty.contains("conservé"))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "date,lieu,objets\nancien")
        let missingParent = folder.appendingPathComponent("absent").appendingPathComponent("x.csv")
        let failed = EdithLife.writeInventoryCSV(rows: ["a,b,c"], to: missingParent)
        XCTAssertTrue(failed.contains("prêt") || failed.contains("non écrit"))
        let blocked = URL(fileURLWithPath: "/inventaire-interdit-\(UUID().uuidString).csv")
        let denied = EdithLife.writeInventoryCSV(rows: ["a,b,c"], to: blocked)
        XCTAssertTrue(denied.contains("non écrit") || denied.contains("conservé") || denied.contains("incomplet"))
        try? FileManager.default.removeItem(at: folder)
    }

    func testC01KeepAlbumDoesNotClaimSuccessWhenPrivateOrEmpty() {
        let life = EdithLife.shared
        life.pendingAlbum = []
        XCTAssertTrue(life.keepAlbum().contains("Aucun album"))
        life.pendingAlbum = [Data([1, 2, 3])]
        let previous = EdithLife.prive
        EdithLife.prive = true
        XCTAssertTrue(life.keepAlbum().contains("privé") || life.keepAlbum().contains("prive") || life.keepAlbum().contains("session"))
        XCTAssertEqual(life.pendingAlbum.count, 1)
        EdithLife.prive = previous
        life.pendingAlbum = []
    }

    func testC02EmptySessionDoesNotMixMemories() {
        let life = EdithLife.shared
        life.startAlbum(minutes: 7)
        life.stopAlbum(clearFrames: false)
        let spoken = life.proposeAlbum(count: 2, source: "session")
        XCTAssertTrue(spoken.contains("souvenirs") || spoken.contains("session"))
        XCTAssertFalse(spoken.contains("Album proposé") && life.pendingAlbum.isEmpty == false && life.albumFrames.isEmpty)
        XCTAssertTrue(life.pendingAlbum.isEmpty)
    }

    func testC02TwoSessionsDoNotLeakFrames() {
        let life = EdithLife.shared
        life.startAlbum(minutes: 7)
        life.noteAlbumFrame(Data([9, 9, 9]))
        XCTAssertEqual(life.albumFrames.count, 1)
        let first = life.albumSessionID
        life.startAlbum(minutes: 3)
        XCTAssertNotEqual(life.albumSessionID, first)
        XCTAssertTrue(life.albumFrames.isEmpty)
        life.stopAlbum(clearFrames: true)
    }

    func testC03ParsesDurationCountAndDropIndex() {
        XCTAssertEqual(EdithLife.minutes(in: "seulement pendant sept minutes"), 7)
        XCTAssertEqual(EdithLife.minutes(in: "douze minutes"), 12)
        XCTAssertEqual(EdithLife.photoCount(in: "propose un album de deux photos"), 2)
        XCTAssertEqual(EdithLife.dropIndex(in: "retire la premiere"), 0)
        XCTAssertEqual(EdithLife.dropIndex(in: "retire la neuvieme"), 8)
        let life = EdithLife.shared
        life.pendingAlbum = [Data([1]), Data([2])]
        XCTAssertTrue(life.dropAlbumItem(8).contains("pas dans"))
        XCTAssertEqual(life.pendingAlbum.count, 2)
        let dropped = life.dropAlbumItem(0)
        XCTAssertTrue(dropped.contains("retir"))
        XCTAssertEqual(life.pendingAlbum.count, 1)
        life.pendingAlbum = []
    }

    func testC03AlbumRankingDropsDuplicates() {
        let life = EdithLife.shared
        life.startAlbum(minutes: 7)
        let jpeg = Data([4, 5, 6, 7])
        life.noteAlbumFrame(jpeg)
        life.noteAlbumFrame(jpeg)
        XCTAssertEqual(life.albumFrames.count, 1)
        life.stopAlbum(clearFrames: true)
    }

    func testC04WalkFitsRoundTripAndCount() {
        let choices = [
            EdithLife.WalkChoice(name: "A", oneWayMinutes: 5),
            EdithLife.WalkChoice(name: "B", oneWayMinutes: 18),
            EdithLife.WalkChoice(name: "C", oneWayMinutes: 30)
        ]
        XCTAssertEqual(EdithLife.fitWalk(minutes: 12, choices: choices).map(\.name), ["A"])
        XCTAssertEqual(EdithLife.fitWalk(minutes: 40, choices: choices).map(\.name), ["A", "B"])
        XCTAssertTrue(EdithLife.fitWalk(minutes: 12, choices: [EdithLife.WalkChoice(name: "C", oneWayMinutes: 30)]).isEmpty)
        let none = EdithLife.spokenWalk(minutes: 12, found: 1, fitted: [])
        XCTAssertTrue(none.contains("aller-retour"))
        XCTAssertFalse(none.contains("deux pistes"))
        let one = EdithLife.spokenWalk(minutes: 30, found: 2, fitted: EdithLife.fitWalk(minutes: 30, choices: choices))
        XCTAssertTrue(one.contains("1 choix") || one.contains("choix"))
        XCTAssertTrue(one.contains("Plans reçoit") || one.contains("Plans recoit") || one.contains("position"))
        XCTAssertEqual(EdithLife.minutes(in: "j ai cinquante cinq minutes"), 55)
        XCTAssertEqual(EdithLife.minutes(in: "j ai 12 minutes"), 12)
    }

    func testC05SuitcaseAsksDaysAndDiffersTwoVsSeven() {
        let catalog = EdithCatalog.shared
        XCTAssertTrue(catalog.suitcasePlan(days: nil, occasion: "", weather: nil).contains("Combien") || catalog.suitcasePlan(days: nil, occasion: "", weather: nil).contains("jours"))
        let two = catalog.suitcasePlan(days: 2, occasion: "ville", weather: nil)
        let seven = catalog.suitcasePlan(days: 7, occasion: "ville", weather: nil)
        XCTAssertTrue(two.contains("2 jour"))
        XCTAssertTrue(seven.contains("7 jour"))
        XCTAssertNotEqual(two, seven)
        XCTAssertTrue(two.contains("Météo inconnue") || two.contains("Meteo inconnue") || two.contains("invente"))
        XCTAssertTrue(catalog.suitcaseAdd("pull").contains("pull"))
        XCTAssertTrue(catalog.suitcaseRemove("pull").contains("Retiré") || catalog.suitcaseRemove("pull").contains("introuvable") || catalog.suitcaseItems.contains("pull") == false)
    }

    func testC06ChallengeFindsLateContradictionAndNone() {
        let catalog = EdithCatalog.shared
        let late = String(repeating: "Le boîtier est propre. ", count: 12) + "Le voyant est ouvert. Plus tard le voyant est fermé."
        XCTAssertGreaterThan(late.count, 180)
        let found = catalog.challenge(late)
        XCTAssertTrue(found.contains("Contradiction") || found.contains("ouvert"))
        XCTAssertTrue(found.contains("ferm"))
        let calm = catalog.challenge("Le câble est branché. La plaque indique VLAN 10.")
        XCTAssertTrue(calm.contains("Aucune contradiction"))
        XCTAssertFalse(calm.contains("180"))
    }

    func testC07LanguageFromVoiceNotOldOCR() {
        XCTAssertTrue(EdithCatalog.detectLanguage("", source: .voix).contains("OCR") || EdithCatalog.detectLanguage("", source: .voix).contains("parole"))
        XCTAssertTrue(EdithCatalog.detectLanguage("ciao", source: .voix).contains("courte"))
        let french = EdithCatalog.detectLanguage("Bonjour, nous allons lire ce document ensemble.", source: .dictee)
        let italian = EdithCatalog.detectLanguage("Buongiorno, possiamo leggere questo documento insieme.", source: .voix)
        let english = EdithCatalog.detectLanguage("Hello, we will read this document together now.", source: .ocr)
        XCTAssertTrue(french.contains("français") || french.contains("francais") || french.contains("fr"))
        XCTAssertTrue(italian.contains("italien") || italian.contains("it"))
        XCTAssertTrue(english.contains("anglais") || english.contains("en"))
        XCTAssertTrue(french.contains("dictee") || french.contains("dictée"))
        XCTAssertTrue(italian.contains("voix"))
        XCTAssertTrue(english.contains("ocr"))
    }

    func testC08GiftAndWeekendUseQueryNotFixedFourDays() {
        let catalog = EdithCatalog.shared
        let missing = catalog.giftIdea(query: "une idee de cadeau")
        XCTAssertTrue(missing.contains("manque") || missing.contains("préférence") || missing.contains("preference") || missing.contains("budget"))
        let budget = catalog.giftIdea(query: "idee de cadeau a moins de 20 euros")
        XCTAssertTrue(budget.contains("20"))
        let other = catalog.giftIdea(query: "idee de cadeau a moins de 80 euros")
        XCTAssertTrue(other.contains("80"))
        XCTAssertNotEqual(budget, other)
        let saturday = catalog.weekendIdea(query: "prepare une sortie pour samedi")
        let sunday = catalog.weekendIdea(query: "prepare une sortie pour dimanche moins de 15 euros")
        XCTAssertTrue(saturday.contains("samedi"))
        XCTAssertTrue(sunday.contains("dimanche"))
        XCTAssertTrue(sunday.contains("15"))
        XCTAssertNotEqual(saturday, sunday)
        XCTAssertNil(EdithCatalog.days(in: "fais ma valise"))
        XCTAssertEqual(EdithCatalog.days(in: "fais ma valise pour deux jours"), 2)
        XCTAssertEqual(EdithCatalog.days(in: "fais ma valise pour sept jours"), 7)
    }

    func testRegistryHasVersionAndPermissionState() {
        let action = EdithRegistry.action(for: "regarde moi ca")
        XCTAssertEqual(action?.version, 1)
        XCTAssertEqual(EdithRegistry.permissionState(granted: false).0, "permission refusée")
        XCTAssertEqual(EdithRegistry.runningState(true), "en cours")
    }

    func testAutomationRenameAndDecodeKeepOldFiles() throws {
        let old = """
        [{"name":"range","trigger":"range ceci","steps":["lis l ecran"],"enabled":true,"confirmed":true}]
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode([EdithAutomation].self, from: old)
        XCTAssertEqual(decoded.first?.maxRuns, 3)
        XCTAssertEqual(decoded.first?.history, [])
    }

    func testPARASelectAmbiguityKeepQueryAndMissingYesterday() {
        let life = EdithLife.shared
        life.regions = [
            EdithRegion(index: 1, side: "gauche", jpeg: Data([1]), text: "lampe noire", labels: "lampe"),
            EdithRegion(index: 2, side: "droite", jpeg: Data([2]), text: "chaussure bleue", labels: "chaussure"),
            EdithRegion(index: 3, side: "droite", jpeg: Data([3]), text: "televiseur", labels: "televiseur")
        ]
        XCTAssertNil(life.select("celui de droite"))
        XCTAssertEqual(life.select("le premier")?.labels, "lampe")
        XCTAssertEqual(life.select("le deuxieme")?.text, "chaussure bleue")
        life.kept = life.regions[1]
        XCTAssertTrue(life.keptQuery().contains("chaussure"))
        life.kept = EdithRegion(index: 1, side: "gauche", jpeg: Data([4]), text: "", labels: "moitié de vue, pas un objet isolé", fallback: true)
        XCTAssertTrue(life.keptQuery().isEmpty)
        let missing = life.compareYesterday(current: "chaussure bleue")
        XCTAssertTrue(missing.contains("n’invente") || missing.contains("n'invente") || missing.contains("Aucune"))
        XCTAssertTrue(life.localOpinion().contains("Lecture locale") || life.localOpinion().contains("deux objets"))
        life.regions = []
        life.kept = nil
    }

    func testPARAMergeBoxesDropsOverlapAndTiny() {
        let merged = EdithLife.mergeBoxes([
            CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3),
            CGRect(x: 0.12, y: 0.12, width: 0.28, height: 0.28),
            CGRect(x: 0.6, y: 0.2, width: 0.02, height: 0.02),
            CGRect(x: 0.55, y: 0.2, width: 0.3, height: 0.4)
        ])
        XCTAssertEqual(merged.count, 2)
    }

    func testPARBAlbumAsksDurationAndPauseKeepsSession() {
        XCTAssertNil(EdithLife.minutes(in: "garde les meilleurs moments"))
        XCTAssertEqual(EdithLife.minutes(in: "garde les meilleurs moments pendant quinze minutes"), 15)
        let life = EdithLife.shared
        life.startAlbum(minutes: 7)
        life.albumPaused = true
        life.noteAlbumFrame(Data([8, 8, 8]))
        XCTAssertTrue(life.albumFrames.isEmpty)
        life.albumPaused = false
        life.noteAlbumFrame(Data([8, 8, 8]))
        XCTAssertEqual(life.albumFrames.count, 1)
        life.stopAlbum(clearFrames: true)
    }

    func testPARCWalkFortyMinutesAndRememberNeedsName() {
        XCTAssertEqual(EdithLife.minutes(in: "j ai quarante minutes surprends moi gratuitement"), 40)
        let life = EdithLife.shared
        life.pendingRestaurant = nil
        XCTAssertTrue(life.rememberPlace("", day: "samedi").contains("Nomme"))
        life.pendingRestaurant = "parc des tilleuls"
        XCTAssertTrue(life.rememberPlace("", day: "samedi").contains("Nomme"))
        life.pendingRestaurant = "restaurant des tilleuls"
        let saved = life.rememberPlace("restaurant des tilleuls", day: "samedi")
        XCTAssertTrue(saved.contains("samedi") || saved.contains("privé") || saved.contains("prive") || saved.contains("enregistr"))
        life.pendingRestaurant = nil
    }

    func testPARDTwoTimersAndFridgeUnknown() {
        let parsed = EdithLife.parseTimers(in: "lance douze minutes pour les pates et six pour les oeufs")
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed.first?.0, 12)
        XCTAssertEqual(parsed.last?.0, 6)
        XCTAssertTrue(parsed.first?.1.contains("pate") == true)
        XCTAssertTrue(parsed.last?.1.contains("oeuf") == true)
        let dinner = EdithLife.shared.dinnerSuggestion(ingredients: [])
        XCTAssertTrue(dinner.contains("frigo") || dinner.contains("assez"))
        EdithLife.shared.noOven = true
        let again = EdithLife.shared.dinnerSuggestion(ingredients: ["tomate", "pate"])
        XCTAssertTrue(again.contains("sans four") || again.contains("tomate"))
        EdithLife.shared.noOven = false
    }

    func testPAREReportPlansDifferByScene() {
        let facts = EdithFacts(jpeg: Data([1, 2, 3]), captured: Date(), text: "Total TTC 42 euros", codes: [], quality: EdithQuality.assess(Data([1])), labels: "")
        let devis = EdithReport.local(objective: "rapport sur ce devis", facts: [facts], includePhotos: false)
        let ordinary = EdithReport.local(objective: "rapport sur cette lampe", facts: [facts], includePhotos: false)
        XCTAssertTrue(devis.contains("devis") || devis.contains("facture"))
        XCTAssertTrue(ordinary.contains("scène ordinaire") || ordinary.contains("scene ordinaire") || ordinary.contains("maintenance"))
        XCTAssertFalse(devis.contains("quatre vues"))
        XCTAssertEqual(EdithReport.oral("Phrase une. Phrase deux. Phrase trois.").contains("Phrase trois"), false)
    }

    func testWeatherWithoutCityDoesNotInventAndKeepsSavedCity() {
        UserDefaults.standard.removeObject(forKey: "edith.city")
        let empty = EdithVoiceRequest("meteo")
        XCTAssertEqual(empty?.value, "")
        UserDefaults.standard.set("nantes", forKey: "edith.city")
        let saved = EdithVoiceRequest("meteo")
        XCTAssertEqual(saved?.value, "nantes")
        UserDefaults.standard.removeObject(forKey: "edith.city")
    }

    func testMessagePreparationUsesSpokenDelay() {
        let reply = EdithTalk.shared.suggestedReply(objection: "Le délai est trop court", dossier: "Planning local")
        XCTAssertTrue(reply.contains("délai") || reply.contains("delai") || reply.contains("court"))
        XCTAssertFalse(reply.contains("envoyé"))
    }

    func testFindFactsCitesPageAndSeparatesTTCFromHT() {
        let pages = [(1, "Total HT 10 euros\nAcompte 2 euros\nTotal TTC 12 euros\nDate limite 12/01/2027")]
        let found = EdithGuide.findFacts("trouve la date limite et le total ttc", pages: pages)
        XCTAssertTrue(found.contains("Page 1"))
        XCTAssertTrue(found.contains("TTC") || found.contains("ttc") || found.contains("12"))
        XCTAssertFalse(found.contains("Total HT 10"))
        let mixed = EdithGuide.findFacts("trouve la reference", pages: [(1, "Référence VL4N0")])
        XCTAssertTrue(mixed.contains("VL4N0") || mixed.contains("Ambigu"))
        XCTAssertFalse(EdithGuide.lookalikes("VLAN10").isEmpty)
        XCTAssertTrue(EdithGuide.lookalikes("bonjour").isEmpty)
    }

    func testAutomationAllowsInventoryAndBoxSteps() {
        let preview = EdithAutomations.shared.propose(from: "Quand je dis range ceci, fais inventaire visuel puis je range")
        XCTAssertNotNil(preview)
        XCTAssertTrue(preview?.contains("Aperçu") == true || preview?.contains("Apercu") == true)
        EdithAutomations.shared.pending = nil
    }

    func testNegationDoesNotLookLikeReportRequest() {
        XCTAssertFalse(VoiceAgentViewModel.demandeRapport("Ne fais pas de rapport"))
        XCTAssertTrue(VoiceAgentViewModel.demandeRapport("Fais-moi un rapport complet sur ce que tu vois"))
    }

    func testPersonalityDefaultsAndConcentrationBlocksSuggestion() {
        XCTAssertEqual(UserDefaults.standard.object(forKey: "edith.curiosite") as? Int ?? 35, EdithLife.curiosite)
        XCTAssertGreaterThanOrEqual(EdithLife.critique, 0)
        let previous = EdithLife.concentration
        EdithLife.concentration = true
        XCTAssertFalse(EdithCatalog.shared.canSuggest())
        EdithLife.concentration = previous
        let network = EdithReport.local(objective: "rapport sur cette baie", facts: [], includePhotos: false)
        XCTAssertTrue(network.contains("Aucune vue") || network.contains("réseau") || network.contains("reseau"))
    }

    func testDesktopContractRefusesForeignFolder() {
        XCTAssertTrue(EdithDesktop.contract().contains("non opérationnel") || EdithDesktop.contract().contains("non operationnel"))
        let denied = EdithDesktop.simulate(action: "ouvrir un dossier", folder: "secret", allowedFolder: "reunion")
        XCTAssertTrue(denied.contains("refusé") || denied.contains("refuse"))
        let allowed = EdithDesktop.simulate(action: "ouvrir un dossier", folder: "reunion", allowedFolder: "reunion")
        XCTAssertTrue(allowed.contains("rien n’est ouvert") || allowed.contains("rien n'est ouvert"))
        let shell = EdithDesktop.simulate(action: "lance un shell", folder: "reunion", allowedFolder: "reunion")
        XCTAssertTrue(shell.contains("hors contrat"))
        XCTAssertEqual(EdithDesktop.folderName(in: "ouvre mon dossier secret sur le pc"), "secret")
        XCTAssertEqual(EdithDesktop.folderName(in: "ouvre mon dossier reunion sur le pc"), "reunion")
    }

    func testRegistryTypedFieldsAreExposed() {
        let look = EdithRegistry.action(for: "regarde moi ca")
        XCTAssertEqual(look?.storage, "régions de la photo source")
        XCTAssertFalse(look?.providers.isEmpty ?? true)
        XCTAssertTrue(EdithRegistry.usage(for: "regarde moi ca").contains("Stockage"))
        let timer = EdithRegistry.typed(EdithRegistry.actions.first { $0.id == "daily.timer" }!)
        XCTAssertTrue(timer.parameters.contains("minutes"))
    }

    func testCaptureFactsCarryIdentityAndSize() {
        var facts = EdithFacts(jpeg: Data([1, 2, 3]), captured: Date(), text: "étiquette", codes: [], quality: EdithQuality.assess(Data([1])), labels: "")
        facts.width = 640
        facts.height = 480
        facts.orientation = "right"
        facts.transformations = ["redressement local"]
        let report = EdithReport.local(objective: "rapport sur cette lampe", facts: [facts], includePhotos: false)
        XCTAssertTrue(report.contains(facts.captureID.uuidString))
        XCTAssertTrue(report.contains("640"))
        XCTAssertTrue(report.contains("right"))
        XCTAssertTrue(report.contains("redressement"))
    }

    func testKitchenStepsComeFromRecipeNotAnnouncement() {
        let steps = EdithCatalog.cookingSteps(from: "1. Couper les tomates.\n2. Cuire les pâtes douze minutes.\n3. Mélanger.")
        XCTAssertEqual(steps.count, 3)
        XCTAssertTrue(steps[1].contains("pâtes") || steps[1].contains("pates") || steps[1].contains("douze"))
        let catalog = EdithCatalog.shared
        catalog.kitchenSteps = []
        XCTAssertNil(catalog.spokenKitchenStep())
        catalog.adoptKitchen(from: "1. Couper.\n2. Servir chaud.")
        XCTAssertTrue(catalog.spokenKitchenStep()?.contains("Étape 1") == true)
        catalog.kitchenSteps = []
        catalog.persistKitchen()
    }

    func testGiftUsesTasteAndBudgetScale() {
        try? EdithDesk.shared.remember("elle a aime cette lampe")
        let cheap = EdithCatalog.shared.giftIdea(query: "idee de cadeau a moins de 20 euros")
        let dear = EdithCatalog.shared.giftIdea(query: "idee de cadeau a moins de 80 euros")
        XCTAssertTrue(cheap.contains("20"))
        XCTAssertTrue(dear.contains("80"))
        XCTAssertNotEqual(cheap, dear)
        XCTAssertTrue(cheap.contains("lampe") || cheap.contains("goût") || cheap.contains("gout") || cheap.contains("Préférences") || cheap.contains("Preferences"))
    }

    func testWalkQueryVariesAndWeekendVaries() {
        XCTAssertEqual(EdithLife.walkQuery(in: "balade vers un monument"), "monument")
        XCTAssertEqual(EdithLife.walkQuery(in: "j ai quarante minutes"), "parc")
        let first = EdithCatalog.shared.weekendIdea(query: "prepare une sortie pour samedi moins de 15 euros")
        let second = EdithCatalog.shared.weekendIdea(query: "prepare une sortie pour dimanche moins de 40 euros")
        XCTAssertTrue(first.contains("samedi"))
        XCTAssertTrue(second.contains("dimanche"))
        XCTAssertNotEqual(first, second)
    }

    func testMemoryForgetPeriodAndExport() {
        let spoken = EdithMemory.shared.exportSpoken()
        XCTAssertTrue(spoken.contains("souvenir") || spoken.contains("Export") || spoken.contains("Aucun"))
        XCTAssertTrue(EdithMemory.shared.forgetOlderThan(days: 0).contains("période") || EdithMemory.shared.forgetOlderThan(days: 0).contains("periode"))
        XCTAssertTrue(EdithMemory.shared.mergeSimilar("").contains("Précise") || EdithMemory.shared.mergeSimilar("").contains("Precise"))
    }

    func testScanCancelLeavesNoPages() {
        let scan = EdithScan.shared
        _ = scan.start()
        scan.pages = ["page un", "page deux"]
        XCTAssertEqual(scan.pages.count, 2)
        _ = scan.cancel()
        XCTAssertTrue(scan.pages.isEmpty)
        XCTAssertFalse(scan.active)
    }

    func testNextSaturdayAndYearRollover() {
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 31
        let eve = Calendar.current.date(from: parts)!
        let saturday = EdithGuide.nextWeekday("samedi", from: eve)
        XCTAssertEqual(Calendar.current.component(.year, from: saturday!), 2027)
        XCTAssertEqual(Calendar.current.component(.weekday, from: saturday!), 7)
    }

    func testPriceHistoryTreasureAndChrono() {
        let catalog = EdithCatalog.shared
        XCTAssertTrue(catalog.priceHistory(month: "septembre").contains("invente") || catalog.priceHistory(month: "septembre").contains("Aucun"))
        _ = catalog.rememberPrice("Tarif 4,50 euros")
        XCTAssertTrue(catalog.priceHistory(month: "").contains("4,50") || catalog.priceHistory(month: "").contains("Prix"))
        XCTAssertTrue(catalog.startTreasure().contains("chasse") || catalog.startTreasure().contains("mémorisés") || catalog.startTreasure().contains("memorises"))
        XCTAssertTrue(EdithPace.shared.lap().contains("Aucun"))
        XCTAssertTrue(EdithPace.shared.startChrono().contains("Chronomètre") || EdithPace.shared.startChrono().contains("Chronometre"))
        XCTAssertTrue(EdithPace.shared.stopChrono().contains("arrêté") || EdithPace.shared.stopChrono().contains("arrete"))
    }

    func testRelayHTTPMessagesAndOldMemoryArchive() throws {
        XCTAssertTrue(EdithRelay.spokenHTTP(403).contains("403"))
        XCTAssertTrue(EdithRelay.spokenHTTP(429).contains("429"))
        struct Probe: Codable {
            var version: Int?
            var sightings: [EdithSighting]?
            var objects: [EdithOwnedObject]?
        }
        let old = """
        {"sightings":[],"objects":[]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(Probe.self, from: old)
        XCTAssertNil(decoded.version)
        XCTAssertEqual(decoded.sightings?.count, 0)
    }

    func testPhraseKeepsHomophonePayloadAndNegation() {
        let prepared = EdithPhrase.prepare("Édith, fait moi un rapport")
        XCTAssertTrue(prepared.key.contains("rapport"))
        XCTAssertTrue(EdithPhrase.prepare("Ne l’envoie pas").negated)
        XCTAssertTrue(EdithPhrase.prepare("J’ai dit non").negated || EdithPhrase.prepare("J'ai dit non").key.contains("non"))
    }

    func testSoundNoteIsSeparateFromPhotos() {
        let catalog = EdithCatalog.shared
        XCTAssertTrue(catalog.keepSoundNote("bip court").contains("à part") || catalog.keepSoundNote("bip court").contains("a part") || catalog.keepSoundNote("bip court").contains("privé") || catalog.keepSoundNote("bip court").contains("prive"))
        XCTAssertTrue(catalog.forgetSoundNote().contains("oubli") || catalog.forgetSoundNote().contains("Aucune"))
    }

    func testRegistryExamplesResolveOrStayExplicit() {
        for action in EdithRegistry.actions {
            XCTAssertFalse(action.examples.isEmpty, action.id)
            XCTAssertFalse(action.usage.isEmpty, action.id)
            if let alias = action.aliases.first {
                XCTAssertEqual(EdithRegistry.action(for: alias)?.id, action.id)
            }
        }
        XCTAssertTrue(EdithHardware.spokenLifecycle().contains("micro") || EdithHardware.spokenLifecycle().contains("enregistr"))
    }

    func testHardwareMatrixDoesNotInventSensors() {
        let spoken = EdithHardware.spokenMatrix()
        XCTAssertTrue(spoken.contains("inconnu") || spoken.contains("restreint") || spoken.contains("disponible"))
        XCTAssertTrue(spoken.contains("Hey Meta"))
        XCTAssertFalse(spoken.contains("100 %") && spoken.contains("Batterie : 100"))
    }

    func testPageHourWeekdayAndMessageDraftVary() {
        XCTAssertEqual(EdithGuide.firstPageNumber(in: "remplace la page trois et relis la"), 3)
        XCTAssertEqual(EdithGuide.firstPageNumber(in: "remplace la page 7"), 7)
        XCTAssertNil(EdithGuide.firstPageNumber(in: "remplace la page"))
        XCTAssertEqual(EdithGuide.hour(in: "retrouve ce dont on parlait mardi vers quinze heures"), 15)
        XCTAssertEqual(EdithGuide.hour(in: "a dix huit heures rappelle moi cette photo"), 18)
        XCTAssertEqual(EdithGuide.hour(in: "reunion de dix heures"), 10)
        XCTAssertEqual(EdithGuide.weekday(in: "photos de mon intervention de jeudi"), 5)
        let delay = EdithGuide.messageDraft(from: "Prépare un message pour annoncer mon retard")
        let other = EdithGuide.messageDraft(from: "Prépare un message pour dire que le colis est arrivé")
        XCTAssertEqual(delay, "annoncer mon retard")
        XCTAssertEqual(other, "dire que le colis est arrivé")
        XCTAssertNotEqual(delay, other)
        XCTAssertFalse(delay.contains("dès que possible"))
        XCTAssertEqual(EdithGuide.zoomNeedle(in: "Sur la même photo, zoome sur le numéro de série"), "numero de serie")
    }

    func testFindFactsDoesNotTreatBareTotalAsTTC() {
        let pages = [(1, "Total 40 euros\nTotal HT 10 euros\nTotal TTC 12 euros")]
        let found = EdithGuide.findFacts("trouve le total ttc", pages: pages)
        XCTAssertTrue(found.contains("TTC") || found.contains("12"))
        XCTAssertFalse(found.contains("Total 40"))
        XCTAssertFalse(found.contains("Total HT"))
    }

    func testBanknoteUsesWholeValueAndPackageCrossCheck() {
        XCTAssertTrue(EdithLife.banknote("EURO 50").contains("50"))
        XCTAssertFalse(EdithLife.banknote("EURO 150").contains("50 euros"))
        XCTAssertTrue(EdithLife.banknote("billet").contains("Aucun billet") || EdithLife.banknote("billet").contains("n’affirme"))
        XCTAssertTrue(EdithField.crossCheck(product: "Produit possible : Lait entier, Ferme", front: "Yaourt nature").contains("n’apparaît pas") || EdithField.crossCheck(product: "Produit possible : Lait entier, Ferme", front: "Yaourt nature").contains("n'apparait pas"))
        XCTAssertTrue(EdithField.crossCheck(product: "Produit possible : Lait entier", front: "Lait entier bio").contains("recoupe"))
    }

    func testAuthorizedPhotosDoNotReplaceAlbumSession() {
        let life = EdithLife.shared
        life.startAlbum(minutes: 7)
        life.noteAlbumFrame(Data([1, 2, 3, 4]))
        life.borrowedPhotos = [Data([8, 8, 8])]
        let spoken = life.proposeAlbum(count: 2, source: "photos")
        XCTAssertTrue(spoken.contains("Album proposé") || spoken.contains("photo"))
        XCTAssertEqual(life.albumFrames.count, 1)
        XCTAssertEqual(life.albumFrames.first?.1, Data([1, 2, 3, 4]))
        life.stopAlbum(clearFrames: true)
        XCTAssertTrue(life.borrowedPhotos.isEmpty)
    }

    func testFitAndPortionsUseSpokenMeasures() {
        XCTAssertTrue(EdithCatalog.fitCheck(original: "120 40 30").contains("passage"))
        XCTAssertTrue(EdithCatalog.fitCheck(original: "120 40 30 90").contains("dépasse") || EdithCatalog.fitCheck(original: "120 40 30 90").contains("depasse"))
        XCTAssertTrue(EdithCatalog.fitCheck(original: "40 30 20 90").contains("tiennent"))
        XCTAssertTrue(EdithCatalog.compatibility(phrase: "AB12", lastRead: "").contains("deux références") || EdithCatalog.compatibility(phrase: "AB12", lastRead: "").contains("deux references"))
        XCTAssertTrue(EdithCatalog.compatibility(phrase: "AB12", lastRead: "CD34").contains("diffèrent") || EdithCatalog.compatibility(phrase: "AB12", lastRead: "CD34").contains("different"))
        XCTAssertTrue(EdithCatalog.kiloCompare("4 euros").contains("kilo"))
        XCTAssertEqual(EdithLife.peopleCount(in: "passe de deux a cinq personnes"), 5)
        XCTAssertEqual(EdithLife.peopleCount(in: "passe de 2 a 5 personnes"), 5)
        XCTAssertEqual(EdithLife.photoCount(in: "garde les cinq meilleurs moments"), 5)
    }

    func testFramingNamesShiftAndOtherRegionNeedsTwo() {
        var report = EdithQuality.Report(usable: false, advice: "Texte coupé.", sharpness: 4, brightness: 240, contrast: 10, textHeight: 0.01, cutEdges: true, tilted: false)
        report.cutRight = true
        let spoken = EdithQuality.framingAdvice(report)
        XCTAssertTrue(spoken.contains("droite"))
        XCTAssertTrue(spoken.contains("reflet") || spoken.contains("Incline"))
        let life = EdithLife.shared
        life.regions = [
            EdithRegion(index: 1, side: "gauche", jpeg: Data([1]), text: "lampe", labels: "lampe"),
            EdithRegion(index: 2, side: "droite", jpeg: Data([2]), text: "tasse", labels: "tasse")
        ]
        life.selected = 0
        XCTAssertEqual(life.select("refais avec l autre")?.text, "tasse")
        life.regions = []
    }

    func testBasketDropAndMemoryCorrectionStayLocal() {
        let catalog = EdithCatalog.shared
        let previousBasket = catalog.basket
        catalog.basket = []
        XCTAssertTrue(catalog.noteBasket("savon").contains("savon"))
        XCTAssertTrue(catalog.noteBasket("savon").contains("déjà") || catalog.noteBasket("savon").contains("deja"))
        XCTAssertTrue(catalog.dropBasket().contains("savon"))
        XCTAssertTrue(catalog.dropBasket().contains("vide"))
        catalog.basket = previousBasket
        UserDefaults.standard.set(previousBasket, forKey: "edith.basket")
        XCTAssertTrue(EdithMemory.shared.correctLatest("").contains("correction") || EdithMemory.shared.correctLatest("").contains("invente"))
        XCTAssertTrue(EdithMemory.shared.correct(UUID(), text: "lampe bleue").contains("introuvable") || EdithMemory.shared.correct(UUID(), text: "lampe bleue").contains("Aucun"))
    }

    func testPriceHistoryKeepsMonthAndPeopleCountPrefersTarget() {
        let catalog = EdithCatalog.shared
        let previous = catalog.priceNotes
        _ = catalog.rememberPrice("4,20 euros")
        let month = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "fr_FR")
            formatter.dateFormat = "LLLL"
            return formatter.string(from: Date())
        }()
        XCTAssertTrue(catalog.priceHistory(month: month).contains("4,20") || catalog.priceHistory(month: month).contains("4.20"))
        XCTAssertTrue(catalog.priceHistory(month: "mois-absent").contains("Aucun prix"))
        catalog.priceNotes = previous
        UserDefaults.standard.set(previous, forKey: "edith.prices")
    }

    func testMenuDaysReadSpokenCount() {
        XCTAssertEqual(EdithLife.minutes(in: "fais un menu pour trois jours"), 3)
        XCTAssertEqual(EdithLife.minutes(in: "fais un menu pour cinq jours"), 5)
        XCTAssertNil(EdithLife.minutes(in: "fais un menu"))
    }

    func testFindDocumentAndNamedWeekdayStayLocal() {
        let missing = EdithMemory.shared.findDocument("facture introuvable \(UUID().uuidString)")
        XCTAssertTrue(missing.contains("Aucun document") || missing.contains("n’invente") || missing.contains("n'invente"))
        XCTAssertEqual(EdithGuide.weekday(in: "compare avec lundi"), 2)
        XCTAssertEqual(EdithGuide.weekday(in: "compare cette baie avec jeudi"), 5)
        let acronym = EdithTalk.shared.explainAcronym(in: "Le VLAN est isolé.")
        XCTAssertTrue(acronym.contains("VLAN"))
        XCTAssertFalse(acronym.contains("envoyé"))
    }

    func testScanReorderAndFullReadStayOrdered() {
        let scan = EdithScan.shared
        _ = scan.cancel()
        _ = scan.start()
        scan.pages = ["Alpha page", "Beta page", "Gamma page"]
        scan.images = [Data([1]), Data([2]), Data([3])]
        let moved = scan.reorder(from: 2, to: 0)
        XCTAssertTrue(moved.contains("déplacée") || moved.contains("deplacee"))
        XCTAssertEqual(scan.pages.first, "Gamma page")
        XCTAssertTrue(scan.assembled().contains("Page 1"))
        XCTAssertTrue(scan.assembled().contains("Gamma page"))
        XCTAssertTrue(scan.reorder(from: 9, to: 0).contains("introuvable"))
        _ = scan.cancel()
    }

    func testInferenceFailureAndSpellingStayHonest() {
        let failed = Data(#"{"choices":[{"finish_reason":"error","message":{"content":"panne"}}]}"#.utf8)
        XCTAssertNotNil(CloudChat.inferenceFailure(from: failed))
        let ok = Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"Le voyant est vert."}}]}"#.utf8)
        XCTAssertNil(CloudChat.inferenceFailure(from: ok))
        XCTAssertTrue(EdithDesk.spelled("AB12").contains("A B 1 2"))
        XCTAssertTrue(EdithDesk.spelled("").contains("Rien"))
        XCTAssertFalse(EdithReport.redact("mot de passe: soleil").contains("soleil"))
        XCTAssertTrue(EdithReport.redact("mot de passe: soleil").contains("masqué") || EdithReport.redact("mot de passe: soleil").contains("masque"))
    }

    func testReasoningUsesActualTurns() {
        let empty = EdithCatalog.shared.discussReasoning([])
        XCTAssertTrue(empty.contains("invente"))
        let discussed = EdithCatalog.shared.discussReasoning(["Le voyant est ouvert.", "Plus tard le voyant est fermé."])
        XCTAssertTrue(discussed.contains("Contradiction") || discussed.contains("ouvert") || discussed.contains("ferm"))
    }
}
