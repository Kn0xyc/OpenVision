import Foundation

enum EdithDesktop {
    static let allowed = ["ouvrir un dossier", "afficher un document", "retrouver un fichier", "transferer une photo", "dicter", "comparer", "analyser une capture", "preparer un script", "verrouiller le pc"]

    static func contract() -> String {
        "Contrat local Édith Desktop, agent non opérationnel. Actions prévues : " + allowed.joined(separator: ", ") + ". Authentification locale obligatoire. Aucun shell distant, aucune exposition publique, aucune activation silencieuse."
    }

    static func simulate(action: String, folder: String, allowedFolder: String) -> String {
        let key = EdithDesk.normalize(action)
        guard allowed.contains(where: { key.contains($0) }) else {
            return "Action hors contrat. Aucun effet sur le PC."
        }
        if key.contains("dossier") || key.contains("fichier") {
            if EdithDesk.normalize(folder) != EdithDesk.normalize(allowedFolder) {
                return "Dossier refusé : \(folder). Seul \(allowedFolder) est autorisé dans ce double local."
            }
            return "Double local : \(action) préparé pour \(allowedFolder). L’agent Windows n’est pas opérationnel, rien n’est ouvert."
        }
        if key.contains("verrouiller") {
            return "Double local : verrouillage préparé, validation encore requise. Aucun PC n’a été verrouillé."
        }
        return "Double local : \(action) simulé. Aucun effet réel."
    }
}
