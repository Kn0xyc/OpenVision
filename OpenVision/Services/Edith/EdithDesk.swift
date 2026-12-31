import Foundation
import UIKit
import Vision
import EventKit
import NaturalLanguage
import BackgroundTasks
import UserNotifications
import SwiftUI

struct EdithEntry: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    var text: String
    var jpeg: Data?
}

struct EdithJob: Identifiable, Codable {
    let id: String
    let status: String
    let result: String
    var pending: Bool { status == "queued" || status == "running" }
    var label: String {
        switch status {
        case "queued": return "En attente"
        case "running": return "En cours"
        case "done": return "Terminée"
        case "cancelled": return "Annulée"
        case "failed": return "Échec ou délai dépassé"
        default: return "Expirée ou introuvable"
        }
    }
}

private struct EdithArchive: Codable {
    var entries: [EdithEntry] = []
    var jobs: [EdithJob] = []
    var steps: [String]?
    var cursor: Int?
}

@MainActor
final class EdithDesk: ObservableObject {
    static let shared = EdithDesk()
    @Published private var archive = EdithArchive()
    @Published var results: [EdithHit] = []
    @Published var monitoring = ""
    @Published var photos: [Data] = []
    @Published var inspection = false
    @Published var busy = false
    @Published var message = ""
    @Published var draft = ""
    @Published var lastRead = ""
    @Published var visualMatches: [UUID] = []
    @Published var reference = ""
    @Published var comparison = ""
    @Published var stepDraft = ""
    var steps: [String] { archive.steps ?? [] }
    var cursor: Int { min(steps.count, max(0, archive.cursor ?? 0)) }
    var currentStep: String {
        guard !steps.isEmpty else { return "Prépare ta liste dans Terrain." }
        guard cursor < steps.count else { return "Liste terminée." }
        return "Étape \(cursor + 1) sur \(steps.count). \(steps[cursor])"
    }

    func moveStep(_ offset: Int) -> String {
        guard !steps.isEmpty else { return currentStep }
        var next = archive
        next.cursor = min(steps.count, max(0, cursor + offset))
        do { try persist(next); return currentStep }
        catch { return "Progression non enregistrée. Déverrouille l’iPhone." }
    }

    func saveSteps(clear: Bool = false) {
        let lines = stepDraft.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard clear || !lines.isEmpty else { message = "Indique une étape par ligne."; return }
        var next = archive
        next.steps = clear ? nil : lines
        next.cursor = 0
        do {
            try persist(next)
            if !clear { stepDraft = "" }
            message = clear ? "Liste effacée." : "Liste enregistrée sur cet iPhone."
        } catch { message = "Liste non enregistrée. Vérifie le stockage." }
    }

    func compareReadings(_ text: String) -> String {
        guard !reference.isEmpty else { return "Prends une référence d’abord." }
        guard !text.isEmpty else { return "Deuxième lecture illisible. Recommence." }
        comparison = Self.differences(reference, text)
        return comparison
    }

