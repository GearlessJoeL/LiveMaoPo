import Foundation
import AppKit
import ImageIO
#if canImport(SafetyCore)
import SafetyCore
#endif

// MARK: - 照片发现服务

/// 扫描手机 DCIM 目录，枚举近期照片，下载完整文件并生成缩略图
final class PhotoDiscoveryService: @unchecked Sendable {
    private let adbService = ADBService.shared

    // MARK: - 扫描入口

    /// 扫描手机上的照片元数据（仅文件名、大小、日期，不下载内容）
    func scanPhotos(
        days: Int,
        directories: [String],
        adbPath: String,
        serial: String,
        includeVideos: Bool = true,
        progressHandler: (@MainActor @Sendable (Int, Int, String) -> Void)? = nil
    ) async throws -> [PhotoItem] {
        var allPhotos: [PhotoItem] = []

        for directory in directories {
            await progressHandler?(allPhotos.count, allPhotos.count, "正在扫描 \(directory)...")
            if let photos = try? await scanDirectory(
                directory: directory,
                days: days,
                adbPath: adbPath,
                serial: serial,
                includeVideos: includeVideos
            ) {
                allPhotos.append(contentsOf: photos)
            }
            // 目录不存在或其他错误：静默跳过，继续下一个目录
        }

        if allPhotos.contains(where: { $0.mediaKind.isVideo }) {
            let references = queryVideoThumbnailReferences(adbPath: adbPath, serial: serial)
            for index in allPhotos.indices where allPhotos[index].mediaKind.isVideo {
                guard let reference = references[
                    MediaStoreOutputParser.normalizedStoragePath(allPhotos[index].phonePath)
                ] else { continue }
                allPhotos[index].videoThumbnailURI = reference.contentURI
                allPhotos[index].videoThumbnailPath = reference.remotePath
            }
        }

        allPhotos.sort { $0.modificationDate > $1.modificationDate }
        return allPhotos
    }

    // MARK: - 单文件下载 + 缩略图生成（静态方法，Task.detached 安全）
    //   返回 (缩略图PNG, 本地缓存路径, 是否为LivePhoto)

    struct ThumbnailResult {
        let pngData: Data?
        let cachedFileURL: URL?
        let isLivePhoto: Bool
        let errorMessage: String?
    }

