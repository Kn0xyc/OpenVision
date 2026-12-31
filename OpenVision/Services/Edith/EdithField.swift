import Foundation
import UIKit
import Vision
import NaturalLanguage

@MainActor
final class EdithScan {
    static let shared = EdithScan()
    var pages: [String] = []
    var images: [Data] = []
    var cursor = 0
    var active = false
    var pendingReplace = false

    func start() -> String {
        if !active {
            pages = []
            images = []
            cursor = 0
            active = true
        }
        return pages.isEmpty
            ? "Scan local ouvert. Cadre toute la page, évite les reflets, puis dis « Ajoute une page »."
            : "Scan repris. \(pages.count) page déjà conservée. Dis « Ajoute une page » ou « Page suivante »."
    }

    func cancel() -> String {
        pages = []
        images = []
        cursor = 0
        active = false
        pendingReplace = false
        return "Scan annulé."
    }

    func dropLast() -> String {
        guard active else { return "Dis « Commence un scan »." }
        guard !pages.isEmpty else { return "Aucune page à retirer." }
        pages.removeLast()
        if !images.isEmpty { images.removeLast() }
        cursor = max(0, pages.count - 1)
        return "\(pages.count) page conservée."
    }

    func reorder(from: Int, to: Int) -> String {
        guard pages.indices.contains(from), pages.indices.contains(to) else {
            return "Numéro de page introuvable. Le scan n’a pas été réordonné."
        }
        let page = pages.remove(at: from)
        pages.insert(page, at: to)
        if images.indices.contains(from) {
            let image = images.remove(at: from)
            images.insert(image, at: min(to, images.count))
        }
        cursor = to
        return "Page \(from + 1) déplacée en position \(to + 1). " + String(pages[to].prefix(180))
    }

    func move(_ delta: Int) -> String {
        guard active || !pages.isEmpty else { return "Aucun scan disponible." }
        guard !pages.isEmpty else { return "Ajoute une page d’abord." }
        cursor = min(pages.count - 1, max(0, cursor + delta))
        return "Page \(cursor + 1) sur \(pages.count). " + String(pages[cursor].prefix(280))
    }

    func ask(_ question: String) -> String {
        guard !pages.isEmpty else { return "Aucun scan à interroger." }
        let terms = EdithDesk.normalize(question).split(separator: " ").map(String.init)
            .filter { $0.count > 2 && !["question", "page", "scan", "dans", "quel", "quelle", "quels"].contains($0) }
        for (index, page) in pages.enumerated() {
            let folded = EdithDesk.normalize(page)
            if terms.isEmpty || terms.contains(where: { folded.contains($0) }) {
                cursor = index
                return "Page \(index + 1), " + excerpt(page, matching: terms)
            }
        }
        return "Je ne trouve pas ce passage dans les pages scannées. Je n’invente pas le texte."
    }

    func assembled() -> String {
        pages.enumerated().map { "Page \($0.offset + 1)\n\($0.element)" }.joined(separator: "\n\n")
    }

    private func excerpt(_ page: String, matching terms: [String]) -> String {
        let lines = page.components(separatedBy: .newlines)
        if let (index, line) = lines.enumerated().first(where: { _, line in terms.contains { EdithDesk.normalize(line).contains($0) } }) {
            return "ligne \(index + 1) : \(line)"
        }
        return String(page.prefix(280))
    }
}

enum EdithField {
    static func codesOnly(_ data: Data) async -> [String] {
        (try? await EdithDesk.readCodes(data)) ?? []
    }

    static func screenText(_ data: Data) async -> String {
        (try? await EdithDesk.readText(data)) ?? ""
    }

    static func describeCode(_ code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let host = url.host, let scheme = url.scheme, ["http", "https"].contains(scheme.lowercased()) {
            return "QR ou lien vers le domaine \(host). Aucune adresse n’a été ouverte."
        }
        if trimmed.uppercased().hasPrefix("WIFI:") {
            return "QR Wi-Fi détecté. Le mot de passe n’est pas lu à voix haute. Aucune connexion automatique."
        }
        if trimmed.uppercased().hasPrefix("BEGIN:VCARD") {
            return "QR de contact détecté. Aucun appel ni enregistrement automatique."
        }
        return "Code lu : \(trimmed). Aucune adresse n’a été ouverte."
    }

