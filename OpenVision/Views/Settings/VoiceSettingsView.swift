// OpenVision - VoiceSettingsView.swift
// Voice control settings: wake word, conversation timeout

import SwiftUI
import AVFoundation

struct VoiceSettingsView: View {
    // MARK: - Environment

    @EnvironmentObject var settingsManager: SettingsManager


    @ObservedObject private var relay = EdithRelay.shared
    @ObservedObject private var piper = CloudTTSService.edith
    @AppStorage("edith.piperSpeed") private var piperSpeed = 1.0
    @AppStorage("edith.live") private var liveStatus = true
    @AppStorage("edith.continueAudio") private var continueAudio = true
    @AppStorage("edith.sessionMinutes") private var sessionMinutes = 30

    // MARK: - Computed Properties

    private var selectedVoiceName: String {
        guard let identifier = settingsManager.settings.selectedVoiceIdentifier,
              let voice = AVSpeechSynthesisVoice(identifier: identifier) else {
            return TTSService.automaticVoice?.name ?? "Automatique"
        }
        return voice.name
    }

    // MARK: - Body

    /// A "Voix" row that opens a voice list, styled like the Apple Voice row.
    private func voiceRow<Destination: View>(_ title: String, value: String,
                                             @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundColor(.secondary)
            }
        }
    }

    /// Shortcut to the credential a cloud voice uses, with its status.
    private func accountRow<Destination: View>(_ title: String, icon: String, connected: Bool,
                                               @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text(connected ? "Connecté" : "Configurer")
                    .font(.caption)
                    .foregroundColor(connected ? .green : .orange)
            }
        }
    }

    var body: some View {
        Form {
            // Wake Word Section
            Section {
                Toggle(isOn: $settingsManager.settings.wakeWordEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Activer le mot d’activation")
                        Text("Attendre le mot d’activation pour traiter une demande")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if settingsManager.settings.wakeWordEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Expression d’activation")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("Édith", text: $settingsManager.settings.wakeWord)
                            .onSubmit {
                                if settingsManager.settings.wakeWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    settingsManager.settings.wakeWord = "Édith"
                                }
                            }
                            .autocorrectionDisabled()
                    }
                }
            } header: {
                Text("Mot d’activation")
            } footer: {
                if settingsManager.settings.wakeWordEnabled {
                    Text("Dis « \(settingsManager.settings.wakeWord) » pour activer l’assistante. Le micro écoute le mot d’activation.")
                } else {
                    Text("Le mot d’activation est désactivé. Touche la sphère pour commencer.")
                }
            }

            // Microphone Section
            Section {
                Toggle(isOn: $settingsManager.settings.preferGlassesMic) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Micro des lunettes")
                        Text("Utiliser le micro des lunettes si disponible")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("Microphone")
            } footer: {
                Text("Le micro Bluetooth des lunettes permet de parler les mains libres. L’iPhone prend le relais quand les lunettes ne sont pas la source audio. Cette option consomme davantage de batterie. Désactive-la pour utiliser uniquement le micro de l’iPhone.")
            }

            // Meeting Notes Section
            Section {
                Picker("Langue", selection: $settingsManager.settings.meetingLanguage) {
                    ForEach(MeetingLanguage.options) { Text($0.name).tag($0.id) }
                }
                Picker("Microphone", selection: $settingsManager.settings.meetingMicSource) {
                    ForEach(MeetingMicSource.allCases) { Text($0.displayName).tag($0) }
                }
            } header: {
                Text("Notes de réunion")
            } footer: {
                Text("Dis « \(settingsManager.settings.wakeWord), commence à prendre des notes » ou touche le bouton de prise de notes. Pose l’iPhone sur la table pour entendre toute la pièce. Le micro des lunettes capte surtout ta voix et ne fonctionne pas pendant la diffusion vidéo.\n\nLa transcription se fait sur ton iPhone. Certaines langues nécessitent un modèle supplémentaire sous iOS 26 ou ultérieur. Apple Intelligence et MLX rédigent le résumé en local. Avec Grok, Gemini ou OpenAI, la transcription est envoyée au service choisi, même en cas d’échec. Avec une clé OpenAI, elle est transmise à l’URL configurée. Avec ChatGPT, elle va à OpenAI. Pour Hermes et OpenClaw, seul Apple Intelligence rédige le résumé si disponible. Sinon, seule la transcription est conservée. Une voix en ligne transmet le texte du récapitulatif à son fournisseur.")
            }

            // Conversation Section
            Section {
                Toggle("Continuer une session audio en arrière-plan", isOn: $continueAudio)
                Stepper("Durée de session \(sessionMinutes) min", value: $sessionMinutes, in: 5...120, step: 5)
                Toggle("Activité en direct sur l’écran verrouillé", isOn: $liveStatus)
                Text("Réglage réversible. En arrière-plan, une session démarrée volontairement ignore le délai de silence. Cela consomme plus de batterie. Dis « Termine la session » ou « Coupe le micro » pour arrêter. Le micro ne se réactive pas tout seul. Un appel ou Siri peut interrompre l’écoute. L’activité en direct affiche seulement l’état et la durée, sans transcription. ActivityKit ne maintient pas l’application en vie. iOS ou le SDK Meta peuvent suspendre caméra et micro.").font(.footnote)
                Picker("Fin automatique après", selection: $settingsManager.settings.conversationTimeout) {
                    Text("15 secondes").tag(TimeInterval(15))
                    Text("30 secondes").tag(TimeInterval(30))
                    Text("1 minute").tag(TimeInterval(60))
                    Text("2 minutes").tag(TimeInterval(120))
                    Text("Jamais").tag(TimeInterval(0))
                }
            } header: {
                Text("Conversation")
            } footer: {
                Text("Terminer la conversation après cette durée d’inactivité.")
            }

            // TTS Voice Section
            Section {
                Picker("Synthèse vocale", selection: $settingsManager.settings.ttsEngine) {
                    ForEach(TTSEngineType.allCases) { engine in
                        Text(engine.displayName).tag(engine).disabled(engine == .edithVoice && !relay.canSpeak)
                    }
                }

                switch settingsManager.settings.ttsEngine {
                case .edithVoice:
                    if !relay.canSpeak { Text("Piper indisponible · voix Apple de secours").foregroundStyle(.orange) }
                    Text("Débit · \(Int((piperSpeed * 100).rounded())) %")
                    Slider(value: $piperSpeed, in: 0.82...1.18, step: 0.01)
                    Button(piper.isSpeaking ? "Arrêter" : "Écouter la voix du serveur") {
                        if piper.isSpeaking { piper.stop() }
                        else {
                            NeuralSpeech.stopAll()
                            Task { await piper.speak("Bonjour, c’est Édith. J’ai retrouvé le dossier. On reprend là où tu t’es arrêté ?", voice: "siwis") }
                        }
                    }.disabled(!piper.isReady)
                    if let failure = piper.lastFailure { Text(failure).foregroundStyle(.orange) }
                    NavigationLink("Connexion au relais") { HermesSettingsView() }
                case .appleSystem:
                    NavigationLink {
                        VoiceSelectionView()
                    } label: {
                        HStack {
                            Text("Voix Apple")
                            Spacer()
                            Text(selectedVoiceName).foregroundColor(.secondary)
                        }
                    }
                case .kokoro:
                    voiceRow("Voix Kokoro", value: settingsManager.settings.kokoroVoice) {
                        NeuralVoiceListView(
                            engine: .kokoro,
                            title: "Voix Kokoro",
                            selection: $settingsManager.settings.kokoroVoice,
                            voices: KokoroTTSService.voices.map { CloudVoice(id: $0, name: $0, gender: "") },
                            preview: { await KokoroTTSService.shared.speak(NeuralVoiceListView.sampleText, voice: $0) }
                        )
                    }
                    NavigationLink {
                        KokoroSettingsView()
                    } label: {
                        HStack {
                            Label("Modèle Kokoro", systemImage: "waveform")
                            Spacer()
                            Text(KokoroTTSService.shared.isModelReady ? "Disponible" : "Télécharger")
                                .font(.caption)
                                .foregroundColor(KokoroTTSService.shared.isModelReady ? .green : .orange)
                        }
                    }
                case .grok:
                    voiceRow("Voix Grok", value: settingsManager.settings.grokVoice.capitalized) {
                        NeuralVoiceListView(
                            engine: .grok,
                            title: "Voix Grok",
                            selection: $settingsManager.settings.grokVoice,
                            loadVoices: { try await CloudTTSService.fetchGrokVoices() },
                            preview: { await CloudTTSService.grok.speak(NeuralVoiceListView.sampleText, voice: $0) }
                        )
                    }
                    accountRow("Compte Grok", icon: "bolt", connected: settingsManager.settings.isGrokConfigured) {
                        GrokSettingsView()
                    }
                case .openAI:
                    voiceRow("Voix OpenAI", value: settingsManager.settings.openAITTSVoice.capitalized) {
                        NeuralVoiceListView(
                            engine: .openAI,
                            title: "Voix OpenAI",
                            selection: $settingsManager.settings.openAITTSVoice,
                            voices: CloudTTSService.openAIVoices,
                            preview: { await CloudTTSService.openAI.speak(NeuralVoiceListView.sampleText, voice: $0) }
                        )
                    }
                    accountRow("Clé API OpenAI", icon: "key", connected: settingsManager.settings.isOpenAIAPIAvailable) {
                        OpenAISettingsView()
                    }
                }
                Button("Vérifier la voix du relais") { Task { await relay.refresh(force: true) } }.disabled(relay.checking)
                Text(relay.status).font(.footnote)
            } header: {
                Text("Voix de l’assistante")
            } footer: {
                switch settingsManager.settings.ttsEngine {
                case .edithVoice:
                    Text("Le texte à prononcer passe par ton relais HTTPS Édith 4. La voix Apple prend le relais en cas de panne. Voix SIWIS · CC BY 4.0.")
                case .kokoro:
                    Text("Kokoro fonctionne hors ligne après le téléchargement de son modèle (environ 600 Mo). Pour une voix française, privilégie la voix Apple.")
                case .grok:
                    Text("Grok lit les réponses dans leur langue. Le texte est envoyé à xAI. Une connexion Internet et un compte SuperGrok ou une clé API sont nécessaires.")
                case .openAI:
                    Text("Voix en ligne OpenAI (\(CloudTTSService.openAITTSModel)). Le texte est envoyé à OpenAI. Il faut une clé API créditée, même avec un abonnement ChatGPT.")
                case .appleSystem:
                    Text("Voix intégrée à iOS. Choisis une voix française dans la liste.")
                }
            }

            // Feedback Section
            Section {
                Toggle(isOn: $settingsManager.settings.playActivationSound) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Son d’activation")
                        Text("Émettre un son à l’activation")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("Retour sonore")
            }

            // Info Section
            Section {
                HStack {
                    Text("Commandes vocales")
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(samplePhrases, id: \.self) { phrase in
                        HStack {
                            Image(systemName: "quote.bubble")
                                .foregroundColor(.secondary)
                            Text(phrase)
                                .font(.subheadline)
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Exemples")
            } footer: {
                Text("Le nom « Édith » fonctionne avec ou sans accent. Tu peux le personnaliser plus haut.")
            }
        }
        .navigationTitle("Commandes vocales")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Sample Phrases

    private var samplePhrases: [String] {
        let wake = settingsManager.settings.wakeWord
        return [
            "\(wake), quel temps fait-il ?",
            "\(wake), prends une photo",
            "\(wake), rappelle-moi de…",
            "\(wake), recherche…"
        ]
    }
}

#Preview {
    NavigationStack {
        VoiceSettingsView()
            .environmentObject(SettingsManager.shared)
    }
}
