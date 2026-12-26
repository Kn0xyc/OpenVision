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
    @AppStorage("edith.captions") private var captions = false
    @AppStorage("edith.pcm") private var pcm = false
    @AppStorage("edith.notifications") private var notifications = false
    @AppStorage("edith.anticipate") private var anticipate = false
    @AppStorage("edith.watch") private var watch = false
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
                    Toggle("Prévenir 15 min avant un rendez-vous", isOn: $anticipate)
                    Text("En session vocale avec accès au calendrier iOS.").font(.footnote)
                    Toggle("Suggestions selon l’heure", isOn: $habits)
                        .onChange(of: habits) { _, enabled in if !enabled { desk.resetHabits() } }
                    if !desk.suggestion.isEmpty { Text(desk.suggestion) }
                    Text("Compteurs locaux par tranche de quatre heures. Désactive pour les effacer.").font(.footnote)
                }
                Section("Vision et audio") {
                    Toggle("Veille visuelle locale en vidéo", isOn: $watch)
                    Text("En vidéo, dis « Suis cet objet » en le centrant, puis « Fin du suivi ».").font(.footnote)
                    if !desk.monitoring.isEmpty { Text(desk.monitoring) }
                    Toggle("Audio Meta synchronisé à l’enregistrement", isOn: $pcm)
                    Text("À la prochaine vidéo, Meta AI pourra demander l’accès au micro. Sans flux reçu au démarrage, le micro iOS prend le relais.").font(.footnote)
                    Toggle("Sous-titres Meta pendant la vidéo", isOn: $captions)
                        .onChange(of: captions) { _, enabled in if !enabled { glasses.stopCaptions() } }
                    Text(glasses.audioStatus)
                    Text(glasses.wifiStatus)
                }
                inspection
                missions
                Section("Services") {
                    NavigationLink("Applications et partage") { EdithConnections(model: model) }
                    NavigationLink("Mémoire sur le serveur") { EdithServerMemory() }
                }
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
            .navigationDestination(isPresented: $model.connections) { EdithConnections(model: model) }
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
            Toggle("Rappel et notifications de mission", isOn: $notifications)
                .onChange(of: notifications) { _, enabled in desk.setNotifications(enabled) }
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



private struct EdithServerMemory: View {
    @ObservedObject var desk = EdithDesk.shared
    @State private var query = ""
    @State private var save: EdithEntry?
    @State private var deletion: EdithHit?
    var body: some View {
        List {
            Section("Recherche sur llm-server") {
                TextField("Ex. emplacement des clés", text: $query)
                Button("Rechercher") { Task { await desk.memory("POST", query: query) } }
                    .disabled(desk.busy || query.isEmpty)
                Text(desk.message).font(.footnote)
                ForEach(desk.results) { hit in
                    VStack(alignment: .leading) {
                        Text(verbatim: hit.text)
                        if let data = hit.jpeg, let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFit()
                        }
                        Button("Supprimer du serveur", role: .destructive) { deletion = hit }
                    }
                }
            }
            Section("Choisir un souvenir à copier") {
                Text("Le texte, la photo éventuelle et son index sont envoyés au relais HTTPS. Une suppression locale laisse la copie serveur intacte.").font(.footnote)
                ForEach(desk.entries) { item in
                    Button { save = item } label: { Label(item.text, systemImage: item.jpeg == nil ? "note.text" : "photo") }
                    if let image = item.jpeg {
                        Button("Chercher sur le serveur par empreinte visuelle") {
                            Task { await desk.memory("POST", similar: image) }
                        }.disabled(desk.busy)
                    }
                }
            }
        }
        .navigationTitle("Mémoire distante")
        .alert("Copier ce souvenir sur le serveur ?", isPresented: Binding(get: { save != nil }, set: { if !$0 { save = nil } }), presenting: save) { item in
            Button("Copier") { Task { await desk.memory("PUT", entry: item) } }
            Button("Annuler", role: .cancel) {}
        } message: { item in Text(item.text + (item.jpeg == nil ? "" : " · Photo incluse")) }
        .alert("Effacer la copie serveur ?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { item in
            Button("Effacer", role: .destructive) { Task { await desk.memory("DELETE", deleteID: item.id) } }
            Button("Annuler", role: .cancel) {}
        }
    }
}

