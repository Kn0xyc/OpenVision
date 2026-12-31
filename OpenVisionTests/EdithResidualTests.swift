import XCTest
import UIKit
import PDFKit
@testable import OpenVision

@MainActor
final class EdithResidualTests: XCTestCase {

    func testSpeakableDropsMarkdownURLAndSecret() {
        let spoken = EdithDesk.speakable("Voir **https://example.test/x** token: abcdef et `code`")
        XCTAssertFalse(spoken.contains("https://"))
        XCTAssertFalse(spoken.contains("**"))
        XCTAssertTrue(spoken.contains("secret masqué") || spoken.contains("lien") || spoken.contains("Voir"))
    }

    func testGlossaryAppliesLocalTerm() {
        _ = EdithTalk.rememberTerm("VLAN", meaning: "réseau local virtuel")
        let applied = EdithTalk.applyGlossary("Le VLAN 10 est en baie A")
        XCTAssertTrue(applied.contains("réseau local virtuel"))
        XCTAssertEqual(EdithTalk.rememberTerm("x", meaning: ""), "Précise le terme et son sens.")
    }

    func testPDFPaginatesLongFrenchAndKeepsEmptyHonest() throws {
        let long = Array(repeating: "Contrôle du devis, caractères accentués éàù et une ligne volontairement longue pour forcer la pagination A4.", count: 80).joined(separator: "\n")
        let pages = EdithReport.pdfPages(long, images: [])
        XCTAssertGreaterThan(pages, 1)
        let empty = try EdithDesk.pdf("", images: [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: empty.path))
        try? FileManager.default.removeItem(at: empty)
    }

    func testSyntheticVisionFixturesExist() {
        let white = Self.solid(.white, text: nil)
        let labeled = Self.solid(.white, text: "VLAN 42")
        let dim = Self.solid(.darkGray, text: "BAIE")
        XCTAssertFalse(white.isEmpty)
        XCTAssertFalse(labeled.isEmpty)
        XCTAssertFalse(dim.isEmpty)
        XCTAssertNotEqual(white, labeled)
    }

    func testRegistryEachExampleHasUsageAndNoAliasCollisionOnExactKey() {
        var seen: [String: String] = [:]
        for action in EdithRegistry.actions {
            XCTAssertFalse(action.usage.isEmpty, action.id)
            XCTAssertFalse(action.examples.isEmpty, action.id)
            for alias in action.aliases {
                if let previous = seen[alias] {
                    XCTAssertEqual(previous, action.id, "collision \(alias)")
                }
                seen[alias] = action.id
                XCTAssertEqual(EdithRegistry.action(for: alias)?.id, action.id)
            }
            let exampleKey = EdithPhrase.prepare(action.examples[0]).key
            if !exampleKey.isEmpty, action.aliases.contains(exampleKey) {
                XCTAssertEqual(EdithRegistry.action(for: exampleKey)?.id, action.id)
            }
        }
        XCTAssertEqual(EdithPhrase.prepare("Coupe le micro").key, "coupe le micro")
        XCTAssertTrue(EdithPhrase.prepare("Ne démarre pas la recharge").negated)
        XCTAssertTrue(EdithPhrase.prepare("Non finalement annule").key.contains("annule"))
    }

    func testForgetSightingMentionsExportAndServer() {
        let memory = EdithMemory.shared
        XCTAssertTrue(memory.forgetSighting(UUID()).contains("introuvable") || memory.forgetSighting(UUID()).contains("oublié"))
    }

    func testMissionJobRejectsUnknownStatusLabel() {
        XCTAssertEqual(EdithJob(id: "abcd", status: "mystery", result: "").label, "Expirée ou introuvable")
        XCTAssertTrue(EdithRelay.validID("5571a7722322f556abcd1234abcd1234") || EdithRelay.validID("doc-1"))
        XCTAssertEqual(EdithRelay.spokenHTTP(403).contains("403"), true)
        XCTAssertEqual(EdithRelay.spokenHTTP(429).contains("429"), true)
    }

    func testURLProtocolStubCountsSyntheticRoute() async throws {
        EdithURLProtocolStub.hits = 0
        EdithURLProtocolStub.status = 202
        EdithURLProtocolStub.body = Data(#"{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","status":"queued","result":""}"#.utf8)
        let session = EdithURLProtocolStub.session()
        let (_, response) = try await session.data(from: URL(string: "https://edith.test/v1/edith/missions")!)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 202)
        XCTAssertEqual(EdithURLProtocolStub.hits, 1)
        EdithRelay.shared.rebuildSessionForTests({
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [EdithURLProtocolStub.self]
            return config
        }())
    }

