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
    var version: Int = 1
    var domain: String = "local"
    var parameters: [String] = []
    var capabilities: [String] = []
    var lockScreen: String = "état public seulement"
    var timeoutSeconds: Int = 20
    var cancellable: Bool = true
    var constraints: [String] = []
    var context: String = "session locale"
    var providers: [String] = ["iPhone"]
    var storage: String = "session"
    var rights: [String] = []
    var result: String = "réponse parlée"
    var reason: String = ""
    var voiceToggle: Bool { risk != .privacy }

    func matches(_ key: String) -> Bool { aliases.contains(key) }
}

/// Registre commun : aide, catalogue, alias et disponibilité.
enum EdithRegistry {
    static let actions: [EdithAction] = session + help + report + scan + field + assist + memory + talk + inspect + daily + relay + plugins

    static func action(for key: String) -> EdithAction? {
        actions.first { $0.matches(key) }.map(typed)
    }

    static func typed(_ action: EdithAction) -> EdithAction {
        var next = action
        if action.plugin.hasPrefix("relay.") {
            next.providers = ["relais V4"]
            next.storage = "serveur existant, session propriétaire"
            next.rights = ["plugin relais", "mode réseau"]
            next.context = "après activation du plugin"
            next.result = "contenu relais ou refus"
        } else if action.plugin == "tesla" {
            next.providers = ["Raccourcis iOS"]
            next.storage = "aucun état véhicule"
            next.rights = ["Tesla activé", "Face ID"]
            next.constraints = ["aucune commande sans confirmation"]
            next.result = "ouverture du raccourci, pas l’état du véhicule"
        } else if action.plugin.hasPrefix("privacy.") {
            next.providers = action.plugin.contains("chatgpt") ? ["ChatGPT"] : (action.plugin.contains("produits") ? ["Open Food Facts"] : ["relais V4"])
            next.storage = "consentement local"
            next.rights = ["consentement distinct"]
            next.result = "rapport ou identification seulement si autorisé"
        } else if action.id.hasPrefix("life.album") {
            next.parameters = ["durée", "nombre de photos", "source"]
            next.storage = "session album, puis mémoire si gardé"
            next.constraints = ["durée obligatoire", "pas de publication"]
            next.result = "album proposé, rien n’est publié"
        } else if action.id.hasPrefix("life.walk") {
            next.parameters = ["minutes aller-retour"]
            next.providers = ["Plans", "position autorisée"]
            next.storage = "session balade"
            next.constraints = ["durée obligatoire", "hors réseau bloqué"]
            next.result = "choix calculés ou refus"
        } else if action.id.hasPrefix("life.look") {
            next.parameters = ["côté", "rang"]
            next.storage = "régions de la photo source"
            next.result = "région, ambiguïté ou preuve datée"
        } else if action.id.hasPrefix("daily.timer") {
            next.parameters = ["minutes", "nom"]
            next.storage = "notification locale après confirmation"
            next.rights = ["notifications"]
            next.result = "minuteur créé ou échec"
        } else if action.plugin.hasPrefix("local.memory") {
            next.storage = "Application Support edith-v3"
            next.rights = ["plugin mémoire"]
            next.result = "souvenir daté ou absence de preuve"
        } else if action.plugin.hasPrefix("local.") {
            next.providers = ["iPhone"]
            next.storage = action.plugin.contains("memory") ? "mémoire locale" : "session"
            next.rights = ["plugin \(action.plugin)"]
        }
        if action.risk == .confirm { next.rights.append("confirmation") }
        if action.risk == .privacy { next.rights.append("biométrie ou réglage") }
        next.reason = action.usage
        return next
    }

