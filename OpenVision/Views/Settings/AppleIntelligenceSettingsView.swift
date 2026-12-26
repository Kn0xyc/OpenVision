// OpenVision - AppleIntelligenceSettingsView.swift
// Status screen for the on-device Apple Foundation Models backend. No key or download —
// just shows whether Apple Intelligence is available on this device.

import SwiftUI

struct AppleIntelligenceSettingsView: View {
    @ObservedObject private var apple = AppleFoundationService.shared
    @State private var status: String?   // nil = available

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: status == nil ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(status == nil ? .green : .orange)
                    Text(status == nil ? "Disponible" : "Indisponible")
                        .foregroundStyle(status == nil ? .green : .orange)
                }
                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("État")
            } footer: {
                Text("Le modèle d’Apple fonctionne sur ton appareil.")
            }

            Section {
                Label("Traitement local et privé", systemImage: "lock.fill")
                Label("Aucun téléchargement manuel de plusieurs Go. iOS gère le modèle.", systemImage: "internaldrive")
                Label("Texte uniquement. Les commandes de la caméra utilisent une IA en ligne.", systemImage: "text.bubble")
            } header: {
                Text("À propos")
            } footer: {
                Text("Comme Gemma en local, ce moteur oriente les commandes de reconnaissance faciale et de recherche en ligne sur l’appareil.")
            }
        }
        .navigationTitle("Apple Intelligence")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { status = apple.availabilityMessage }
    }
}

#Preview {
    NavigationStack { AppleIntelligenceSettingsView() }
}
