// OpenVision - KokoroSettingsView.swift
// Download / manage the on-device Kokoro neural-TTS model.

import SwiftUI

struct KokoroSettingsView: View {
    @ObservedObject private var kokoro = KokoroTTSService.shared
    @State private var isDownloading = false
    @State private var downloadError: String?
    @State private var modelSizeBytes: Int64 = 0

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: modelSizeBytes, countStyle: .file)
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: kokoro.isModelReady ? "checkmark.seal.fill" : "arrow.down.circle")
                        .foregroundStyle(kokoro.isModelReady ? .green : .orange)
                    Text(kokoro.isModelReady ? "Modèle prêt" : "Non téléchargé")
                        .foregroundStyle(kokoro.isModelReady ? .green : .primary)
                }
            } header: {
                Text("État")
            } footer: {
                Text("Kokoro-82M génère une voix sur ton appareil.")
            }

            Section {
                if isDownloading {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: kokoro.downloadProgress)
                        Text("Téléchargement… \(Int(kokoro.downloadProgress * 100)) %")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        download()
                    } label: {
                        Label(kokoro.isModelReady ? "Télécharger à nouveau le modèle" : "Télécharger le modèle", systemImage: "arrow.down.circle")
                    }
                }
                if let downloadError {
                    Text(downloadError).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Modèle")
            } footer: {
                Text("Garde l’app ouverte pendant le téléchargement.")
            }

            if modelSizeBytes > 0 && !isDownloading {
                Section {
                    Button(role: .destructive) {
                        kokoro.deleteModel()
                        modelSizeBytes = 0
                    } label: {
                        HStack {
                            Label("Supprimer le modèle Kokoro", systemImage: "trash")
                            Spacer()
                            Text(sizeText).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Supprime le modèle et les fichiers téléchargés.")
                }
            }
        }
        .navigationTitle("Voix Kokoro")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { modelSizeBytes = KokoroTTSService.downloadedSizeBytes() }
    }

    private func download() {
        downloadError = nil
        isDownloading = true
        Task {
            do {
                try await kokoro.downloadModel { _ in }
                modelSizeBytes = KokoroTTSService.downloadedSizeBytes()
            } catch {
                downloadError = error.localizedDescription
            }
            isDownloading = false
        }
    }
}

#Preview {
    NavigationStack { KokoroSettingsView() }
}
