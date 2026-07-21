import Foundation
import AppKit
import ImageIO

// MARK: - 照片发现服务

/// 扫描手机 DCIM 目录，枚举近期照片，下载完整文件并生成缩略图
final class PhotoDiscoveryService {
    private let adbService = ADBService.shared

    // MARK: - 扫描入口

    /// 扫描手机上的照片元数据（仅文件名、大小、日期，不下载内容）
    func scanPhotos(
        days: Int,
        directories: [String],
        adbPath: String,
        serial: String,
        progressHandler: ((Int, Int, String) -> Void)? = nil
    ) async throws -> [PhotoItem] {
        var allPhotos: [PhotoItem] = []

        for directory in directories {
            progressHandler?(allPhotos.count, allPhotos.count, "正在扫描 \(directory)...")
            if let photos = try? await scanDirectory(
                directory: directory, days: days, adbPath: adbPath, serial: serial
            ) {
                allPhotos.append(contentsOf: photos)
            }
            // 目录不存在或其他错误：静默跳过，继续下一个目录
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
    }

    static func downloadAndMakeThumbnail(
        phonePath: String,
        cacheDir: URL,
        adbPath: String,
        serial: String
    ) async -> ThumbnailResult {
        let fileName = URL(fileURLWithPath: phonePath).lastPathComponent
        let localURL = cacheDir.appendingPathComponent(fileName)

        // 避免重复下载
        if FileManager.default.fileExists(atPath: localURL.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path),
           (attrs[.size] as? Int64 ?? 0) > 0 {
            return makeResult(from: localURL)
        }

        // adb pull 带超时（大文件最多等 90 秒）
        do {
            let result = try Process.execute(
                executableURL: URL(fileURLWithPath: adbPath),
                arguments: ["-s", serial, "pull", phonePath, localURL.path],
                timeout: 90
            )

            guard result.exitCode == 0,
                  FileManager.default.fileExists(atPath: localURL.path) else {
                // 部分下载的残损文件清理掉
                try? FileManager.default.removeItem(at: localURL)
                return ThumbnailResult(pngData: nil, cachedFileURL: nil, isLivePhoto: false)
            }
        } catch {
            try? FileManager.default.removeItem(at: localURL)
            return ThumbnailResult(pngData: nil, cachedFileURL: nil, isLivePhoto: false)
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
        let png = makeThumbnailPNG(from: localURL, maxPixel: 300)

        return ThumbnailResult(pngData: png, cachedFileURL: localURL, isLivePhoto: isLive)
    }

    /// 从完整 JPEG/HEIC/PNG 文件生成缩略图 JPEG（ImageIO，线程安全）
    private static func makeThumbnailPNG(from fileURL: URL, maxPixel: CGFloat) -> Data? {
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]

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

    // MARK: - 单目录扫描

    private func scanDirectory(
        directory: String,
        days: Int,
        adbPath: String,
        serial: String
    ) async throws -> [PhotoItem] {
        let findCommand = """
            find \(directory) -maxdepth 1 -type f -mtime -\(days) \
            \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \
               -o -iname '*.heic' -o -iname '*.dng' \\) \
            2>/dev/null | grep -vi 'trash' | grep -v '/\\.'
            """

        let output: String
        do {
            output = try adbService.shell(
                command: findCommand, adbPath: adbPath, serial: serial, timeout: 60
            )
        } catch {
            output = try await scanWithLS(directory: directory, adbPath: adbPath, serial: serial)
        }

        let filePaths = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard !line.isEmpty else { return false }
                let lower = line.lowercased()
                guard lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg")
                    || lower.hasSuffix(".png") || lower.hasSuffix(".heic")
                    || lower.hasSuffix(".dng") else { return false }
                guard !lower.contains("no such file"),
                      !lower.contains("permission denied"),
                      !lower.contains("trash"),
                      !lower.contains("recycle") else { return false }
                let name = URL(fileURLWithPath: line).lastPathComponent
                guard !name.hasPrefix(".") else { return false }
                return true
            }

        guard !filePaths.isEmpty else { return [] }
        return try await getFileMetadata(filePaths: filePaths, adbPath: adbPath, serial: serial)
    }

    private func scanWithLS(directory: String, adbPath: String, serial: String) async throws -> String {
        // ls 回退方案不按日期过滤，靠后续 getFileMetadata 拿到时间戳后在 Swift 侧过滤
        return try adbService.shell(
            command: "ls -1 \(directory)/*.jpg \(directory)/*.jpeg \(directory)/*.png \(directory)/*.heic 2>/dev/null | grep -vi trash",
            adbPath: adbPath, serial: serial, timeout: 30
        )
    }

    private func getFileMetadata(filePaths: [String], adbPath: String, serial: String) async throws -> [PhotoItem] {
        // 分批执行 stat，避免命令行长溢出 ADB shell 缓冲区
        let chunkSize = 30
        var photos: [PhotoItem] = []

        for chunk in stride(from: 0, to: filePaths.count, by: chunkSize) {
            let batch = Array(filePaths[chunk..<min(chunk + chunkSize, filePaths.count)])
            let pathsEscaped = batch.map { "\"\($0)\"" }.joined(separator: " ")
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
                photos.append(PhotoItem(
                    phonePath: path, fileSize: fileSize,
                    modificationDate: Date(timeIntervalSince1970: timestamp)
                ))
            }
        }
        return photos
    }

    // MARK: - MD5 批量计算

    /// 批量计算手机端文件的 MD5（通过 `adb shell md5sum`）
    /// - Returns: [phonePath: md5HexString]
    func computePhoneMD5s(filePaths: [String], adbPath: String, serial: String) async -> [String: String] {
        guard !filePaths.isEmpty else { return [:] }

        // Android toybox md5sum 格式: "<md5hex>  <path>"
        // 批量执行比逐个调用快很多
        let pathsArg = filePaths.map { "\"\($0)\"" }.joined(separator: " ")
        let cmd = "for f in \(pathsArg); do md5sum \"$f\" 2>/dev/null; done"

        guard let output = try? adbService.shell(
            command: cmd, adbPath: adbPath, serial: serial, timeout: 120
        ) else { return [:] }

        var result: [String: String] = [:]
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            // md5sum 输出: "d41d8cd98f00b204e9800998ecf8427e  /path/to/file"
            let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }
            let md5 = parts[0]
            let path = parts[1]
            guard md5.count == 32 else { continue }
            result[path] = md5
        }
        return result
    }
}
