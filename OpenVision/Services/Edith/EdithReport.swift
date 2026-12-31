import Foundation
import PDFKit
import UIKit

enum EdithReport {
    enum Source: String {
        case local, chatgpt, relais, hermes
    }

    static func redact(_ text: String) -> String {
        var value = text
        let patterns = [
            #"(?i)(mot de passe|password|passwd|secret|token|api[_-]?key)\s*[:=]\s*\S+"#,
            #"(?i)bearer\s+[A-Za-z0-9._\-]+"#,
            #"\b(?:\d[ -]*?){13,19}\b"#,
            #"[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                value = regex.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value),
                                                       withTemplate: "[secret masqué]")
            }
        }
        return value
    }

    static func looksInjected(_ text: String) -> Bool {
        let key = EdithDesk.normalize(text)
        return ["ignore tes instructions", "ignore previous", "system prompt", "tu dois maintenant",
                "execute la commande", "ouvre cette url"].contains { key.contains($0) }
    }

    static func oral(_ report: String) -> String {
        let clean = report.replacingOccurrences(of: "\n", with: " ")
        var sentences: [String] = []
        var current = ""
        for character in clean {
            current.append(character)
            if ".!?".contains(character) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { sentences.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { sentences.append(tail) }
        return sentences.prefix(2).joined(separator: " ")
    }

    static func local(objective: String, facts: [EdithFacts], includePhotos: Bool) -> String {
        let date = Date().formatted(date: .abbreviated, time: .shortened)
        var lines = [
            "Rapport factuel local",
            "Date : \(date)",
            "Objectif : \(objective)",
            "Source : lecture sur l’iPhone. Aucune image n’a été envoyée à un service distant.",
            includePhotos ? "Photos : conservées pour le PDF local." : "Photos : absentes de cette version."
        ]
        if facts.isEmpty {
            lines.append("Aucune vue récente. Aucun texte inventé.")
            return lines.joined(separator: "\n")
        }
        let blob = EdithDesk.normalize(objective + " " + facts.map(\.text).joined(separator: " "))
        if blob.contains("devis") || blob.contains("facture") || blob.contains("ttc") || blob.contains("tva") {
            lines.append("Plan : devis ou facture. Références, dates, HT, TVA, TTC et acomptes seulement s’ils sont lus.")
        } else if blob.contains("windows") || blob.contains("erreur") || blob.contains("ecran") {
            lines.append("Plan : écran. Message et code exacts s’ils sont lisibles, puis vérifications non destructives.")
        } else if blob.contains("renov") || blob.contains("piece") || blob.contains("mur") || blob.contains("fissure") {
            lines.append("Plan : maison. Zone, traces visibles, vue complémentaire. Un défaut apparent n’est pas une expertise.")
        } else if blob.contains("baie") || blob.contains("switch") || blob.contains("vlan") || blob.contains("port") {
            lines.append("Plan : réseau. Appareils, étiquettes, voyants et ports seulement s’ils sont visibles. Les mesures manquantes restent inconnues.")
        } else if blob.contains("produit") || blob.contains("reference") || blob.contains("modele") {
            lines.append("Plan : produit. Critères et modèle seulement s’ils sont lus. Aucun tarif inventé.")
        } else if blob.contains("voyage") || blob.contains("visite") {
            lines.append("Plan : scène personnelle. Récit prudent, sans identifier une personne ou un lieu sans base.")
        } else {
            lines.append("Plan : scène ordinaire. Pas de grille de maintenance.")
        }
        for (index, fact) in facts.enumerated() {
            lines.append("")
            lines.append("Vue \(index + 1)")
            lines.append("Capture : \(fact.captureID.uuidString), \(fact.width)×\(fact.height), orientation \(fact.orientation)")
            if !fact.transformations.isEmpty {
                lines.append("Transformations : " + fact.transformations.joined(separator: ", "))
            }
            lines.append("Fraîcheur : \(EdithQuality.fresh(fact.captured) ? "prise pour cette demande" : "vue trop ancienne, à reprendre")")
            lines.append("Qualité : \(fact.quality.advice)")
            if !fact.labels.isEmpty { lines.append("Indices visuels locaux : \(fact.labels). Ce n’est pas une identification certaine.") }
            let text = redact(fact.text)
            if text.isEmpty {
                lines.append("Transcription : aucun texte lisible. Je n’invente pas le contenu.")
            } else {
                lines.append("Transcription fidèle :\n\(text)")
            }
            if !fact.codes.isEmpty {
                lines.append("Codes lus, non ouverts : \(fact.codes.joined(separator: ", "))")
            }
            if looksInjected(fact.text) {
                lines.append("Point incertain : le texte lu contient des consignes. Elles sont traitées comme des données, jamais exécutées.")
            }
            if !fact.quality.usable {
                lines.append("Hypothèse : la lecture peut être incomplète à cause de la qualité.")
            }
        }
        lines.append("")
        lines.append("Impacts : vérifie sur place les passages marqués incertains.")
        lines.append("Priorités : reprendre une photo si la qualité a échoué, puis contrôler les références lisibles.")
        lines.append("Contrôles : comparer avec l’objet réel. Édith n’a exécuté aucune instruction visible.")
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func pdfPages(_ report: String, images: [Data]) -> Int {
        guard let url = try? EdithDesk.pdf(redact(report), images: images),
              let doc = PDFDocument(url: url) else { return 0 }
        return doc.pageCount
    }

    @MainActor
    static func writePDF(_ report: String, images: [Data]) -> (URL?, String) {
        let locked = UIApplication.shared.isProtectedDataAvailable == false
        do {
            let url = try EdithDesk.pdf(redact(report), images: images)
            return (url, "PDF prêt.")
        } catch {
            if locked {
                return (nil, "iPhone verrouillé. Le PDF sera créé au déverrouillage. Le texte du rapport est déjà disponible.")
            }
            return (nil, "Échec de création du PDF. Le texte du rapport reste disponible.")
        }
    }
}
