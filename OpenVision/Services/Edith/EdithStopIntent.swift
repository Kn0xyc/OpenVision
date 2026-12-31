import AppIntents
import Foundation

extension Notification.Name {
    static let edithStopSession = Notification.Name("edith.stopSession")
    static let edithOpenTab = Notification.Name("edith.openTab")
}

struct EdithStopIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Arrêter Édith"
    static var description = IntentDescription("Arrête la session vocale d’Édith.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .edithStopSession, object: nil)
        return .result()
    }
}
