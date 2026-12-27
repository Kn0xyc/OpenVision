import SwiftUI

enum EdithFiles {
    static func temporary(_ data: Data, suffix: String) throws -> URL {
        guard ["md", "json", "csv", "html", "txt"].contains(suffix) else { throw RelayProblem("Format inconnu.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EdithExports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Edith-\(UUID().uuidString).\(suffix)")
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        return file
    }
}

private struct EdithFileRef: Codable, Identifiable {
    let id: String
    let format: String
    let date: Date
    let host: String
}

struct EdithDocuments: View {
    @ObservedObject var model: VoiceAgentViewModel
    @ObservedObject private var desk = EdithDesk.shared
    @ObservedObject private var relay = EdithRelay.shared
    @AppStorage("edith.documentRefs") private var index = Data()
    @State private var title = "Inspection"
    @State private var kind = "rapport"
    @State private var context = ""
    @State private var notes = ""
    @State private var format = "md"
    @State private var file: URL?
    @State private var removing: EdithFileRef?
    @State private var busy = false
    @State private var message = ""
    private var host: String { SettingsManager.shared.settings.hermesServerURL }
    private var files: [EdithFileRef] {
        let saved = (try? JSONDecoder().decode([EdithFileRef].self, from: index)) ?? []
        return saved.filter { Date().timeIntervalSince($0.date) < 86400 }
    }

    var body: some View {
        Group {
            Section("Nouveau document") {
                TextField("Titre", text: $title)
                TextField("Type", text: $kind)
                TextField("Contexte", text: $context, axis: .vertical)
                TextField("Une note par ligne", text: $notes, axis: .vertical)
                Menu("Insérer dans les notes") {
                    Button("Notes d’inspection") { add(model.reportNotes) }.disabled(model.reportNotes.isEmpty)
                    Button("Dernier rapport") { add(model.rapportEdith) }.disabled(model.rapportEdith.isEmpty)
                    Button("Dernière lecture") { add(desk.lastRead) }.disabled(desk.lastRead.isEmpty)
                    Button("Écarts de lecture") { add(desk.comparison) }.disabled(desk.comparison.isEmpty)
                }
                Picker("Format", selection: $format) {
                    ForEach(["md","json","csv","html"], id: \.self) { Text($0.uppercased()).tag($0) }
                }
                Text("Le texte affiché sera transmis à ton serveur. Le document y reste disponible 24 h.").font(.footnote)
                Button("Créer sur le serveur") { create() }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(verbatim: message).textSelection(.enabled) }
            if let file { ShareLink(item: file) { Label("Enregistrer ou partager le fichier", systemImage: "square.and.arrow.up") } }
            Section("Créés sur cet iPhone · 24 h") {
                ForEach(files.filter { $0.host == host }) { item in
                    VStack(alignment: .leading) {
                        Text(item.format.uppercased() + " · " + item.date.formatted())
                        Text(verbatim: item.id).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Télécharger") { download(item) }
                            Spacer()
                            Button("Supprimer", role: .destructive) { removing = item }
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .disabled(busy)
        .alert("Supprimer ce document du serveur ?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("Supprimer", role: .destructive) { remove(item) }
            Button("Annuler", role: .cancel) {}
        }
    }

    private func add(_ text: String) { notes += (notes.isEmpty ? "" : "\n") + text }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        file = nil
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { message = error.localizedDescription }
        }
    }

    private func create() {
        let lines = notes.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let body: [String: Any] = ["title": title, "kind": kind, "notes": lines, "context": context, "format": format]
        run {
            let data = try await relay.call(.documents, body: body)
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = obj["id"] as? String, EdithRelay.validID(id) else { throw RelayProblem("Identifiant absent.") }
            let item = EdithFileRef(id: id, format: format, date: Date(), host: host)
            index = try JSONEncoder().encode([item] + files)
            message = "Document créé. Choisis Télécharger pour l’enregistrer."
        }
    }

    private func download(_ item: EdithFileRef) {
        run {
            let data = try await relay.call(.documents, document: item.id)
            file = try EdithFiles.temporary(data, suffix: item.format)
        }
    }

    private func remove(_ item: EdithFileRef) {
        run {
            _ = try await relay.call(.documents, document: item.id, delete: true)
            index = try JSONEncoder().encode(files.filter { $0.id != item.id || $0.host != item.host })
            message = "Document supprimé du serveur."
        }
    }
}
