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

@MainActor
final class PTPDeviceManager: NSObject, @preconcurrency ICDeviceBrowserDelegate {
    static let shared = PTPDeviceManager()

    var onDevicesChanged: (([DeviceInfo]) -> Void)?
    private(set) var connectionIssue: String?

    private let browser = ICDeviceBrowser()
    private var services: [String: PTPMediaService] = [:]
    private var started = false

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
        browser.stop()
        started = false
    }

    func service(for deviceID: String) -> PTPMediaService? {
        services[deviceID]
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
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
        print("📱 [PTP] 发现设备: \(camera.name ?? "未知") vendor=\(String(format: "0x%04X", camera.usbVendorID)) product=\(String(format: "0x%04X", camera.usbProductID)) id=\(id)")
        service.beginPreparing()
        onDevicesChanged?(devices)
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        let id = Self.identifier(for: device)
        services.removeValue(forKey: id)?.markDisconnected()
        if services.isEmpty { connectionIssue = nil }
        onDevicesChanged?(devices)
    }

    func deviceBrowserDidEnumerateLocalDevices(_ browser: ICDeviceBrowser) {
        onDevicesChanged?(devices)
    }

    private static func identifier(for device: ICDevice) -> String {
        device.serialNumberString ?? device.uuidString ?? device.name ?? UUID().uuidString
    }
}

@MainActor
final class PTPMediaService: NSObject, @preconcurrency ICCameraDeviceDelegate {
    let deviceInfo: DeviceInfo
    var onCatalogProgress: ((Int, Bool) -> Void)?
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
        progress: @escaping @MainActor (Int, Bool) -> Void
    ) async throws -> [PhotoItem] {
        onCatalogProgress = progress
        progress(filesByPath.count, catalogReady)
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
        if let cached = try? Data(contentsOf: previewURL) {
            if item.mediaKind.isVideo {
                return MediaPreviewResult(imageData: cached, cachedFileURL: nil,
                                          isLivePhoto: false, errorMessage: nil)
            }
            let header = try? await read(
                file, offset: 0, length: min(Int64(file.fileSize), 262_144)
            )
            return imagePreview(thumbnail: cached, header: header ?? Data())
        }

        if let native = try? await requestThumbnail(file),
           let normalized = VideoThumbnailService.makeThumbnailJPEG(from: native) {
            try? normalized.write(to: previewURL, options: .atomic)
            if item.mediaKind.isVideo {
                return MediaPreviewResult(imageData: normalized, cachedFileURL: nil,
                                          isLivePhoto: false, errorMessage: nil)
            }
            let header = try? await read(file, offset: 0, length: min(Int64(file.fileSize), 262_144))
            return imagePreview(thumbnail: normalized, header: header ?? Data())
        }

        if item.mediaKind.isVideo {
            return await sparseVideoPreview(file: file, item: item, cacheURL: previewURL,
                                            cacheDir: cacheDir)
        }

        do {
            let header = try await read(file, offset: 0, length: min(Int64(file.fileSize), 512 * 1024))
            guard let embedded = JPEGEmbeddedThumbnail.extract(from: header),
                  let normalized = VideoThumbnailService.makeThumbnailJPEG(from: embedded) else {
                return MediaPreviewResult(imageData: nil, cachedFileURL: nil, isLivePhoto: false,
                                          errorMessage: "图片没有可用的内嵌预览")
            }
            try? normalized.write(to: previewURL, options: .atomic)
            return imagePreview(thumbnail: normalized, header: header)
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
        guard let activity = catalogActivity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        catalogActivity = nil
    }

    private func register(items: [ICCameraItem]) {
        for file in items.compactMap({ $0 as? ICCameraFile }) {
            guard let name = file.name else { continue }
            var folders: [String] = []
            var folder = file.parentFolder
            while let current = folder {
                if let name = current.name, !name.isEmpty { folders.append(name) }
                folder = current.parentFolder
            }
            let path = PTPRemotePath.joined(folderComponents: folders.reversed(), fileName: name)
            filesByPath[path] = file
            pathByObject[ObjectIdentifier(file)] = path
        }
        onCatalogProgress?(filesByPath.count, catalogReady)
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

    private func imagePreview(thumbnail: Data, header: Data) -> MediaPreviewResult {
        let isLive = BinaryDataScanner.containsOPPOMarker(in: header)
            || BinaryDataScanner.containsOPPOXMPNamespace(in: header)
        return MediaPreviewResult(imageData: thumbnail, cachedFileURL: nil,
                                  isLivePhoto: isLive, errorMessage: nil)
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

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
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

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        guard !disconnected else { return }
        let closeError = error ?? PTPMediaError.unavailable("手机媒体会话已关闭，请重新连接 USB")
        sessionError = closeError
        endCatalogActivity()
        let waiters = readyWaiters
        readyWaiters.removeAll()
        waiters.forEach { $0.resume(throwing: closeError) }
    }

    func didRemove(_ device: ICDevice) { markDisconnected() }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        register(items: items)
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        for item in items {
            if let path = pathByObject.removeValue(forKey: ObjectIdentifier(item)) {
                filesByPath.removeValue(forKey: path)
            }
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?,
                      for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?,
                      for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        register(items: device.mediaFiles ?? [])
        catalogReady = true
        endCatalogActivity()
        let elapsed = preparationStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        print("✅ [PTP] 媒体目录就绪: \(filesByPath.count) 个文件，耗时 \(String(format: "%.2f", elapsed))s")
        onCatalogReady?(filesByPath.count)
        onCatalogProgress?(filesByPath.count, true)
        let waiters = readyWaiters
        readyWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
