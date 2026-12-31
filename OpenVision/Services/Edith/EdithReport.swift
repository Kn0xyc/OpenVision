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
        for (index, fact) in facts.enumerated() {
            lines.append("")
            lines.append("Vue \(index + 1)")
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

    static func pdfPages(_ report: String, images: [Data]) -> Int {
        guard let url = try? EdithDesk.pdf(redact(report), images: images),
              let doc = PDFDocument(url: url) else { return 0 }
        return doc.pageCount
    }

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
