import SwiftUI

struct EdithPanel: View {
    @ObservedObject var model: VoiceAgentViewModel
    @ObservedObject private var desk = EdithDesk.shared
    @ObservedObject private var glasses = GlassesManager.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("edith.autoPause") private var autoPause = false
    @AppStorage("edith.detail") private var detail = false
    @AppStorage("edith.gestures") private var gestures = false
    @AppStorage("edith.rapports") private var reports = false
    @AppStorage("edith.alerts") private var alerts = false
    @AppStorage("edith.invoke") private var invoke = false
    @AppStorage("edith.habits") private var habits = false
    @State private var note = ""
    @State private var search = ""
    @State private var send = false
    @State private var mission = false
    @State private var deletion: EdithEntry?

    var body: some View {
        NavigationStack {
            List {
                Section("Lunettes") {
                    Label(glasses.hardware, systemImage: "eyeglasses")
                    if !glasses.powerAlert.isEmpty { Text(glasses.powerAlert).foregroundStyle(.orange) }
                    if glasses.pausedByWear { Text("Vidéo en pause") }
                    Toggle("Pause vidéo au retrait", isOn: $autoPause)
                    Toggle("Alertes vocales de batterie et de chauffe", isOn: $alerts)
                    Toggle("Photo HD avant lecture et inspection", isOn: $detail)
                    Toggle("Invocation Hey Meta au premier plan", isOn: $invoke)
                        .onChange(of: invoke) { _, _ in glasses.configureVoiceInvocation() }
                    if invoke { Text(glasses.invocationState).font(.footnote) }
                    Toggle("Gestes expérimentaux", isOn: $gestures)
                    if gestures {
                        Text(glasses.gestureStatus)
                        Text("À la prochaine vidéo, touche la branche pour couper la voix ou hoche la tête pour répéter la dernière réponse. Selon le matériel.").font(.footnote)
                    }
                }
                if desk.busy { ProgressView("Traitement en cours") }
                if !desk.message.isEmpty { Text(desk.message).foregroundStyle(.secondary) }
                Section("Habitudes") {
                    Toggle("Suggestions selon l’heure", isOn: $habits)
                        .onChange(of: habits) { _, enabled in if !enabled { desk.resetHabits() } }
                    if !desk.suggestion.isEmpty { Text(desk.suggestion) }
                    Text("Compteurs locaux par tranche de quatre heures. Désactive pour les effacer.").font(.footnote)
                }
                inspection
                missions
                EdithShortcuts()
                memory
                if !desk.lastRead.isEmpty {
                    Section("Dernière lecture locale") {
                        Text(verbatim: desk.lastRead).textSelection(.enabled)
                        Button("Effacer") { desk.lastRead = "" }
                    }
                }
                Section("Commandes vocales") {
                    ForEach(["Lis ce document", "Lis le code", "Retiens que les clés sont dans le tiroir",
                             "Mémorise cette image baie de brassage", "Retrouve en mémoire baie",
                             "Prépare une mission compare les offres", "Fais mon briefing"], id: \.self) { Text("« \($0) »") }
                }
            }
            .navigationTitle("Édith")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } }
            .alert("Envoyer les \(desk.photos.count) vues à ChatGPT ?", isPresented: $send) {
                Button("Annuler", role: .cancel) {}
                Button("Générer le rapport") { Task { await model.inspectionReport() } }
            }
            .alert("Autoriser cette mission sur Hermes ?", isPresented: $mission) {
                Button("Annuler", role: .cancel) {}
                Button("Lancer") { Task { await desk.submit() } }
            } message: { Text("Hermes peut utiliser ses outils serveur. Vérifie la commande.\n\n\(desk.draft)") }
            .alert("Effacer ce souvenir de l’iPhone ?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { entry in
                Button("Supprimer", role: .destructive) { desk.remove(entry) }
                Button("Annuler", role: .cancel) {}
            }
        }
    }

    private var inspection: some View {
        Section("Inspection · \(desk.photos.count)/6") {
            Toggle("Rapports avec ChatGPT", isOn: $reports)
            Text("Dis « Commence une inspection », puis « Ajoute cette image au rapport ». Les vues restent en mémoire jusqu’à la fermeture de l’app ou la création du rapport.").font(.footnote)
            ForEach(Array(desk.photos.enumerated()), id: \.offset) { index, photo in
                if let image = UIImage(data: photo) {
                    VStack(alignment: .leading) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                        Button("Retirer la vue \(index + 1)", role: .destructive) {
                            if desk.photos.indices.contains(index) { desk.photos.remove(at: index) }
                        }.disabled(desk.busy)
                    }
                }
            }
            Button("Créer le rapport illustré") { send = true }
                .disabled(!reports || desk.photos.isEmpty || desk.busy)
            if let url = model.reportFile {
                ShareLink(item: url) { Label("Partager le PDF", systemImage: "square.and.arrow.up") }
            }
            if !model.rapportEdith.isEmpty {
                NavigationLink("Lire le dernier rapport") {
                    ScrollView { Text(verbatim: model.rapportEdith).textSelection(.enabled).padding() }
                }
            }
        }
    }

    private var memory: some View {
        Section("Mémoire locale · \(desk.entries.count)/100") {
            TextField("Nouveau souvenir", text: $note, axis: .vertical)
            Button("Mémoriser") {
                do { try desk.remember(note); note = "" }
                catch { desk.message = "Archive pleine ou indisponible." }
            }.disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            TextField("Rechercher un souvenir", text: $search)
            ForEach(desk.matches(search)) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.date.formatted()).font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: entry.text).textSelection(.enabled)
                    if let data = entry.jpeg, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 200)
                    }
                    Button("Supprimer", role: .destructive) { deletion = entry }
                }
            }
        }
    }

    private var missions: some View {
        Section("Missions Hermes") {
            Text("Relais V3 requis. Le serveur travaille pendant ton absence. Rouvre Édith sous deux heures pour récupérer le résultat.").font(.footnote)
            TextField("Décris la mission", text: $desk.draft, axis: .vertical).disabled(desk.busy)
            Button("Vérifier et lancer") { mission = true }.disabled(desk.busy || desk.draft.isEmpty)
            ForEach(desk.jobs) { job in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(job.id.prefix(6)) · \(job.label)").font(.headline)
                    if !job.result.isEmpty { Text(verbatim: job.result).textSelection(.enabled) }
                    Button(job.pending ? "Interrompre le suivi" : "Retirer de l’iPhone", role: .destructive) {
                        Task { await desk.cancel(job) }
                    }
                }
            }
        }
    }
}

private struct EdithShortcuts: View {
    @AppStorage("edith.office") private var office = ""
    @AppStorage("edith.home") private var home = ""
    @AppStorage("edith.network") private var network = ""
    @State private var selected = ""
    @State private var confirm = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section("Raccourcis iOS") {
            Text("Indique les noms de tes raccourcis existants. Édith ouvre uniquement celui que tu confirmes, sans envoyer de photo ni de texte.").font(.footnote)
            shortcut("Microsoft 365", $office)
            shortcut("Maison", $home)
            shortcut("Supervision", $network)
        }
        .alert("Exécuter « \(selected) » ?", isPresented: $confirm) {
            Button("Annuler", role: .cancel) {}
            Button("Ouvrir Raccourcis") {
                var parts = URLComponents(string: "shortcuts://run-shortcut")
                parts?.queryItems = [URLQueryItem(name: "name", value: selected)]
                if let url = parts?.url { openURL(url) }
            }
        }
    }

    private func shortcut(_ label: String, _ name: Binding<String>) -> some View {
        HStack {
            TextField(label, text: name)
            Button("Lancer") { selected = name.wrappedValue; confirm = true }
                .buttonStyle(.borderless)
                .disabled(name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}
