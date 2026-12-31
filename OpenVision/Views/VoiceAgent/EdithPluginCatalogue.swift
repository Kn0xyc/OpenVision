import SwiftUI
import LocalAuthentication

struct EdithPluginCatalogue: View {
    @ObservedObject private var plugins = EdithPlugins.shared
    @AppStorage("edith.rapports") private var reports = false
    @AppStorage("edith.rapports.relais") private var relayReports = false
    @AppStorage("edith.produits") private var products = false
    @AppStorage("edith.detail") private var detail = true
    @AppStorage("edith.autoPause") private var autoPause = false
    @AppStorage("edith.alerts") private var alerts = false
    @AppStorage("edith.watch") private var watch = false
    @AppStorage("edith.offline") private var offline = false
    @AppStorage("edith.anticipate") private var anticipate = false
    @AppStorage("edith.gestures") private var gestures = false
    @AppStorage("edith.pcm") private var pcm = false
    @State private var filter = ""
    @State private var activeOnly = false
    @AppStorage("edith.plugin.favorites") private var favorites = ""
    @State private var adding = false
    @State private var phrase = ""
    @State private var name = ""
    @State private var error = ""

    private func matches(_ text: String, _ active: Bool) -> Bool {
        (!activeOnly || active) && (filter.isEmpty || text.localizedStandardContains(filter))
    }

    private func toggle(_ key: String) -> Binding<Bool> {
        Binding(get: { plugins.enabled(key) }, set: { plugins.set(key, $0) })
    }

    private var nativeControls: some View {
        Section("Édith et lunettes") {
            if matches("Photo HD", detail) { Toggle("Photo HD hors vidéo", isOn: $detail) }
            if matches("Pause vidéo au retrait", autoPause) { Toggle("Pause vidéo au retrait", isOn: $autoPause) }
            if matches("Alertes batterie et chauffe", alerts) { Toggle("Alertes batterie et chauffe", isOn: $alerts) }
            if matches("Veille visuelle locale", watch) { Toggle("Veille visuelle locale", isOn: $watch) }
            if matches("Mode sans réseau", offline) {
                Toggle("Mode sans réseau", isOn: $offline)
                Text("Refuse météo, web, relais, ChatGPT, Hermes et identification produit. Dictée, OCR et aide locale restent disponibles.").font(.footnote)
            }
            if matches("Gestes expérimentaux", gestures) { Toggle("Gestes expérimentaux", isOn: $gestures) }
            if matches("Audio Meta", pcm) { Toggle("Audio Meta à la prochaine vidéo", isOn: $pcm) }
            if matches("Alertes calendrier", anticipate) { Toggle("Alertes calendrier en session", isOn: $anticipate) }
            if matches("Rapports ChatGPT", reports) {
                Toggle("Rapports ChatGPT", isOn: $reports)
                Text("Consentement distinct. Une demande vocale de rapport peut transmettre la photo à ChatGPT. Sans ce réglage, Édith fait un rapport local.").font(.footnote)
            }
            if matches("Rapports relais", relayReports) {
                Toggle("Rapports via le relais V4", isOn: $relayReports)
                Text("Consentement distinct de ChatGPT. Aucune bascule silencieuse entre fournisseurs. Le plugin vision doit rester actif.").font(.footnote)
            }
            if matches("Identification produit", products) {
                Toggle("Identifier un produit via Open Food Facts", isOn: $products)
                Text("Envoie seulement le code-barres à Open Food Facts. Aucune URL n’est ouverte. Désactivé par défaut.").font(.footnote)
            }
            if matches("Lecture locale", plugins.enabled("local.read")) { Toggle("Lecture locale", isOn: toggle("local.read")) }
            if matches("Scan local", plugins.enabled("local.scan")) { Toggle("Scan multipage", isOn: toggle("local.scan")) }
            if matches("Rapport local", plugins.enabled("local.report")) { Toggle("Rapport local", isOn: toggle("local.report")) }
            if matches("Couleur lumière", plugins.enabled("local.color")) { Toggle("Couleur et lumière", isOn: toggle("local.color")) }
            if matches("Traduction étiquette", plugins.enabled("local.translate")) { Toggle("Traduction d’étiquette", isOn: toggle("local.translate")) }
            if matches("Recherche objet", plugins.enabled("local.find")) { Toggle("Recherche d’objet", isOn: toggle("local.find")) }
            if matches("Zones", plugins.enabled("local.zone")) { Toggle("Description par zone", isOn: toggle("local.zone")) }
            if matches("Mémoire visuelle", plugins.enabled("local.memory")) { Toggle("Mémoire visuelle", isOn: toggle("local.memory")) }
            if matches("Assistance conversation", plugins.enabled("local.talk")) { Toggle("Assistance conversation", isOn: toggle("local.talk")) }
            if matches("Veille commandée", plugins.enabled("local.watch")) { Toggle("Veille et surveillance", isOn: toggle("local.watch")) }
            if matches("Quotidien", plugins.enabled("local.daily")) { Toggle("Rappels, messages, allure", isOn: toggle("local.daily")) }
        }
    }

