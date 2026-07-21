import Foundation
#if canImport(SafetyCore)
import SafetyCore
#endif

// MARK: - 照片传输服务

/// 通过 ADB 将照片从手机传输到 Mac 本地
final class PhotoTransferService: @unchecked Sendable {
    private let adbService = ADBService.shared

    /// 传输单张照片
    /// - Returns: 本地文件 URL
    func transferPhoto(
        phonePath: String,
        to directory: URL,
        adbPath: String,
        serial: String,
        progressHandler: ((Double) -> Void)? = nil
    ) async throws -> URL {
        let fileName = URL(fileURLWithPath: phonePath).lastPathComponent
        let localURL = directory.appendingPathComponent(SafePath.cacheFileName(for: phonePath))

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // 使用 adb pull 传输
        let result = try await Task.detached {
            try ADBFilePuller.pull(
                phonePath: phonePath,
                localURL: localURL,
                adbPath: adbPath,
                serial: serial,
                timeout: 120
            )
        }.value

        if result.exitCode != 0 {
            let errorMsg = result.stderr.trimmingCharacters(in: .whitespaces)
            throw ADBError.transferFailed("\(fileName): \(errorMsg)")
        }

        // 验证文件存在且大小 > 0
        guard FileManager.default.fileExists(atPath: localURL.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path),
              let fileSize = attrs[.size] as? Int64,
              fileSize > 0 else {
            throw ADBError.transferFailed("\(fileName): 传输后的文件为空")
        }

        progressHandler?(1.0)
        return localURL
    }

    /// 批量传输照片（使用 tar 流式传输以提高效率）
    func batchTransfer(
        phonePaths: [String],
        to directory: URL,
        adbPath: String,
        serial: String,
        progressHandler: ((Int, Int) -> Void)? = nil
    ) async throws -> [(phonePath: String, localURL: URL)] {
        guard !phonePaths.isEmpty else { return [] }

        // 确保目标目录存在
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var results: [(phonePath: String, localURL: URL)] = []
        let total = phonePaths.count

        // 逐个传输（更为可靠，可分别处理错误）
        for (index, phonePath) in phonePaths.enumerated() {
            do {
                let localURL = try await transferPhoto(
                    phonePath: phonePath,
                    to: directory,
                    adbPath: adbPath,
                    serial: serial
                )
                results.append((phonePath: phonePath, localURL: localURL))
            } catch {
                // 记录失败但继续处理其他文件
                print("⚠️ 传输失败: \(phonePath) — \(error.localizedDescription)")
            }
            progressHandler?(index + 1, total)
        }

        return results
    }

    /// 批量传输使用 tar 流（适合大量文件）
    func batchTransferViaTar(
        phonePaths: [String],
        to directory: URL,
        adbPath: String,
        serial: String,
        progressHandler: ((Int, Int) -> Void)? = nil
    ) async throws -> [(phonePath: String, localURL: URL)] {
        guard !phonePaths.isEmpty else { return [] }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // 推送到设备并执行 tar
        let timestamp = Int(Date().timeIntervalSince1970)
        let tmpListPath = "/data/local/tmp/photo_list_\(timestamp).txt"
        let tmpTarPath = "/data/local/tmp/photos_\(timestamp).tar"

        // 写入文件列表
        let writeResult = try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["-s", serial, "shell", "cat > \(tmpListPath)"],
            timeout: 30,
            environment: nil
        )
        _ = writeResult

        // 创建 tar
        _ = try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["-s", serial, "shell",
                        "tar -cf \(tmpTarPath) -T \(tmpListPath) 2>/dev/null"],
            timeout: 300
        )

        // 拉取 tar 文件
        let localTarURL = directory.appendingPathComponent("photos_\(timestamp).tar")
        _ = try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["-s", serial, "pull", tmpTarPath, localTarURL.path],
            timeout: 300
        )

        // 在本地解压 tar
        _ = try Process.execute(
            executableURL: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["-xf", localTarURL.path, "-C", directory.path],
            timeout: 120
        )

        // 清理
        try? FileManager.default.removeItem(at: localTarURL)
        _ = try? Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["-s", serial, "shell", "rm -f \(tmpListPath) \(tmpTarPath)"],
            timeout: 10
        )

        // 构建结果映射
        var results: [(phonePath: String, localURL: URL)] = []

        for phonePath in phonePaths {
            let fileName = URL(fileURLWithPath: phonePath).lastPathComponent
            // 尝试在目录中查找（tar 可能会创建子目录）
            let directURL = directory.appendingPathComponent(fileName)
            // 也可能在 sdcard/DCIM/Camera/ 子目录中
            let subdirURL = directory
                .appendingPathComponent("sdcard")
                .appendingPathComponent("DCIM")
                .appendingPathComponent("Camera")
                .appendingPathComponent(fileName)

            if FileManager.default.fileExists(atPath: directURL.path) {
                results.append((phonePath, directURL))
            } else if FileManager.default.fileExists(atPath: subdirURL.path) {
                results.append((phonePath, subdirURL))
            }
        }

        return results
    }
}
