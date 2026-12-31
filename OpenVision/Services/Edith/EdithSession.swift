import ActivityKit
import UIKit

@MainActor
final class EdithSession {
    private var current: Activity<EdithActivity>?
    private var started = Date()

    init() {
        for previous in Activity<EdithActivity>.activities {
            Task { await previous.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func show(_ status: String?) {
        let enabled = UserDefaults.standard.object(forKey: "edith.live") as? Bool ?? true
        guard let status, enabled, ActivityAuthorizationInfo().areActivitiesEnabled else {
            end()
            return
        }
        let safe = Self.publicStatus(status)
        let content = ActivityContent(state: EdithActivity.ContentState(status: safe),
                                      staleDate: Date().addingTimeInterval(120))
        if let current, current.activityState == .active || current.activityState == .stale {
            Task { await current.update(content) }
        } else if UIApplication.shared.applicationState == .active {
            started = Date()
            current = try? Activity.request(attributes: EdithActivity(started: started),
                                            content: content, pushType: nil)
        }
    }

    func end() {
        if let previous = current {
            current = nil
            Task { await previous.end(nil, dismissalPolicy: .immediate) }
        }
        for leftover in Activity<EdithActivity>.activities where leftover.id != current?.id {
            Task { await leftover.end(nil, dismissalPolicy: .immediate) }
        }
    }

    static func publicStatus(_ status: String) -> String {
        let allowed = ["Connexion…", "À l’écoute…", "Réflexion…", "Réponse en cours…",
                       "Utilisation d’un outil…", "Vidéo en direct", "Écoute interrompue",
                       "Micro coupé", "Session en arrière-plan"]
        if allowed.contains(status) { return status }
        if status.localizedCaseInsensitiveContains("interrom") { return "Écoute interrompue" }
        if status.localizedCaseInsensitiveContains("écoute") { return "À l’écoute…" }
        return "Session Édith en cours"
    }
}
