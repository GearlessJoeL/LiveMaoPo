import Foundation
import Photos
import CryptoKit

// MARK: - Photos.app 导入服务
// 普通照片用 AppleScript（最可靠），Live Photo 必须用 PhotoKit（唯一支持 pairedVideo 的方式）

final class PhotosLibraryImportService {

    /// 检查 Photos 是否可用
    func requestAuthorization() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        print("📷 [授权] Photos 权限: \(status.rawValue)")
        return status == .authorized || status == .limited
    }

    // MARK: - 普通照片导入（AppleScript，可靠）

    func importPhoto(fileURL: URL) async throws {
        guard FileManager.default.isReadableFile(atPath: fileURL.path) else {
            throw ImportError.importFailed("文件不可读")
        }

        let posixPath = fileURL.path.replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Photos\" to import POSIX file \"\(posixPath)\""

        print("📥 [AppleScript] \(fileURL.lastPathComponent)")

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            task.arguments = ["-e", script]
            let errPipe = Pipe()
            task.standardOutput = Pipe()
            task.standardError = errPipe

            task.terminationHandler = { process in
                if process.terminationStatus == 0 {
                    print("✅ [AppleScript] 成功: \(fileURL.lastPathComponent)")
                    cont.resume()
                } else {
                    let err = (try? errPipe.fileHandleForReading.readToEnd())
                        .flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    print("❌ [AppleScript] 失败: \(fileURL.lastPathComponent) — \(err.trimmingCharacters(in: .whitespacesAndNewlines))")
                    cont.resume(throwing: ImportError.importFailed(err.trimmingCharacters(in: .whitespacesAndNewlines)))
                }
            }

            do { try task.run() }
            catch { cont.resume(throwing: ImportError.importFailed(error.localizedDescription)) }
        }
    }

    // MARK: - Live Photo 导入（PhotoKit，必须用 .pairedVideo）

    func importLivePhoto(stillImageURL: URL, videoURL: URL) async throws {
        guard FileManager.default.isReadableFile(atPath: stillImageURL.path),
              FileManager.default.isReadableFile(atPath: videoURL.path) else {
            throw ImportError.importFailed("Live Photo 文件不可读")
        }

        print("📥 [PhotoKit Live] \(stillImageURL.lastPathComponent) + \(videoURL.lastPathComponent)")

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, fileURL: stillImageURL, options: nil)
                req.addResource(with: .pairedVideo, fileURL: videoURL, options: nil)
            } completionHandler: { success, error in
                if success {
                    print("✅ [PhotoKit Live] 成功")
                    cont.resume()
                } else {
                    let msg = error?.localizedDescription ?? "未知错误"
                    print("❌ [PhotoKit Live] 失败: \(msg)")
                    cont.resume(throwing: ImportError.importFailed(msg))
                }
            }
        }
    }

    // MARK: - 去重查询（AppleScript → 文件名 + 大小 + 日期 + ID）

    func fetchExistingPhotos(sinceDate: Date) async -> [ExistingPhotoInfo] {
        var photos: [ExistingPhotoInfo] = []
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"

        let script = """
        tell application "Photos"
            set result to ""
            try
                set recent to every media item whose date >= date "\(df.string(from: sinceDate))"
                repeat with p in recent
                    try
                        set fname to filename of p
                        set fsize to (size of p) as text
                        set pid to id of p as text
                        set d to date of p
                        set dateStr to (year of d as text) & "-" & ¬
                            (month of d as integer as text) & "-" & ¬
                            (day of d as text) & " " & ¬
                            (time string of d)
                        set result to result & fname & "|" & fsize & "|" & dateStr & "|" & pid & linefeed
                    end try
                end repeat
            end try
            return result
        end tell
        """

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", script]
        let outPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = Pipe()

        do {
            try task.run()
            task.waitUntilExit()
            let data = try outPipe.fileHandleForReading.readToEnd() ?? Data()
            let dateParser = DateFormatter()
            dateParser.dateFormat = "yyyy-MM-dd HH:mm:ss"
            dateParser.locale = Locale(identifier: "en_US_POSIX")

            for line in String(data: data, encoding: .utf8)?.components(separatedBy: .newlines) ?? [] {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                let parts = trimmed.components(separatedBy: "|")
                guard parts.count >= 4 else { continue }
                let fileName = parts[0]
                let fileSize = Int64(parts[1]) ?? 0
                let date = dateParser.date(from: parts[2])
                let photosID = parts[3]
                photos.append(ExistingPhotoInfo(
                    fileName: fileName,
                    fileSize: fileSize,
                    modificationDate: date,
                    photosAppID: photosID
                ))
            }
        } catch {
            print("⚠️ 去重查询失败: \(error.localizedDescription)")
        }
        return photos
    }

    // MARK: - MD5 二次校验

    /// 从 Photos.app 导出指定照片到临时目录，计算其 MD5
    func exportAndComputeMD5(photosAppID: String, fileName: String, tempDir: URL) async -> String? {
        let exportPath = tempDir.appendingPathComponent("md5_\(fileName)").path
            .replacingOccurrences(of: "\"", with: "\\\"")

        let script = """
        tell application "Photos"
            try
                set targetItem to media item id "\(photosAppID)"
                export {targetItem} to POSIX file "\(exportPath)"
            end try
        end tell
        """

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", script]
        task.standardOutput = Pipe()
        let errPipe = Pipe()
        task.standardError = errPipe

        do {
            try task.run()
            task.waitUntilExit()

            guard task.terminationStatus == 0,
                  FileManager.default.fileExists(atPath: exportPath) else {
                return nil
            }

            let data = try Data(contentsOf: URL(fileURLWithPath: exportPath))
            let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()

            // 清理临时文件
            try? FileManager.default.removeItem(atPath: exportPath)

            return md5
        } catch {
            return nil
        }
    }

    /// 批量 MD5 验证：对候选重复照片做手机端 MD5 ↔ Photos.app 端 MD5 比对
    func verifyDuplicatesViaMD5(
        phoneMD5s: [String: String],
        candidates: [(info: ExistingPhotoInfo, phonePath: String)],
        tempDir: URL
    ) async -> Set<String> {
        var confirmed: Set<String> = []

        for (info, phonePath) in candidates {
            guard let phoneMD5 = phoneMD5s[phonePath],
                  let photosID = info.photosAppID else { continue }

            // 检查是否已被取消
            if Task.isCancelled { break }

            guard let photosMD5 = await exportAndComputeMD5(
                photosAppID: photosID,
                fileName: info.fileName,
                tempDir: tempDir
            ) else { continue }

            if phoneMD5 == photosMD5 {
                print("🔐 [MD5] 确认重复: \(info.fileName) \(phoneMD5)")
                confirmed.insert(phonePath)
            } else {
                print("🔐 [MD5] 排除误报: \(info.fileName) 手机=\(phoneMD5) 相册=\(photosMD5)")
            }
        }

        // 清理临时目录
        try? FileManager.default.removeItem(at: tempDir)

        return confirmed
    }

    var supportsLivePhotoImport: Bool { true }

    // MARK: - PHAsset 查询 / 删除

    /// 通过 Photos.app 内部 ID 查询是否为 Live Photo
    func checkAssetIsLivePhoto(photosAppID: String) -> Bool {
        let fetchResult = PHAsset.fetchAssets(
            withLocalIdentifiers: [photosAppID], options: nil
        )
        guard let asset = fetchResult.firstObject else { return false }
        return asset.mediaSubtypes.contains(.photoLive)
    }

    /// 从 Photos.app 删除指定照片（用于静态→Live Photo 替换）
    func deletePhoto(photosAppID: String) async throws {
        let fetchResult = PHAsset.fetchAssets(
            withLocalIdentifiers: [photosAppID], options: nil
        )
        guard let asset = fetchResult.firstObject else {
            throw ImportError.importFailed("未找到要替换的照片")
        }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        }
        print("🗑️ [PhotoKit] 已删除旧照片: \(photosAppID)")
    }
}

