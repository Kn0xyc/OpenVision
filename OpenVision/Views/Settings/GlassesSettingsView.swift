// OpenVision - GlassesSettingsView.swift
// Meta Ray-Ban glasses registration and status

import SwiftUI
import MWDATCore

struct GlassesSettingsView: View {
    // MARK: - Environment

    @EnvironmentObject var glassesManager: GlassesManager

    // MARK: - State

    @State private var isRegistering: Bool = false
    @State private var errorMessage: String?
    @State private var showingUnregisterConfirmation: Bool = false

    // MARK: - Body

    var body: some View {
        Form {
            // Registration Section
            Section {
                if glassesManager.isRegistered {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text("Enregistré")
                            .foregroundColor(.green)
                        Spacer()
                        Button("Dissocier") {
                            showingUnregisterConfirmation = true
                        }
                        .foregroundColor(.red)
                        .font(.caption)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Enregistre OpenVision dans Meta AI pour accéder à tes lunettes.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        Button {
                            register()
                        } label: {
                            HStack {
                                Spacer()
                                if isRegistering {
                                    ProgressView()
                                        .padding(.trailing, 8)
                                    Text("Ouverture de Meta AI…")
                                } else {
                                    Image(systemName: "person.badge.plus")
                                    Text("Enregistrer l’app")
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isRegistering)
                    }
                }

                if let error = errorMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(error)
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
            } header: {
                Text("Enregistrement")
            } footer: {
                Text("Meta AI va s’ouvrir pour te permettre d’autoriser OpenVision à accéder à tes lunettes.")
            }

            // Device Status Section
            if glassesManager.isRegistered {
                Section {
                    HStack {
                        Text("Appareils connectés")
                        Spacer()
                        Text("\(glassesManager.connectedDeviceCount)")
                            .foregroundColor(.secondary)
                    }

                    if let device = glassesManager.connectedDevice {
                        HStack {
                            Text("Appareil actif")
                            Spacer()
                            Text(device)
                                .foregroundColor(.secondary)
                        }
                    }

                    HStack {
                        Text("Diffusion")
                        Spacer()
                        if glassesManager.isStreaming {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(.red)
                                    .frame(width: 8, height: 8)
                                Text("Active")
                                    .foregroundColor(.red)
                            }
                        } else {
                            Text("Inactive")
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("État de l’appareil")
                }

                // Camera Controls
                Section {
                    Button {
                        Task {
                            await glassesManager.startStreaming()
                        }
                    } label: {
                        Label("Démarrer la caméra", systemImage: "video")
                    }
                    .disabled(glassesManager.isStreaming)

                    // Stages/updates the on-glasses developer component (DWA) via Meta AI.
                    // Sessions die with "Device unavailable"/"Session ended by device" when the
                    // DWA is missing ("DWA did not report its version" in the SDK log) — this is
                    // the SDK's recovery path for that state.
                    Button {
                        Task {
                            do {
                                try await Wearables.shared.openDATGlassesAppUpdate()
                            } catch {
                                glassesManager.errorMessage = "Impossible de lancer la mise à jour des lunettes. \(error.localizedDescription)"
                            }
                        }
                    } label: {
                        Label("Installer ou mettre à jour l’app des lunettes", systemImage: "arrow.down.circle")
                    }

                    Button {
                        Task {
                            await glassesManager.stopStreaming()
                        }
                    } label: {
                        Label("Arrêter la caméra", systemImage: "video.slash")
                    }
                    .disabled(!glassesManager.isStreaming)

                    Button {
                        Task {
                            await glassesManager.capturePhoto()
                        }
                    } label: {
                        Label("Prendre une photo", systemImage: "camera")
                    }
                    .disabled(!glassesManager.isStreaming)
                } header: {
                    Text("Commandes de la caméra")
                } footer: {
                    Text("Teste la caméra des lunettes avec ces commandes.")
                }
            }

            // Help Section
            Section {
                Link(destination: URL(string: "https://developer.meta.com/docs/wearables")!) {
                    HStack {
                        Text("Documentation Meta Wearables")
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .foregroundColor(.secondary)
                    }
                }

                NavigationLink {
                    TroubleshootingView()
                } label: {
                    Text("Dépannage")
                }
            } header: {
                Text("Aide")
            }
        }
        .navigationTitle("Lunettes")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Dissocier les lunettes",
            isPresented: $showingUnregisterConfirmation,
            titleVisibility: .visible
        ) {
            Button("Dissocier", role: .destructive) {
                Task {
                    await glassesManager.unregister()
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les lunettes seront déconnectées d’OpenVision. Tu devras les enregistrer de nouveau pour les utiliser.")
        }
        .alert("Erreur", isPresented: .constant(glassesManager.errorMessage != nil)) {
            Button("OK") {
                glassesManager.errorMessage = nil
            }
        } message: {
            if let error = glassesManager.errorMessage {
                Text(error)
            }
        }
    }

    // MARK: - Methods

    private func register() {
        isRegistering = true
        errorMessage = nil

        Task {
            do {
                try await glassesManager.register()
                await MainActor.run {
                    isRegistering = false
                }
            } catch {
                await MainActor.run {
                    isRegistering = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Troubleshooting View

struct TroubleshootingView: View {
    var body: some View {
        List {
            Section("Problèmes d’enregistrement") {
                TroubleshootingItem(
                    title: "Meta AI ne s’ouvre pas",
                    solution: "Vérifie que Meta AI est installée et à jour."
                )
                TroubleshootingItem(
                    title: "Échec de l’enregistrement",
                    solution: "Active le mode développeur dans Meta AI et réessaie."
                )
                TroubleshootingItem(
                    title: "OpenVision n’apparaît pas dans Meta AI",
                    solution: "Vérifie l’identifiant de l’application Meta et le mode développeur."
                )
            }

            Section("Problèmes de connexion") {
                TroubleshootingItem(
                    title: "Aucun appareil détecté",
                    solution: "Vérifie que tes lunettes sont allumées et jumelées à Meta AI."
                )
                TroubleshootingItem(
                    title: "La diffusion ne démarre pas",
                    solution: "Ferme les autres apps susceptibles d’utiliser la caméra."
                )
                TroubleshootingItem(
                    title: "Qualité vidéo insuffisante",
                    solution: "Vérifie l’éclairage et la connexion des lunettes."
                )
            }
        }
        .navigationTitle("Dépannage")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TroubleshootingItem: View {
    let title: String
    let solution: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .fontWeight(.medium)
            Text(solution)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    NavigationStack {
        GlassesSettingsView()
            .environmentObject(GlassesManager.shared)
    }
}
