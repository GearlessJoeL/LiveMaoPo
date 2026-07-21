import Foundation
import Observation
import Photos

// MARK: - 照片列表 ViewModel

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

    /// 已导入照片数量
    var alreadyImportedCount: Int {
        photos.filter(\.isAlreadyImported).count
    }

    /// 新增照片数量（未导入 + 未排除）
    var newPhotoCount: Int {
        photos.filter { !$0.isAlreadyImported && !$0.isExcluded }.count
    }

    /// 已排除数量
    var excludedCount: Int {
        photos.filter(\.isExcluded).count
    }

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

            // 2. 加载已导入和已排除的集合
            let excludedPaths = ExcludedPhotoStore.all()

            // 3. 对比相册去重
            await MainActor.run {
                self.scanStatusText = "正在对比相册..."
                self.scanProgress = (found: items.count, total: items.count)
            }

            let sinceDate = Calendar.current.date(
                byAdding: .day, value: -(days + 1), to: Date()
            ) ?? Date().addingTimeInterval(-Double(days + 1) * 86400)

            let existingKeys = await importService.fetchExistingPhotos(sinceDate: sinceDate)

            // 4. 标记已导入、已排除的照片
            var markedItems = items
            let excludedCount = excludedPaths.count
            for i in markedItems.indices {
                // 已排除
                if excludedPaths.contains(markedItems[i].phonePath) {
                    markedItems[i].isExcluded = true
                    markedItems[i].isSelected = false
                    continue
                }
                let key = ExistingPhotoKey(
                    fileName: markedItems[i].fileName,
                    fileSize: markedItems[i].fileSize
                )
                if existingKeys.contains(key) {
                    markedItems[i].isAlreadyImported = true
                    markedItems[i].isSelected = false
                }
            }

            await MainActor.run {
                self.photos = markedItems
                self.isScanning = false
                self.scanProgress = (found: markedItems.count, total: markedItems.count)
                self.scanStatusText = "共 \(markedItems.count) 张 (新增 \(self.newPhotoCount) 张)"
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
}
