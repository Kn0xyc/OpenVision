// OpenVision - WebSearchSettingsView.swift
// Configure the web-search provider. Tavily (free tier) returns real live content for the
// assistant to summarize; Keenable is an optional source (off by default) that works without
// a key; DuckDuckGo is the keyless fallback.

import SwiftUI

struct WebSearchSettingsView: View {
    @EnvironmentObject var settingsManager: SettingsManager
    @State private var apiKey: String = ""
    @State private var keenableEnabled = false
    @State private var keenableKey: String = ""

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Clé API Tavily")
                        .font(.caption).foregroundColor(.secondary)
                    SecureField("tvly-…", text: $apiKey)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("Tavily (conseillé)")
            } footer: {
                if apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
                    Label(keenableEnabled
                          ? "Sans clé, la recherche utilise Keenable puis DuckDuckGo en l’absence de réponse."
                          : "Sans clé, DuckDuckGo peut manquer de précision pour les actualités, les prix et les scores.",
                          systemImage: "info.circle")
                        .font(.caption).foregroundColor(.secondary)
                } else {
                    Label("Tavily est prêt pour les recherches en ligne.", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundColor(.green)
                }
            }

            Section {
                Toggle("Rechercher avec Keenable", isOn: $keenableEnabled)
                if keenableEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Clé API Keenable (facultative)")
                            .font(.caption).foregroundColor(.secondary)
                        SecureField("Laisse ce champ vide pour utiliser Keenable sans clé.", text: $keenableKey)
                            .autocapitalization(.none)
                            .autocorrectionDisabled()
                    }
                }
            } header: {
                Text("Keenable (facultatif)")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tes recherches sont transmises à Keenable (keenable.ai), qui les journalise. Ce service intervient après Tavily et avant DuckDuckGo.")
                    Link("Politique de confidentialité de Keenable", destination: URL(string: "https://docs.keenable.ai/data-privacy")!)
                }
                .font(.caption)
            }

            Section {
                Link(destination: URL(string: "https://app.tavily.com")!) {
                    HStack {
                        Text("Obtenir une clé Tavily gratuite")
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("Aide")
            } footer: {
                Text("Tavily est un moteur de recherche conçu pour les assistants IA.")
            }
        }
        .navigationTitle("Recherche sur le Web")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            apiKey = settingsManager.settings.tavilyAPIKey
            keenableEnabled = settingsManager.settings.keenableSearchEnabled
            keenableKey = settingsManager.settings.keenableAPIKey
        }
        .onDisappear { save() }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Enregistrer") { save() }
            }
        }
    }

    private func save() {
        settingsManager.settings.tavilyAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.settings.keenableSearchEnabled = keenableEnabled
        settingsManager.settings.keenableAPIKey = keenableKey.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.saveNow()
    }
}

#Preview {
    NavigationStack {
        WebSearchSettingsView().environmentObject(SettingsManager.shared)
    }
}
