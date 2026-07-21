import Foundation
import Photos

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

    // MARK: - 去重查询（AppleScript）

    func fetchExistingPhotos(sinceDate: Date) async -> Set<ExistingPhotoKey> {
        var keys = Set<ExistingPhotoKey>()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"

        let script = """
        tell application "Photos"
            set result to ""
            try
                set recent to every media item whose date >= date "\(df.string(from: sinceDate))"
                repeat with p in recent
                    try
                        set result to result & (filename of p) & linefeed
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
            for line in String(data: data, encoding: .utf8)?.components(separatedBy: .newlines) ?? [] {
                let name = line.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { keys.insert(ExistingPhotoKey(fileName: name, fileSize: 0)) }
            }
        } catch {
            print("⚠️ 去重查询失败")
        }
        return keys
    }

    var supportsLivePhotoImport: Bool { true }
}

// MARK: - 模型

struct ExistingPhotoKey: Hashable {
    let fileName: String
    let fileSize: Int64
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
