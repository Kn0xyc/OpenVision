// OpenVision - AdditionalInstructionsView.swift
// Custom AI instructions editor

import SwiftUI

struct AdditionalInstructionsView: View {
    // MARK: - Environment

    @EnvironmentObject var settingsManager: SettingsManager
    @Environment(\.dismiss) private var dismiss

    // MARK: - State

    @State private var instructions: String = ""

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            // Editor
            TextEditor(text: $instructions)
                .padding()
                .scrollContentBackground(.hidden)
                .background(Color(.systemGroupedBackground))

            // Character count
            HStack {
                Spacer()
                Text("\(instructions.count) caractères")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding()
            }
            .background(Color(.systemGroupedBackground))
        }
        .navigationTitle("Instructions personnalisées")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Enregistrer") {
                    saveInstructions()
                    dismiss()
                }
            }

            ToolbarItem(placement: .cancellationAction) {
                Button("Annuler") {
                    dismiss()
                }
            }
        }
        .onAppear {
            instructions = settingsManager.settings.userPrompt
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Divider()

                Text("Ces consignes complètent les instructions de l’assistante.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }
            .background(Color(.systemBackground))
        }
    }

    // MARK: - Methods

    private func saveInstructions() {
        settingsManager.settings.userPrompt = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        settingsManager.saveNow()
    }
}

#Preview {
    NavigationStack {
        AdditionalInstructionsView()
            .environmentObject(SettingsManager.shared)
    }
}
