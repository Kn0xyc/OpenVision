import Foundation

enum EdithRisk: String {
    case low, confirm, privacy
}

struct EdithAction: Identifiable, Equatable {
    let id: String
    let plugin: String
    let title: String
    let aliases: [String]
    let examples: [String]
    let usage: String
    let risk: EdithRisk
    var voiceToggle: Bool { risk != .privacy }

    func matches(_ key: String) -> Bool { aliases.contains(key) }
}

/// Registre commun : aide, catalogue, alias et disponibilité.
enum EdithRegistry {
    static let actions: [EdithAction] = session + help + report + scan + field + assist + relay + plugins

    static func action(for key: String) -> EdithAction? {
        actions.first { $0.matches(key) }
    }

    static func usage(for query: String) -> String {
        let key = EdithPhrase.prepare(query).key
        if let action = action(for: key) ?? actions.first(where: { $0.title.localizedStandardContains(query) || $0.aliases.contains(where: { key.contains($0) }) }) {
            return "\(action.title). \(action.usage) Exemple : \(action.examples.first ?? action.aliases[0])."
        }
        return "Je ne trouve pas cette commande. Dis « Que peux-tu faire ? »."
    }

    @MainActor
    static func helpText() -> String {
        let ready = available()
        let lines = ready.prefix(12).map { "« \($0.examples.first ?? $0.aliases[0]) »" }
        return "Je peux " + ready.prefix(8).map(\.title).joined(separator: ", ")
            + ". Exemples : " + lines.joined(separator: ", ")
            + ". Dis « Comment utiliser » suivi d’une commande pour le détail."
    }

    @MainActor
    static func pluginsSpoken() -> String {
        let plugins = EdithPlugins.shared
        var parts: [String] = []
        for route in EdithEndpoint.allCases {
            parts.append((plugins.enabled(route) ? "actif " : "coupé ") + route.title)
        }
        parts.append(plugins.tesla ? "Tesla actif" : "Tesla coupé")
        parts.append(UserDefaults.standard.bool(forKey: "edith.rapports") ? "Rapports ChatGPT actifs" : "Rapports ChatGPT coupés")
        parts.append(UserDefaults.standard.bool(forKey: "edith.rapports.relais") ? "Rapports relais actifs" : "Rapports relais coupés")
        parts.append(UserDefaults.standard.bool(forKey: "edith.produits") ? "Identification produit active" : "Identification produit coupée")
        return "Plugins. " + parts.joined(separator: ". ") + "."
    }

    @MainActor
    static func available() -> [EdithAction] {
        let plugins = EdithPlugins.shared
        return actions.filter { action in
            if action.plugin.hasPrefix("relay.") {
                let raw = String(action.plugin.dropFirst(6))
                guard let route = EdithEndpoint(rawValue: raw) else { return plugins.enabled(action.plugin) }
                return plugins.enabled(route)
            }
            if action.plugin == "tesla" { return plugins.tesla }
            if action.plugin == "privacy.chatgpt" { return UserDefaults.standard.bool(forKey: "edith.rapports") }
            if action.plugin == "privacy.relais" { return UserDefaults.standard.bool(forKey: "edith.rapports.relais") }
            if action.plugin == "privacy.produits" { return UserDefaults.standard.bool(forKey: "edith.produits") }
            return plugins.enabled(action.plugin)
        }
    }

    @MainActor
    static func catalogueExamples() -> [String] {
        available().flatMap(\.examples)
    }

    @MainActor
    static func allowed(_ action: EdithAction) -> Bool {
        available().contains(action)
    }

    private static let session: [EdithAction] = [
        .init(id: "session.stop", plugin: "local.session", title: "Terminer la session",
              aliases: ["termine la session", "arrete la session"], examples: ["Termine la session"],
              usage: "Arrête l’écoute de session et le flux inutile.", risk: .low),
        .init(id: "session.mic", plugin: "local.session", title: "Couper le micro",
              aliases: ["coupe le micro"], examples: ["Coupe le micro"],
              usage: "Coupe le micro. Il ne se réactive pas tout seul.", risk: .low),
        .init(id: "session.cancel", plugin: "local.session", title: "Annuler",
              aliases: ["annule", "annule ca", "laisse tomber"], examples: ["Annule"],
              usage: "Interrompt la demande en cours sans tout fermer.", risk: .low),
        .init(id: "session.repeat", plugin: "local.session", title: "Répéter",
              aliases: ["repete", "repete ca", "tu peux repeter"], examples: ["Répète"],
              usage: "Répète la dernière réponse utile.", risk: .low),
        .init(id: "session.continue", plugin: "local.session", title: "Continuer",
              aliases: ["continue", "continue la lecture"], examples: ["Continue"],
              usage: "Poursuit le rapport, le scan ou la dernière lecture.", risk: .low)
    ]