    var body: some View {
        Group {
            Section {
                TextField("Rechercher un plugin", text: $filter)
                Toggle("Actifs uniquement", isOn: $activeOnly)
                if !favorites.isEmpty {
                    Text("Favoris : \(favorites)")
                        .font(.footnote)
                }
                Button(favorites.contains("Lecture") ? "Retirer Lecture des favoris" : "Ajouter Lecture aux favoris") {
                    favorites = favorites.contains("Lecture") ? "" : "Lecture"
                }
                Text("Ces réglages contrôlent les actions d’Édith sur cet iPhone. Ils ne modifient pas les services du serveur ni tes comptes.").font(.footnote).foregroundStyle(.secondary)
            }
            if matches("Tesla automobile voiture", plugins.tesla) {
                Section("Voiture") {
                    Toggle(isOn: $plugins.tesla) { Label("Tesla", systemImage: "car.fill") }
                    if plugins.tesla {
                        NavigationLink("Configurer les commandes Tesla") { List { EdithActionList() }.navigationTitle("Tesla") }
                    }
                    Text("Via les raccourcis de l’app Tesla. Sans Fleet API.").font(.footnote)
                }
            }
            Section("Mes plugins iPhone") {
                if matches("Raccourci libre", plugins.enabled("shortcut")) {
                    Toggle("Raccourci libre dans Services", isOn: toggle("shortcut"))
                }
                ForEach(plugins.actions.filter { !$0.tesla && matches($0.phrase, $0.ready) }) { action in
                    EdithActionRow(item: action)
                }
                Button { adding = true } label: { Label("Ajouter un plugin", systemImage: "plus.circle") }
            }
            nativeControls
            Section("Disponibilité du registre") {
                ForEach(EdithRegistry.actions.filter { EdithRegistry.availability(of: $0).0 != "prêt" }.prefix(8), id: \.id) { action in
                    let state = EdithRegistry.availability(of: action)
                    VStack(alignment: .leading) {
                        Text(action.title)
                        Text("\(state.0) · \(state.1)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("Relais Édith") {
                ForEach(EdithEndpoint.allCases.filter { matches($0.title, plugins.enabled($0)) }, id: \.self) { route in
                    Toggle(isOn: toggle("relay." + route.rawValue)) {
                        Label(route.title, systemImage: route.symbol)
                    }
                }
            }
            ForEach(["Meta", "Communication", "Audio", "Activité", "Accessibilité"], id: \.self) { group in
                let entries = EdithDestination.all.filter { $0.group == group && matches($0.name, plugins.enabled($0)) }
                if !entries.isEmpty {
                    Section(group) {
                        ForEach(entries) { item in
                            Toggle(item.name, isOn: toggle("app." + item.name))
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                Form {
                    Section("Raccourci déjà créé sur cet iPhone") {
                        TextField("Nom du plugin", text: $phrase)
                        TextField("Nom exact du raccourci iOS", text: $name)
                        Text("Dis « Lance le plugin \(phrase) ». Édith demandera confirmation avant d’ouvrir Raccourcis.").font(.footnote)
                        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                    }
                }
                .navigationTitle("Nouveau plugin")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler") { adding = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Ajouter") {
                            let item = EdithShortcutPlugin(id: UUID().uuidString, phrase: phrase.trimmingCharacters(in: .whitespacesAndNewlines),
                                                         shortcut: name.trimmingCharacters(in: .whitespacesAndNewlines), enabled: true)
                            guard plugins.save(item) else { error = "Vérifie les deux noms et choisis une commande unique."; return }
                            phrase = ""; name = ""; error = ""; adding = false
                        }
                    }
                }
            }
        }
    }
}

struct EdithActionList: View {
    @ObservedObject private var plugins = EdithPlugins.shared
    var body: some View {
        Section("Raccourcis Tesla") {
            Text("Dans Raccourcis, touche +, recherche Tesla et choisis une action disponible pour ta voiture. Donne au raccourci le nom affiché ci-dessous ou adapte ce nom ici. Vérifie le véhicule et l’action avant d’activer la commande.").font(.footnote)
            Link("Ouvrir Raccourcis", destination: URL(string: "shortcuts://")!)
        }
        ForEach(plugins.actions.filter { $0.tesla }) { item in
            Section { EdithActionRow(item: item) }
        }
    }
}

struct EdithActionRow: View {
    let item: EdithShortcutPlugin
    @ObservedObject private var plugins = EdithPlugins.shared
    @State private var editing = false
    @State private var name = ""
    @State private var confirm = false
    @State private var removing = false
    @State private var authorizing = false
    @State private var message = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(item.spoken, isOn: Binding(get: { item.enabled }, set: { enabled in
                var next = item
                next.enabled = enabled
                plugins.save(next)
            }))
            Text(item.shortcut).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Modifier") { name = item.shortcut; editing = true }
                Spacer()
                Button("Exécuter") { confirm = true }.disabled(!plugins.allowed(item))
                if !item.tesla { Button("Supprimer", role: .destructive) { removing = true } }
            }.buttonStyle(.borderless)
            if !message.isEmpty { Text(message).font(.footnote) }
        }.disabled(authorizing)
        .alert("Nom du raccourci iOS", isPresented: $editing) {
            TextField("Nom exact", text: $name)
            Button("Annuler", role: .cancel) {}
            Button("Enregistrer") {
                var next = item
                next.shortcut = name.trimmingCharacters(in: .whitespacesAndNewlines)
                next.enabled = false
                message = plugins.save(next) ? "Vérifie le raccourci puis réactive-le." : "Nom invalide."
            }
        }
        .alert("Supprimer le plugin d’Édith ?", isPresented: $removing) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) { plugins.remove(item) }
        }
        .alert("Exécuter « \(item.shortcut) » ?", isPresented: $confirm) {
            Button("Annuler", role: .cancel) {}
            Button("Confirmer") { Task { await run() } }
        } message: { Text("Vérifie le contenu et la cible du raccourci. Édith ne peut pas vérifier l’action réalisée.") }
    }

    @MainActor private func run() async {
        guard !authorizing, plugins.allowed(item), let url = item.url else { return }
        authorizing = true
        defer { authorizing = false }
        let context = LAContext()
        do {
            let accepted = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Autoriser le raccourci \(item.shortcut)")
            guard accepted, plugins.allowed(item), !Task.isCancelled else { return }
            openURL(url) { ok in
                message = ok ? "Demande transmise à Raccourcis. Vérifie le résultat dans l’application." : "Impossible d’ouvrir Raccourcis."
            }
        } catch { message = "Commande annulée ou authentification indisponible." }
    }
}