    nonisolated static func differences(_ before: String, _ after: String) -> String {
        // Preserve signs, case, punctuation, duplicates and digits. Ignore line order.
        func lines(_ value: String) -> [String] {
            value.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        func extras(_ a: [String], _ b: [String]) -> [String] {
            var counts: [String: Int] = [:]
            for line in b { counts[line, default: 0] += 1 }
            return a.filter { line in
                guard counts[line, default: 0] > 0 else { return true }
                counts[line, default: 0] -= 1
                return false
            }
        }
        let a = lines(before), b = lines(after)
        guard !a.isEmpty, !b.isEmpty else { return "Lecture insuffisante pour comparer." }
        let added = extras(b, a), removed = extras(a, b)
        if added.isEmpty && removed.isEmpty { return "Les mêmes lignes ont été reconnues." }
        var parts = ["Écarts de lecture à vérifier sur place."]
        if !added.isEmpty { parts.append("Nouvelles lignes (\(added.count))\n" + added.joined(separator: "\n")) }
        if !removed.isEmpty { parts.append("Lignes non retrouvées (\(removed.count))\n" + removed.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }
    var entries: [EdithEntry] { archive.entries }
    var jobs: [EdithJob] { archive.jobs }
    @Published var suggestion = ""
    private let eventStore = EKEventStore()

    func imminent() -> (String, Int)? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let now = Date()
        let query = eventStore.predicateForEvents(withStart: now, end: now.addingTimeInterval(900), calendars: nil)
        guard let event = eventStore.events(matching: query)
            .filter({ !$0.isAllDay && $0.startDate > now })
            .min(by: { $0.startDate < $1.startDate }) else { return nil }
        return (event.calendarItemIdentifier + String(event.startDate.timeIntervalSince1970), max(1, Int(ceil(event.startDate.timeIntervalSince(now)/60))))
    }

    func nextEvent() -> String {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return "" }
        let now = Date()
        let query = eventStore.predicateForEvents(withStart: now, end: now.addingTimeInterval(86400), calendars: nil)
        guard let event = eventStore.events(matching: query)
            .filter({ !$0.isAllDay && $0.startDate >= now })
            .min(by: { $0.startDate < $1.startDate }) else { return "Aucun rendez-vous dans les prochaines 24 heures." }
        return "Prochain rendez-vous dans \(max(1, Int(event.startDate.timeIntervalSince(now)/60))) minutes."
    }

    func recordIntent(_ intent: String) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "edith.habits") else { return }
        let hour = Calendar.current.component(.hour, from: Date()) / 4
        let key = "edith.counts.\(hour)"
        var counts = defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
        counts[intent, default: 0] += 1
        defaults.set(counts, forKey: key)
        if let favorite = counts.max(by: { $0.value < $1.value }), favorite.value >= 3 {
            suggestion = "À cette heure, tu utilises souvent « \(favorite.key) »."
        }
    }

    func resetHabits() {
        for i in 0..<6 { UserDefaults.standard.removeObject(forKey: "edith.counts.\(i)") }
        suggestion = ""
    }

    private var polling = false
    private var locked = false
    private let file = URL.applicationSupportDirectory.appendingPathComponent("edith-v3/archive.json")

    private init() {
        do {
            var dir = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try dir.setResourceValues(flags)
            if FileManager.default.fileExists(atPath: file.path) {
                archive = try JSONDecoder().decode(EdithArchive.self, from: Data(contentsOf: file))
            }
        } catch {
            locked = true
            message = "Archive inaccessible. Déverrouille l’iPhone et relance l’application."
        }
    }

    private func persist(_ next: EdithArchive) throws {
        guard !locked else { throw CocoaError(.fileReadNoPermission) }
        try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
        archive = next
    }

    func remember(_ text: String, image: Data? = nil) throws {
        var next = archive
        guard next.entries.count < 100 else { throw CocoaError(.fileWriteOutOfSpace) }
        next.entries.insert(EdithEntry(text: text, jpeg: image), at: 0)
        try persist(next)
    }

    func remove(_ entry: EdithEntry) {
        var next = archive
        next.entries.removeAll { $0.id == entry.id }
        do { try persist(next) } catch { message = "Suppression impossible." }
    }

    func matches(_ query: String) -> [EdithEntry] {
        let terms = Self.normalize(query).split(separator: " ").map(String.init)
        return entries.filter { e in
            let text = Self.normalize(e.text)
            return terms.allSatisfy { text.contains($0) }
        }
    }

    nonisolated static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    nonisolated static func spelled(_ text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "Rien à épeler." }
        return clean.prefix(48).map(String.init).joined(separator: " ")
    }

    nonisolated static func speakable(_ text: String) -> String {
        var value = EdithReport.redact(text)
        value = value.replacingOccurrences(of: #"```[\s\S]*?```"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"https?://\S+"#, with: "lien", options: .regularExpression)
        value = value.replacingOccurrences(of: #"[*_`#>]{1,}"#, with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: #"\{[^{}]{0,240}\}"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"\p{Emoji_Presentation}"#, with: "", options: .regularExpression)
        let cleaned = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Réponse reçue, sans lecture brute des éléments techniques." : cleaned
    }

    static func jpeg(_ data: Data, edge: CGFloat = 1600) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0 else { return nil }
        let ratio = min(1, edge / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: edge > 1600 ? 0.94 : 0.8) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    nonisolated static func read(_ data: Data) async throws -> String {
        let lines = try await readText(data)
        let tags = try await readCodes(data)
        return (tags + (lines.isEmpty ? [] : [lines])).joined(separator: "\n")
    }

    nonisolated static func readText(_ data: Data) async throws -> String {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.minimumTextHeight = 0.006
        text.usesLanguageCorrection = false
        text.recognitionLanguages = ["fr-FR", "en-US"]
        try VNImageRequestHandler(data: data, options: [:]).perform([text])
        return (text.results?.compactMap { $0.topCandidates(1).first?.string } ?? []).joined(separator: "\n")
    }

    nonisolated static func readCodes(_ data: Data) async throws -> [String] {
        let codes = VNDetectBarcodesRequest()
        try VNImageRequestHandler(data: data, options: [:]).perform([codes])
        return codes.results?.compactMap { $0.payloadStringValue } ?? []
    }

    func request(_ id: String? = nil, method: String, prompt: String? = nil) async throws -> EdithJob? {
        if EdithPrivacy.offline { throw URLError(.notConnectedToInternet) }
        let config = SettingsManager.shared.settings
        guard let base = HermesService.apiBase(from: config.hermesServerURL),
              base.scheme == "https", !config.hermesAPIKey.isEmpty else { throw URLError(.badURL) }
        var url = base.appendingPathComponent("edith/missions")
        if let id { url.appendPathComponent(id) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue("Bearer " + config.hermesAPIKey, forHTTPHeaderField: "Authorization")
        request.setValue(HermesService.sessionKey, forHTTPHeaderField: "X-Hermes-Session-Key")
        if let prompt {
            request.httpBody = try JSONEncoder().encode(["prompt": prompt])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await HermesService.lockedSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 404, let id { return EdithJob(id: id, status: "expired", result: "") }
        if status == 204 && method == "DELETE" { return nil }
        guard status == 200 || status == 202 else { throw URLError(.badServerResponse) }
        let job = try JSONDecoder().decode(EdithJob.self, from: data)
        guard job.id.count == 32, job.id.allSatisfy({ $0.isHexDigit }), id == nil || job.id == id else {
            throw URLError(.cannotParseResponse)
        }
        return job
    }

    func submit() async {
        guard !busy, !locked, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if UserDefaults.standard.bool(forKey: "edith.missionUncertain") {
            message = "L’envoi précédent n’est pas confirmé. Je ne relance pas. Consulte l’état des missions."
            return
        }
        busy = true
        defer { busy = false }
        do {
            guard let job = try await request(method: "POST", prompt: draft) else { return }
            draft = ""
            UserDefaults.standard.set(false, forKey: "edith.missionUncertain")
            var next = archive
            next.jobs.insert(job, at: 0)
            try persist(next)
            message = "Mission acceptée par le relais."
            await scheduleFollowup(job)
        } catch {
            UserDefaults.standard.set(true, forKey: "edith.missionUncertain")
            message = "Envoi ou suivi non confirmé. Je ne relance pas automatiquement."
        }
    }

    func cancel(_ job: EdithJob) async {
        do {
            if job.pending { _ = try await request(job.id, method: "DELETE") }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [job.id])
            var next = archive
            next.jobs.removeAll { $0.id == job.id }
            try persist(next)
            message = job.pending ? "Suivi interrompu. Une action déjà lancée peut se poursuivre." : "Résultat retiré de l’iPhone."
        } catch { message = "Interruption non confirmée." }
    }

    func refresh() async {
        guard !polling else { return }
        polling = true
        defer { polling = false }
        for job in jobs where job.pending {
            do {
                guard let update = try await request(job.id, method: "GET"),
                      let index = jobs.firstIndex(where: { $0.id == job.id }),
                      update.status != job.status else { continue }
                var next = archive
                next.jobs[index] = update
                try persist(next)
                message = "Mission · \(update.label)"
                if !update.pending {
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [job.id])
                    if UIApplication.shared.applicationState == .active {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } else if UserDefaults.standard.bool(forKey: "edith.notifications") {
                        let content = UNMutableNotificationContent()
                        content.title = "Édith"
                        content.body = "Mission · " + update.label
                        try? await UNUserNotificationCenter.current().add(.init(identifier: job.id, content: content, trigger: nil))
                    }
                }
            } catch { message = "Relais indisponible. Le suivi reprendra sans renvoyer la mission." }
        }
    }

    static func pdf(_ report: String, images: [Data]) throws -> URL {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let area = page.insetBy(dx: 42, dy: 54)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Edith-\(UUID().uuidString).pdf")
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { pdf in
            let storage = NSTextStorage(string: report, attributes: [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.black])
            let layout = NSLayoutManager()
            storage.addLayoutManager(layout)
            var index = 0
            var pageNumber = 0
            let footer: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.darkGray]
            while index < layout.numberOfGlyphs {
                let box = NSTextContainer(size: area.size)
                layout.addTextContainer(box)
                let range = layout.glyphRange(for: box)
                guard range.length > 0 else { break }
                pdf.beginPage()
                pageNumber += 1
                layout.drawGlyphs(forGlyphRange: range, at: area.origin)
                ("Page \(pageNumber) · Édith" as NSString).draw(at: CGPoint(x: 42, y: 812), withAttributes: footer)
                index = NSMaxRange(range)
            }
            for (i, data) in images.enumerated() {
                guard let image = UIImage(data: data) else { continue }
                pdf.beginPage()
                pageNumber += 1
                ("Vue \(i + 1) · page \(pageNumber)" as NSString).draw(at: CGPoint(x: 42, y: 25), withAttributes: [.foregroundColor: UIColor.black])
                let ratio = min(area.width / max(image.size.width, 1), area.height / max(image.size.height, 1))
                image.draw(in: CGRect(x: 42, y: 54, width: image.size.width * ratio, height: image.size.height * ratio))
                ("Page \(pageNumber) · Édith" as NSString).draw(at: CGPoint(x: 42, y: 812), withAttributes: footer)
            }
            if pageNumber == 0 {
                pdf.beginPage()
                ("Rapport vide. Aucun contenu n’a été inventé." as NSString).draw(at: CGPoint(x: 42, y: 54), withAttributes: [.foregroundColor: UIColor.black])
            }
        }
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}


struct EdithHit: Codable, Identifiable {
    let id: String
    let text: String
    let jpeg: Data?
    let score: Double
}

extension EdithDesk {
    func scheduleRefresh() {
        guard jobs.contains(where: { $0.pending }), UserDefaults.standard.bool(forKey: "edith.notifications") else { return }
        let request = BGAppRefreshTaskRequest(identifier: "edith.missions")
        request.earliestBeginDate = Date().addingTimeInterval(300)
        try? BGTaskScheduler.shared.submit(request)
    }

    func scheduleFollowup(_ job: EdithJob) async {
        guard UserDefaults.standard.bool(forKey: "edith.notifications") else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Édith"
        content.body = "Pense à consulter le suivi de ta mission."
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 660, repeats: false)
        try? await center.add(.init(identifier: job.id, content: content, trigger: trigger))
        scheduleRefresh()
    }

    func memory(_ method: String, entry: EdithEntry? = nil, query: String = "", deleteID: String? = nil, similar: Data? = nil) async {
        if EdithPrivacy.offline { message = EdithPrivacy.refuseRemote("La mémoire serveur"); return }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let config = SettingsManager.shared.settings
        guard let base = HermesService.apiBase(from: config.hermesServerURL), base.scheme == "https",
              !config.hermesAPIKey.isEmpty else { message = "Configure le relais Hermes HTTPS."; return }
        do {
            var text = entry?.text ?? query
            if let data = entry?.jpeg {
                let labels = await Self.categories(data)
                if !labels.isEmpty { text += "\n" + labels }
            }
            let embedding = text.isEmpty ? nil : NLEmbedding.sentenceEmbedding(for: .french)
            var body: [String: Any] = ["text": text]
            if let entry {
                body["id"] = entry.id.uuidString.lowercased()
                if let jpeg = entry.jpeg { body["jpeg"] = jpeg.base64EncodedString() }
            }
            if let data = entry?.jpeg ?? similar {
                if let visual = await Self.visualIndex(data) { body["visual"] = visual }
                else if similar != nil { message = "Index visuel indisponible."; return }
            }
            if let deleteID { body["id"] = deleteID }
            if let embedding, let vector = embedding.vector(for: text) {
                body["vector"] = vector
                body["version"] = embedding.revision
            }
            var req = URLRequest(url: base.appendingPathComponent("edith/memory"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = method
            req.setValue("Bearer " + config.hermesAPIKey, forHTTPHeaderField: "Authorization")
            req.setValue(HermesService.sessionKey, forHTTPHeaderField: "X-Hermes-Session-Key")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (response, status) = try await HermesService.lockedSession.data(for: req)
            let code = (status as? HTTPURLResponse)?.statusCode ?? 0
            guard code == (method == "POST" ? 200 : 204) else { message = RelayProblem.http(code).reason; return }
            switch method {
            case "POST":
                results = try JSONDecoder().decode([EdithHit].self, from: response)
                message = "\(results.count) résultat(s) sur le serveur" + (similar != nil ? " · Ressemblance visuelle" : body["vector"] == nil ? " · Recherche textuelle" : " · Recherche sémantique")
            case "PUT": message = "Souvenir enregistré sur le serveur."
            default: results.removeAll { $0.id == deleteID }; message = "Copie serveur supprimée."
            }
        } catch { message = "Mémoire inaccessible. Vérifie le relais 3.1 et la connexion." }
    }

    nonisolated static func visualIndex(_ data: Data) async -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        guard let feature = request.results?.first, feature.elementType == .float,
              feature.elementCount > 0, feature.elementCount <= 4096 else { return nil }
        return feature.data.withUnsafeBytes { bytes in
            (0..<feature.elementCount).map { bytes.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Float>.size, as: Float.self) }
        }
    }

    // Compare on device. Never transmit the query frame or infer object identity.
    nonisolated static func nearestViews(_ frame: Data, samples: [UUID: Data]) async -> [UUID] {
        guard let query = await visualIndex(frame) else { return [] }
        var distances: [(UUID, Float)] = []
        for (id, data) in samples {
            guard !Task.isCancelled else { return [] }
            guard let item = await visualIndex(data), item.count == query.count else { continue }
            var distance: Float = 0
            for i in item.indices {
                let delta = item[i] - query[i]
                distance += delta * delta
            }
            if distance.isFinite { distances.append((id, distance)) }
        }
        return distances.sorted { $0.1 < $1.1 }.prefix(3).map { $0.0 }
    }

    nonisolated static func categories(_ data: Data) async -> String {
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        return (request.results ?? []).prefix(3).filter { $0.confidence > 0.3 }.map(\.identifier).joined(separator: ", ")
    }
}