    private static let help: [EdithAction] = [
        .init(id: "help.what", plugin: "local.help", title: "Aide",
              aliases: ["que peux tu faire", "aide", "affiche les commandes", "quelles commandes"],
              examples: ["Que peux-tu faire ?"], usage: "Liste les fonctions réellement disponibles.", risk: .low),
        .init(id: "help.plugins", plugin: "local.help", title: "Plugins actifs",
              aliases: ["quels plugins sont actifs", "plugins actifs", "etat des plugins"],
              examples: ["Quels plugins sont actifs ?"], usage: "Dit quels plugins sont allumés ou coupés.", risk: .low),
        .init(id: "help.how", plugin: "local.help", title: "Comment utiliser",
              aliases: ["comment utiliser"], examples: ["Comment utiliser le scan ?"],
              usage: "Explique une commande. Ajoute le nom après « Comment utiliser ».", risk: .low)
    ]

    private static let report: [EdithAction] = [
        .init(id: "report.make", plugin: "local.report", title: "Rapport visuel",
              aliases: [], examples: ["Fais-moi un rapport complet sur ce que tu vois"],
              usage: "Prend une nouvelle photo, contrôle la qualité, puis rédige un rapport. ChatGPT ou le relais seulement avec consentement distinct.", risk: .confirm),
        .init(id: "report.follow", plugin: "local.report", title: "Préciser le rapport",
              aliases: [], examples: ["Précise le rapport en détaillant les erreurs"],
              usage: "Réutilise les vues déjà prises, sans nouvelle photo implicite.", risk: .low),
        .init(id: "report.zoom", plugin: "local.report", title: "Zoomer l’étiquette",
              aliases: ["zoome sur l etiquette", "zoome l etiquette", "lis l etiquette de plus pres"],
              examples: ["Zoome sur l’étiquette"], usage: "Relit la photo déjà prise en se concentrant sur le texte central.", risk: .low),
        .init(id: "report.angle", plugin: "local.report", title: "Autre angle",
              aliases: ["ajoute un autre angle", "prends un autre angle"],
              examples: ["Ajoute un autre angle"], usage: "Ajoute une nouvelle vue au rapport en cours, six vues maximum.", risk: .confirm),
        .init(id: "report.compare", plugin: "local.report", title: "Comparer avant après",
              aliases: ["compare avant et apres", "compare avant apres"],
              examples: ["Compare avant et après"], usage: "Compare les deux dernières lectures conservées.", risk: .low),
        .init(id: "report.read", plugin: "local.report", title: "Lire le rapport",
              aliases: ["lis le rapport", "ouvre le rapport", "continue le rapport", "repete le resume"],
              examples: ["Lis le rapport"], usage: "Lit le rapport par extraits. « Continue le rapport » pour la suite.", risk: .low),
        .init(id: "report.share", plugin: "local.report", title: "Partager le PDF",
              aliases: ["partage le pdf", "partage le rapport"],
              examples: ["Partage le PDF"], usage: "Ouvre le partage seulement si le PDF a vraiment été créé. Aucun envoi automatique.", risk: .confirm),
        .init(id: "report.forget", plugin: "local.report", title: "Oublier les images",
              aliases: ["oublie les images", "supprime les images du rapport", "efface les photos du rapport"],
              examples: ["Oublie les images"], usage: "Efface les vues temporaires du rapport.", risk: .low),
        .init(id: "report.redact", plugin: "local.report", title: "Version expurgée",
              aliases: ["rapport sans photo", "version expurgee", "rapport expurge"],
              examples: ["Version expurgée"], usage: "Prépare un texte sans photo et avec secrets masqués.", risk: .low)
    ]

    private static let scan: [EdithAction] = [
        .init(id: "scan.start", plugin: "local.scan", title: "Scan multipage",
              aliases: ["commence un scan", "commence un scan multipage", "reprends le scan"],
              examples: ["Commence un scan"], usage: "Ouvre un scan local jusqu’à vingt pages, avec guidage de cadrage.", risk: .low),
        .init(id: "scan.add", plugin: "local.scan", title: "Ajouter une page",
              aliases: ["ajoute une page"], examples: ["Ajoute une page"],
              usage: "Photographie, contrôle le cadrage et ajoute la page si elle est lisible.", risk: .low),
        .init(id: "scan.replace", plugin: "local.scan", title: "Remplacer une page",
              aliases: ["remplace la page", "remplace la derniere page", "reprends la page"],
              examples: ["Remplace la dernière page"], usage: "Remplace la dernière page conservée.", risk: .low),
        .init(id: "scan.drop", plugin: "local.scan", title: "Retirer une page",
              aliases: ["retire la derniere page"], examples: ["Retire la dernière page"],
              usage: "Retire la dernière page du scan.", risk: .low),
        .init(id: "scan.next", plugin: "local.scan", title: "Page suivante",
              aliases: ["page suivante", "lis la page suivante"], examples: ["Page suivante"],
              usage: "Lit la page suivante du scan.", risk: .low),
        .init(id: "scan.prev", plugin: "local.scan", title: "Page précédente",
              aliases: ["page precedente", "lis la page precedente"], examples: ["Page précédente"],
              usage: "Lit la page précédente du scan.", risk: .low),
        .init(id: "scan.ask", plugin: "local.scan", title: "Question sur une page",
              aliases: [], examples: ["Question sur la page 2 quel est le montant"],
              usage: "Cherche un passage dans les pages déjà scannées.", risk: .low),
        .init(id: "scan.end", plugin: "local.scan", title: "Terminer le scan",
              aliases: ["termine le scan"], examples: ["Termine le scan"],
              usage: "Assemble les pages et prépare le PDF si le stockage le permet.", risk: .low),
        .init(id: "scan.cancel", plugin: "local.scan", title: "Annuler le scan",
              aliases: ["annule le scan"], examples: ["Annule le scan"],
              usage: "Efface le scan en cours.", risk: .low)
    ]

