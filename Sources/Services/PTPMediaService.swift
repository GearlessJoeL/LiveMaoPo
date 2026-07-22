import AppKit
import CryptoKit
import Foundation
@preconcurrency import ImageCaptureCore
import ImageIO
#if canImport(SafetyCore)
import SafetyCore
#endif

struct MediaPreviewResult {
    let imageData: Data?
    let cachedFileURL: URL?
    let isLivePhoto: Bool
    let errorMessage: String?
}

enum PTPMediaError: LocalizedError {
    case disconnected
    case unavailable(String)
    case missingItem
    case invalidDownload

    var errorDescription: String? {
        switch self {
        case .disconnected: return "手机已断开连接"
        case .unavailable(let message): return message
        case .missingItem: return "手机上的媒体文件已移动或删除，请重新扫描"
        case .invalidDownload: return "文件传输完成，但没有得到有效文件"
        }
    }
}

/// ImageCaptureCore does not guarantee that delegate callbacks arrive on the main queue.
/// Its Objective-C device/item objects are not annotated as Sendable, but are retained by
/// the framework for the duration of each callback. Wrap them only long enough to enqueue
/// the actual state mutation on the main actor.
private struct ImageCaptureTransfer<Value>: @unchecked Sendable {
    let value: Value
}

@MainActor
final class PTPDeviceManager: NSObject, ICDeviceBrowserDelegate {
    static let shared = PTPDeviceManager()

    var onDevicesChanged: (([DeviceInfo]) -> Void)?
    private(set) var connectionIssue: String?

    private let browser = ICDeviceBrowser()
    private var services: [String: PTPMediaService] = [:]
    private var pendingCameras: [String: ICCameraDevice] = [:]
    private var preflightTasks: [String: Task<Void, Never>] = [:]
    private var started = false