extension EdithDesk {
    func setNotifications(_ enabled: Bool) {
        if enabled {
            Task {
                let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
                if allowed {
                    for job in jobs where job.pending { await scheduleFollowup(job) }
                } else { message = "Notifications refusées dans les réglages iOS." }
            }
        } else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: "edith.missions")
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: jobs.map(\.id))
        }
    }
}

actor EdithTracker {
    private var sequence = VNSequenceRequestHandler()
    private var target: VNDetectedObjectObservation?
    private var generation: UUID?
    private var failures = 0

    func track(_ jpeg: Data, id: UUID) -> String {
        if generation != id {
            sequence = VNSequenceRequestHandler()
            generation = id
            failures = 0
            target = VNDetectedObjectObservation(boundingBox: CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3))
        }
        guard let target else { return "Objet perdu" }
        let request = VNTrackObjectRequest(detectedObjectObservation: target)
        request.trackingLevel = .fast
        do {
            try sequence.perform([request], onImageData: jpeg)
            if let box = request.results?.first as? VNDetectedObjectObservation, box.confidence > 0.45 {
                self.target = box
                failures = 0
                let x = box.boundingBox.midX
                if x < 0.32 { return "Objet à gauche" }
                if x > 0.68 { return "Objet à droite" }
                return "Objet centré"
            }
        } catch { self.target = nil }
        failures += 1
        if failures >= 3 { self.target = nil; return "Objet perdu" }
        return ""
    }
}