    static func usage(for query: String) -> String {
        let key = EdithPhrase.prepare(query).key
        if let found = action(for: key) ?? actions.first(where: { $0.title.localizedStandardContains(query) || $0.aliases.contains(where: { key.contains($0) }) }) {
            let action = typed(found)
            let params = action.parameters.isEmpty ? "aucun paramètre obligatoire" : action.parameters.joined(separator: ", ")
            return "\(action.title). \(action.usage) Domaine \(action.domain). Paramètres : \(params). Stockage : \(action.storage). Fournisseurs : \(action.providers.joined(separator: ", ")). Résultat : \(action.result). Exemple : \(action.examples.first ?? action.aliases[0])."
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
        parts.append(EdithPrivacy.offline ? "Mode sans réseau actif" : "Mode sans réseau inactif")
        return "Plugins. " + parts.joined(separator: ". ") + "."
    }

    @MainActor
    static func whyUnavailable(_ query: String = "") -> String {
        if EdithPrivacy.offline {
            return "État hors connexion. Le mode sans réseau est actif. Les fonctions distantes sont refusées. Dictée, OCR, mémoire locale et aide restent disponibles. Dis « Quitte le mode sans réseau » pour rétablir les services distants déjà autorisés."
        }
        let key = EdithPhrase.prepare(query).key
        if let action = action(for: key) ?? actions.first(where: { key.contains(EdithDesk.normalize($0.title)) }) {
            let state = availability(of: action)
            return "\(action.title) : \(state.0). \(state.1)"
        }
        let blocked = actions.compactMap { action -> String? in
            let state = availability(of: action)
            return state.0 == "prêt" ? nil : "\(action.title) \(state.0)"
        }
        if blocked.isEmpty { return "Toutes les actions listées sont prêtes selon les plugins actuels. Je n’invente pas une panne." }
        return "Indisponibles : " + blocked.prefix(8).joined(separator: " ; ") + ". Dis le nom de la fonction pour le détail."
    }

    @MainActor
    static func availability(of action: EdithAction) -> (String, String) {
        if action.plugin == "tesla" {
            return EdithPlugins.shared.tesla ? ("prêt", "Tesla reste soumis à confirmation sur l’iPhone.") : ("désactivé", "Tesla est coupé par défaut.")
        }
        if action.plugin == "privacy.chatgpt" {
            return UserDefaults.standard.bool(forKey: "edith.rapports") ? ("prêt", "Consentement ChatGPT déjà donné.") : ("non configuré", "Les rapports ChatGPT ne sont pas autorisés.")
        }
        if action.plugin == "privacy.relais" {
            return UserDefaults.standard.bool(forKey: "edith.rapports.relais") ? ("prêt", "Consentement relais déjà donné.") : ("non configuré", "Les rapports relais ne sont pas autorisés.")
        }
        if action.plugin == "privacy.produits" {
            return UserDefaults.standard.bool(forKey: "edith.produits") ? ("prêt", "Identification produit autorisée.") : ("non configuré", "L’identification produit n’est pas autorisée.")
        }
        if action.plugin.hasPrefix("relay.") {
            let raw = String(action.plugin.dropFirst(6))
            if let route = EdithEndpoint(rawValue: raw), !EdithPlugins.shared.enabled(route) {
                return ("désactivé", "Le plugin relais est coupé.")
            }
            if EdithPrivacy.offline { return ("hors connexion", "Le mode sans réseau bloque le relais.") }
            if !EdithRelay.shared.available { return ("temporairement indisponible", "Le relais n’a pas encore répondu. L’URL déjà saisie est conservée.") }
            return ("prêt", "Le relais reste soumis à l’URL et à la clé déjà saisies.")
        }
        if !EdithPlugins.shared.enabled(action.plugin) {
            return ("désactivé", "Le plugin est coupé.")
        }
        if EdithPrivacy.offline && (action.plugin.hasPrefix("relay.") || action.id.contains("weather") || action.id.contains("web")) {
            return ("hors connexion", "Le mode sans réseau est actif.")
        }
        if action.id.hasPrefix("life.walk") && EdithPrivacy.offline {
            return ("hors connexion", "La balade Plans est bloquée hors réseau.")
        }
        if action.plugin == "tesla" && !EdithPlugins.shared.tesla {
            return ("désactivé", "Tesla est coupé.")
        }
        if action.id.contains("music") {
            return ("incompatible", "Shazam n’est pas exposé depuis Édith.")
        }
        return ("prêt", "Disponible selon les autorisations déjà accordées.")
    }

    @MainActor
    static func runningState(_ busy: Bool) -> String {
        busy ? "en cours" : "prêt"
    }

    static func permissionState(granted: Bool) -> (String, String) {
        granted ? ("prêt", "Permission déjà accordée.") : ("permission refusée", "L’autorisation iOS manque. Le plugin voisin ne l’accorde pas.")
    }

    @MainActor
    static func offlinePluginsSpoken() -> String {
        let local = available().filter { $0.plugin.hasPrefix("local.") || $0.plugin == "local.help" }
        let names = Array(Set(local.map(\.title))).sorted()
        if names.isEmpty { return "Aucun plugin local actif." }
        return "Sans connexion : " + names.joined(separator: ", ") + ". Relais, ChatGPT, Hermes, météo et identification produit restent hors ligne seulement s’ils sont coupés ou si le mode sans réseau est actif."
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
              usage: "Explique une commande. Ajoute le nom après « Comment utiliser ».", risk: .low),
        .init(id: "help.offline", plugin: "local.help", title: "Plugins hors ligne",
              aliases: ["quels plugins fonctionnent sans connexion", "plugins hors ligne", "plugins sans connexion", "que peux tu faire sans reseau"],
              examples: ["Quels plugins fonctionnent sans connexion ?"],
              usage: "Liste les plugins locaux réellement actifs, sans inventer un service distant.", risk: .low),
        .init(id: "help.why", plugin: "local.help", title: "Pourquoi indisponible",
              aliases: ["pourquoi c est indisponible", "pourquoi indisponible"],
              examples: ["Pourquoi c’est indisponible ?"],
              usage: "Explique le prérequis réel : plugin coupé, mode sans réseau, lunettes ou autorisation.", risk: .low)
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
              aliases: ["lis le rapport", "ouvre le rapport", "continue le rapport", "repete le resume", "lis la suite", "detaille", "relis les points urgents", "retire la derniere photo", "classe le rapport"],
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
        .init(id: "read.package", plugin: "privacy.produits", title: "Produit emballé",
              aliases: ["identifie ce paquet", "identifie cet emballage"], examples: ["Identifie ce paquet"],
              usage: "Lit le code, recoupe la face avant, dit si le produit manque. N’ouvre aucune adresse.", risk: .low),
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
              examples: ["Que vois-tu à gauche ?"], usage: "Décrit le texte et les indices d’une zone de l’image.", risk: .low),
        .init(id: "assist.guide", plugin: "local.read", title: "Cadrage parlé",
              aliases: ["guide moi pour lire cet ecran", "guide moi pour lire", "cadre cet ecran"],
              examples: ["Guide-moi pour lire cet écran"], usage: "Indique le côté coupé avant toute capture.", risk: .low),
        .init(id: "assist.sharp", plugin: "local.read", title: "Capture nette",
              aliases: ["prends la des que c est net", "prends la des que cest net", "capture quand c est net"],
              examples: ["Prends-la dès que c’est net"], usage: "Attend une vue plus nette et garde seulement celle-là.", risk: .low),
        .init(id: "assist.lines", plugin: "local.read", title: "Lecture continue",
              aliases: ["lis les lignes qui apparaissent", "lis les nouvelles lignes"],
              examples: ["Lis les lignes qui apparaissent"], usage: "Lit seulement les nouvelles lignes, sans répétition.", risk: .low),
        .init(id: "assist.select", plugin: "local.read", title: "Lecture sélective",
              aliases: ["trouve la date limite et le total ttc", "trouve la date limite", "trouve le total ttc"],
              examples: ["Trouve la date limite et le total TTC"], usage: "Cherche dans les lectures conservées, cite page et ligne, sans inventer HT, TTC ou acompte.", risk: .low),
        .init(id: "assist.share", plugin: "local.read", title: "Capture partagée",
              aliases: ["analyse cette capture d ecran", "analyse cette capture", "lis cette capture"],
              examples: ["Analyse cette capture d’écran"], usage: "Lit une image partagée depuis Photos ou Fichiers, sans photographier l’écran.", risk: .low),
        .init(id: "assist.lang", plugin: "local.read", title: "Langue automatique",
              aliases: ["lis cet avis dans sa langue", "lis dans sa langue"],
              examples: ["Lis cet avis dans sa langue"], usage: "Détecte la langue lue puis tente une synthèse française locale.", risk: .low),
        .init(id: "assist.hand", plugin: "local.read", title: "Manuscrit",
              aliases: ["relis ma note et epelle les doutes", "relis ma note"],
              examples: ["Relis ma note et épelle les doutes"], usage: "Relit un manuscrit et épelle les mots peu sûrs.", risk: .low),
        .init(id: "assist.phone", plugin: "local.read", title: "Numéro affiché",
              aliases: ["prepare un appel au numero affiche", "lis le numero affiche"],
              examples: ["Prépare un appel au numéro affiché"], usage: "Extrait les numéros, demande lequel, relit, puis ouvre le composeur seulement après accord.", risk: .confirm),
        .init(id: "assist.zoomref", plugin: "local.report", title: "Zoom sur la même photo",
              aliases: ["sur la meme photo zoome sur la reference", "zoome sur la reference"],
              examples: ["Sur la même photo, zoome sur la référence"], usage: "Recadre les pixels de la photo déjà prise, sans nouvelle capture.", risk: .low)
    ]

    private static let memory: [EdithAction] = [
        .init(id: "memory.inventory", plugin: "local.memory", title: "Inventaire visuel",
              aliases: ["retiens ce qui est sur ce bureau", "inventaire visuel", "memorise cette vue"],
              examples: ["Retiens ce qui est sur ce bureau"], usage: "Enregistre objets, texte, date et photo locale. Les objets n’ont pas besoin d’être dictés.", risk: .low),
        .init(id: "memory.last", plugin: "local.memory", title: "Dernière apparition",
              aliases: [], examples: ["Où ai-je vu mon adaptateur USB-C ?"],
              usage: "Donne la dernière observation datée et sa source, jamais une position actuelle.", risk: .low),
        .init(id: "memory.learn", plugin: "local.memory", title: "Objet personnel",
              aliases: [], examples: ["Apprends à reconnaître ma télécommande"],
              usage: "Enregistre plusieurs angles, reconnaît par ressemblance locale, permet l’oubli volontaire.", risk: .low),
        .init(id: "memory.sweep", plugin: "local.find", title: "Balayage nommé",
              aliases: [], examples: ["Cherche le carton bleu pendant que je tourne"],
              usage: "Cherche une cible nommée pendant que tu tournes, l’annonce à gauche ou à droite, et la reprend après perte.", risk: .low),
        .init(id: "memory.remind", plugin: "local.memory", title: "Rappel avec photo",
              aliases: [], examples: ["À dix-huit heures rappelle-moi cette photo"],
              usage: "Programme un rappel local lié à la photo conservée.", risk: .confirm),
        .init(id: "memory.watch", plugin: "local.watch", title: "Veille visuelle",
              aliases: ["active la veille visuelle", "arrete la veille visuelle"],
              examples: ["Active la veille visuelle"], usage: "Signale un changement de scène au premier plan. Une image fixe reste silencieuse.", risk: .low),
        .init(id: "memory.when", plugin: "local.watch", title: "Surveillance conditionnelle",
              aliases: [], examples: ["Quand le voyant devient orange, préviens-moi"],
              usage: "Surveille une condition locale démarrée à la voix, alerte une fois, s’arrête à la demande.", risk: .low)
    ]

    private static let talk: [EdithAction] = [
        .init(id: "talk.pair", plugin: "local.translate", title: "Interprète",
              aliases: [], examples: ["Traduis entre français et italien"],
              usage: "Traduit dans les deux sens selon la langue détectée. Dépend des packs installés.", risk: .low),
        .init(id: "talk.in", plugin: "local.translate", title: "Traduction entrante",
              aliases: ["traduis seulement ce qu il dit", "traduis ce qu il dit"],
              examples: ["Traduis seulement ce qu’il dit"], usage: "Traduit la parole entendue vers le français. La sortie suit l’audio actuel des lunettes ou de l’iPhone.", risk: .low),
        .init(id: "talk.caption", plugin: "local.translate", title: "Sous-titres traduits",
              aliases: ["affiche en francais ce qu il dit"],
              examples: ["Affiche en français ce qu’il dit"], usage: "Affiche original et traduction sur l’iPhone.", risk: .low),
        .init(id: "talk.stop", plugin: "local.translate", title: "Arrêter l’interprète",
              aliases: ["arrete l interprete", "arrete la traduction"],
              examples: ["Arrête l’interprète"], usage: "Quitte le mode interprète.", risk: .low),
        .init(id: "talk.meet", plugin: "local.talk", title: "Préparer un rendez-vous",
              aliases: [], examples: ["Prépare-moi pour la réunion de dix heures"],
              usage: "Croise le calendrier autorisé et les notes locales, avec sources.", risk: .low),
        .init(id: "talk.acronym", plugin: "local.talk", title: "Acronyme",
              aliases: ["explique le dernier acronyme", "explique cet acronyme"],
              examples: ["Explique le dernier acronyme"], usage: "Explique le dernier acronyme à partir d’un lexique local, ou dit que le contexte manque.", risk: .low),
        .init(id: "talk.reply", plugin: "local.talk", title: "Réponse assistée",
              aliases: ["suggere une reponse courte a cette objection", "suggere une reponse"],
              examples: ["Suggère une réponse courte à cette objection"], usage: "Propose une réponse locale. Rien n’est envoyé au correspondant.", risk: .low),
        .init(id: "talk.tasks", plugin: "local.talk", title: "Décisions vers tâches",
              aliases: ["transforme les decisions en taches"],
              examples: ["Transforme les décisions en tâches"], usage: "Propose des tâches à valider. Responsable et date seulement s’ils sont exprimés.", risk: .confirm),
        .init(id: "talk.prompt", plugin: "local.talk", title: "Souffleur",
              aliases: ["souffle moi le prochain point", "souffle le prochain point"],
              examples: ["Souffle-moi le prochain point"], usage: "Lit seulement le point en cours de la liste préparée.", risk: .low),
        .init(id: "talk.offline", plugin: "local.help", title: "Mode sans réseau",
              aliases: ["passe en mode sans reseau", "mode sans reseau", "quitte le mode sans reseau", "etat du mode sans reseau"],
              examples: ["Passe en mode sans réseau"], usage: "Refuse tout repli distant. Dictée, OCR et aide locale restent disponibles.", risk: .low)
    ]

    private static let inspect: [EdithAction] = [
        .init(id: "inspect.guide", plugin: "local.field", title: "Procédure guidée",
              aliases: ["guide moi avec le manuel de ce modele", "guide moi avec le manuel"],
              examples: ["Guide-moi avec le manuel de ce modèle"], usage: "Associe l’étape en cours à la page scannée correspondante.", risk: .low),
        .init(id: "inspect.branch", plugin: "local.field", title: "Inspection conditionnelle",
              aliases: ["le voyant est orange adapte la suite", "adapte la suite"],
              examples: ["Le voyant est orange, adapte la suite"], usage: "Propose une branche du manuel local puis demande confirmation. Aucune action matériel.", risk: .confirm),
        .init(id: "inspect.missing", plugin: "local.field", title: "Preuves obligatoires",
              aliases: ["quelle photo manque pour finir", "quelle photo manque"],
              examples: ["Quelle photo manque pour finir ?"], usage: "Refuse de déclarer l’inspection complète si une vue obligatoire manque.", risk: .low),
        .init(id: "inspect.compare", plugin: "local.field", title: "Comparer avec un jour",
              aliases: ["compare cette baie avec lundi", "compare avec lundi", "compare le a celui d hier"],
              examples: ["Compare cette baie avec lundi"], usage: "Compare deux lectures datées, cite les sources, signale les écarts d’angle possibles.", risk: .low)
    ]

    private static let daily: [EdithAction] = [
        .init(id: "daily.shop", plugin: "local.daily", title: "Liste de courses",
              aliases: [], examples: ["Ajoute du lait à ma liste de courses"],
              usage: "Ajoute un article après confirmation, vérifie la liste, évite le doublon.", risk: .confirm),
        .init(id: "daily.msg", plugin: "local.daily", title: "Préparer un message",
              aliases: ["prepare un message pour annoncer mon retard"],
              examples: ["Prépare un message pour annoncer mon retard"], usage: "Prépare le texte, demande accord, n’annonce pas un envoi sans preuve.", risk: .confirm),
        .init(id: "daily.media", plugin: "local.daily", title: "Pause média",
              aliases: ["mets en pause puis reprends", "mets en pause", "reprends la lecture media"],
              examples: ["Mets en pause puis reprends"], usage: "Pilote le lecteur système s’il est disponible. N’ouvre pas une app à la place.", risk: .low),
        .init(id: "daily.route", plugin: "local.daily", title: "Itinéraire",
              aliases: ["guide moi a pied a mon rendez vous"],
              examples: ["Guide-moi à pied à mon rendez-vous"], usage: "Prend le lieu du calendrier, demande confirmation, puis ouvre Plans.", risk: .confirm),
        .init(id: "daily.timer", plugin: "local.daily", title: "Minuteur nommé",
              aliases: ["je confirme le minuteur"],
              examples: ["Lance douze minutes pour les pâtes"], usage: "Propose un minuteur nommé, attend confirmation, puis crée une notification locale. Deux minuteurs peuvent coexister.", risk: .confirm),
        .init(id: "daily.auto", plugin: "local.daily", title: "Automatisations",
              aliases: ["liste les automatisations", "simule l automatisation", "je confirme l automatisation"],
              examples: ["Quand je dis range ceci, fais lis l’écran puis retiens ce qui est sur ce bureau"],
              usage: "Compile un plan local d’étapes déjà présentes, simule, puis active après confirmation. Aucun code téléchargé.", risk: .confirm),
        .init(id: "life.look", plugin: "local.memory", title: "Conversation visuelle",
              aliases: ["regarde moi ca", "celui de droite", "celui de gauche", "garde seulement celui de droite", "le deuxieme", "le premier"],
              examples: ["Regarde-moi ça"], usage: "Extrait les régions de la même photo, permet de choisir, garder et comparer sans inventer.", risk: .low),
        .init(id: "life.modes", plugin: "local.help", title: "Modes",
              aliases: ["passe en mode discret", "quitte le mode discret", "passe en mode prive", "quitte le mode prive", "oublie cette conversation", "desormais reponds moi brievement", "passe en mode conduite", "quitte le mode conduite", "fais plus court pour cette fois"],
              examples: ["Passe en mode discret"], usage: "Change le comportement de session : discret, privé, conduite, oubli de conversation.", risk: .low),
        .init(id: "life.qr", plugin: "local.read", title: "Destination du QR",
              aliases: ["dis moi ou mene ce qr", "ou mene ce qr"],
              examples: ["Dis-moi où mène ce QR"], usage: "Annonce le domaine, le contact ou le Wi-Fi sans ouvrir ni se connecter.", risk: .low),
        .init(id: "life.album", plugin: "local.memory", title: "Album local",
              aliases: ["termine et propose un album", "garde cet album", "retire la troisieme", "fais un petit film", "raconte moi cette journee", "fais une carte postale"],
              examples: ["Garde les meilleurs moments pendant quinze minutes"], usage: "Sélection locale, aperçu, retrait, film local, aucune publication.", risk: .confirm),
        .init(id: "life.cook", plugin: "local.daily", title: "Cuisine",
              aliases: ["sans four", "par quoi remplacer le beurre", "convertis en grammes", "ajoute le reste a ma liste", "guide moi a mon rythme", "repete l etape"],
              examples: ["Avec ce qu’il y a dans le frigo, propose un dîner"], usage: "Liste les ingrédients vus, croise les recettes importées, n’invente pas un plat.", risk: .low),
        .init(id: "life.walk", plugin: "local.daily", title: "Balade",
              aliases: ["retiens ce restaurant pour samedi", "raconte moi ce batiment", "moins souvent", "arrete la balade"],
              examples: ["J’ai quarante minutes, surprends-moi"], usage: "Propose des lieux proches si la position et Plans sont disponibles.", risk: .low),
        .init(id: "life.home", plugin: "local.memory", title: "Maison et rangement",
              aliases: ["dernier regard avant de quitter", "extrais la palette", "ou sont mes rallonges"],
              examples: ["Où sont mes rallonges ?"], usage: "Retrouve une dernière observation datée. Ne déclare pas un objet absent s’il peut être masqué.", risk: .low),
        .init(id: "life.day", plugin: "local.daily", title: "Journée et stationnement",
              aliases: ["reconstitue ma journee", "je me suis gare ici", "ou ai je gare la voiture", "challenge cette proposition", "prepare mon intervention"],
              examples: ["Reconstitue ma journée"], usage: "Cite les sources locales, les trous de chronologie et le dernier stationnement noté.", risk: .low),
        .init(id: "life.persona", plugin: "local.help", title: "Personnalité",
              aliases: ["plus d humour", "moins d humour", "plus d initiative", "moins d initiative", "personnalite par defaut", "pourquoi cette suggestion", "n en parle plus"],
              examples: ["Moins d’humour"], usage: "Règle initiative et humour. L’initiative n’autorise ni captation ni notification.", risk: .low),
        .init(id: "daily.pace", plugin: "local.daily", title: "Allure",
              aliases: ["donne mon allure tous les kilometres", "arrete l allure"],
              examples: ["Donne mon allure tous les kilomètres"], usage: "Suit la distance sur demande et exclut les pauses.", risk: .low)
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