// MARK: - 模型

/// Photos.app 中已有的照片信息（用于多维度去重比对）
struct ExistingPhotoInfo: Hashable {
    let fileName: String
    let fileSize: Int64           // 0 表示未知
    let modificationDate: Date?   // nil 表示未知
    let photosAppID: String?      // Photos.app 内部 id，MD5 校验时定位照片

    /// 仅按文件名做集合去重（Photos.app 中同一文件名只出现一次）
    func hash(into hasher: inout Hasher) {
        hasher.combine(fileName.lowercased())
    }

    static func == (lhs: ExistingPhotoInfo, rhs: ExistingPhotoInfo) -> Bool {
        lhs.fileName.lowercased() == rhs.fileName.lowercased()
    }

    /// 多维度匹配：三因素投票法
    /// - Returns: 详细投票信息，供调用方做 Pass 1 / Pass 2 分流决策
    func match(phoneFileName: String, phoneFileSize: Int64, phoneDate: Date)
        -> (isMatch: Bool, confidence: Int, nameVote: Bool, sizeVote: Bool, dateVote: Bool) {
        let nameVote = fileName.lowercased() == phoneFileName.lowercased()
        let sizeVote = fileSize > 0 && phoneFileSize > 0
            && Double(abs(fileSize - phoneFileSize)) / Double(max(fileSize, phoneFileSize)) < 0.01
        let dateVote: Bool = {
            guard let d = modificationDate else { return false }
            return abs(d.timeIntervalSince(phoneDate)) < 5
        }()

        let votes = [nameVote, sizeVote, dateVote].filter { $0 }.count
        return (isMatch: votes >= 2, confidence: votes,
                nameVote: nameVote, sizeVote: sizeVote, dateVote: dateVote)
    }
}

enum ImportError: LocalizedError {
    case notAuthorized
    case importFailed(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized: return "未获得照片图库访问权限"
        case .importFailed(let detail): return "导入失败: \(detail)"
        }
    }
}
