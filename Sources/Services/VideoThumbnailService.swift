import AppKit
import AVFoundation
import Foundation
import ImageIO
#if canImport(SafetyCore)
import SafetyCore
#endif

/// Reads only Android's small MediaStore thumbnail. Previewing a video must never pull the movie.
enum VideoThumbnailService {
    private static let deadline: TimeInterval = 2.8
    private static let leadingByteCount: Int64 = 3 * 1_048_576
    private static let trailingByteCount: Int64 = 1_048_576

    static func load(
        phonePath: String,
        thumbnailURI: String?,
        thumbnailPath: String?,
        cacheDir: URL,
        adbPath: String,
        serial: String,
        namespace: String,
        expectedFileSize: Int64?
    ) -> Data? {
        let cacheURL = cacheDir.appendingPathComponent(
            SafePath.cacheFileName(for: phonePath, namespace: namespace) + ".video-preview.jpg"
        )
        if let cached = try? Data(contentsOf: cacheURL), makeThumbnailJPEG(from: cached) != nil {
            return cached
        }

        let startedAt = Date()
        let sources: [(String, [String])] = [
            thumbnailPath.map {
                ("path", ["-s", serial, "exec-out", "cat \(SafePath.shellQuote($0))"])
            },
            thumbnailURI.map {
                ("uri", ["-s", serial, "exec-out", "content read --uri \(SafePath.shellQuote($0))"])
            },
        ].compactMap { $0 }

        for (_, arguments) in sources {
            let remaining = deadline - Date().timeIntervalSince(startedAt)
            guard remaining > 0.1 else { break }
            guard let result = try? Process.executeData(
                executableURL: URL(fileURLWithPath: adbPath),
                arguments: arguments,
                timeout: remaining
            ), result.exitCode == 0,
               let thumbnail = makeThumbnailJPEG(from: result.stdout) else { continue }
            try? thumbnail.write(to: cacheURL, options: .atomic)
            return thumbnail
        }

        if let expectedFileSize,
           let thumbnail = loadFromSparseVideo(
               phonePath: phonePath,
               fileSize: expectedFileSize,
               cacheURL: cacheURL,
               cacheDir: cacheDir,
               adbPath: adbPath,
               serial: serial,
               startedAt: startedAt
           ) {
            return thumbnail
        }
        return nil
    }

    /// OPPO stores the MP4 `moov` atom at the end of camera videos. A sparse local
    /// file containing the first 3 MiB and final 1 MiB lets AVFoundation seek to the
    /// first frame without transferring the potentially multi-gigabyte middle.
    private static func loadFromSparseVideo(
        phonePath: String,
        fileSize: Int64,
        cacheURL: URL,
        cacheDir: URL,
        adbPath: String,
        serial: String,
        startedAt: Date
    ) -> Data? {
        guard fileSize > 0 else { return nil }
        let remaining = deadline - Date().timeIntervalSince(startedAt)
        guard remaining > 0.2 else { return nil }

        let fullRead = fileSize <= leadingByteCount + trailingByteCount
        let command: String
        if fullRead {
            command = "cat \(SafePath.shellQuote(phonePath))"
        } else {
            command = "head -c \(leadingByteCount) \(SafePath.shellQuote(phonePath)); "
                + "tail -c \(trailingByteCount) \(SafePath.shellQuote(phonePath))"
        }
        guard let result = try? Process.executeData(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["-s", serial, "exec-out", command],
            timeout: remaining
        ), result.exitCode == 0 else { return nil }

        let expectedBytes = fullRead ? fileSize : leadingByteCount + trailingByteCount
        guard result.stdout.count == Int(expectedBytes) else { return nil }

        let sparseURL = cacheDir.appendingPathComponent(UUID().uuidString + ".video-preview.mp4")
        FileManager.default.createFile(atPath: sparseURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: sparseURL) }

        do {
            let handle = try FileHandle(forWritingTo: sparseURL)
            defer { try? handle.close() }
            if fullRead {
                try handle.write(contentsOf: result.stdout)
            } else {
                let leadingEnd = Int(leadingByteCount)
                try handle.write(contentsOf: result.stdout.prefix(leadingEnd))
                try handle.seek(toOffset: UInt64(fileSize - trailingByteCount))
                try handle.write(contentsOf: result.stdout.suffix(Int(trailingByteCount)))
            }
            try handle.synchronize()
        } catch {
            return nil
        }

        let decodeBudget = deadline - Date().timeIntervalSince(startedAt)
        guard decodeBudget > 0.05,
              let thumbnail = makeVideoThumbnailJPEG(
                from: sparseURL,
                timeout: decodeBudget
              ) else { return nil }
        try? thumbnail.write(to: cacheURL, options: .atomic)
        return thumbnail
    }

    private static func makeVideoThumbnailJPEG(from fileURL: URL, timeout: TimeInterval) -> Data? {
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
            if result == .succeeded, let image {
                imageBox.set(image)
            }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success,
              let image = imageBox.value else {
            generator.cancelAllCGImageGeneration()
            return nil
        }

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

    private static func makeThumbnailJPEG(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 300,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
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

    func set(_ image: CGImage) {
        lock.withLock { self.image = image }
    }
}
