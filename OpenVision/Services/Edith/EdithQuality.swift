import Foundation
import UIKit
import Vision
import CoreImage

struct EdithFacts {
    var jpeg: Data
    var captured: Date
    var text: String
    var codes: [String]
    var quality: EdithQuality.Report
    var labels: String
    var captureID = UUID()
    var width = 0
    var height = 0
    var orientation = "up"
    var transformations: [String] = []
}

enum EdithQuality {
    struct Report {
        var usable: Bool
        var advice: String
        var sharpness: Int
        var brightness: Int
        var contrast: Int
        var textHeight: CGFloat
        var cutEdges: Bool
        var tilted: Bool
        var cutLeft = false
        var cutRight = false
        var cutTop = false
        var cutBottom = false
    }

    static func framingAdvice(_ report: Report) -> String {
        var sides: [String] = []
        if report.cutLeft { sides.append("le bord gauche") }
        if report.cutRight { sides.append("le bord droit") }
        if report.cutTop { sides.append("le haut") }
        if report.cutBottom { sides.append("le bas") }
        if report.cutRight { sides.append("Décale-toi légèrement à droite.") }
        if report.cutLeft { sides.append("Décale-toi légèrement à gauche.") }
        if report.brightness > 230 || (report.contrast < 18 && report.brightness > 180) {
            sides.append("Incline la tête pour éviter le reflet.")
        }
        if report.textHeight > 0 && report.textHeight < 0.012 {
            sides.append("Approche-toi de l’étiquette.")
        }
        if sides.isEmpty {
            return report.usable
                ? "Cadrage suffisant. Tu peux demander la capture."
                : report.advice
        }
        return "Avant capture. " + sides.joined(separator: " ") + " " + report.advice
    }

    static func assess(_ data: Data) -> Report {
        guard let image = UIImage(data: data), image.size.width > 8 else {
            return Report(usable: false, advice: "Image illisible. Reprends la photo.", sharpness: 0,
                          brightness: 0, contrast: 0, textHeight: 0, cutEdges: true, tilted: false)
        }
        let side = 96
        let pixels = gray(image, side: side)
        var sum = 0, sumSq = 0, edges = 0
        for y in 1..<(side - 1) {
            for x in 1..<(side - 1) {
                let i = y * side + x
                let v = Int(pixels[i])
                sum += v
                sumSq += v * v
                let dx = abs(Int(pixels[i + 1]) - Int(pixels[i - 1]))
                let dy = abs(Int(pixels[i + side]) - Int(pixels[i - side]))
                edges += dx + dy
            }
        }
        let n = (side - 2) * (side - 2)
        let brightness = sum / max(1, n)
        let contrast = Int(sqrt(Double(max(0, sumSq / max(1, n) - brightness * brightness))))
        let sharpness = edges / max(1, n)
        var advice: [String] = []
        if brightness < 38 { advice.append("La vue est trop sombre. Ajoute de la lumière.") }
        if brightness > 230 { advice.append("La vue est trop claire ou trop réfléchissante. Change d’angle.") }
        if contrast < 18 { advice.append("Le contraste est faible. Évite les reflets.") }
        if sharpness < 8 { advice.append("L’image est floue. Stabilise les lunettes et rapproche-toi un peu.") }
        let textHeight = smallestText(data)
        if textHeight > 0 && textHeight < 0.012 { advice.append("Les caractères sont trop petits. Rapproche le document.") }
        let boxes = textBoxes(data)
        let cutLeft = boxes.contains { $0.minX < 0.02 }
        let cutRight = boxes.contains { $0.maxX > 0.98 }
        let cutBottom = boxes.contains { $0.minY < 0.02 }
        let cutTop = boxes.contains { $0.maxY > 0.98 }
        let cut = cutLeft || cutRight || cutTop || cutBottom
        if cut {
            var sides: [String] = []
            if cutLeft { sides.append("gauche") }
            if cutRight { sides.append("droit") }
            if cutTop { sides.append("haut") }
            if cutBottom { sides.append("bas") }
            advice.append("Texte coupé côté " + sides.joined(separator: ", ") + ". Cadre toute la page.")
        }
        let tilted = abs(documentAngle(data)) > 0.18
        if tilted { advice.append("Le document est incliné. Tiens-le plus droit.") }
        let usable = brightness >= 32 && brightness <= 236 && sharpness >= 6 && contrast >= 12
        if advice.isEmpty { advice.append("Qualité suffisante pour une lecture locale.") }
        return Report(usable: usable, advice: advice.joined(separator: " "), sharpness: sharpness,
                      brightness: brightness, contrast: contrast, textHeight: textHeight,
                      cutEdges: cut, tilted: tilted, cutLeft: cutLeft, cutRight: cutRight,
                      cutTop: cutTop, cutBottom: cutBottom)
    }

