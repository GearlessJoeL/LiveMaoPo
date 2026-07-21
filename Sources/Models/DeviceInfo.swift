import Foundation
#if canImport(SafetyCore)
import SafetyCore
#endif

/// ADB 设备信息
struct DeviceInfo: Identifiable, Hashable, Sendable {
    var id: String { serial }

    /// 设备序列号
    let serial: String

    /// 设备型号（如 OPPO Find X7）
    let model: String?

    /// Android 系统属性中的制造商与品牌
    let manufacturer: String?
    let brand: String?

    /// 面向用户的市场名称（如 OPPO Find X9 Pro）
    let marketName: String?

    /// 连接状态
    let status: DeviceStatus

    /// 是否为 OPPO 设备
    var isOPPO: Bool {
        AndroidDeviceIdentity.isOPPOCompatible(
            model: model,
            manufacturer: manufacturer,
            brand: brand,
            marketName: marketName
        )
    }

    /// 设备显示名称
    var displayName: String {
        let name = AndroidDeviceIdentity.displayName(model: model, marketName: marketName)
        let manufacturerIsKnown = AndroidDeviceIdentity.hasKnownManufacturer(
            manufacturer: manufacturer,
            brand: brand
        )
        if isOPPO || !manufacturerIsKnown { return "📱 \(name)" }
        return "📱 \(name) (非OPPO设备)"
    }

    /// 状态文字
    var statusText: String {
        switch status {
        case .connected:
            return "已连接"
        case .unauthorized:
            return "未授权 — 请在手机上确认 USB 调试授权"
        case .offline:
            return "离线"
        case .unknown:
            return "未知状态"
        }
    }
}

/// 设备连接状态
enum DeviceStatus: Sendable {
    case connected
    case unauthorized
    case offline
    case unknown
}
