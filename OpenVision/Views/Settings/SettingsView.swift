// OpenVision - SettingsView.swift
// Main settings menu with navigation to configuration panels

import SwiftUI

struct SettingsView: View {
    @AppStorage("edith.rapports") private var rapportsVisuels = false
    @AppStorage("edith.humour") private var humour = 20
    @AppStorage("edith.initiative") private var initiative = 40
    @AppStorage("edith.curiosite") private var curiosite = 35
    @AppStorage("edith.critique") private var critique = 85
    @AppStorage("edith.offline") private var offline = false
    @AppStorage("edith.prive") private var prive = false

    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager

    var body: some View {
        NavigationStack {
            Form {
                Section {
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
                    Toggle("Rapports visuels avec ChatGPT", isOn: $rapportsVisuels)
                } header: {
                    Text("Personnalité")
                } footer: {
                    Text("L’initiative n’autorise ni captation ni notification. Les rapports ChatGPT restent soumis à leur consentement distinct.")
                }

                Section {
                    Toggle("Mode sans réseau", isOn: $offline)
                    Toggle("Mode privé", isOn: $prive)
                } header: {
                    Text("Vie privée")
                } footer: {
                    Text("Sans réseau coupe les sorties de l’app. Privé coupe la persistance facultative.")
                }

                Section {
                    NavigationLink {
                        GlassesSettingsView()
                    } label: {
                        HStack {
                            Label("Lunettes", systemImage: "eyeglasses")
                            Spacer()
                            Image(systemName: glassesManager.isRegistered ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundColor(glassesManager.isRegistered ? .green : .orange)
                        }
                    }
                } header: {
                    Text("Capteurs")
                }

                Section {
                    NavigationLink {
                        VoiceSettingsView()
                    } label: {
                        HStack {
                            Label("Voix et session", systemImage: "mic.fill")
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

                Section {
                    NavigationLink("Moteur d’IA") { AIBackendSettingsView() }
                    NavigationLink("Recherche sur le Web") { WebSearchSettingsView() }
                    NavigationLink("Connexion à ChatGPT") { OpenAISettingsView() }
                    NavigationLink("Hermes sur llm-server") { HermesSettingsView() }
                    if [.geminiLive, .openAI, .grok, .hermes, .localGemma].contains(settingsManager.settings.aiBackend) {
                        NavigationLink("Instructions personnalisées") { AdditionalInstructionsView() }
                    }
                    if settingsManager.settings.aiBackend == .geminiLive {
                        NavigationLink("Mémoire Gemini") { MemoriesView() }
                    }
                    NavigationLink("Documents") { DocumentsSettingsView() }
                    NavigationLink("Télémétrie") { TelemetrySettingsView() }
                    Toggle(isOn: $settingsManager.settings.autoReconnect) {
                        Label("Reconnexion automatique", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Toggle(isOn: $settingsManager.settings.showTranscripts) {
                        Label("Afficher les transcriptions", systemImage: "text.bubble")
                    }
                } header: {
                    Text("Avancé")
                } footer: {
                    Text("Moteurs, adresses, clés, métriques et diagnostic restent ici. Aucun secret n’est recopié dans le résumé.")
                }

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
            .navigationTitle("Préférences")
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(SettingsManager.shared)
        .environmentObject(GlassesManager.shared)
}
