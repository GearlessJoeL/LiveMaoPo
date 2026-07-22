import Foundation
import Observation

@Observable
@MainActor
final class DeviceViewModel {
    enum ConnectionStatus {
        case searching
        case ready
        case error
    }

    var connectionStatus: ConnectionStatus = .searching
    var devices: [DeviceInfo] = []
    var selectedDevice: DeviceInfo?
    var errorMessage: String?

    @ObservationIgnored private let manager = PTPDeviceManager.shared

    var selectedService: PTPMediaService? {
        guard let selectedDevice else { return nil }
        return manager.service(for: selectedDevice.id)
    }

    var hasOPPODevice: Bool {
        devices.contains { $0.isOPPO && $0.status == .connected }
    }

    var hasAnyDevice: Bool {
        devices.contains { $0.status == .connected }
    }

    func startMonitoring() {
        connectionStatus = .searching
        manager.onDevicesChanged = { [weak self] devices in
            self?.apply(devices: devices)
        }
        manager.start()
    }

    func stopMonitoring() {
        manager.onDevicesChanged = nil
    }

    func refreshDevices() {
        connectionStatus = .searching
        apply(devices: manager.devices)
    }

    func selectDevice(_ device: DeviceInfo) {
        selectedDevice = device
    }

    var statusText: String {
        switch connectionStatus {
        case .searching:
            return devices.isEmpty ? "正在查找 USB 照片设备…" : connectedText
        case .ready:
            return connectedText
        case .error:
            return errorMessage ?? "连接错误"
        }
    }

    private var connectedText: String {
        guard let device = selectedDevice else { return "未检测到照片设备" }
        return "已连接: \(device.displayName)"
    }

    private func apply(devices newDevices: [DeviceInfo]) {
        let previousID = selectedDevice?.id
        devices = newDevices
        if let previousID, let preserved = newDevices.first(where: { $0.id == previousID }) {
            selectedDevice = preserved
        } else {
            selectedDevice = newDevices.first { $0.isOPPO && $0.status == .connected }
                ?? newDevices.first { $0.status == .connected }
        }

        if newDevices.isEmpty {
            errorMessage = manager.connectionIssue
            connectionStatus = manager.connectionIssue == nil ? .searching : .error
        } else {
            errorMessage = nil
            connectionStatus = .ready
        }
    }
}
