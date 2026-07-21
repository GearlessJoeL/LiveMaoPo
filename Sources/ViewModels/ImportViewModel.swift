import Foundation
import Observation
import Photos

// MARK: - 导入 ViewModel

/// 导入错误记录
struct ImportErrorRecord: Identifiable {
    let id = UUID()
    let photoName: String
    let type: String
    let message: String
}

@Observable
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
            await updateProgress(progress, itemName: item.fileName, phase: .transferring)

            do {
                // Step 1: 获取本地文件（优先用缩略图阶段缓存的文件）
                let localURL: URL
                if let cached = item.localCacheURL,
                   FileManager.default.fileExists(atPath: cached.path) {
                    localURL = cached
                } else {
                    await updateProgress(progress, itemName: item.fileName, phase: .transferring)
                    localURL = try await transferService.transferPhoto(
                        phonePath: item.phonePath,
                        to: sessionDir,
                        adbPath: adbPath,
                        serial: serial
                    )
                }

                // Step 2: 检测是否为 Live Photo
                await updateProgress(progress, itemName: item.fileName, phase: .detecting)
                let classification = try detector.classify(fileAt: localURL)

                switch classification {
                case .regularPhoto:
                    await updateProgress(progress, itemName: item.fileName, phase: .importing)
                    try await importService.importPhoto(fileURL: localURL)
                    successfulCount += 1
                    successfullyImportedPaths.insert(item.phonePath)

                case .oppoLivePhoto:
                    // 如果有静态图副本，先删除再导入（静态→Live Photo 升级）
                    if let staticID = item.staticDuplicateInPhotosID {
                        await updateProgress(progress, itemName: item.fileName, phase: .preparing)
                        do {
                            try await importService.deletePhoto(photosAppID: staticID)
                            print("🔄 [升级] 已删除静态版，准备导入 Live Photo: \(item.fileName)")
                        } catch {
                            print("⚠️ [升级] 删除静态版失败，仍继续导入: \(error.localizedDescription)")
                        }
                    }

                    await updateProgress(progress, itemName: item.fileName, phase: .converting)
                    let convertDir = sessionDir
                        .appendingPathComponent("converted")
                        .appendingPathComponent(item.fileName.replacingOccurrences(of: ".jpg", with: ""))

                    do {
                        let pair = try await converter.convert(sourceURL: localURL, outputDirectory: convertDir)
                        await updateProgress(progress, itemName: item.fileName, phase: .importing)
                        try await importService.importLivePhoto(
                            stillImageURL: pair.stillImageURL,
                            videoURL: pair.videoURL
                        )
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

        await updateProgress(1.0, itemName: "", phase: .completed)
        print("📊 [导入] 完成: 成功 \(successfulCount) 张 (Live \(successfulLivePhotoCount)), 失败 \(failedItems.count) 张")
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
        isImporting = false
    }

    /// 更新进度
    @MainActor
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
        }
    }
}