    static func downloadAndMakeThumbnail(
        phonePath: String,
        cacheDir: URL,
        adbPath: String,
        serial: String,
        expectedFileSize: Int64? = nil,
        modificationDate: Date? = nil,
        mediaKind: MediaFileKind = .image,
        videoThumbnailURI: String? = nil,
        videoThumbnailPath: String? = nil
    ) async -> ThumbnailResult {
        let namespace = [
            serial,
            expectedFileSize.map(String.init) ?? "unknown-size",
            modificationDate.map { String(Int64($0.timeIntervalSince1970)) } ?? "unknown-date",
        ].joined(separator: "|")

        if mediaKind.isVideo {
            let thumbnail = VideoThumbnailService.load(
                phonePath: phonePath,
                thumbnailURI: videoThumbnailURI,
                thumbnailPath: videoThumbnailPath,
                cacheDir: cacheDir,
                adbPath: adbPath,
                serial: serial,
                namespace: namespace,
                expectedFileSize: expectedFileSize
            )
            return ThumbnailResult(
                pngData: thumbnail,
                cachedFileURL: nil,
                isLivePhoto: false,
                errorMessage: nil
            )
        }
        let localURL = cacheDir.appendingPathComponent(
            SafePath.cacheFileName(for: phonePath, namespace: namespace)
        )
        let previewURL = localURL.appendingPathExtension("preview-head")

        // 避免重复下载
        if FileManager.default.fileExists(atPath: localURL.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path),
           let cachedSize = attrs[.size] as? Int64,
           cachedSize > 0,
           expectedFileSize == nil || cachedSize == expectedFileSize {
            return makeResult(from: localURL)
        }

        // Repeated scans reuse the small header cache without touching the phone.
        if let previewData = try? Data(contentsOf: previewURL),
           let embeddedThumbnail = JPEGEmbeddedThumbnail.extract(from: previewData) {
            return makePreviewResult(thumbnail: embeddedThumbnail, header: previewData)
        }

        // A stale or partial cache entry must never be imported as another device file.
        try? FileManager.default.removeItem(at: localURL)

        // OPPO camera JPEGs store a 50–100 KiB EXIF thumbnail near the beginning.
        // Reading 256 KiB instead of the complete 5–20 MB original makes previews
        // available quickly; the full file is transferred only after import starts.
        if let previewResult = try? Process.executeData(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: [
                "-s", serial, "exec-out",
                "dd if=\(SafePath.shellQuote(phonePath)) bs=262144 count=1 2>/dev/null",
            ],
            timeout: 20
        ),
           previewResult.exitCode == 0,
           let embeddedThumbnail = JPEGEmbeddedThumbnail.extract(from: previewResult.stdout) {
            try? previewResult.stdout.write(to: previewURL, options: .atomic)
            return makePreviewResult(thumbnail: embeddedThumbnail, header: previewResult.stdout)
        }

        // Pull the complete file once so preview, Live Photo detection and import
        // share one reliable cache entry. This is only the compatibility fallback for
        // files without an embedded JPEG preview (for example some PNG/HEIC files).
        do {
            let result = try ADBFilePuller.pull(
                phonePath: phonePath,
                localURL: localURL,
                adbPath: adbPath,
                serial: serial,
                timeout: 90
            )

            guard result.exitCode == 0 else {
                // 部分下载的残损文件清理掉
                try? FileManager.default.removeItem(at: localURL)
                return ThumbnailResult(
                    pngData: nil,
                    cachedFileURL: nil,
                    isLivePhoto: false,
                    errorMessage: transferDiagnostic(stdout: result.stdout, stderr: result.stderr)
                )
            }

            guard FileManager.default.fileExists(atPath: localURL.path) else {
                return ThumbnailResult(
                    pngData: nil,
                    cachedFileURL: nil,
                    isLivePhoto: false,
                    errorMessage: "ADB 报告传输成功，但本地文件不存在"
                )
            }
        } catch {
            try? FileManager.default.removeItem(at: localURL)
            return ThumbnailResult(
                pngData: nil,
                cachedFileURL: nil,
                isLivePhoto: false,
                errorMessage: error.localizedDescription
            )
        }

        return makeResult(from: localURL)
    }

    /// 从本地文件生成缩略图 + Live Photo 检测
    private static func makeResult(from localURL: URL) -> ThumbnailResult {
        // Live Photo 检测（读前 128KB 即可）
        let isLive: Bool = {
            guard let handle = try? FileHandle(forReadingFrom: localURL),
                  let head = try? handle.read(upToCount: 131072) else { return false }
            try? handle.close()
            return BinaryDataScanner.containsOPPOMarker(in: head)
                || BinaryDataScanner.containsOPPOXMPNamespace(in: head)
        }()

        // 缩略图（从完整文件解码，保证正确）
        let png = makeThumbnailJPEG(from: localURL, maxPixel: 300)

        return ThumbnailResult(
            pngData: png,
            cachedFileURL: localURL,
            isLivePhoto: isLive,
            errorMessage: png == nil ? "文件已传输，但图片格式损坏或不受系统支持" : nil
        )
    }

    private static func makePreviewResult(thumbnail: Data, header: Data) -> ThumbnailResult {
        let normalized = makeThumbnailJPEG(from: thumbnail, maxPixel: 300) ?? thumbnail
        let isLive = BinaryDataScanner.containsOPPOMarker(in: header)
            || BinaryDataScanner.containsOPPOXMPNamespace(in: header)
        return ThumbnailResult(
            pngData: normalized,
            cachedFileURL: nil,
            isLivePhoto: isLive,
            errorMessage: nil
        )
    }

