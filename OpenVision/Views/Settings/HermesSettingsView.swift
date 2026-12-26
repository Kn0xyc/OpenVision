// OpenVision - HermesSettingsView.swift
// Hermes Agent backend configuration: the API server address and key, or a sign-in to the Hermes
// web UI with its username and password.

import SwiftUI

struct HermesSettingsView: View {
    @EnvironmentObject var settingsManager: SettingsManager
    @Environment(\.dismiss) private var dismiss

    @State private var authMode = SettingsManager.shared.settings.hermesAuthMode
    @State private var serverURL = SettingsManager.shared.settings.hermesServerURL
    @State private var apiKey = SettingsManager.shared.settings.hermesAPIKey
    @State private var dashboardURL = SettingsManager.shared.settings.hermesDashboardURL
    @State private var isSignedIn = HermesSettingsView.signedIn(to: SettingsManager.shared.settings.hermesDashboardURL)
    @State private var isSigningIn = false
    @State private var signInError: String?

    private enum TestState: Equatable {
        case idle, testing
        case ok(String)
        case failed(String)
    }
    @State private var testState: TestState = .idle

    var body: some View {
        Form {
            Section {
                Picker("Mode de connexion", selection: $authMode) {
                    ForEach(HermesAuthMode.allCases) { mode in
                        ConnectMethodRow(title: mode.displayName, summary: mode.summary, icon: mode.icon).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Mode de connexion")
            }

            Section("Serveur privé · llm-server") {
                Text("Utilise l’adresse HTTPS de la passerelle Édith pour l’accès à distance. Ne publie pas la console Hermes. Pour les commandes vocales de la passerelle, choisis Identifiant et mot de passe. Le mode clé API accepte les demandes en langage naturel.")
                Text("Exemple : « Édith, slash usage ». Les actions soumises à confirmation par Hermes demandent une réponse explicite.")
            }
            switch authMode {
            case .apiKey: apiKeySections
            case .password: passwordSections
            }

            Section {
                Link(destination: URL(string: "https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/api-server.md")!) {
                    HStack {
                        Text("Guide du serveur API Hermes")
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundColor(.secondary)
                    }
                }
                Link(destination: URL(string: "https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/web-dashboard.md")!) {
                    HStack {
                        Text("Guide de l’interface web Hermes")
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("Aide")
            } footer: {
                Text("Hermes utilise ses outils, sa mémoire et ses compétences. Ses réponses vocales sont courtes.")
            }
        }
        .navigationTitle("Hermes")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { saveSettings() }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Enregistrer") { saveSettings(); dismiss() }
            }
        }
    }

    // MARK: - API key

    @ViewBuilder
    private var apiKeySections: some View {
        Section {
            TextField("URL HTTPS de la passerelle Hermes", text: $serverURL)
                .autocapitalization(.none)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .onChange(of: serverURL) { _, _ in testState = .idle }
        } header: {
            Text("Serveur")
        } footer: {
            if HermesService.isUnencryptedRemote(serverURL) {
                Label("Cette adresse n’est pas chiffrée. Ta clé API circulerait en clair sur Internet et donne accès aux outils Hermes, y compris au terminal. Utilise HTTPS ou une adresse Tailscale.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange).font(.caption)
            } else {
                Text("Adresse de ton serveur API Hermes. Ajoute /p/<profil> pour choisir un profil.")
            }
        }

        Section {
            SecureField("API_SERVER_KEY", text: $apiKey)
                .autocapitalization(.none)
                .autocorrectionDisabled()
                .onChange(of: apiKey) { _, _ in testState = .idle }
        } header: {
            Text("Clé API")
        } footer: {
            Text("Clé API_SERVER_KEY du fichier ~/.hermes/.env de ton serveur.")
        }

        Section {
            Button {
                Task { await testConnection() }
            } label: {
                HStack {
                    Text("Tester la connexion")
                    Spacer()
                    if testState == .testing { ProgressView() }
                }
            }
            .disabled(testState == .testing || serverURL.isEmpty || apiKey.isEmpty)
        } footer: {
            switch testState {
            case .ok(let model):
                Label("Connexion à \(model) établie", systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green).font(.caption)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange).font(.caption)
            case .idle, .testing:
                EmptyView()
            }
        }

    }

    // MARK: - Username & password

    @ViewBuilder
    private var passwordSections: some View {
        Section {
            TextField("Adresse privée du tableau de bord", text: $dashboardURL)
                .autocapitalization(.none)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .disabled(isSignedIn)
        } header: {
            Text("Adresse de l’interface web")
        } footer: {
            if HermesService.isUnencryptedRemote(dashboardURL) {
                Label("Connexion désactivée car cette adresse n’est pas chiffrée. Utilise HTTPS ou une adresse Tailscale sur un réseau de confiance ou un VPN.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange).font(.caption)
            } else {
                Text("Adresse du tableau de bord Hermes. Déconnecte-toi pour la modifier.")
            }
        }

        Section {
            if isSignedIn {
                Label("Connecté à Hermes", systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green)
                Button("Se déconnecter", role: .destructive) { signOut() }
            } else {
                Button {
                    Task { await signIn() }
                } label: {
                    HStack {
                        Text("Se connecter à Hermes")
                        Spacer()
                        if isSigningIn { ProgressView() }
                    }
                }
                .disabled(isSigningIn || HermesDashboard.base(from: dashboardURL) == nil)
            }
        } header: {
            Text("Compte")
        } footer: {
            if let signInError {
                Label(signInError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange).font(.caption)
            } else {
                Text("Saisis tes identifiants sur la page Hermes. OpenVision conserve uniquement les jetons dans le trousseau. Les demandes de confirmation sont lues à voix haute. Réponds par oui ou non. Les demandes de mots de passe et de secrets sont refusées.")
            }
        }
    }

    private static func signedIn(to dashboardURL: String) -> Bool {
        guard let base = HermesDashboard.base(from: dashboardURL) else { return false }
        return OAuthTokenStore.shared.isSignedIn(HermesDashboard.provider(base: base))
    }

    private func signIn() async {
        guard let base = HermesDashboard.base(from: dashboardURL) else { return }
        saveSettings()
        isSigningIn = true
        signInError = nil
        defer { isSigningIn = false }
        do {
            try await HermesService.checkAppSignIn(base: base)
            try await OAuthSignIn.signIn(HermesDashboard.provider(base: base))
            isSignedIn = true
        } catch OAuthError.cancelled {
            // User closed the sheet.
        } catch {
            signInError = error.localizedDescription
        }
    }

    private func signOut() {
        if let base = HermesDashboard.base(from: dashboardURL) {
            OAuthTokenStore.shared.signOut(HermesDashboard.provider(base: base))
        }
        HermesGatewayClient.shared.disconnect()
        settingsManager.settings.hermesSessions = [:]
        isSignedIn = false
    }

    private func testConnection() async {
        saveSettings()
        testState = .testing
        do {
            let info = try await HermesService.testConnection(serverURL: serverURL, apiKey: apiKey)
            testState = .ok(info.model)
        } catch {
            testState = .failed(error.localizedDescription)
        }
    }

    private func saveSettings() {
        settingsManager.settings.hermesAuthMode = authMode
        settingsManager.settings.hermesDashboardURL = dashboardURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.settings.hermesServerURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.settings.hermesAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.saveNow()
    }
}

#Preview {
    NavigationStack {
        HermesSettingsView().environmentObject(SettingsManager.shared)
    }
}
