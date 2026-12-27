// OpenVision - VoiceSelectionView.swift
// Voice picker for TTS output

import SwiftUI
import AVFoundation

struct VoiceSelectionView: View {
    // MARK: - Environment

    @EnvironmentObject var settingsManager: SettingsManager

    // MARK: - State

    @State private var preview = AVSpeechSynthesizer()
    @AppStorage("edith.speed") private var speed = 0.96
    @AppStorage("edith.pitch") private var pitch = 1.0
    @State private var voices: [AVSpeechSynthesisVoice] = []


    // MARK: - Body

    var body: some View {
        List {
            Section("Style de la voix Apple") {
                Text("Débit · \(Int((speed * 100).rounded())) %")
                Slider(value: $speed, in: 0.82...1.18, step: 0.01)
                Text("Hauteur · \(Int((pitch * 100).rounded())) %")
                Slider(value: $pitch, in: 0.88...1.12, step: 0.01)
                Button("Écouter le résultat") { testVoice(identifier: settingsManager.settings.selectedVoiceIdentifier) }
                Button("Réinitialiser le style") { speed = 0.96; pitch = 1.0 }
            }
            // System Default Option
            Section {
                voiceRow(
                    name: "Automatique · " + (TTSService.automaticVoice?.name ?? "Français"),
                    quality: TTSService.automaticVoice?.quality,
                    identifier: nil,
                    isSelected: settingsManager.settings.selectedVoiceIdentifier == nil
                )
            } footer: {
                Text("Édith privilégie une voix française de France premium, puis améliorée, si elle est installée.")
            }

            // Premium Voices
            let premiumVoices = voices.filter { $0.quality == .premium }
            if !premiumVoices.isEmpty {
                Section {
                    ForEach(premiumVoices, id: \.identifier) { voice in
                        voiceRow(
                            name: voice.name,
                            quality: voice.quality,
                            identifier: voice.identifier,
                            isSelected: settingsManager.settings.selectedVoiceIdentifier == voice.identifier
                        )
                    }
                } header: {
                    Text("Voix premium")
                } footer: {
                    Text("Qualité maximale et voix plus naturelles")
                }
            }

            // Enhanced Voices
            let enhancedVoices = voices.filter { $0.quality == .enhanced }
            if !enhancedVoices.isEmpty {
                Section {
                    ForEach(enhancedVoices, id: \.identifier) { voice in
                        voiceRow(
                            name: voice.name,
                            quality: voice.quality,
                            identifier: voice.identifier,
                            isSelected: settingsManager.settings.selectedVoiceIdentifier == voice.identifier
                        )
                    }
                } header: {
                    Text("Voix améliorées")
                } footer: {
                    Text("Qualité supérieure à la voix standard")
                }
            }

            // Default Voices
            let defaultVoices = voices.filter { $0.quality == .default }
            if !defaultVoices.isEmpty {
                Section {
                    ForEach(defaultVoices, id: \.identifier) { voice in
                        voiceRow(
                            name: voice.name,
                            quality: voice.quality,
                            identifier: voice.identifier,
                            isSelected: settingsManager.settings.selectedVoiceIdentifier == voice.identifier
                        )
                    }
                } header: {
                    Text("Voix standard")
                }
            }

            // Download More Voices
            Section {
                Link(destination: URL(string: "App-prefs:ACCESSIBILITY&path=SPEECH")!) {
                    HStack {
                        Label("Télécharger d’autres voix", systemImage: "square.and.arrow.down")
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .foregroundColor(.secondary)
                    }
                }
            } footer: {
                Text("Les voix améliorées et premium sont disponibles dans les réglages d’accessibilité d’iOS.")
            }
        }
        .navigationTitle("Voix de synthèse")
        .onDisappear { preview.stopSpeaking(at: .immediate) }
        .onAppear {
            loadVoices()
        }
    }

    // MARK: - Voice Row

    @ViewBuilder
    private func voiceRow(name: String, quality: AVSpeechSynthesisVoiceQuality?, identifier: String?, isSelected: Bool) -> some View {
        HStack {
            Button { selectVoice(identifier: identifier) } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(name)
                        if let quality { Text(TTSService.qualityDisplayName(quality)).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if isSelected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }.contentShape(Rectangle())
            }
            Button { testVoice(identifier: identifier) } label: {
                Image(systemName: "play.circle").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("Écouter " + name)
        }.buttonStyle(.borderless)
    }

    // MARK: - Actions

    private func loadVoices() {
        voices = TTSService.availableVoices(for: "fr")
    }

    private func selectVoice(identifier: String?) {
        settingsManager.settings.selectedVoiceIdentifier = identifier
    }

    private func testVoice(identifier: String?) {
        preview.stopSpeaking(at: .immediate)
        let phrase = AVSpeechUtterance(string: "Bonjour, c’est Édith. J’ai comparé les deux écrans. Tu veux que je te lise ce qui a changé ?")
        phrase.voice = identifier.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? TTSService.automaticVoice
        TTSService.tune(phrase)
        preview.speak(phrase)
    }
}

#Preview {
    NavigationStack {
        VoiceSelectionView()
            .environmentObject(SettingsManager.shared)
    }
}
