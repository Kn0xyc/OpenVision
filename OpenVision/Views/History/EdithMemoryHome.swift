import SwiftUI
import UIKit

struct EdithMemoryHome: View {
    @ObservedObject private var memory = EdithMemory.shared
    @State private var query = ""
    @State private var pane = 0
    @State private var recentOnly = false
    @State private var photoOnly = false
    @State private var placeFilter = ""
    @State private var correction = ""
    @State private var correctionNote = ""

    private var places: [String] {
        Array(Set(memory.sightings.map(\.place).filter { !$0.isEmpty })).sorted()
    }

    private var filtered: [EdithSighting] {
        let needle = EdithDesk.normalize(query)
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date.distantPast
        return memory.sightings.sorted { $0.date > $1.date }.filter { sighting in
            if recentOnly && sighting.date < cutoff { return false }
            if photoOnly && sighting.jpeg == nil { return false }
            if !placeFilter.isEmpty && sighting.place != placeFilter { return false }
            guard !needle.isEmpty else { return true }
            let blob = EdithDesk.normalize((sighting.objects + [sighting.text, sighting.place]).joined(separator: " "))
            return needle.split(separator: " ").allSatisfy { blob.contains($0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mémoire", selection: $pane) {
                Text("Souvenirs").tag(0)
                Text("Conversations").tag(1)
            }
            .pickerStyle(.segmented)
            .padding()
            if pane == 0 {
                NavigationStack {
                    List {
                        Section("Filtres") {
                            Toggle("Sept derniers jours", isOn: $recentOnly)
                            Toggle("Avec photo seulement", isOn: $photoOnly)
                            Picker("Lieu", selection: $placeFilter) {
                                Text("Tous les lieux").tag("")
                                ForEach(places, id: \.self) { place in
                                    Text(place).tag(place)
                                }
                            }
                        }
                        if !EdithLife.prive {
                            Section("Correction") {
                                TextField("Corriger le dernier souvenir", text: $correction)
                                Button("Enregistrer la correction") {
                                    correctionNote = EdithMemory.shared.correctLatest(correction)
                                    if correctionNote.contains("corrigé") { correction = "" }
                                }
                                if !correctionNote.isEmpty {
                                    Text(correctionNote).font(.caption).foregroundColor(.secondary)
                                }
                            }
                        }
                        Section("Souvenirs visuels") {
                        if filtered.isEmpty {
                            Text(query.isEmpty ? "Aucun souvenir visuel conservé." : "Aucun souvenir ne correspond.")
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(filtered) { sighting in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(sighting.objects.prefix(3).joined(separator: ", ").ifEmpty(sighting.place))
                                        .font(.headline)
                                    Text("\(sighting.date.formatted(date: .numeric, time: .shortened)) · \(sighting.place)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    if EdithLife.prive {
                                        Text("Mode privé : le contenu détaillé est masqué.")
                                            .font(.caption)
                                    } else if !sighting.text.isEmpty {
                                        Text(String(sighting.text.prefix(140)))
                                            .font(.subheadline)
                                    }
                                    Text(sighting.jpeg == nil ? "Sans photo conservée" : "Preuve photo locale")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                .swipeActions {
                                    Button("Oublier", role: .destructive) {
                                        _ = EdithMemory.shared.forgetSighting(sighting.id)
                                    }
                                }
                            }
                        }
                        }
                        Section("Objets appris") {
                            if memory.objects.isEmpty {
                                Text("Aucun objet personnel enregistré.")
                                    .foregroundColor(.secondary)
                            } else {
                                ForEach(memory.objects) { object in
                                    VStack(alignment: .leading) {
                                        Text(object.name)
                                        Text("\(object.prints.count) angle(s). Ce n’est pas une identification certaine.")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    .swipeActions {
                                        Button("Oublier", role: .destructive) {
                                            _ = EdithMemory.shared.forget(object.name)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .navigationTitle("Mémoire")
                    .searchable(text: $query, prompt: "Rechercher un souvenir")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("Mémoire") {
                                Button("Exporter sans photo") {
                                    query = ""
                                    UIPasteboard.general.string = EdithMemory.shared.exportSpoken()
                                }
                                Button("Oublier plus de 7 jours", role: .destructive) {
                                    _ = EdithMemory.shared.forgetOlderThan(days: 7)
                                }
                            }
                        }
                    }
                }
            } else {
                ConversationListView()
            }
        }
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