struct EdithDestination: Identifiable {
    let name: String
    let address: String
    let group: String
    var id: String { name }
    static let all: [EdithDestination] = [
        ("Meta AI", "https://www.meta.ai/", "Meta"),
        ("WhatsApp", "https://www.whatsapp.com/", "Communication"),
        ("Messenger", "https://www.messenger.com/", "Communication"),
        ("Instagram", "https://www.instagram.com/", "Communication"),
        ("Facebook", "https://www.facebook.com/", "Communication"),
        ("Messages", "sms:", "Communication"),
        ("Téléphone", "tel:", "Communication"),
        ("Spotify", "https://open.spotify.com/", "Audio"),
        ("Apple Music", "https://music.apple.com/", "Audio"),
        ("Amazon Music", "https://music.amazon.fr/", "Audio"),
        ("Audible", "https://www.audible.fr/", "Audio"),
        ("Shazam", "https://www.shazam.com/", "Audio"),
        ("Calm", "https://www.calm.com/", "Audio"),
        ("Santé", "x-apple-health://", "Activité"),
        ("Garmin Connect", "https://connect.garmin.com/", "Activité"),
        ("Strava", "https://www.strava.com/", "Activité"),
        ("Arccos Golf", "https://www.arccosgolf.com/", "Activité"),
        ("18Birdies", "https://18birdies.com/", "Activité"),
        ("Be My Eyes", "https://www.bemyeyes.com/", "Accessibilité")
    ].map { EdithDestination(name: $0.0, address: $0.1, group: $0.2) }

    func link(_ input: String) -> URL? {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = term.filter { $0.isNumber || $0 == "+" }
        if name == "Téléphone" || name == "Messages" {
            if name == "Messages" && term.isEmpty { return URL(string: "sms:") }
            guard term.allSatisfy({ $0.isNumber || "+ -().".contains($0) }) else { return nil }
            guard phone.filter({ $0.isNumber }).count >= 3, phone.count <= 16,
                  !phone.dropFirst().contains("+") else { return nil }
            return URL(string: address + phone)
        }
        guard !term.isEmpty else { return URL(string: address) }
        if name == "Spotify" {
            var url = URLComponents(string: address)
            url?.path = "/search/" + term
            return url?.url
        }
        let targets = ["WhatsApp": ("https://wa.me/", "text"), "Apple Music": ("https://music.apple.com/fr/search", "term"),
                       "Audible": ("https://www.audible.fr/search", "keywords")]
        guard let (base, key) = targets[name] else { return URL(string: address) }
        var url = URLComponents(string: base)
        url?.queryItems = [URLQueryItem(name: key, value: term)]
        return url?.url
    }
}

struct EdithConnections: View {
    @ObservedObject var model: VoiceAgentViewModel
    @State private var term = ""
    @State private var selected: EdithDestination?
    @State private var shortcut = ""
    @State private var error = ""
    @Environment(\.openURL) private var openURL
    var body: some View {
        List {
            Section("Comptes Meta") {
                Text("Dans Meta AI, ouvre Lunettes → Paramètres de l’appareil → Applications. La liste dépend des lunettes et du pays. Ces accès ouvrent une app ou son site, sans importer tes comptes.")
                TextField("Numéro, message WhatsApp ou recherche audio", text: $term, axis: .vertical)
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                if let url = model.reportFile { ShareLink(item: url) { Label("Partager le PDF via iOS", systemImage: "square.and.arrow.up") } }
                if !term.isEmpty { ShareLink(item: term) { Text("Partager le texte via iOS") } }
            }
            ForEach(["Meta", "Communication", "Audio", "Activité", "Accessibilité"], id: \.self) { group in
                Section(group) {
                    ForEach(EdithDestination.all.filter { $0.group == group }) { item in
                        Button(item.name) { selected = item }
                    }
                }
            }
        }
        .navigationTitle("Applications")
        .onAppear { selected = model.destination; model.destination = nil }
        .alert("Ouvrir cette destination ?", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { item in
            TextField("Raccourci iOS facultatif pour ce service", text: $shortcut)
            Button("Exécuter le raccourci") {
                let key = "edith.link." + item.name
                let saved = UserDefaults.standard.string(forKey: key) ?? ""
                let chosen = shortcut.isEmpty ? saved : shortcut
                guard !chosen.isEmpty else { error = "Indique le nom d’un raccourci existant."; return }
                UserDefaults.standard.set(chosen, forKey: key)
                var parts = URLComponents(string: "shortcuts://run-shortcut")
                parts?.queryItems = [URLQueryItem(name: "name", value: chosen)]
                if let url = parts?.url { openURL(url) }
            }
            Button("Ouvrir directement") {
                guard let url = item.link(term) else { error = "Saisis un numéro valide."; return }
                error = ""
                openURL(url) { ok in if !ok { error = "Application indisponible sur cet iPhone." } }
            }
            Button("Annuler", role: .cancel) {}
        } message: { item in
            let saved = UserDefaults.standard.string(forKey: "edith.link." + item.name) ?? "aucun"
            Text(verbatim: (item.link(term)?.absoluteString ?? "Numéro requis") + "\nRaccourci enregistré · " + saved)
        }
        .onChange(of: selected?.id) { _, _ in shortcut = "" }
    }
}
