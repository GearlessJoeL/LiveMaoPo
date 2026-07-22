import Foundation
import Observation
import Photos
#if canImport(SafetyCore)
import SafetyCore
#endif

// MARK: - 照片列表 ViewModel

@MainActor
@Observable
final class PhotoListViewModel {
    var photos: [PhotoItem] = []
    var isScanning: Bool = false
    var scanProgress: (found: Int, total: Int)?
    var scanStatusText: String = ""
    var scanDetailText: String = ""
    var errorMessage: String?

    /// 缩略图加载进度
    var thumbLoadingDone: Int = 0
    var thumbLoadingTotal: Int = 0
    var isThumbLoading: Bool = false

    /// 文件缓存目录（一次下载，缩略图+导入复用）
    var fileCacheDir: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("com.livephoto.oppo-importer")
        .appendingPathComponent("filecache")

    /// 待导入照片（未导入 + 未排除）— 主列表显示
    var pendingPhotos: [PhotoItem] {
        photos.filter { !$0.isAlreadyImported && !$0.isExcluded }
    }

    /// 已管理照片（已导入 或 已排除）— 管理面板显示
    var managedPhotos: [PhotoItem] {
        photos.filter { $0.isAlreadyImported || $0.isExcluded }
    }

    /// 仅已导入
    var importedPhotos: [PhotoItem] {
        photos.filter(\.isAlreadyImported)
    }

    /// 仅已排除
    var excludedPhotosList: [PhotoItem] {
        photos.filter(\.isExcluded)
    }

    /// 已导入照片数量
    var alreadyImportedCount: Int { importedPhotos.count }

    /// 待导入照片数量（未导入 + 未排除）
    var newPhotoCount: Int { pendingPhotos.count }

    /// 已排除数量
    var excludedCount: Int { excludedPhotosList.count }

    /// 可升级为 Live Photo 的静态图数量
    var staticDuplicateCount: Int {
        photos.filter { $0.staticDuplicateInPhotosID != nil }.count
    }

    private let importService = PhotosLibraryImportService()

    /// 选中的照片数量
    var selectedCount: Int {
        photos.filter(\.isSelected).count
    }

    /// Live Photo 数量
    var livePhotoCount: Int {
        photos.filter(\.isLivePhoto).count
    }

    /// 独立视频数量
    var videoCount: Int {
        photos.filter { $0.mediaKind.isVideo }.count
    }

    /// 选中的 Live Photo 数量
    var selectedLivePhotoCount: Int {
        photos.filter { $0.isSelected && $0.isLivePhoto }.count
    }

    /// 总文件大小（仅选中）
    var totalSize: Int64 {
        photos.filter(\.isSelected).reduce(0) { $0 + $1.fileSize }
    }