    static func identify(_ code: String) async -> String {
        let digits = code.filter(\.isNumber)
        guard (8...14).contains(digits.count) else {
            return "Code lu : \(code). Ce n’est pas un code produit standard. Aucune adresse n’a été ouverte."
        }
        if EdithPrivacy.offline {
            return EdithPrivacy.refuseRemote("L’identification produit")
        }
        guard UserDefaults.standard.bool(forKey: "edith.produits") else {
            return "Code lu : \(digits). Identification produit désactivée. Active-la dans Plugins si tu veux une recherche Open Food Facts. Aucune adresse n’a été ouverte."
        }
        guard let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(digits).json") else {
            return "Code invalide."
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Edith-OpenVision/4.2 (iOS; accessibilite; local)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["status"] as? Int == 1,
                  let product = json["product"] as? [String: Any] else {
                return "Code \(digits). Aucun produit trouvé dans Open Food Facts. Source : Open Food Facts. Aucune adresse n’a été ouverte."
            }
            let name = (product["product_name_fr"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (product["product_name"] as? String) ?? "nom indisponible"
            let brand = product["brands"] as? String ?? ""
            return "Produit possible : \(name)" + (brand.isEmpty ? "" : ", \(brand)")
                + ". Source : Open Food Facts. À vérifier sur l’emballage. Aucune adresse n’a été ouverte."
        } catch {
            return "Code \(digits). Identification indisponible hors ligne ou en erreur. Source prévue : Open Food Facts. Aucune adresse n’a été ouverte."
        }
    }

    static func crossCheck(product: String, front: String) -> String {
        let wanted = Set(EdithDesk.normalize(product).split(separator: " ").map(String.init).filter { $0.count > 2 })
        let seen = EdithDesk.normalize(front)
        guard !wanted.isEmpty else { return "La face avant n’a pas de nom lisible à recouper." }
        let hits = wanted.filter { seen.contains($0) }
        if hits.isEmpty { return "Le nom du catalogue n’apparaît pas sur la face avant lue. Produit à vérifier, pas confirmé." }
        if hits.count < wanted.count { return "Recoupement partiel avec la face avant : " + hits.sorted().joined(separator: ", ") + "." }
        return "Le nom lu sur la face avant recoupe le catalogue."
    }

    static func locate(_ query: String, in data: Data) async -> String {
        let needle = EdithDesk.normalize(query)
        guard !needle.isEmpty else { return "Précise l’objet à chercher." }
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.recognitionLanguages = ["fr-FR", "en-US"]
        let classify = VNClassifyImageRequest()
        try? VNImageRequestHandler(data: data, options: [:]).perform([textRequest, classify])
        if let hit = textRequest.results?.first(where: {
            EdithDesk.normalize($0.topCandidates(1).first?.string ?? "").contains(needle)
        }) {
            return direction(hit.boundingBox) + " Texte lu : \(hit.topCandidates(1).first?.string ?? query). Si c’est ambigu, prends une seconde vue."
        }
        let labels = (classify.results ?? []).filter { $0.confidence > 0.25 }
        if labels.contains(where: { EdithDesk.normalize($0.identifier).contains(needle) || needle.contains(EdithDesk.normalize($0.identifier)) }) {
            let box = saliency(data)
            return direction(box) + " Indice local « \(labels.first?.identifier ?? query) », à confirmer. Ce n’est pas une identification certaine. Prends une seconde vue en cas de doute."
        }
        let colors = ["bleu", "rouge", "vert", "jaune", "noir", "blanc", "orange", "gris"]
        if let color = colors.first(where: { needle.contains($0) }) {
            let spoken = colorName(data)
            if EdithDesk.normalize(spoken).contains(color) {
                return direction(saliency(data)) + " Couleur « \(color) » au centre, à confirmer pour « \(query) ». Ce n’est pas une identification certaine."
            }
        }
        return "Je ne vois pas clairement « \(query) » dans cette vue. Tourne légèrement la tête et redemande. Aucune distance n’est estimée."
    }

    static func inventory(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let ports = lines.filter { line in
            let key = EdithDesk.normalize(line)
            return ["port", "eth", "sfp", "usb", "hdmi", "poe", "wan", "lan", "gi", "fa"].contains { key.contains($0) }
        }
        var parts = ["Inventaire local, à vérifier sur place."]
        if lines.isEmpty {
            parts.append("Aucun libellé lisible. Je n’invente pas d’équipement.")
        } else {
            parts.append("Libellés lus : " + lines.prefix(12).joined(separator: " ; "))
        }
        if ports.isEmpty {
            parts.append("Aucun port clairement lisible.")
        } else {
            parts.append("Ports possibles : " + ports.prefix(8).joined(separator: " ; "))
        }
        parts.append("Incertitudes conservées. Aucune conformité n’est certifiée.")
        return parts.joined(separator: "\n")
    }

    static func colorName(_ data: Data) -> String {
        guard let image = UIImage(data: data), let cg = image.cgImage else { return "Couleur indisponible." }
        let w = 24, h = 24
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return "Couleur indisponible."
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = 0, g = 0, b = 0, n = 0
        for y in 6..<18 {
            for x in 6..<18 {
                let i = (y * w + x) * 4
                r += Int(pixels[i]); g += Int(pixels[i + 1]); b += Int(pixels[i + 2]); n += 1
            }
        }
        r /= n; g /= n; b /= n
        return "Couleur dominante au centre : \(name(r, g, b)). Éclairage et balance des blancs peuvent fausser le nom."
    }

    static func light(_ data: Data) -> String {
        let quality = EdithQuality.assess(data)
        let level: String
        switch quality.brightness {
        case ..<50: level = "sombre"
        case ..<140: level = "moyenne"
        default: level = "claire"
        }
        return "Lumière \(level), indice \(quality.brightness) sur 255. \(quality.advice)"
    }

    static func translateLabel(_ data: Data) async -> String {
        let text = await screenText(data)
        guard !text.isEmpty else { return "Aucun texte d’étiquette lisible." }
        let lang = NLLanguageRecognizer.dominantLanguage(for: text)
        if lang == .french || lang == nil {
            return "Étiquette déjà en français, ou langue incertaine. " + String(text.prefix(280))
        }
        let detected = lang?.rawValue ?? "inconnue"
        if detected != "inconnue", detected != "fr" {
            let translated = await EdithTalk.translate(text, from: detected, to: "fr")
            if !translated.contains("indisponible") && !translated.contains("original") {
                return "Traduction locale : \(translated). Original : \(String(text.prefix(160)))"
            }
        }
        return "Langue détectée : \(detected). Texte original : \(String(text.prefix(280)))"
    }

    static func zone(_ key: String, data: Data) async -> String {
        let facts = await EdithQuality.facts(data)
        let wanted: String
        if key.contains("gauche") { wanted = "gauche" }
        else if key.contains("droite") { wanted = "droite" }
        else if key.contains("haut") { wanted = "haut" }
        else if key.contains("bas") { wanted = "bas" }
        else { wanted = "centre" }
        let text = facts.text.isEmpty ? "aucun texte lisible" : String(facts.text.prefix(180))
        let labels = facts.labels.isEmpty ? "aucun indice de scène" : facts.labels
        return "Zone \(wanted) de la vue actuelle. Texte : \(text). Indices : \(labels). Relatif à l’image, sans distance."
    }

    private static func direction(_ box: CGRect) -> String {
        let x = box.midX, y = box.midY
        let horizontal = x < 0.38 ? "à gauche" : (x > 0.62 ? "à droite" : "au centre")
        let vertical = y > 0.62 ? "vers le haut" : (y < 0.38 ? "vers le bas" : "à hauteur du regard")
        return "Dans l’image, c’est \(horizontal), \(vertical)."
    }

    private static func saliency(_ data: Data) -> CGRect {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        return request.results?.first?.salientObjects?.first?.boundingBox ?? CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)
    }

    private static func name(_ r: Int, _ g: Int, _ b: Int) -> String {
        let maxv = max(r, g, b), minv = min(r, g, b)
        if maxv < 40 { return "noir" }
        if minv > 210 { return "blanc" }
        if maxv - minv < 18 { return maxv > 140 ? "gris clair" : "gris" }
        if r > g && r > b { return g > 140 ? "orange" : "rouge" }
        if g > r && g > b { return "vert" }
        if b > r && b > g { return r > 120 ? "violet" : "bleu" }
        if r > 160 && g > 160 { return "jaune" }
        return "teinte mixte"
    }
}
