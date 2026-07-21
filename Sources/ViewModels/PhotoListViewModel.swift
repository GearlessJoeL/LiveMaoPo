import Foundation
import Observation
import Photos

// MARK: - 照片列表 ViewModel

@MainActor
@Observable
final class PhotoListViewModel {
    var photos: [PhotoItem] = []
    var isScanning: Bool = false
    var scanProgress: (found: Int, total: Int)?
    var scanStatusText: String = ""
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

    private let discoveryService = PhotoDiscoveryService()
    private let importService = PhotosLibraryImportService()

    /// 选中的照片数量
    var selectedCount: Int {
        photos.filter(\.isSelected).count
    }

    /// Live Photo 数量
    var livePhotoCount: Int {
        photos.filter(\.isLivePhoto).count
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
    func scanPhotos(days: Int, directories: [String], adbPath: String, serial: String) async {
        isScanning = true
        errorMessage = nil
        photos = []
        scanStatusText = "正在扫描手机..."

        do {
            // 1. 扫描手机
            let items = try await discoveryService.scanPhotos(
                days: days,
                directories: directories,
                adbPath: adbPath,
                serial: serial
            ) { found, _, status in
                Task { @MainActor in
                    self.scanProgress = (found: found, total: found)
                    self.scanStatusText = status
                }
            }

            guard !items.isEmpty else {
                await MainActor.run {
                    self.isScanning = false
                    self.scanStatusText = "未找到照片"
                }
                return
            }

            // 2. 加载已排除的集合
            let excludedPaths = ExcludedPhotoStore.all()

            // 3. 对比相册去重（多维度：文件名 + 大小 + 日期）
            await MainActor.run {
                self.scanStatusText = "正在对比相册..."
                self.scanProgress = (found: items.count, total: items.count)
            }

            let sinceDate = Calendar.current.date(
                byAdding: .day, value: -(days + 1), to: Date()
            ) ?? Date().addingTimeInterval(-Double(days + 1) * 86400)

            let existingPhotos = await importService.fetchExistingPhotos(sinceDate: sinceDate)

            // 建立文件名 → ExistingPhotoInfo 的快速查找表
            var photoInfoByName: [String: ExistingPhotoInfo] = [:]
            for info in existingPhotos {
                photoInfoByName[info.fileName.lowercased()] = info
            }

            // 4. 多因素投票标记
            var markedItems = items
            var md5Candidates: [(info: ExistingPhotoInfo, phonePath: String)] = []

            for i in markedItems.indices {
                if excludedPaths.contains(markedItems[i].phonePath) {
                    markedItems[i].isExcluded = true
                    markedItems[i].isSelected = false
                    continue
                }

                guard let existingInfo = photoInfoByName[markedItems[i].fileName.lowercased()] else {
                    continue  // 相册中无同名文件，不匹配
                }

                let (_, confidence) = existingInfo.match(
                    phoneFileName: markedItems[i].fileName,
                    phoneFileSize: markedItems[i].fileSize,
                    phoneDate: markedItems[i].modificationDate
                )

                switch confidence {
                case 3:
                    // 高置信：直接确认重复
                    markedItems[i].isAlreadyImported = true
                    markedItems[i].isSelected = false
                case 2:
                    // 中置信：加入 MD5 二次校验队列
                    md5Candidates.append((info: existingInfo, phonePath: markedItems[i].phonePath))
                default:
                    break  // ≤1 票，不匹配
                }
            }

            // 5. MD5 二次校验（仅对中置信候选）
            if !md5Candidates.isEmpty {
                await MainActor.run {
                    self.scanStatusText = "正在校验重复 (\(md5Candidates.count) 张)..."
                }

                let candidatePaths = md5Candidates.map { $0.phonePath }
                let phoneMD5s = await discoveryService.computePhoneMD5s(
                    filePaths: candidatePaths, adbPath: adbPath, serial: serial
                )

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
                self.scanStatusText = "共 \(markedItems.count) 张 (新增 \(self.newPhotoCount) 张, 已导入 \(importedCount) 张)"
            }

            // 4. 下载完整文件并生成缩略图（文件缓存复用给导入阶段）
            try? FileManager.default.createDirectory(at: fileCacheDir, withIntermediateDirectories: true)
            await loadFullFilesAndThumbnails(adbPath: adbPath, serial: serial)
        } catch {
            await MainActor.run {
                self.errorMessage = error.localizedDescription
                self.isScanning = false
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

    /// 每张下载完成立刻刷新对应缩略图
    private func loadFullFilesAndThumbnails(adbPath: String, serial: String) async {
        let total = photos.count
        guard total > 0 else { return }

        isThumbLoading = true
        thumbLoadingTotal = total
        thumbLoadingDone = 0

        let cacheDir = fileCacheDir

        // 逐张下载，每完成一张立刻更新 UI，呈现流式加载效果
        for batchStart in stride(from: 0, to: total, by: 1) {
            let batchEnd = min(batchStart + 1, total)

            await withTaskGroup(of: (Int, PhotoDiscoveryService.ThumbnailResult).self) { group in
                for idx in batchStart..<batchEnd {
                    let path = photos[idx].phonePath
                    group.addTask {
                        let r = await PhotoDiscoveryService.downloadAndMakeThumbnail(
                            phonePath: path, cacheDir: cacheDir,
                            adbPath: adbPath, serial: serial
                        )
                        return (idx, r)
                    }
                }
                // 每完成一张立刻在主线程更新 UI
                for await (idx, result) in group {
                    guard idx < self.photos.count else { continue }
                    self.photos[idx].thumbnailData = result.pngData
                    self.photos[idx].isLivePhoto = result.isLivePhoto
                    self.photos[idx].localCacheURL = result.cachedFileURL
                    self.photos[idx].detectionStatus = .detected
                    self.thumbLoadingDone += 1
                }
            }
        }

        isThumbLoading = false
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