    /// 格式化总大小
    var formattedTotalSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: totalSize)
    }

    /// 扫描照片并对比相册去重
    func scanPhotos(
        dateRange: MediaDateRange,
        directories: [String],
        service: PTPMediaService,
        includeVideos: Bool = true
    ) async {
        isScanning = true
        errorMessage = nil
        photos = []
        scanStatusText = "正在扫描手机..."
        scanDetailText = "正在向手机请求媒体目录"

        do {
            // 1. 扫描手机
            let items = try await service.scanMedia(
                sinceDate: dateRange.cutoffDate,
                directories: directories,
                includeVideos: includeVideos
            ) { found, isComplete, elapsed in
                let presentation = ScanProgressPresentation.catalog(
                    discoveredCount: found,
                    elapsedSeconds: elapsed,
                    rangeTitle: dateRange.displayTitle,
                    isComplete: isComplete
                )
                self.scanProgress = (found: found, total: found)
                self.scanStatusText = presentation.primary
                self.scanDetailText = presentation.secondary
            }
            guard !items.isEmpty else {
                await MainActor.run {
                    self.isScanning = false
                    self.scanStatusText = "未找到媒体文件"
                    self.scanDetailText = "已完成目录读取和日期筛选"
                }
                return
            }

            // 2. 加载已排除的集合
            let excludedPaths = ExcludedPhotoStore.all()

            // 3. Pass 1: 多因素投票去重
            await MainActor.run {
                self.scanStatusText = "正在对比相册..."
                self.scanDetailText = "已筛选出 \(items.count) 项，正在检查重复内容"
                self.scanProgress = (found: items.count, total: items.count)
            }

            let sinceDate = dateRange.cutoffDate.map {
                Calendar.current.date(byAdding: .day, value: -1, to: $0) ?? $0
            } ?? Date(timeIntervalSince1970: 0)

            let existingPhotos = await importService.fetchExistingPhotos(sinceDate: sinceDate)
            var photoInfoByName: [String: [ExistingPhotoInfo]] = [:]
            for info in existingPhotos {
                photoInfoByName[info.fileName.lowercased(), default: []].append(info)
            }

            var markedItems = items
            var md5Candidates: [(info: ExistingPhotoInfo, phonePath: String)] = []
            // Pass 2 候选：文件名+日期匹配但大小不匹配 → 等缩略图下载后通过 PHAsset 判断
            var pass2Candidates: [(index: Int, info: ExistingPhotoInfo)] = []

            for i in markedItems.indices {
                if excludedPaths.contains(markedItems[i].phonePath) {
                    markedItems[i].isExcluded = true
                    markedItems[i].isSelected = false
                    continue
                }

                guard let sameNameItems = photoInfoByName[markedItems[i].fileName.lowercased()],
                      let existingInfo = sameNameItems.max(by: { lhs, rhs in
                          let left = lhs.match(
                              phoneFileName: markedItems[i].fileName,
                              phoneFileSize: markedItems[i].fileSize,
                              phoneDate: markedItems[i].modificationDate
                          ).confidence
                          let right = rhs.match(
                              phoneFileName: markedItems[i].fileName,
                              phoneFileSize: markedItems[i].fileSize,
                              phoneDate: markedItems[i].modificationDate
                          ).confidence
                          return left < right
                      }) else {
                    continue
                }

                let result = existingInfo.match(
                    phoneFileName: markedItems[i].fileName,
                    phoneFileSize: markedItems[i].fileSize,
                    phoneDate: markedItems[i].modificationDate
                )

                switch result.confidence {
                case 3:
                    markedItems[i].isAlreadyImported = true
                    markedItems[i].isSelected = false
                case 2 where result.nameVote && result.dateVote:
                    if markedItems[i].mediaKind.isVideo {
                        // 视频没有 Live Photo 升级语义，歧义匹配直接用 MD5 确认。
                        md5Candidates.append((info: existingInfo, phonePath: markedItems[i].phonePath))
                    } else {
                        // 文件名+日期匹配，大小不匹配 → 可能是 Live Photo，等 Pass 2
                        markedItems[i].possibleLiveDuplicate = true
                        markedItems[i].matchedPhotosAppID = existingInfo.photosAppID
                        pass2Candidates.append((index: i, info: existingInfo))
                    }
                case 2:
                    md5Candidates.append((info: existingInfo, phonePath: markedItems[i].phonePath))
                default:
                    break
                }
            }

            // 4. MD5 校验（仅对非 name+date 的 2 票候选）
            if !md5Candidates.isEmpty {
                await MainActor.run {
                    self.scanStatusText = "正在校验重复 (\(md5Candidates.count) 项)..."
                }

                let candidatePaths = Set(md5Candidates.map { $0.phonePath })
                let candidateItems = markedItems.filter { candidatePaths.contains($0.phonePath) }
                let phoneHashDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("com.livephoto.oppo-importer")
                    .appendingPathComponent("phone-md5-\(UUID().uuidString.prefix(8))")
                try? FileManager.default.createDirectory(
                    at: phoneHashDir, withIntermediateDirectories: true
                )
                let phoneMD5s = await service.computeMD5s(
                    items: candidateItems, tempDir: phoneHashDir
                )
                try? FileManager.default.removeItem(at: phoneHashDir)

                let md5TempDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("com.livephoto.oppo-importer")
                    .appendingPathComponent("md5verify-\(UUID().uuidString.prefix(8))")
                try? FileManager.default.createDirectory(at: md5TempDir, withIntermediateDirectories: true)

                let md5Confirmed = await importService.verifyDuplicatesViaMD5(
                    phoneMD5s: phoneMD5s,
                    candidates: md5Candidates,
                    tempDir: md5TempDir
                )

                for i in markedItems.indices {
                    if md5Confirmed.contains(markedItems[i].phonePath) {
                        markedItems[i].isAlreadyImported = true
                        markedItems[i].isSelected = false
                    }
                }
            }

            let importedCount = markedItems.filter(\.isAlreadyImported).count

            await MainActor.run {
                self.photos = markedItems
                self.isScanning = false
                self.scanProgress = (found: markedItems.count, total: markedItems.count)
                self.scanStatusText = "共 \(markedItems.count) 项 (新增 \(self.newPhotoCount) 项, 已导入 \(importedCount) 项)"
                self.scanDetailText = "目录读取、日期筛选和相册对比已完成"
            }

            // 5. 下载完整文件 + 生成缩略图 + Live Photo 检测
            try? FileManager.default.createDirectory(at: fileCacheDir, withIntermediateDirectories: true)
            await loadPreviews(service: service)

            // 6. Pass 2: 对 Live Photo 候选做 PHAsset 二次确认
            if !pass2Candidates.isEmpty {
                await MainActor.run {
                    self.scanStatusText = "正在确认实况照片状态..."
                }

                for (idx, _) in pass2Candidates {
                    guard idx < photos.count,
                          let appID = photos[idx].matchedPhotosAppID,
                          photos[idx].isLivePhoto else { continue }

                    let isLiveInPhotos = importService.checkAssetIsLivePhoto(photosAppID: appID)

                    if isLiveInPhotos {
                        // Photos.app 中也是 Live Photo → 确认已导入
                        photos[idx].isAlreadyImported = true
                        photos[idx].isSelected = false
                        photos[idx].possibleLiveDuplicate = false
                    } else {
                        // Photos.app 中是静态图 → 保持未导入，标记可替换升级
                        photos[idx].isAlreadyImported = false
                        photos[idx].staticDuplicateInPhotosID = appID
                        photos[idx].possibleLiveDuplicate = false
                    }
                }

                let finalImported = photos.filter(\.isAlreadyImported).count
                self.scanStatusText = "共 \(photos.count) 项 (新增 \(self.newPhotoCount) 项, 已导入 \(finalImported) 项)"
            }
        } catch {
            await MainActor.run {
                self.errorMessage = error.localizedDescription
                self.isScanning = false
                self.scanDetailText = "扫描已中断"
            }
        }
    }

    /// 全选（仅新照片）
    func toggleSelectAll() {
        let candidates = photos.indices.filter { !photos[$0].isAlreadyImported && !photos[$0].isExcluded }
        let allSelected = candidates.allSatisfy { photos[$0].isSelected }
        for i in candidates {
            photos[i].isSelected = !allSelected
        }
    }

    /// 仅选 Live Photos
    func selectOnlyLivePhotos() {
        for i in photos.indices where !photos[i].isAlreadyImported && !photos[i].isExcluded {
            photos[i].isSelected = photos[i].isLivePhoto
        }
    }

    /// 取消全选
    func deselectAll() {
        for i in photos.indices {
            photos[i].isSelected = false
        }
    }

    /// 获取选中的照片列表
    var selectedPhotos: [PhotoItem] {
        photos.filter { $0.isSelected && !$0.isExcluded }
    }

    // MARK: - 排除 / 恢复

    /// 右键菜单：标记为永不导入
    func excludePhoto(at index: Int) {
        guard index < photos.count else { return }
        photos[index].isExcluded = true
        photos[index].isSelected = false
        ExcludedPhotoStore.add(photos[index].phonePath)
    }

    /// 恢复已排除的照片
    func restorePhoto(at index: Int) {
        guard index < photos.count else { return }
        photos[index].isExcluded = false
        ExcludedPhotoStore.remove(photos[index].phonePath)
    }

    // MARK: - 文件下载 + 缩略图生成（逐张流式更新 UI）

    /// 为待导入照片下载文件并生成缩略图（已导入和已排除的跳过，节省时间）
    private func loadPreviews(service: PTPMediaService) async {
        // 只下载待导入照片的缩略图
        let pendingIndices = photos.indices.filter {
            !photos[$0].isAlreadyImported && !photos[$0].isExcluded
        }
        let total = pendingIndices.count
        guard total > 0 else { return }

        isThumbLoading = true
        thumbLoadingTotal = total
        thumbLoadingDone = 0

        let cacheDir = fileCacheDir
        var failedCount = 0
        var firstFailure: String?

        // Keep only four requests in flight. This pipelines ImageCaptureCore's
        // serialized USB queue without flooding it with the entire photo library.
        for batchStart in stride(from: 0, to: total, by: 4) {
            guard !Task.isCancelled else { break }
            let batchEnd = min(batchStart + 4, total)
            let batch = Array(pendingIndices[batchStart..<batchEnd])
            let tasks = batch.compactMap { idx -> Task<(Int, MediaPreviewResult), Never>? in
                guard idx < photos.count else { return nil }
                let item = photos[idx]
                return Task { @MainActor in
                    (idx, await service.preview(item: item, cacheDir: cacheDir))
                }
            }
            for task in tasks {
                let (idx, result) = await task.value
                guard idx < photos.count else { continue }
                photos[idx].thumbnailData = result.imageData
                photos[idx].isLivePhoto = result.isLivePhoto
                photos[idx].localCacheURL = result.cachedFileURL
                if let message = result.errorMessage {
                    failedCount += 1
                    firstFailure = firstFailure ?? message
                    photos[idx].detectionStatus = .failed(message)
                } else {
                    photos[idx].detectionStatus = .detected
                }
                thumbLoadingDone += 1
            }
        }

        isThumbLoading = false
        if failedCount > 0 {
            let detail = firstFailure ?? "未知错误"
            errorMessage = "\(failedCount) 个媒体文件预览加载失败：\(detail)。请保持手机解锁并维持“照片传输 (PTP)”连接。"
        }
    }

    /// 批量排除选中照片
    func excludeSelected() {
        let selectedIndices = photos.indices.filter { photos[$0].isSelected }
        for i in selectedIndices {
            excludePhoto(at: i)
        }
    }

    // MARK: - 通过 phonePath 操作（供过滤后的视图使用）

    /// 通过 phonePath 查找索引
    private func indexFor(phonePath: String) -> Int? {
        photos.firstIndex(where: { $0.phonePath == phonePath })
    }

    /// 切换选中状态
    func toggleSelection(for phonePath: String) {
        guard let idx = indexFor(phonePath: phonePath),
              !photos[idx].isExcluded,
              !photos[idx].isAlreadyImported else { return }
        photos[idx].isSelected.toggle()
    }

    func selectionState(for phonePath: String) -> Bool {
        indexFor(phonePath: phonePath).map { photos[$0].isSelected } ?? false
    }

    func setSelection(_ isSelected: Bool, for phonePath: String) {
        guard let idx = indexFor(phonePath: phonePath),
              !photos[idx].isExcluded,
              !photos[idx].isAlreadyImported else { return }
        photos[idx].isSelected = isSelected
    }

    /// 排除照片
    func excludePhoto(phonePath: String) {
        guard let idx = indexFor(phonePath: phonePath) else { return }
        excludePhoto(at: idx)
    }

    /// 恢复已排除照片
    func restorePhoto(phonePath: String) {
        guard let idx = indexFor(phonePath: phonePath) else { return }
        restorePhoto(at: idx)
    }

    /// 将已导入的照片标记为未导入（重新变为可导入状态）
    func markAsNotImported(phonePath: String) {
        guard let idx = indexFor(phonePath: phonePath) else { return }
        photos[idx].isAlreadyImported = false
        photos[idx].isSelected = true
    }

    /// 标记照片为已导入（导入完成后调用）
    func markAsImported(phonePath: String) {
        guard let idx = indexFor(phonePath: phonePath) else { return }
        photos[idx].isAlreadyImported = true
        photos[idx].isSelected = false
        photos[idx].staticDuplicateInPhotosID = nil
        photos[idx].matchedPhotosAppID = nil
    }

    /// 从管理面板恢复所有已排除照片
    func restoreAllExcluded() {
        for i in photos.indices where photos[i].isExcluded {
            restorePhoto(at: i)
        }
    }

    /// 从管理面板将所有已导入照片标记为可导入
    func markAllImportedAsPending() {
        for i in photos.indices where photos[i].isAlreadyImported {
            photos[i].isAlreadyImported = false
            photos[i].isSelected = true
        }
    }
}
