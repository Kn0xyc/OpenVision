// OpenVision - TelemetrySettingsView.swift
// Live metrics panel + configuration for the optional self-hosted push.
//
// The live section is always useful (marking turn stages is free and always on); only the push
// needs configuring. See telemetry/README.md for the docker-compose stack this talks to.

import SwiftUI

struct TelemetrySettingsView: View {
    @ObservedObject private var metrics = MetricsCollector.shared
    @ObservedObject private var settingsManager = SettingsManager.shared

    var body: some View {
        List {
            liveSection
            turnsSection
            pushSection
            privacySection
        }
        .navigationTitle("Télémétrie")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Sampling only runs while this screen is open unless push is on — no point paying
            // for it otherwise.
            metrics.startSampling()
        }
        .onDisappear {
            if !settingsManager.settings.telemetryEnabled { metrics.stopSampling() }
        }
    }

    // MARK: - Live device state

    private var liveSection: some View {
        Section("Appareil") {
            if let system = metrics.latestSystem {
                metricRow("Mémoire", String(format: "%.0f / %.0f Mo",
                                           system.memoryFootprintMB, system.memoryTotalMB))
                metricRow("Mémoire encore disponible", String(format: "%.0f Mo", system.memoryAvailableMB),
                          tint: system.memoryAvailableMB < 500 ? .orange : nil)
                metricRow("Processeur", String(format: "%.0f%%", system.cpuPercent))
                metricRow("État thermique", system.thermalLabel.capitalized,
                          tint: system.thermalLevel >= 2 ? .orange : nil)
                if let battery = system.batteryLevel {
                    metricRow("Batterie", String(format: "%.0f%%", battery * 100))
                }
                if system.isLowPowerMode {
                    metricRow("Mode économie d’énergie", "Activé", tint: .orange)
                }
            } else {
                Text("Mesure…").foregroundStyle(.secondary)
            }

            Text("iOS ne fournit pas la température exacte. L’état thermique indique la charge "
                 + "thermique globale et le pourcentage processeur concerne cette app.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Turn latency

    private var turnsSection: some View {
        Section("Échanges récents") {
            if metrics.recentTurns.isEmpty {
                Text("Aucun échange enregistré.").foregroundStyle(.secondary)
            } else {
                ForEach(metrics.recentTurns.prefix(8)) { turn in
                    turnRow(turn)
                }
            }
        }
    }

    private func turnRow(_ turn: TurnTimeline) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(turn.perceivedLatency.map { String(format: "%.2f s", $0) } ?? "—")
                    .font(.system(.title3, design: .monospaced))
                    .fontWeight(.semibold)
                Text("perceived").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if turn.abandoned {
                    Text("abandoned").font(.caption2).foregroundStyle(.orange)
                }
            }
            // The stage breakdown is the whole point: it says WHICH part was slow.
            Text(stageBreakdown(turn))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
            if let rate = turn.tokensPerSecond {
                Text(String(format: "%.1f jetons/s", rate))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func stageBreakdown(_ turn: TurnTimeline) -> String {
        var parts: [String] = []
        if let v = turn.commitDuration { parts.append(String(format: "validation %.2f", v)) }
        if let v = turn.timeToFirstToken { parts.append(String(format: "premier jeton %.2f", v)) }
        if let v = turn.generationDuration { parts.append(String(format: "génération %.2f", v)) }
        if let v = turn.ttsLeadIn { parts.append(String(format: "voix %.2f", v)) }
        return parts.isEmpty ? "aucune étape enregistrée" : parts.joined(separator: " · ")
    }

    // MARK: - Push configuration

    private var pushSection: some View {
        Section {
            Toggle("Envoyer vers InfluxDB", isOn: Binding(
                get: { settingsManager.settings.telemetryEnabled },
                set: { newValue in
                    settingsManager.settings.telemetryEnabled = newValue
                    applyTelemetryConfiguration()
                }
            ))

            if settingsManager.settings.telemetryEnabled {
                labelledField("URL", "http://192.168.1.20:8086",
                              text: $settingsManager.settings.telemetryURL,
                              keyboard: .URL)
                labelledField("Compartiment", "metrics", text: $settingsManager.settings.telemetryBucket)
                labelledField("Organisation", "openvision", text: $settingsManager.settings.telemetryOrg)
                labelledField("Jeton", "Jeton InfluxDB v2",
                              text: $settingsManager.settings.telemetryToken, secure: true)
                labelledField("Étiquette de l’appareil", "iphone",
                              text: $settingsManager.settings.telemetryDeviceName)

                Button("Appliquer et envoyer un échantillon") {
                    applyTelemetryConfiguration()
                    metrics.sampleNow()
                    metrics.flush()
                }

                if metrics.isPushEnabled {
                    Label("Envoi en cours", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                }
            }
        } header: {
            Text("Envoi vers ton serveur")
        } footer: {
            Text("Utilise l’IP locale de ton ordinateur ou son nom en .local. Ici, localhost désigne ton iPhone. "
                 + "Lance les services avec telemetry/docker-compose.yml.")
        }
    }

    private var privacySection: some View {
        Section {
            Text("Seuls les temps de réponse et l’état de l’appareil sont transmis. Les transcriptions, réponses, consignes et "
                 + "arguments des outils ne sont jamais envoyés.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Helpers

    /// Shared with the launch restore path so the two can't drift — see
    /// `MetricsCollector.applySavedConfiguration()`.
    private func applyTelemetryConfiguration() {
        metrics.applySavedConfiguration()
    }

    private func metricRow(_ label: String, _ value: String, tint: Color? = nil) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(tint ?? .secondary)
        }
    }

    @ViewBuilder
    private func labelledField(_ label: String, _ placeholder: String,
                               text: Binding<String>, secure: Bool = false,
                               keyboard: UIKeyboardType = .default) -> some View {
        HStack {
            Text(label).frame(width: 90, alignment: .leading)
            if secure {
                SecureField(placeholder, text: text)
            } else {
                TextField(placeholder, text: text)
                    .keyboardType(keyboard)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        }
    }
}
