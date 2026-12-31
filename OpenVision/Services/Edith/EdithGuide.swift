import Foundation
import UIKit
import Vision
import NaturalLanguage

enum EdithGuide {
    static func pageNumber(_ raw: String) -> Int? {
        if let value = Int(raw) { return value }
        let words = [
            "un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5,
            "six": 6, "sept": 7, "huit": 8, "neuf": 9, "dix": 10,
            "onze": 11, "douze": 12, "treize": 13, "quatorze": 14, "quinze": 15,
            "seize": 16, "dixsept": 17, "dix-sept": 17, "dixhuit": 18, "dix-huit": 18,
            "dixneuf": 19, "dix-neuf": 19, "vingt": 20
        ]
        return words[EdithDesk.normalize(raw)]
    }

    static func newLines(_ text: String, seen: inout Set<String>) -> [String] {
        var fresh: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = EdithDesk.normalize(clean)
            guard clean.count > 1, !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            fresh.append(clean)
        }
        return fresh
    }

    static func findFacts(_ query: String, pages: [(Int, String)]) -> String {
        let key = EdithDesk.normalize(query)
        let wantsDate = key.contains("date") || key.contains("limite") || key.contains("peremption")
        let wantsTTC = key.contains("ttc") || key.contains("total")
        let wantsHT = key.contains(" ht") || key.hasSuffix(" ht") || key.contains("hors taxe")
        let wantsAcompte = key.contains("acompte")
        var hits: [String] = []
        for (page, text) in pages {
            for line in text.components(separatedBy: .newlines) {
                let folded = EdithDesk.normalize(line)
                let date = folded.range(of: #"\b\d{1,2}[ /.-]\d{1,2}[ /.-]\d{2,4}\b"#, options: .regularExpression) != nil
                    || folded.contains("date limite") || folded.contains("a consommer")
                let ttc = folded.contains("ttc") || (folded.contains("total") && !folded.contains("ht") && !folded.contains("acompte"))
                let ht = folded.contains(" ht") || folded.contains("hors taxe") || folded.hasSuffix(" ht")
                let acompte = folded.contains("acompte")
                if wantsDate && date { hits.append("Page \(page) : \(line.trimmingCharacters(in: .whitespaces))") }
                else if wantsTTC && ttc && !ht && !acompte { hits.append("Page \(page) : \(line.trimmingCharacters(in: .whitespaces))") }
                else if wantsHT && ht { hits.append("Page \(page) : \(line.trimmingCharacters(in: .whitespaces))") }
                else if wantsAcompte && acompte { hits.append("Page \(page) : \(line.trimmingCharacters(in: .whitespaces))") }
                else if !wantsDate && !wantsTTC && !wantsHT && !wantsAcompte {
                    let terms = key.split(separator: " ").map(String.init).filter { $0.count > 2 }
                    if terms.contains(where: { folded.contains($0) }) {
                        hits.append("Page \(page) : \(line.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
        }
        if hits.isEmpty { return "Je ne trouve pas ce passage dans les lectures conservées. Je n’invente ni date, ni total TTC, ni hors taxe." }
        return hits.prefix(6).joined(separator: " ")
    }

    static func phones(in text: String) -> [String] {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        let found = detector?.matches(in: text, options: [], range: range).compactMap(\.phoneNumber) ?? []
        var unique: [String] = []
        for number in found where !unique.contains(number) { unique.append(number) }
        return unique
    }

    nonisolated static func languageRead(_ data: Data) async -> (String, String) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
        request.recognitionLanguages = ["fr-FR", "en-US", "it-IT", "es-ES", "de-DE"]
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        let text = (request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []).joined(separator: "\n")
        let lang = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "inconnue"
        return (text, lang)
    }

    nonisolated static func handwriting(_ data: Data) async -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["fr-FR", "en-US"]
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        guard let results = request.results, !results.isEmpty else {
            return "Aucun manuscrit lisible. Je n’invente pas les mots."
        }
        var lines: [String] = []
        var doubts: [String] = []
        for observation in results {
            guard let candidate = observation.topCandidates(1).first else { continue }
            lines.append(candidate.string)
            if candidate.confidence < 0.55 {
                doubts.append(candidate.string.map(String.init).joined(separator: " "))
            } else {
                for word in candidate.string.split(separator: " ") where word.count <= 2 {
                    doubts.append(String(word))
                }
            }
        }
        var spoken = "Lecture locale. " + lines.joined(separator: " ")
        if doubts.isEmpty {
            spoken += " Aucun mot n’est signalé comme douteux, à vérifier quand même."
        } else {
            spoken += " Mots peu sûrs, épelés : " + doubts.prefix(8).joined(separator: " ; ") + ". Tu peux corriger à la voix."
        }
        return spoken
    }

    nonisolated static func crop(_ data: Data, matching needle: String) -> Data? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["fr-FR", "en-US"]
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        let key = EdithDesk.normalize(needle)
        guard let image = UIImage(data: data), let cg = image.cgImage,
              let hit = request.results?.first(where: {
                  EdithDesk.normalize($0.topCandidates(1).first?.string ?? "").contains(key)
              }) else { return nil }
        let box = hit.boundingBox.insetBy(dx: -0.04, dy: -0.04)
        let width = CGFloat(cg.width), height = CGFloat(cg.height)
        let rect = CGRect(
            x: max(0, box.minX * width),
            y: max(0, (1 - box.maxY) * height),
            width: min(width, box.width * width),
            height: min(height, box.height * height)
        ).integral
        guard rect.width > 8, rect.height > 8, let cropped = cg.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped).jpegData(compressionQuality: 0.9)
    }
}