    /// 从完整 JPEG/HEIC/PNG 文件生成缩略图 JPEG（ImageIO，线程安全）
    private static func makeThumbnailJPEG(from fileURL: URL, maxPixel: CGFloat) -> Data? {
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }

        return makeThumbnailJPEG(from: src, maxPixel: maxPixel, createFromFullImage: true)
    }

    private static func makeThumbnailJPEG(from data: Data, maxPixel: CGFloat) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return makeThumbnailJPEG(from: src, maxPixel: maxPixel, createFromFullImage: true)
    }

    private static func makeThumbnailJPEG(
        from src: CGImageSource,
        maxPixel: CGFloat,
        createFromFullImage: Bool
    ) -> Data? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        if createFromFullImage {
            options[kCGImageSourceCreateThumbnailFromImageAlways] = true
        }

        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            return nil
        }

        let output = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            output as CFMutableData, "public.jpeg" as CFString, 1, nil
        ) else { return nil }

        let quality: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.6]
        CGImageDestinationAddImage(dest, thumb, quality as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }

        return output as Data
    }

    private static func transferDiagnostic(stdout: String, stderr: String) -> String {
        let combined = (stderr + " " + stdout)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { return "ADB 文件传输失败" }
        return String(combined.prefix(240))
    }

    // MARK: - 单目录扫描

    private func scanDirectory(
        directory: String,
        days: Int,
        adbPath: String,
        serial: String,
        includeVideos: Bool
    ) async throws -> [PhotoItem] {
        let quotedDirectory = SafePath.shellQuote(directory)
        let videoClauses = includeVideos
            ? "-o -iname '*.mp4' -o -iname '*.mov' -o -iname '*.m4v' -o -iname '*.3gp'"
            : ""
        let findCommand = """
            find \(quotedDirectory) -maxdepth 1 -type f -mtime -\(max(1, days)) \
            \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \
               -o -iname '*.heic' -o -iname '*.heif' -o -iname '*.dng' \
               \(videoClauses) \\) \
            2>/dev/null | grep -vi 'trash' | grep -v '/\\.'
            """

        let output: String
        do {
            output = try adbService.shell(
                command: findCommand, adbPath: adbPath, serial: serial, timeout: 60
            )
        } catch {
            output = try await scanWithLS(
                directory: directory,
                adbPath: adbPath,
                serial: serial,
                includeVideos: includeVideos
            )
        }

        let filePaths = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard !line.isEmpty else { return false }
                let lower = line.lowercased()
                guard let mediaKind = MediaFileKind(fileName: line),
                      includeVideos || !mediaKind.isVideo else { return false }
                guard !lower.contains("no such file"),
                      !lower.contains("permission denied"),
                      !lower.contains("trash"),
                      !lower.contains("recycle") else { return false }
                let name = URL(fileURLWithPath: line).lastPathComponent
                guard !name.hasPrefix(".") else { return false }
                return true
            }

        guard !filePaths.isEmpty else { return [] }
        let metadata = try await getFileMetadata(filePaths: filePaths, adbPath: adbPath, serial: serial)
        let cutoff = Date().addingTimeInterval(-Double(max(1, days)) * 86_400)
        return metadata.filter { $0.modificationDate >= cutoff }
    }

    private func scanWithLS(
        directory: String,
        adbPath: String,
        serial: String,
        includeVideos: Bool
    ) async throws -> String {
        // ls 回退方案不按日期过滤，靠后续 getFileMetadata 拿到时间戳后在 Swift 侧过滤
        let directoryPattern = SafePath.shellQuote(directory)
        let videoPatterns = includeVideos
            ? "\(directoryPattern)/*.mp4 \(directoryPattern)/*.mov \(directoryPattern)/*.m4v \(directoryPattern)/*.3gp"
            : ""
        return try adbService.shell(
            command: "ls -1 \(directoryPattern)/*.jpg \(directoryPattern)/*.jpeg \(directoryPattern)/*.png \(directoryPattern)/*.heic \(directoryPattern)/*.heif \(directoryPattern)/*.dng \(videoPatterns) 2>/dev/null | grep -vi trash",
            adbPath: adbPath, serial: serial, timeout: 30
        )
    }

    private func getFileMetadata(filePaths: [String], adbPath: String, serial: String) async throws -> [PhotoItem] {
        // 分批执行 stat，避免命令行长溢出 ADB shell 缓冲区
        let chunkSize = 30
        var photos: [PhotoItem] = []

        for chunk in stride(from: 0, to: filePaths.count, by: chunkSize) {
            let batch = Array(filePaths[chunk..<min(chunk + chunkSize, filePaths.count)])
            let pathsEscaped = batch.map(SafePath.shellQuote).joined(separator: " ")
            let cmd = "for f in \(pathsEscaped); do [ -f \"$f\" ] && stat -c '%s|%Y|%n' \"$f\" 2>/dev/null; done"

            let output: String
            do {
                output = try adbService.shell(command: cmd, adbPath: adbPath, serial: serial, timeout: 30)
            } catch {
                continue  // 单批失败不影响其他批次
            }

            for line in output.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) {
                guard !line.isEmpty else { continue }
                let parts = line.components(separatedBy: "|")
                guard parts.count >= 3,
                      let fileSize = Int64(parts[0]),
                      let timestamp = TimeInterval(parts[1]) else { continue }
                let path = parts[2]
                let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
                if name.contains("trash") || name.hasPrefix(".") || name.contains("recycle") { continue }
                guard let mediaKind = MediaFileKind(fileName: path) else { continue }
                photos.append(PhotoItem(
                    phonePath: path, fileSize: fileSize,
                    modificationDate: Date(timeIntervalSince1970: timestamp),
                    mediaKind: mediaKind
                ))
            }
        }
        return photos
    }

    private func queryVideoThumbnailReferences(
        adbPath: String,
        serial: String
    ) -> [String: VideoThumbnailReference] {
        guard let thumbnails = try? adbService.shell(
            command: "content query --uri content://media/external/video/thumbnails --projection _id:video_id:_data",
            adbPath: adbPath,
            serial: serial,
            timeout: 15
        ), !thumbnails.contains("No result found"),
           let videos = try? adbService.shell(
            command: "content query --uri content://media/external/video/media --projection _id:_data",
            adbPath: adbPath,
            serial: serial,
            timeout: 15
        ) else { return [:] }
        return MediaStoreOutputParser.thumbnailReferences(
            videoOutput: videos,
            thumbnailOutput: thumbnails
        )
    }

    // MARK: - MD5 批量计算

    /// 批量计算手机端文件的 MD5（通过 `adb shell md5sum`）
    /// - Returns: [phonePath: md5HexString]
    func computePhoneMD5s(filePaths: [String], adbPath: String, serial: String) async -> [String: String] {
        guard !filePaths.isEmpty else { return [:] }

        // Android toybox md5sum 格式: "<md5hex>  <path>". Chunking avoids
        // remote shell command-length limits for a large duplicate candidate set.
        var hashes: [String: String] = [:]
        for start in stride(from: 0, to: filePaths.count, by: 30) {
            let batch = filePaths[start..<min(start + 30, filePaths.count)]
            let pathsArg = batch.map(SafePath.shellQuote).joined(separator: " ")
            let cmd = "for f in \(pathsArg); do md5sum \"$f\" 2>/dev/null; done"

            guard let output = try? adbService.shell(
                command: cmd, adbPath: adbPath, serial: serial, timeout: 120
            ) else { continue }
            hashes.merge(SafePath.parseMD5Output(output)) { _, latest in latest }
        }
        return hashes
    }
}
