import Foundation
import UIKit
import Vision
import NaturalLanguage

enum EdithGuide {
    static func nextWeekday(_ name: String, from date: Date = Date()) -> Date? {
        let map = ["dimanche": 1, "lundi": 2, "mardi": 3, "mercredi": 4, "jeudi": 5, "vendredi": 6, "samedi": 7]
        guard let target = map[EdithDesk.normalize(name)] else { return nil }
        let current = Calendar.current.component(.weekday, from: date)
        var delta = target - current
        if delta <= 0 { delta += 7 }
        return Calendar.current.date(byAdding: .day, value: delta, to: date)
    }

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

    static func firstPageNumber(in key: String) -> Int? {
        let tokens = key.split(separator: " ").map(String.init)
        if let index = tokens.firstIndex(of: "page"), tokens.indices.contains(index + 1), let value = pageNumber(tokens[index + 1]) {
            return value
        }
        return tokens.compactMap(pageNumber).first
    }

    static func hour(in key: String) -> Int? {
        let folded = EdithDesk.normalize(key)
        if let digits = folded.split(separator: " ").compactMap({ Int($0) }).first(where: { (0...23).contains($0) }) {
            return digits
        }
        let spoken: [(String, Int)] = [
            ("vingt trois", 23), ("vingt deux", 22), ("vingt et une", 21), ("vingt", 20),
            ("dix neuf", 19), ("dix huit", 18), ("dix sept", 17), ("seize", 16),
            ("quinze", 15), ("quatorze", 14), ("treize", 13), ("douze", 12),
            ("onze", 11), ("dix", 10), ("neuf", 9), ("huit", 8), ("sept", 7),
            ("six", 6), ("cinq", 5), ("quatre", 4), ("trois", 3), ("deux", 2), ("une", 1)
        ]
        return spoken.first(where: { folded.contains($0.0) })?.1
    }

    static func weekday(in key: String) -> Int? {
        let folded = EdithDesk.normalize(key)
        let map = ["dimanche": 1, "lundi": 2, "mardi": 3, "mercredi": 4, "jeudi": 5, "vendredi": 6, "samedi": 7]
        return map.first(where: { folded.contains($0.key) })?.value
    }

    static func zoomNeedle(in original: String) -> String {
        let key = EdithDesk.normalize(original)
        for prefix in ["zoome sur la ", "zoome sur le ", "zoome sur l ", "zoome sur "] {
            if let range = key.range(of: prefix) {
                let rest = String(key[range.upperBound...])
                    .replacingOccurrences(of: "sur la meme photo", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { return rest }
            }
        }
        if key.contains("reference") { return "reference" }
        return "reference"
    }

    static func messageDraft(from original: String) -> String {
        let prefixes = ["prépare un message pour ", "prepare un message pour ", "Prépare un message pour ", "prépare un message ", "prepare un message "]
        let payload = EdithPhrase.payload(original: original, after: prefixes).trimmingCharacters(in: .whitespacesAndNewlines)
        return payload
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
        let wantsTTC = key.contains("ttc")
        let wantsTotal = key.contains("total") && !wantsTTC
        let wantsHT = key.contains(" ht") || key.hasSuffix(" ht") || key.contains("hors taxe")
        let wantsAcompte = key.contains("acompte")
        var hits: [String] = []
        for (page, text) in pages {
            for (lineIndex, line) in text.components(separatedBy: .newlines).enumerated() {
                let folded = EdithDesk.normalize(line)
                let date = folded.range(of: #"\b\d{1,2}[ /.-]\d{1,2}[ /.-]\d{2,4}\b"#, options: .regularExpression) != nil
                    || folded.contains("date limite") || folded.contains("a consommer")
                let ttc = folded.contains("ttc")
                let ht = folded.contains(" ht") || folded.contains("hors taxe") || folded.hasSuffix(" ht")
                let acompte = folded.contains("acompte")
                let cite = "Page \(page), ligne \(lineIndex + 1) : \(line.trimmingCharacters(in: .whitespaces))"
                if wantsDate && date { hits.append(cite) }
                else if wantsTTC && ttc && !ht && !acompte { hits.append(cite) }
                else if wantsTotal && folded.contains("total") && !ht && !acompte { hits.append(cite) }
                else if wantsHT && ht { hits.append(cite) }
                else if wantsAcompte && acompte { hits.append(cite) }
                else if !wantsDate && !wantsTTC && !wantsTotal && !wantsHT && !wantsAcompte {
                    let terms = key.split(separator: " ").map(String.init).filter { $0.count > 2 }
                    if terms.contains(where: { folded.contains($0) }) {
                        hits.append(cite)
                    }
                }
            }
        }
        if hits.isEmpty { return "Je ne trouve pas ce passage dans les lectures conservées. Je n’invente ni date, ni total TTC, ni hors taxe." }
        let marks = lookalikes(hits.joined(separator: " "))
        let cited = hits.prefix(6).joined(separator: " ")
        return marks.isEmpty ? cited : cited + " Ambiguïtés : " + marks.prefix(4).joined(separator: " ; ") + "."
    }

    static func lookalikes(_ text: String) -> [String] {
        var notes: [String] = []
        for token in text.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }) {
            let value = String(token)
            let letters = value.rangeOfCharacter(from: .letters) != nil
            let digits = value.rangeOfCharacter(from: .decimalDigits) != nil
            if letters && digits && value.contains("0") { notes.append("\(value) peut contenir 0 ou O") }
            if letters && digits && (value.contains("1") || value.contains("I") || value.contains("l")) {
                notes.append("\(value) peut contenir 1, I ou l")
            }
        }
        return notes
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