    static func prepared(_ data: Data) -> Data {
        guard let image = CIImage(data: data) else { return data }
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        guard let observation = request.results?.first else { return data }
        let extent = image.extent
        func pixel(_ point: CGPoint) -> CIVector {
            CIVector(x: point.x * extent.width, y: point.y * extent.height)
        }
        let corrected = image.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": pixel(observation.topLeft),
            "inputTopRight": pixel(observation.topRight),
            "inputBottomLeft": pixel(observation.bottomLeft),
            "inputBottomRight": pixel(observation.bottomRight)
        ])
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cg = context.createCGImage(corrected, from: corrected.extent),
              let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.86) else { return data }
        return jpeg
    }

    static func facts(_ data: Data, captured: Date = Date()) async -> EdithFacts {
        let jpeg = prepared(data)
        let quality = assess(jpeg)
        let text = (try? await EdithDesk.readText(jpeg)) ?? ""
        let codes = (try? await EdithDesk.readCodes(jpeg)) ?? []
        let labels = await EdithDesk.categories(jpeg)
        let image = UIImage(data: jpeg)
        var transforms: [String] = []
        if jpeg != data {
            transforms.append("redressement local")
            let before = assess(data)
            let after = assess(jpeg)
            transforms.append(after.sharpness >= before.sharpness ? "netteté conservée ou meilleure" : "netteté moins bonne, original à privilégier")
        }
        return EdithFacts(
            jpeg: jpeg,
            captured: captured,
            text: text,
            codes: codes,
            quality: quality,
            labels: labels,
            captureID: UUID(),
            width: Int(image?.size.width ?? 0),
            height: Int(image?.size.height ?? 0),
            orientation: Self.orientationName(image?.imageOrientation ?? .up),
            transformations: transforms
        )
    }

    static func orientationName(_ orientation: UIImage.Orientation) -> String {
        switch orientation {
        case .up: return "up"
        case .down: return "down"
        case .left: return "left"
        case .right: return "right"
        case .upMirrored: return "upMirrored"
        case .downMirrored: return "downMirrored"
        case .leftMirrored: return "leftMirrored"
        case .rightMirrored: return "rightMirrored"
        @unknown default: return "unknown"
        }
    }

    static func fresh(_ date: Date, limit: TimeInterval = 20) -> Bool {
        Date().timeIntervalSince(date) <= limit
    }

    private static func gray(_ image: UIImage, side: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: side * side)
        let space = CGColorSpaceCreateDeviceGray()
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side, space: space,
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .low
            if let cg = image.cgImage {
                context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            }
        }
        return pixels
    }

    private static func textBoxes(_ data: Data) -> [CGRect] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.recognitionLanguages = ["fr-FR"]
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        return request.results?.map(\.boundingBox) ?? []
    }

    private static func smallestText(_ data: Data) -> CGFloat {
        textBoxes(data).map(\.height).min() ?? 0
    }

    private static func documentAngle(_ data: Data) -> CGFloat {
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(data: data, options: [:]).perform([request])
        guard let box = request.results?.first else { return 0 }
        return atan2(box.topRight.y - box.topLeft.y, box.topRight.x - box.topLeft.x)
    }
}