    override init() {
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceApplicationDidTerminate(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    var devices: [DeviceInfo] {
        services.values.map(\.deviceInfo).sorted { $0.displayName < $1.displayName }
    }

    func start() {
        guard !started else {
            onDevicesChanged?(devices)
            return
        }
        started = true
        browser.delegate = self
        browser.start()
    }

    func stop() {
        guard started else { return }
        preflightTasks.values.forEach { $0.cancel() }
        preflightTasks.removeAll()
        pendingCameras.removeAll()
        browser.stop()
        started = false
    }

    func service(for deviceID: String) -> PTPMediaService? {
        services[deviceID]
    }

    nonisolated func deviceBrowser(
        _ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool
    ) {
        let transferred = ImageCaptureTransfer(value: device)
        Task { @MainActor [weak self, transferred] in
            self?.handleAddedDevice(transferred.value)
        }
    }

    private func handleAddedDevice(_ device: ICDevice) {
        guard let camera = device as? ICCameraDevice else { return }
        let id = Self.identifier(for: camera)
        // PLG110 exposes an ImageCapture camera shell even in MTP mode, but it has
        // no readable storages. Do not present this zero-catalog pseudo-device as ready.
        if camera.usbVendorID == 0x22D9, camera.usbProductID == 0x2764 {
            connectionIssue = "已检测到 PLG110，但手机当前是“文件传输 / Android Auto”模式。请在 USB 通知中改选“照片传输 (PTP)”。"
            print("⚠️ [PTP] PLG110 当前为 MTP 模式 (0x2764)，等待切换到照片传输")
            onDevicesChanged?(devices)
            return
        }
        guard services[id] == nil, pendingCameras[id] == nil else { return }
        connectionIssue = nil
        pendingCameras[id] = camera
        print("📱 [PTP] 发现设备: \(camera.name ?? "未知") vendor=\(String(format: "0x%04X", camera.usbVendorID)) product=\(String(format: "0x%04X", camera.usbProductID)) id=\(id)，开始 2 秒竞争预检")
        onDevicesChanged?(devices)

        preflightTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.completePreflight(for: id)
        }
    }

    private func completePreflight(for id: String) {
        preflightTasks.removeValue(forKey: id)
        guard let camera = pendingCameras[id] else { return }
        let competitors = runningCompetitorNames()
        guard competitors.isEmpty else {
            connectionIssue = conflictMessage(for: competitors)
            print("⚠️ [PTP] 暂缓打开会话，检测到竞争应用: \(competitors.joined(separator: "、"))")
            onDevicesChanged?(devices)
            return
        }

        pendingCameras.removeValue(forKey: id)
        startService(camera: camera, id: id)
    }

    private func startService(camera: ICCameraDevice, id: String) {
        guard services[id] == nil else { return }
        connectionIssue = nil
        let service = PTPMediaService(camera: camera, identifier: id)
        services[id] = service
        service.onCatalogReady = { [weak self] count in
            guard let self, count == 0 else { return }
            self.connectionIssue = "手机媒体目录读取失败。请关闭“预览”或“图像捕捉”等正在访问手机的 App，然后重新连接并选择照片传输 (PTP)。"
            self.services.removeValue(forKey: id)?.markDisconnected()
            self.onDevicesChanged?(self.devices)
        }
        print("✅ [PTP] 竞争预检通过，打开设备会话: \(camera.name ?? "未知")")
        service.beginPreparing()
        onDevicesChanged?(devices)
    }

    @objc private func workspaceApplicationDidTerminate(_ notification: Notification) {
        guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication,
              let bundleIdentifier = application.bundleIdentifier,
              !PTPApplicationConflict.displayNames(
                forRunningBundleIdentifiers: [bundleIdentifier]
              ).isEmpty else { return }

        let competitors = runningCompetitorNames()
        guard competitors.isEmpty else {
            connectionIssue = conflictMessage(for: competitors)
            onDevicesChanged?(devices)
            return
        }

        let readyPending = pendingCameras.filter { preflightTasks[$0.key] == nil }
        guard !readyPending.isEmpty else { return }
        print("▶️ [PTP] 竞争应用均已退出，自动继续连接")
        for (id, camera) in readyPending {
            pendingCameras.removeValue(forKey: id)
            startService(camera: camera, id: id)
        }
    }

    private func runningCompetitorNames() -> [String] {
        PTPApplicationConflict.displayNames(
            forRunningBundleIdentifiers: NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        )
    }

    private func conflictMessage(for names: [String]) -> String {
        "检测到“\(names.joined(separator: "、"))”正在运行。为避免手机 PTP 连接中断，请安全退出这些 App；退出后将自动继续连接。"
    }

    nonisolated func deviceBrowser(
        _ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool
    ) {
        let transferred = ImageCaptureTransfer(value: device)
        Task { @MainActor [weak self, transferred] in
            self?.handleRemovedDevice(transferred.value)
        }
    }

    private func handleRemovedDevice(_ device: ICDevice) {
        let id = Self.identifier(for: device)
        preflightTasks.removeValue(forKey: id)?.cancel()
        pendingCameras.removeValue(forKey: id)
        services.removeValue(forKey: id)?.markDisconnected()
        if services.isEmpty, pendingCameras.isEmpty { connectionIssue = nil }
        onDevicesChanged?(devices)
    }

    nonisolated func deviceBrowserDidEnumerateLocalDevices(_ browser: ICDeviceBrowser) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.onDevicesChanged?(self.devices)
        }
    }

    private static func identifier(for device: ICDevice) -> String {
        device.serialNumberString ?? device.uuidString ?? device.name ?? UUID().uuidString
    }
}

@MainActor
final class PTPMediaService: NSObject, ICCameraDeviceDelegate {
    let deviceInfo: DeviceInfo
    var onCatalogProgress: ((Int, Bool, TimeInterval) -> Void)?
    var onCatalogReady: ((Int) -> Void)?

