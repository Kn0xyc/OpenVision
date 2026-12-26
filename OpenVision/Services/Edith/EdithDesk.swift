import Foundation
import UIKit
import Vision
import EventKit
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
        case "failed": return "Échec ou délai dépassé"
        default: return "Expirée ou introuvable"
        }
    }
}

private struct EdithArchive: Codable {
    var entries: [EdithEntry] = []
    var jobs: [EdithJob] = []
}

@MainActor
final class EdithDesk: ObservableObject {
    static let shared = EdithDesk()
    @Published private var archive = EdithArchive()
    @Published var photos: [Data] = []
    @Published var inspection = false
    @Published var busy = false
    @Published var message = ""
    @Published var draft = ""
    @Published var lastRead = ""
    var entries: [EdithEntry] { archive.entries }
    var jobs: [EdithJob] { archive.jobs }
    @Published var suggestion = ""
    private let eventStore = EKEventStore()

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

    static func jpeg(_ data: Data, edge: CGFloat = 1600) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0 else { return nil }
        let ratio = min(1, edge / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    nonisolated static func read(_ data: Data) async throws -> String {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.recognitionLanguages = ["fr-FR", "en-US"]
        let codes = VNDetectBarcodesRequest()
        try VNImageRequestHandler(data: data, options: [:]).perform([text, codes])
        let lines = text.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        let tags = codes.results?.compactMap { $0.payloadStringValue } ?? []
        return (tags + lines).joined(separator: "\n")
    }

    func request(_ id: String? = nil, method: String, prompt: String? = nil) async throws -> EdithJob? {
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
        let (data, response) = try await URLSession.shared.data(for: request)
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
        busy = true
        defer { busy = false }
        do {
            guard let job = try await request(method: "POST", prompt: draft) else { return }
            draft = ""
            var next = archive
            next.jobs.insert(job, at: 0)
            try persist(next)
            message = "Mission acceptée par le relais."
        } catch { message = "Envoi ou suivi non confirmé. Vérifie le relais V3 avant de réessayer." }
    }

    func cancel(_ job: EdithJob) async {
        do {
            if job.pending { _ = try await request(job.id, method: "DELETE") }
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
                if !update.pending { UINotificationFeedbackGenerator().notificationOccurred(.success) }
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
            while index < layout.numberOfGlyphs {
                let box = NSTextContainer(size: area.size)
                layout.addTextContainer(box)
                let range = layout.glyphRange(for: box)
                guard range.length > 0 else { break }
                pdf.beginPage()
                layout.drawGlyphs(forGlyphRange: range, at: area.origin)
                index = NSMaxRange(range)
            }
            for (i, data) in images.enumerated() {
                guard let image = UIImage(data: data) else { continue }
                pdf.beginPage()
                ("Vue \(i + 1)" as NSString).draw(at: CGPoint(x: 42, y: 25), withAttributes: [.foregroundColor: UIColor.black])
                let ratio = min(area.width / image.size.width, area.height / image.size.height)
                image.draw(in: CGRect(x: 42, y: 54, width: image.size.width * ratio, height: image.size.height * ratio))
            }
        }
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}
