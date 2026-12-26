// OpenVision - OpenClawSettingsView.swift
// OpenClaw gateway URL and auth token configuration

import SwiftUI

struct OpenClawSettingsView: View {
    // MARK: - Environment

    @EnvironmentObject var settingsManager: SettingsManager
    @Environment(\.dismiss) private var dismiss

    // MARK: - State

    @State private var gatewayURL: String = ""
    @State private var authToken: String = ""
    @State private var isTestingConnection: Bool = false
    @State private var connectionTestResult: ConnectionTestResult?

    enum ConnectionTestResult {
        case success
        case failure(String)
    }

    // MARK: - Body

    var body: some View {
        Form {
            // Connection Settings
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("URL de la passerelle")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextField("wss://openclaw.example.com", text: $gatewayURL)
                        .textContentType(.URL)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Jeton d’accès")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    SecureField("Ton jeton d’authentification", text: $authToken)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("Connexion")
            } footer: {
                Text("Saisis l’URL WebSocket et le jeton de ta passerelle OpenClaw.")
            }

            // Test Connection
            Section {
                Button {
                    testConnection()
                } label: {
                    HStack {
                        Spacer()
                        if isTestingConnection {
                            ProgressView()
                                .padding(.trailing, 8)
                            Text("Test en cours…")
                        } else {
                            Text("Tester la connexion")
                        }
                        Spacer()
                    }
                }
                .disabled(gatewayURL.isEmpty || authToken.isEmpty || isTestingConnection)

                if let result = connectionTestResult {
                    HStack {
                        switch result {
                        case .success:
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text("Connexion réussie !")
                                .foregroundColor(.green)
                        case .failure(let message):
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.red)
                            Text(message)
                                .foregroundColor(.red)
                                .font(.caption)
                        }
                    }
                }
            }

            // Help
            Section {
                Link(destination: URL(string: "https://github.com/openclaw/openclaw")!) {
                    HStack {
                        Text("Obtenir OpenClaw")
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .foregroundColor(.secondary)
                    }
                }

                Link(destination: URL(string: "https://openclaw.ai/docs/setup")!) {
                    HStack {
                        Text("Guide de configuration")
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("Aide")
            } footer: {
                Text("OpenClaw fonctionne sur ton ordinateur ou sur un serveur distant. Plus de 56 outils permettent d’automatiser tes tâches.")
            }
        }
        .navigationTitle("OpenClaw")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            gatewayURL = settingsManager.settings.openClawGatewayURL
            authToken = settingsManager.settings.openClawAuthToken
        }
        .onDisappear {
            saveSettings()
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Enregistrer") {
                    saveSettings()
                    dismiss()
                }
            }
        }
    }

    // MARK: - Methods

    private func saveSettings() {
        settingsManager.settings.openClawGatewayURL = gatewayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.settings.openClawAuthToken = authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.saveNow()
    }

    private func testConnection() {
        // Save settings first so the service has the latest values
        saveSettings()

        isTestingConnection = true
        connectionTestResult = nil

        Task {
            let result = await OpenClawService.shared.testConnection()

            await MainActor.run {
                isTestingConnection = false

                switch result {
                case .success:
                    connectionTestResult = .success
                case .failure(let error):
                    connectionTestResult = .failure(error.localizedDescription)
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        OpenClawSettingsView()
            .environmentObject(SettingsManager.shared)
    }
}
