import AVFoundation
import Foundation
import ImageIO

/// Generates a first-frame thumbnail from a sparse local MP4 assembled from
/// PTP range reads. OPPO camera videos commonly keep the `moov` atom at the end.
enum VideoThumbnailService {
    static let sparseLeadingByteCount: Int64 = 3 * 1_048_576
    static let sparseTrailingByteCount: Int64 = 1_048_576

    static func makeSparseThumbnail(
        leadingData: Data,
        trailingData: Data,
        fileSize: Int64,
        cacheDir: URL,
        timeout: TimeInterval = 2.4
    ) -> Data? {
        guard fileSize > 0 else { return nil }
        let sparseURL = cacheDir.appendingPathComponent(UUID().uuidString + ".video-preview.mp4")
        FileManager.default.createFile(atPath: sparseURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: sparseURL) }

        do {
            let handle = try FileHandle(forWritingTo: sparseURL)
            defer { try? handle.close() }
            try handle.write(contentsOf: leadingData)
            if Int64(leadingData.count) < fileSize, !trailingData.isEmpty {
                try handle.seek(toOffset: UInt64(max(0, fileSize - Int64(trailingData.count))))
                try handle.write(contentsOf: trailingData)
            }
            try handle.synchronize()
        } catch {
            return nil
        }
        return makeVideoThumbnailJPEG(from: sparseURL, timeout: timeout)
    }

    static func makeVideoThumbnailJPEG(from fileURL: URL, timeout: TimeInterval) -> Data? {
        let asset = AVURLAsset(url: fileURL, options: [
            AVURLAssetPreferPreciseDurationAndTimingKey: false,
        ])
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 300, height: 300)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .positiveInfinity
        let imageBox = GeneratedImageBox()
        let semaphore = DispatchSemaphore(value: 0)
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: .zero)]) {
            _, image, _, result, _ in
            if result == .succeeded, let image { imageBox.set(image) }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success,
              let image = imageBox.value else {
            generator.cancelAllCGImageGeneration()
            return nil
        }
        return encodeJPEG(image)
    }

    static func makeThumbnailJPEG(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 300,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary
        ) else { return nil }
        return encodeJPEG(image)
    }

    private static func encodeJPEG(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData, "public.jpeg" as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: 0.65] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

private final class GeneratedImageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var image: CGImage?
    var value: CGImage? { lock.withLock { image } }
    func set(_ image: CGImage) { lock.withLock { self.image = image } }
}
