// OpenVision - SettingsView.swift
// Main settings menu with navigation to configuration panels

import SwiftUI

struct SettingsView: View {
    @AppStorage("edith.rapports") private var rapportsVisuels = false
    @AppStorage("edith.humour") private var humour = 20
    @AppStorage("edith.initiative") private var initiative = 40
    @AppStorage("edith.curiosite") private var curiosite = 35
    @AppStorage("edith.critique") private var critique = 85
    // MARK: - Environment

    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {
                // AI Backend Section
                Section {
                    NavigationLink {
                        AIBackendSettingsView()
                    } label: {
                        HStack {
                            Label("Moteur d’IA", systemImage: "cpu")
                            Spacer()
                            Text(settingsManager.settings.aiBackend.displayName)
                                .foregroundColor(.secondary)
                            if !settingsManager.settings.isCurrentBackendConfigured {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .foregroundColor(.orange)
                            }
                        }
                    }

                    NavigationLink {
                        WebSearchSettingsView()
                    } label: {
                        HStack {
                            Label("Recherche sur le Web", systemImage: "magnifyingglass")
                            Spacer()
                            Text(webSearchSummary)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    if [.geminiLive, .openAI, .grok, .hermes, .localGemma].contains(settingsManager.settings.aiBackend) {
                        NavigationLink {
                            AdditionalInstructionsView()
                        } label: {
                            Label("Instructions personnalisées", systemImage: "text.quote")
                        }
                    }
                    if settingsManager.settings.aiBackend == .geminiLive {
                        NavigationLink {
                            MemoriesView()
                        } label: {
                            HStack {
                                Label("Mémoire", systemImage: "brain")
                                Spacer()
                                Text("\(settingsManager.settings.memories.count)")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("IA")
                }

                Section {
                    NavigationLink {
                        List { EdithPluginCatalogue() }.navigationTitle("Plugins")
                    } label: { Label("Plugins", systemImage: "puzzlepiece.extension.fill") }
                    Toggle("Rapports visuels avec ChatGPT", isOn: $rapportsVisuels)
                    NavigationLink("Connexion à ChatGPT") { OpenAISettingsView() }
                    NavigationLink("Hermes sur llm-server") { HermesSettingsView() }
                    Stepper("Initiative \(initiative)", value: $initiative, in: 0...100, step: 5)
                    Stepper("Humour \(humour)", value: $humour, in: 0...100, step: 5)
                    Stepper("Curiosité \(curiosite)", value: $curiosite, in: 0...100, step: 5)
                    Stepper("Esprit critique \(critique)", value: $critique, in: 0...100, step: 5)
                    Button("Personnalité par défaut") {
                        initiative = 40
                        humour = 20
                        curiosite = 35
                        critique = 85
                    }
                } header: {
                    Text("Édith")
                } footer: {
                    Text("Connecte ChatGPT, puis choisis Hermes comme moteur principal. Dis « Édith, fais-moi un rapport sur ChatGPT de ce que je regarde ». Une image des lunettes et la demande seront envoyées à ChatGPT, sans passer par Hermes. Le rapport reste dans l’historique local. Tu peux le partager ou le copier dans ChatGPT.")
                }

                // Hardware Section
                Section {
                    NavigationLink {
                        GlassesSettingsView()
                    } label: {
                        HStack {
                            Label("Lunettes", systemImage: "eyeglasses")
                            Spacer()
                            if glassesManager.isRegistered {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                            } else {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .foregroundColor(.orange)
                            }
                        }
                    }
                } header: {
                    Text("Matériel")
                }

                // Voice Section
                Section {
                    NavigationLink {
                        VoiceSettingsView()
                    } label: {
                        HStack {
                            Label("Commandes vocales", systemImage: "mic.fill")
                            Spacer()
                            if settingsManager.settings.wakeWordEnabled {
                                Text(settingsManager.settings.wakeWord)
                                    .foregroundColor(.secondary)
                            } else {
                                Text("Désactivé")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Voix")
                }

                // Advanced Section
                Section {
                    NavigationLink {
                        DocumentsSettingsView()
                    } label: {
                        Label("Mes documents", systemImage: "books.vertical")
                    }

                    NavigationLink {
                        TelemetrySettingsView()
                    } label: {
                        Label("Télémétrie", systemImage: "chart.line.uptrend.xyaxis")
                    }

                    Toggle(isOn: $settingsManager.settings.autoReconnect) {
                        Label("Reconnexion automatique", systemImage: "arrow.triangle.2.circlepath")
                    }

                    Toggle(isOn: $settingsManager.settings.showTranscripts) {
                        Label("Afficher les transcriptions", systemImage: "text.bubble")
                    }
                } header: {
                    Text("Options avancées")
                }

                // About Section
                Section {
                    HStack {
                        Label("Version", systemImage: "info.circle")
                        Spacer()
                        Text("\(Config.appVersion) (\(Config.buildNumber))")
                            .foregroundColor(.secondary)
                    }

                    Link(destination: URL(string: "https://github.com/rayl15/OpenVision")!) {
                        Label("Dépôt GitHub", systemImage: "link")
                    }

                    Link(destination: URL(string: "https://github.com/openclaw/openclaw")!) {
                        Label("Obtenir OpenClaw", systemImage: "arrow.up.right.square")
                    }
                } header: {
                    Text("À propos")
                } footer: {
                    Text("OpenVision est un logiciel libre sous licence MIT.")
                }
            }
            .navigationTitle("Réglages")
        }
    }

    // MARK: - Helpers

    /// The first source the search cascade tries.
    private var webSearchSummary: String {
        if !settingsManager.settings.tavilyAPIKey.isEmpty { return "Tavily" }
        if settingsManager.settings.keenableSearchEnabled { return "Keenable" }
        return "DuckDuckGo"
    }
}

#Preview {
    SettingsView()
        .environmentObject(SettingsManager.shared)
        .environmentObject(GlassesManager.shared)
}
