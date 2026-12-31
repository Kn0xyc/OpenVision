// OpenVision - OpenVisionApp.swift
// App entry point with URL scheme handling for Meta AI registration

import SwiftUI
import BackgroundTasks
import MWDATCore

@main
struct OpenVisionApp: App {
    // MARK: - State Objects

    @StateObject private var settingsManager = SettingsManager.shared
    @StateObject private var glassesManager = GlassesManager.shared
    @StateObject private var conversationManager = ConversationManager.shared

    // MARK: - App Storage

    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    // MARK: - Initialization

    init() {
        // Show timer/alarm notifications even when the app is in the foreground.
        NotificationForegroundPresenter.shared.register()
        // Create the location manager on the main thread + warm the cache for contextual notes.
        LocationHelper.shared.prewarm()

        // Move the model store OUT of Caches before anything touches the hub. iOS may purge
        // Caches under storage pressure, which silently deleted downloaded model weights (the app
        // then re-downloaded ~GBs at "connecting…" time). Must run before any HubClient exists.
        GemmaLocalService.bootstrapModelStore()

        // Initialize Meta Wearables SDK
        do {
            try Wearables.configure()
            print("[OpenVisionApp] Wearables SDK configured")
        } catch {
            print("[OpenVisionApp] Failed to configure Wearables SDK: \(error)")
        }
        print("[OpenVisionApp] Initialized")
    }

    // MARK: - Body

    var body: some Scene {
        WindowGroup {
            Group {
                if hasCompletedOnboarding {
                    MainTabView()
                        .environmentObject(settingsManager)
                        .environmentObject(glassesManager)
                        .environmentObject(conversationManager)
                } else {
                    OnboardingView(hasCompletedOnboarding: $hasCompletedOnboarding)
                }
            }
            .preferredColorScheme(.dark)
            .alert("Jumelage Wi-Fi Aware", isPresented: Binding(get: { !glassesManager.pairingCode.isEmpty }, set: { _ in })) {
                Button("Confirmer le code") { glassesManager.answerPairing(true) }
                Button("Connexion classique", role: .cancel) { glassesManager.answerPairing(false) }
            } message: { Text("Vérifie ce code sur les lunettes avant de confirmer. \(glassesManager.pairingCode)") }
            .task {
                // Telemetry settings persist, but the sink lives in memory — without this a
                // relaunch (or a jetsam kill during a model switch) silently stopped pushing.
                MetricsCollector.shared.restoreAtLaunch()
            }
            .onOpenURL { url in
                if url.isFileURL {
                    Task { @MainActor in
                        _ = EdithShare.shared.accept(url)
                    }
                    return
                }
                if Self.openLocalTab(url) { return }
                handleURL(url)
            }
        }
        .backgroundTask(.appRefresh("edith.missions")) {
            await EdithDesk.shared.refresh()
            await EdithDesk.shared.scheduleRefresh()
        }
    }

    // MARK: - URL Handling

    /// Liens locaux Édith, sans consommer le retour Meta.
    static func openLocalTab(_ url: URL) -> Bool {
        let host = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let tab: String?
        switch host {
        case "edith", "voix": tab = "Édith"
        case "activites", "reunions": tab = "Activités"
        case "memoire": tab = "Mémoire"
        case "extensions", "plugins": tab = "Extensions"
        case "preferences", "reglages": tab = "Préférences"
        default: tab = nil
        }
        guard let tab else { return false }
        NotificationCenter.default.post(name: .edithOpenTab, object: tab)
        return true
    }

    /// Handle URL callback from Meta AI app for glasses registration
    private func handleURL(_ url: URL) {
        print("[OpenVisionApp] Received URL: \(url)")

        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
                print("[OpenVisionApp] URL handled successfully")
            } catch {
                print("[OpenVisionApp] Error handling URL: \(error)")
            }
        }
    }
}