    private let camera: ICCameraDevice
    private var filesByPath: [String: ICCameraFile] = [:]
    private var pathByObject: [ObjectIdentifier: String] = [:]
    private var readyWaiters: [CheckedContinuation<Void, Error>] = []
    private var openRequested = false
    private var catalogReady = false
    private var disconnected = false
    private var sessionError: Error?
    private var preparationStartedAt: Date?
    private var previewCount = 0
    private var catalogActivity: NSObjectProtocol?
    private var catalogProgressTask: Task<Void, Never>?

    init(camera: ICCameraDevice, identifier: String) {
        self.camera = camera
        let model = camera.name ?? camera.productKind
        let isOPPOUSBVendor = camera.usbVendorID == 0x22D9
        let inferredName = AndroidDeviceIdentity.displayName(model: model, marketName: nil)
        self.deviceInfo = DeviceInfo(
            serial: identifier,
            model: model,
            manufacturer: isOPPOUSBVendor ? "OPPO" : nil,
            brand: isOPPOUSBVendor ? "OPPO" : nil,
            marketName: inferredName == model ? nil : inferredName,
            status: .connected
        )
        super.init()
    }

    func beginPreparing() {
        guard !openRequested, !disconnected else { return }
        openRequested = true
        preparationStartedAt = Date()
        catalogActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "正在读取手机媒体目录"
        )
        camera.delegate = self
        camera.requestOpenSession()
        startCatalogProgressHeartbeat()
    }

    func markDisconnected() {
        disconnected = true
        endCatalogActivity()
        let waiters = readyWaiters
        readyWaiters.removeAll()
        waiters.forEach { $0.resume(throwing: PTPMediaError.disconnected) }
    }

    func scanMedia(
        sinceDate: Date?,
        directories: [String],
        includeVideos: Bool,
        progress: @escaping @MainActor (Int, Bool, TimeInterval) -> Void
    ) async throws -> [PhotoItem] {
        onCatalogProgress = progress
        emitCatalogProgress()
        try await waitUntilReady()
        guard !filesByPath.isEmpty else {
            throw PTPMediaError.unavailable(
                "手机媒体目录读取失败。请关闭“预览”或“图像捕捉”等正在访问手机的 App，重新连接后再试。"
            )
        }

        let cutoff = sinceDate ?? .distantPast
        let result = filesByPath.compactMap { path, file -> PhotoItem? in
            guard !PTPRemotePath.isDiscardedOrHidden(path),
                  directories.contains(where: {
                PTPRemotePath.matches(itemPath: path, configuredDirectory: $0)
            }), let kind = MediaFileKind(fileName: file.name ?? path),
               includeVideos || !kind.isVideo else { return nil }
            let date = file.creationDate ?? file.modificationDate ?? .distantPast
            guard date >= cutoff else { return nil }
            return PhotoItem(
                phonePath: path,
                fileSize: Int64(file.fileSize),
                modificationDate: date,
                mediaKind: kind
            )
        }.sorted { $0.modificationDate > $1.modificationDate }
        print("🔎 [PTP] 筛选完成: 目录 \(directories.count) 个，命中 \(result.count) 项")
        return result
    }

    func preview(item: PhotoItem, cacheDir: URL) async -> MediaPreviewResult {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "正在读取手机媒体预览"
        )
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let startedAt = Date()
        defer {
            previewCount += 1
            if previewCount <= 5 {
                print("🖼️ [PTP] 预览 \(item.fileName): \(String(format: "%.3f", Date().timeIntervalSince(startedAt)))s")
            }
        }
        guard let file = filesByPath[item.phonePath] else {
            return MediaPreviewResult(imageData: nil, cachedFileURL: nil, isLivePhoto: false,
                                      errorMessage: PTPMediaError.missingItem.localizedDescription)
        }
        let namespace = "\(deviceInfo.serial)|\(item.fileSize)|\(Int64(item.modificationDate.timeIntervalSince1970))"
        let cacheName = SafePath.cacheFileName(for: item.phonePath, namespace: namespace)
        let previewURL = cacheDir.appendingPathComponent(cacheName + ".preview.jpg")
        let originalDir = cacheDir.appendingPathComponent("originals").appendingPathComponent(cacheName)
        let originalURL = originalDir.appendingPathComponent(SafePath.safeComponent(item.fileName))
        let cachedOriginalURL = isValidCachedOriginal(originalURL, expectedSize: item.fileSize)
            ? originalURL
            : nil
        if let cached = try? Data(contentsOf: previewURL) {
            if item.mediaKind.isVideo {
                return MediaPreviewResult(imageData: cached, cachedFileURL: nil,
                                          isLivePhoto: false, errorMessage: nil)
            }
            let header = try? await read(
                file, offset: 0, length: min(Int64(file.fileSize), 262_144)
            )
            return imagePreview(
                thumbnail: cached, header: header ?? Data(), cachedFileURL: cachedOriginalURL
            )
        }

        if let native = try? await requestThumbnail(file),
           let normalized = ImageThumbnailJPEG.make(from: native) {
            try? normalized.write(to: previewURL, options: .atomic)
            if item.mediaKind.isVideo {
                return MediaPreviewResult(imageData: normalized, cachedFileURL: nil,
                                          isLivePhoto: false, errorMessage: nil)
            }
            let header = try? await read(file, offset: 0, length: min(Int64(file.fileSize), 262_144))
            return imagePreview(
                thumbnail: normalized, header: header ?? Data(), cachedFileURL: cachedOriginalURL
            )
        }

        if item.mediaKind.isVideo {
            return await sparseVideoPreview(file: file, item: item, cacheURL: previewURL,
                                            cacheDir: cacheDir)
        }

        do {
            let header = try await read(file, offset: 0, length: min(Int64(file.fileSize), 512 * 1024))
            if let embedded = JPEGEmbeddedThumbnail.extract(from: header),
               let normalized = ImageThumbnailJPEG.make(from: embedded) {
                try? normalized.write(to: previewURL, options: .atomic)
                return imagePreview(
                    thumbnail: normalized, header: header, cachedFileURL: cachedOriginalURL
                )
            }

            // Android PTP frequently omits thumbnails for PNG screenshots. PNG cannot be
            // decoded from a small header because its image data spans the whole file, so
            // download only this failed-preview item once and retain it for import reuse.
            let localURL: URL
            if let cachedOriginalURL {
                localURL = cachedOriginalURL
            } else {
                print("⬇️ [PTP] \(item.fileName) 无设备/内嵌缩略图，下载原文件生成预览")
                localURL = try await download(item: item, to: originalDir)
            }
            guard let normalized = ImageThumbnailJPEG.make(fromFileURL: localURL) else {
                return MediaPreviewResult(imageData: nil, cachedFileURL: localURL,
                                          isLivePhoto: false,
                                          errorMessage: "图片格式无法生成预览")
            }
            try? normalized.write(to: previewURL, options: .atomic)
            print("✅ [PTP] \(item.fileName) 已通过原文件生成预览")
            return imagePreview(thumbnail: normalized, header: header, cachedFileURL: localURL)
        } catch {
            return MediaPreviewResult(imageData: nil, cachedFileURL: nil, isLivePhoto: false,
                                      errorMessage: error.localizedDescription)
        }
    }

    func download(item: PhotoItem, to directory: URL) async throws -> URL {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "正在从手机传输媒体文件"
        )
        defer { ProcessInfo.processInfo.endActivity(activity) }
        guard let file = filesByPath[item.phonePath] else { throw PTPMediaError.missingItem }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = SafePath.safeComponent(item.fileName)
        let expectedURL = directory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: expectedURL)

        let returnedName: String = try await withCheckedThrowingContinuation { continuation in
            file.requestDownload(options: [
                .downloadsDirectoryURL: directory,
                .saveAsFilename: fileName,
            ]) { name, error in
                if let error { continuation.resume(throwing: error) }
                else if let name { continuation.resume(returning: name) }
                else { continuation.resume(throwing: PTPMediaError.invalidDownload) }
            }
        }
        let result = returnedName.hasPrefix("/")
            ? URL(fileURLWithPath: returnedName)
            : directory.appendingPathComponent(returnedName)
        let finalURL = FileManager.default.fileExists(atPath: result.path) ? result : expectedURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: finalURL.path),
              (attrs[.size] as? NSNumber)?.int64Value ?? 0 > 0 else {
            throw PTPMediaError.invalidDownload
        }
        return finalURL
    }

    func computeMD5s(items: [PhotoItem], tempDir: URL) async -> [String: String] {
        var result: [String: String] = [:]
        for item in items {
            guard !Task.isCancelled,
                  let localURL = try? await download(item: item, to: tempDir),
                  let digest = try? Self.md5(fileURL: localURL) else { continue }
            result[item.phonePath] = digest
            try? FileManager.default.removeItem(at: localURL)
        }
        return result
    }

    private func waitUntilReady() async throws {
        if disconnected { throw PTPMediaError.disconnected }
        if let sessionError { throw sessionError }
        if catalogReady { return }
        beginPreparing()
        try await withCheckedThrowingContinuation { readyWaiters.append($0) }
    }

    private func endCatalogActivity() {
        catalogProgressTask?.cancel()
        catalogProgressTask = nil
        guard let activity = catalogActivity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        catalogActivity = nil
    }

    private func register(items: [ICCameraItem]) {
        for file in items.compactMap({ $0 as? ICCameraFile }) {
            let objectID = ObjectIdentifier(file)
            guard pathByObject[objectID] == nil else { continue }
            guard let name = file.name else { continue }
            var folders: [String] = []
            var folder = file.parentFolder
            while let current = folder {
                if let name = current.name, !name.isEmpty { folders.append(name) }
                folder = current.parentFolder
            }
            let path = PTPRemotePath.joined(folderComponents: folders.reversed(), fileName: name)
            filesByPath[path] = file
            pathByObject[objectID] = path
        }
    }

    private var catalogElapsed: TimeInterval {
        preparationStartedAt.map { Date().timeIntervalSince($0) } ?? 0
    }

    private var visibleCatalogCount: Int {
        max(filesByPath.count, camera.mediaFiles?.count ?? 0)
    }

    private func emitCatalogProgress() {
        onCatalogProgress?(visibleCatalogCount, catalogReady, catalogElapsed)
    }

    private func startCatalogProgressHeartbeat() {
        catalogProgressTask?.cancel()
        catalogProgressTask = Task { @MainActor [weak self] in
            while let self, !self.catalogReady, !self.disconnected {
                self.emitCatalogProgress()
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
        }
    }

    private func requestThumbnail(_ file: ICCameraFile) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            file.requestThumbnailData(options: [
                .imageSourceThumbnailMaxPixelSize: 300,
            ]) { data, error in
                if let error { continuation.resume(throwing: error) }
                else if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: PTPMediaError.unavailable("设备未提供缩略图")) }
            }
        }
    }

    private func read(_ file: ICCameraFile, offset: Int64, length: Int64) async throws -> Data {
        guard length > 0 else { return Data() }
        return try await withCheckedThrowingContinuation { continuation in
            file.requestReadData(atOffset: off_t(offset), length: off_t(length)) { data, error in
                if let error { continuation.resume(throwing: error) }
                else if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: PTPMediaError.unavailable("无法读取手机文件")) }
            }
        }
    }

    private func sparseVideoPreview(
        file: ICCameraFile, item: PhotoItem, cacheURL: URL, cacheDir: URL
    ) async -> MediaPreviewResult {
        do {
            let size = Int64(file.fileSize)
            let leadingLength = min(size, VideoThumbnailService.sparseLeadingByteCount)
            let leading = try await read(file, offset: 0, length: leadingLength)
            let trailingLength = min(max(0, size - leadingLength),
                                     VideoThumbnailService.sparseTrailingByteCount)
            let trailing = try await read(file, offset: max(0, size - trailingLength),
                                          length: trailingLength)
            guard let thumbnail = VideoThumbnailService.makeSparseThumbnail(
                leadingData: leading, trailingData: trailing, fileSize: size, cacheDir: cacheDir
            ) else {
                return MediaPreviewResult(imageData: nil, cachedFileURL: nil, isLivePhoto: false,
                                          errorMessage: "视频首帧解析失败")
            }
            try? thumbnail.write(to: cacheURL, options: .atomic)
            return MediaPreviewResult(imageData: thumbnail, cachedFileURL: nil,
                                      isLivePhoto: false, errorMessage: nil)
        } catch {
            return MediaPreviewResult(imageData: nil, cachedFileURL: nil, isLivePhoto: false,
                                      errorMessage: error.localizedDescription)
        }
    }

    private func imagePreview(
        thumbnail: Data, header: Data, cachedFileURL: URL? = nil
    ) -> MediaPreviewResult {
        let isLive = BinaryDataScanner.containsOPPOMarker(in: header)
            || BinaryDataScanner.containsOPPOXMPNamespace(in: header)
        return MediaPreviewResult(imageData: thumbnail, cachedFileURL: cachedFileURL,
                                  isLivePhoto: isLive, errorMessage: nil)
    }

    private func isValidCachedOriginal(_ url: URL, expectedSize: Int64) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return false }
        return Int64(size) == expectedSize
    }

    private static func md5(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        let transferredError = ImageCaptureTransfer(value: error)
        Task { @MainActor [weak self, transferredError] in
            self?.handleSessionOpened(error: transferredError.value)
        }
    }

    private func handleSessionOpened(error: Error?) {
        if let error {
            sessionError = error
            endCatalogActivity()
            let waiters = readyWaiters
            readyWaiters.removeAll()
            waiters.forEach { $0.resume(throwing: error) }
        } else {
            print("🔌 [PTP] 会话已打开，正在等待完整媒体目录")
        }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        let transferredError = ImageCaptureTransfer(value: error)
        Task { @MainActor [weak self, transferredError] in
            self?.handleSessionClosed(error: transferredError.value)
        }
    }

    private func handleSessionClosed(error: Error?) {
        guard !disconnected else { return }
        let closeError = error ?? PTPMediaError.unavailable("手机媒体会话已关闭，请重新连接 USB")
        sessionError = closeError
        endCatalogActivity()
        let waiters = readyWaiters
        readyWaiters.removeAll()
        waiters.forEach { $0.resume(throwing: closeError) }
    }

    nonisolated func didRemove(_ device: ICDevice) {
        Task { @MainActor [weak self] in self?.markDisconnected() }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        let transferredItems = ImageCaptureTransfer(value: items)
        Task { @MainActor [weak self, transferredItems] in
            self?.register(items: transferredItems.value)
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        let transferredItems = ImageCaptureTransfer(value: items)
        Task { @MainActor [weak self, transferredItems] in
            self?.handleRemovedItems(transferredItems.value)
        }
    }

    private func handleRemovedItems(_ items: [ICCameraItem]) {
        for item in items {
            if let path = pathByObject.removeValue(forKey: ObjectIdentifier(item)) {
                filesByPath.removeValue(forKey: path)
            }
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?,
                                  for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice,
                                  didReceiveMetadata metadata: [AnyHashable: Any]?,
                                  for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice,
                                  didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        let transferredDevice = ImageCaptureTransfer(value: device)
        Task { @MainActor [weak self, transferredDevice] in
            self?.handleCompleteCatalog(device: transferredDevice.value)
        }
    }

    private func handleCompleteCatalog(device: ICCameraDevice) {
        register(items: device.mediaFiles ?? [])
        catalogReady = true
        endCatalogActivity()
        let elapsed = preparationStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        print("✅ [PTP] 媒体目录就绪: \(filesByPath.count) 个文件，耗时 \(String(format: "%.2f", elapsed))s")
        onCatalogReady?(filesByPath.count)
        onCatalogProgress?(filesByPath.count, true, elapsed)
        let waiters = readyWaiters
        readyWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
