import Foundation
import Observation

// MARK: - 设备 ViewModel

@Observable
@MainActor
final class DeviceViewModel {
    var adbPath: String = ""
    var adbStatus: ADBStatus = .locating
    var devices: [DeviceInfo] = []
    var selectedDevice: DeviceInfo?
    var errorMessage: String?
    var customADBPath: String = ""

    private let adbService = ADBService.shared
    private var pollingTask: Task<Void, Never>?

    enum ADBStatus {
        case locating
        case ready
        case error
    }

    /// 是否有 OPPO 设备连接
    var hasOPPODevice: Bool {
        devices.contains { $0.isOPPO && $0.status == .connected }
    }

    /// 是否有任何已连接的设备
    var hasAnyDevice: Bool {
        devices.contains { $0.status == .connected }
    }

    /// 刷新设备列表。后台轮询时不切换为 locating，避免已连接状态周期性闪烁。
    func refreshDevices(showActivity: Bool = true) async {
        if showActivity {
            adbStatus = .locating
        }

        do {
            let requestedPath = customADBPath
            let result = try await Task.detached { [adbService] in
                let path = try adbService.locateADB(customPath: requestedPath)
                try adbService.startServer(adbPath: path)
                return (path, try adbService.listDevices(adbPath: path))
            }.value
            adbPath = result.0
            devices = result.1

            if devices.isEmpty {
                errorMessage = "未检测到已连接的设备"
                adbStatus = .error
            } else {
                errorMessage = nil
                // 自动选择第一个 OPPO 或已连接设备
                selectedDevice = devices.first { $0.isOPPO && $0.status == .connected }
                    ?? devices.first { $0.status == .connected }

                adbStatus = .ready
            }
        } catch let error as ADBError {
            errorMessage = error.localizedDescription
            adbStatus = .error
        } catch {
            errorMessage = error.localizedDescription
            adbStatus = .error
        }
    }

    /// 手动选择设备
    func selectDevice(_ device: DeviceInfo) {
        selectedDevice = device
    }

    /// 状态文本
    var statusText: String {
        switch adbStatus {
        case .locating:
            return "正在查找 ADB..."
        case .ready:
            if let device = selectedDevice {
                return "已连接: \(device.displayName)"
            }
            return "设备就绪"
        case .error:
            return errorMessage ?? "连接错误"
        }
    }

    // MARK: - 自动轮询

    /// 开始自动轮询设备状态
    func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task {
            while !Task.isCancelled {
                // Silent polling keeps the current badge stable while the ADB query
                // runs. Only the resulting connected/disconnected state is visible.
                await refreshDevices(showActivity: false)
                let interval: UInt64 = hasAnyDevice ? 10_000_000_000 : 1_000_000_000
                try? await Task.sleep(nanoseconds: interval)
            }
        }
    }

    /// 停止轮询
    func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }
}
