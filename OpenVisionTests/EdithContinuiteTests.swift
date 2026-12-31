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
}