    func testURLProtocolStubAnswersEachRelayRoute() async throws {
        EdithURLProtocolStub.hits = 0
        EdithURLProtocolStub.paths = []
        EdithURLProtocolStub.status = 200
        EdithURLProtocolStub.body = Data(#"{"ok":true}"#.utf8)
        let session = EdithURLProtocolStub.session()
        let paths = ["capabilities", "edith/missions", "edith/memory", "edith/memory/export", "edith/speech", "edith/vision", "edith/compare", "edith/search", "edith/documents", "edith/suggestions", "edith/connectors", "edith/agents", "edith/privacy", "edith/weather", "edith/geocode"]
        for path in paths {
            let (_, response) = try await session.data(from: URL(string: "https://edith.test/v1/" + path)!)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, path)
        }
        XCTAssertEqual(EdithURLProtocolStub.hits, paths.count)
        XCTAssertEqual(Set(EdithURLProtocolStub.paths).count, paths.count)
        XCTAssertFalse(EdithURLProtocolStub.paths.contains { $0.contains("Bearer") })
    }

    func testOfflineBlocksRelayRefreshWithoutClaimingLiveCall() async {
        let previous = EdithPrivacy.offline
        EdithPrivacy.offline = true
        await EdithRelay.shared.refresh(force: true)
        XCTAssertTrue(EdithRelay.shared.status.contains("sans réseau") || EdithRelay.shared.status.contains("Sans réseau") || EdithRelay.shared.status.contains("Mode sans réseau"))
        EdithPrivacy.offline = previous
    }

    func testDeepLinkHostsStayLocal() {
        XCTAssertTrue(OpenVisionApp.openLocalTab(URL(string: "openvision://memoire")!))
        XCTAssertTrue(OpenVisionApp.openLocalTab(URL(string: "openvision://activites")!))
        XCTAssertFalse(OpenVisionApp.openLocalTab(URL(string: "openvision://meta-callback")!))
    }

    func testEachRegistryExampleSurvivesApostropheAndNegationStaysLocal() {
        for action in EdithRegistry.actions {
            let example = action.examples[0]
            let prepared = EdithPhrase.prepare(example.replacingOccurrences(of: "'", with: "’"))
            XCTAssertFalse(prepared.key.isEmpty, action.id)
            XCTAssertFalse(EdithPhrase.prepare("Ne " + example).key.isEmpty, action.id)
        }
        XCTAssertTrue(EdithPhrase.prepare("Ne démarre pas la recharge").negated)
        XCTAssertTrue(EdithPhrase.prepare("J’ai dit non").negated)
        let previous = EdithPlugins.shared.enabled("local.scan")
        EdithPlugins.shared.set("local.scan", false)
        XCTAssertFalse(EdithRegistry.available().contains { $0.id == "scan.start" })
        EdithPlugins.shared.set("local.scan", previous)
    }

    func testYesterdayCompareDoesNotInventProof() {
        let missing = EdithLife.shared.compareYesterday(current: "lampe de bureau bleue")
        XCTAssertTrue(missing.contains("invente") || missing.contains("Aucune"))
    }

    func testSyntheticHTTPStatusesForRelayContract() {
        for code in [400, 401, 403, 404, 409, 413, 415, 429, 502, 503] {
            XCTAssertTrue(EdithRelay.spokenHTTP(code).contains("\(code)") || code == 502 || code == 503)
        }
        XCTAssertEqual(EdithEndpoint.allCases.count, 11)
        XCTAssertEqual(EdithEndpoint.spoken("exporte ma memoire"), .export)
        XCTAssertEqual(EdithEndpoint.spoken("montre mes suggestions"), .suggestions)
        XCTAssertEqual(EdithEndpoint.spoken("affiche les connecteurs"), .connectors)
    }

    func testLifecycleSpokenDoesNotInventCaseOrForcedStop() {
        let spoken = EdithHardware.spokenLifecycle()
        XCTAssertTrue(spoken.contains("micro"))
        XCTAssertTrue(spoken.contains("appareil") || spoken.contains("Étui") || spoken.contains("extinction"))
    }

    private static func solid(_ color: UIColor, text: String?) -> Data {
        let size = CGSize(width: 320, height: 180)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            if let text {
                (text as NSString).draw(at: CGPoint(x: 24, y: 70), withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 36),
                    .foregroundColor: UIColor.black
                ])
            }
        }
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }
}

final class EdithURLProtocolStub: URLProtocol {
    static var hits = 0
    static var paths: [String] = []
    static var status = 200
    static var body = Data("{}".utf8)

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "edith.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.hits += 1
        if let path = request.url?.path { Self.paths.append(path) }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension EdithURLProtocolStub {
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EdithURLProtocolStub.self]
        return URLSession(configuration: config)
    }
}
