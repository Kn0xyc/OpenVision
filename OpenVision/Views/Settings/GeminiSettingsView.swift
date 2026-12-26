// OpenVision - GeminiSettingsView.swift
// Gemini Live API key configuration

import SwiftUI

struct GeminiSettingsView: View {
    // MARK: - Environment

    @EnvironmentObject var settingsManager: SettingsManager
    @Environment(\.dismiss) private var dismiss

    // MARK: - State

    @State private var apiKey: String = ""
    @State private var videoFPS: Int = 1

    // MARK: - Body

    var body: some View {
        Form {
            // API Key
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Clé API")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    SecureField("Ta clé API Gemini", text: $apiKey)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("Authentification")
            } footer: {
                if apiKey.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text("Nécessaire pour Gemini Live")
                            .foregroundColor(.orange)
                    }
                    .font(.caption)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text("Clé API configurée")
                            .foregroundColor(.green)
                    }
                    .font(.caption)
                }
            }

            // Video Settings
            Section {
                Picker("Fréquence vidéo", selection: $videoFPS) {
                    Text("1 image/s (conseillé)").tag(1)
                    Text("2 images/s").tag(2)
                    Text("5 images/s").tag(5)
                }
            } header: {
                Text("Diffusion vidéo")
            } footer: {
                Text("Une fréquence plus élevée consomme davantage de données et de batterie.")
            }

            // Help
            Section {
                Link(destination: URL(string: "https://aistudio.google.com/app/apikey")!) {
                    HStack {
                        Text("Obtenir une clé API")
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .foregroundColor(.secondary)
                    }
                }

                Link(destination: URL(string: "https://ai.google.dev/gemini-api/docs/live-api")!) {
                    HStack {
                        Text("Documentation de Gemini Live")
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("Aide")
            } footer: {
                Text("Gemini Live permet de dialoguer en temps réel avec la voix et la caméra.")
            }

            // Info
            Section {
                HStack {
                    Text("Entrée audio")
                    Spacer()
                    Text("PCM 16 kHz")
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("Sortie audio")
                    Spacer()
                    Text("PCM 24 kHz")
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("Format vidéo")
                    Spacer()
                    Text("JPEG à \(videoFPS) images/s")
                        .foregroundColor(.secondary)
                }
            } header: {
                Text("Détails techniques")
            }
        }
        .navigationTitle("Gemini Live")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            apiKey = settingsManager.settings.geminiAPIKey
            videoFPS = settingsManager.settings.geminiVideoFPS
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
        settingsManager.settings.geminiAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.settings.geminiVideoFPS = videoFPS
        settingsManager.saveNow()
    }
}

#Preview {
    NavigationStack {
        GeminiSettingsView()
            .environmentObject(SettingsManager.shared)
    }
}
