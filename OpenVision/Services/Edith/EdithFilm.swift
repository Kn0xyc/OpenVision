import AVFoundation
import UIKit

enum EdithFilm {
    static func make(from images: [Data], secondsEach: Double = 2) async -> URL? {
        let frames = images.compactMap { UIImage(data: $0) }
        guard frames.count >= 2 else { return nil }
        let folder = URL.applicationSupportDirectory.appendingPathComponent("edith-v3", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("album.mp4")
        try? FileManager.default.removeItem(at: url)
        let size = CGSize(width: 1280, height: 720)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32ARGB),
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height)
            ]
        )
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        let fps: Int32 = 2
        let framesPerPhoto = max(1, Int(secondsEach * Double(fps)))
        var index: Int64 = 0
        for image in frames {
            guard let buffer = pixelBuffer(image, size: size) else { continue }
            for _ in 0..<framesPerPhoto {
                var spins = 0
                while !input.isReadyForMoreMediaData && spins < 200 {
                    try? await Task.sleep(nanoseconds: 10_000_000)
                    spins += 1
                }
                guard input.isReadyForMoreMediaData else { return nil }
                let time = CMTime(value: index, timescale: fps)
                adaptor.append(buffer, withPresentationTime: time)
                index += 1
            }
        }
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }
        guard writer.status == .completed, FileManager.default.fileExists(atPath: url.path) else { return nil }
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        return url
    }

    private static func pixelBuffer(_ image: UIImage, size: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height), kCVPixelFormatType_32ARGB, attrs as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        let drawn = image.size
        let scale = min(size.width / max(drawn.width, 1), size.height / max(drawn.height, 1))
        let drawSize = CGSize(width: drawn.width * scale, height: drawn.height * scale)
        let origin = CGPoint(x: (size.width - drawSize.width) / 2, y: (size.height - drawSize.height) / 2)
        UIGraphicsPushContext(context)
        image.draw(in: CGRect(origin: origin, size: drawSize))
        UIGraphicsPopContext()
        return buffer
    }
}
