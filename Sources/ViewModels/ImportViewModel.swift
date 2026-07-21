import Foundation
import Observation
import Photos
#if canImport(SafetyCore)
import SafetyCore
#endif

// MARK: - 导入 ViewModel

/// 导入错误记录
struct ImportErrorRecord: Identifiable {
    let id = UUID()
    let photoName: String
    let type: String
    let message: String
}

@Observable
@MainActor
final class ImportViewModel {
    var isImporting: Bool = false
    var isCancelled: Bool = false
    var overallProgress: Double = 0.0
    var currentItemName: String = ""
    var phaseText: String = ""
    var completedCount: Int = 0
    var totalCount: Int = 0
    var failedItems: [ImportErrorRecord] = []
    var successfulCount: Int = 0
    var successfulLivePhotoCount: Int = 0
    var successfulVideoCount: Int = 0
    /// 成功导入的照片路径集合（用于调用方更新去重状态）
    var successfullyImportedPaths: Set<String> = []

    private let transferService = PhotoTransferService()
    private let detector = LivePhotoDetector()
    private let converter = LivePhotoConverter()
    private let importService = PhotosLibraryImportService()

    /// 导入阶段
    enum Phase {
        case preparing
        case transferring
        case detecting
        case converting
        case importing
        case completed
        case cancelled
    }

    /// 开始导入管线
    func startImport(
        items: [PhotoItem],
        adbPath: String,
        serial: String,
        sessionDir: URL
    ) async {
        isImporting = true
        isCancelled = false
        totalCount = items.count
        completedCount = 0
        successfulCount = 0
        successfulLivePhotoCount = 0
        successfulVideoCount = 0
        successfullyImportedPaths = []
        failedItems = []

        // 请求照片库授权
        let authorized = await importService.requestAuthorization()
        guard authorized else {
            for item in items {
                failedItems.append(ImportErrorRecord(
                    photoName: item.fileName,
                    type: "权限",
                    message: "未获得照片图库访问权限"
                ))
            }
            isImporting = false
            return
        }

        // 逐张处理照片
        for (index, item) in items.enumerated() {
            guard !isCancelled else { break }

            let progress = Double(index) / Double(totalCount)
            updateProgress(progress, itemName: item.fileName, phase: .transferring)

            do {
                // Step 1: 获取本地文件（优先用缩略图阶段缓存的文件）
                let localURL: URL
                if let cached = item.localCacheURL,
                   FileManager.default.fileExists(atPath: cached.path) {
                    localURL = cached
                } else {
                    updateProgress(progress, itemName: item.fileName, phase: .transferring)
                    localURL = try await transferService.transferPhoto(
                        phonePath: item.phonePath,
                        to: sessionDir,
                        adbPath: adbPath,
                        serial: serial
                    )
                }

                if item.mediaKind.isVideo {
                    updateProgress(progress, itemName: item.fileName, phase: .importing)
                    try await importService.importVideo(fileURL: localURL)
                    successfulCount += 1
                    successfulVideoCount += 1
                    successfullyImportedPaths.insert(item.phonePath)
                    completedCount = index + 1
                    continue
                }

                // Step 2: 检测是否为 Live Photo
                updateProgress(progress, itemName: item.fileName, phase: .detecting)
                let classification = try detector.classify(fileAt: localURL)

                switch classification {
                case .regularPhoto:
                    updateProgress(progress, itemName: item.fileName, phase: .importing)
                    try await importService.importPhoto(fileURL: localURL)
                    successfulCount += 1
                    successfullyImportedPaths.insert(item.phonePath)

                case .oppoLivePhoto:
                    updateProgress(progress, itemName: item.fileName, phase: .converting)
                    let convertDir = sessionDir
                        .appendingPathComponent("converted")
                        .appendingPathComponent(SafePath.safeComponent(item.fileName))

                    do {
                        let pair = try await converter.convert(sourceURL: localURL, outputDirectory: convertDir)
                        updateProgress(progress, itemName: item.fileName, phase: .importing)
                        try await importService.importLivePhoto(
                            stillImageURL: pair.stillImageURL,
                            videoURL: pair.videoURL
                        )
                        // Preserve user data: only remove the old static asset after the
                        // replacement Live Photo is durably present in Photos.
                        if let staticID = item.staticDuplicateInPhotosID {
                            updateProgress(progress, itemName: item.fileName, phase: .preparing)
                            do {
                                try await importService.deletePhoto(photosAppID: staticID)
                                print("🔄 [升级] Live Photo 导入成功后已删除静态版: \(item.fileName)")
                            } catch {
                                // A duplicate is safer than losing the original asset.
                                print("⚠️ [升级] 静态版删除失败，已保留两份: \(error.localizedDescription)")
                            }
                        }
                        successfulCount += 1
                        successfulLivePhotoCount += 1
                        successfullyImportedPaths.insert(item.phonePath)
                    } catch let ce as ConverterError {
                        // Live Photo 转换失败 → 回退为普通照片导入
                        print("⚠️ 转换失败(\(ce.localizedDescription))，作为普通照片导入: \(item.fileName)")
                        try await importService.importPhoto(fileURL: localURL)
                        successfulCount += 1
                        successfullyImportedPaths.insert(item.phonePath)
                    }
                }

            } catch {
                failedItems.append(ImportErrorRecord(
                    photoName: item.fileName,
                    type: "导入",
                    message: error.localizedDescription
                ))
            }

            completedCount = index + 1
        }

        updateProgress(1.0, itemName: "", phase: isCancelled ? .cancelled : .completed)
        print("📊 [导入] 完成: 成功 \(successfulCount) 项 (Live \(successfulLivePhotoCount), 视频 \(successfulVideoCount)), 失败 \(failedItems.count) 项")
        for err in failedItems {
            print("   ❌ \(err.photoName): \(err.message)")
        }
        isImporting = false
    }

    /// 重试失败的导入
    func retryFailed(adbPath: String, serial: String, sessionDir: URL) async {
        // 清除失败记录，用户可以重新开始
        failedItems = []
        isCancelled = false
        // 注意：完整重试需要关联原始 PhotoItem，此处提供基本实现
    }

    /// 取消导入
    func cancelImport() {
        isCancelled = true
        phaseText = "正在取消…"
    }

    /// 更新进度
    private func updateProgress(_ progress: Double, itemName: String, phase: Phase) {
        overallProgress = progress
        currentItemName = itemName

        switch phase {
        case .preparing:
            phaseText = "准备中..."
        case .transferring:
            phaseText = "正在传输..."
        case .detecting:
            phaseText = "正在检测..."
        case .converting:
            phaseText = "正在转换实况照片..."
        case .importing:
            phaseText = "正在导入相册..."
        case .completed:
            phaseText = "导入完成"
        case .cancelled:
            phaseText = "已取消"
        }
    }
}
