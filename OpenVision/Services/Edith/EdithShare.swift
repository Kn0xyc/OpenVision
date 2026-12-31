import Foundation
import UIKit

@MainActor
final class EdithShare {
    static let shared = EdithShare()
    private(set) var jpeg: Data?
    private(set) var receivedAt: Date?

    private var file: URL {
        URL.applicationSupportDirectory.appendingPathComponent("edith-v3/share.jpg")
    }

    private init() {
        jpeg = try? Data(contentsOf: file)
        if jpeg != nil { receivedAt = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
    }

    @discardableResult
    func accept(_ url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data),
              let compact = EdithDesk.jpeg(data, edge: 2560) ?? image.jpegData(compressionQuality: 0.86) else {
            return false
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try compact.write(to: file, options: [.atomic, .completeFileProtection])
            jpeg = compact
            receivedAt = Date()
            return true
        } catch {
            return false
        }
    }

    func clear() {
        jpeg = nil
        receivedAt = nil
        try? FileManager.default.removeItem(at: file)
    }
}