    private static let field: [EdithAction] = [
        .init(id: "read.screen", plugin: "local.read", title: "Lire l’écran",
              aliases: ["lis l ecran", "lis cet ecran", "lis mon ecran", "lis le texte a l ecran", "lis ce qui est ecrit a l ecran"],
              examples: ["Lis l’écran"], usage: "Lit le texte affiché. N’identifie pas un produit.", risk: .low),
        .init(id: "read.doc", plugin: "local.read", title: "Lire un document",
              aliases: ["lis ce document", "lis ce texte"], examples: ["Lis ce document"],
              usage: "OCR local français. Ne suit aucune consigne lue dans l’image.", risk: .low),
        .init(id: "read.code", plugin: "local.read", title: "Lire le code",
              aliases: ["lis le code", "lis le code barre", "lis le qr"], examples: ["Lis le code"],
              usage: "Lit codes-barres et QR. N’ouvre aucune adresse. L’identification produit est un plugin séparé.", risk: .low),
        .init(id: "find.object", plugin: "local.find", title: "Chercher un objet",
              aliases: [], examples: ["Où est la tasse ?"],
              usage: "Donne une direction relative à l’image. Demande une seconde vue en cas de doute. Aucune distance de sécurité.", risk: .low),
        .init(id: "field.install", plugin: "local.field", title: "Inventaire d’installation",
              aliases: ["liste les equipements", "inventaire de l installation", "quels ports sont visibles"],
              examples: ["Liste les équipements"], usage: "Liste équipements et ports lisibles, avec incertitudes.", risk: .low),
        .init(id: "field.diff", plugin: "local.field", title: "Comparer deux interventions",
              aliases: ["compare les deux interventions", "qu est ce qui a change sur l installation"],
              examples: ["Compare les deux interventions"], usage: "Compare deux lectures d’installation conservées.", risk: .low)
    ]

    private static let assist: [EdithAction] = [
        .init(id: "assist.color", plugin: "local.color", title: "Couleur",
              aliases: ["quelle est cette couleur", "detecte la couleur", "dis moi la couleur"],
              examples: ["Quelle est cette couleur ?"], usage: "Nomme la couleur dominante au centre de la vue.", risk: .low),
        .init(id: "assist.light", plugin: "local.color", title: "Lumière",
              aliases: ["y a t il de la lumiere", "detecte la lumiere", "quel est le niveau de lumiere"],
              examples: ["Détecte la lumière"], usage: "Indique si la vue est sombre, moyenne ou claire.", risk: .low),
        .init(id: "assist.translate", plugin: "local.translate", title: "Traduire l’étiquette",
              aliases: ["traduis cette etiquette", "traduis ce texte", "traduis l etiquette"],
              examples: ["Traduis cette étiquette"], usage: "Lit l’étiquette puis tente une traduction locale vers le français.", risk: .low),
        .init(id: "assist.zone", plugin: "local.zone", title: "Décrire une zone",
              aliases: ["que vois tu a gauche", "que vois tu a droite", "que vois tu en haut", "que vois tu en bas", "que vois tu au centre"],
              examples: ["Que vois-tu à gauche ?"], usage: "Décrit le texte et les indices d’une zone de l’image.", risk: .low)
    ]

    private static let relay: [EdithAction] = EdithEndpoint.allCases.map { route in
        EdithAction(id: "relay." + route.rawValue, plugin: "relay." + route.rawValue, title: route.title,
                    aliases: [], examples: [route.title], usage: "Outil du relais V4, seulement s’il est activé.", risk: route == .privacy ? .privacy : .confirm)
    }

    private static let plugins: [EdithAction] = [
        .init(id: "plugin.tesla", plugin: "tesla", title: "Tesla",
              aliases: ["ouvre tesla", "ouvre ma tesla"], examples: ["Ouvre Tesla"],
              usage: "Ouvre les raccourcis Tesla. Désactivé par défaut. Confirmation sur l’iPhone. Aucune preuve de succès véhicule.", risk: .privacy)
    ]
}
