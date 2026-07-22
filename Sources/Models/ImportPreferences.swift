import Foundation
import Observation

enum DateRangeMode: String, Sendable {
    case recent
    case custom
    case all
}

enum MediaDateRange: Hashable, Sendable {
    case recentDays(Int)
    case since(Date)
    case all

    var cutoffDate: Date? {
        switch self {
        case .recentDays(let days):
            return Calendar.current.date(byAdding: .day, value: -max(1, days), to: Date())
        case .since(let date):
            return Calendar.current.startOfDay(for: date)
        case .all:
            return nil
        }
    }

    var displayTitle: String {
        switch self {
        case .recentDays(let days): return "最近 \(days) 天"
        case .since(let date):
            return "\(date.formatted(.dateTime.year().month().day()))之后"
        case .all: return "全部照片"
        }
    }

    /// A deliberately broad expectation: catalog enumeration is device/system
    /// dependent, while preview time grows with the number of matching items.
    var estimatedScanTime: String? {
        let spanDays: Int
        switch self {
        case .recentDays(let days): spanDays = days
        case .since(let date):
            spanDays = max(1, Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 1)
        case .all:
            return "10–30 分钟"
        }
        switch spanDays {
        case 0...30: return nil
        case 31...90: return "3–8 分钟"
        case 91...365: return "5–15 分钟"
        default: return "10–30 分钟"
        }
    }
}

/// 用户导入偏好设置
@Observable
final class ImportPreferences {
    /// 导入最近几天的照片，默认 7 天
    var daysToImport: Int = 7

    var dateRangeMode: DateRangeMode = .recent

    var customStartDate: Date = Calendar.current.date(
        byAdding: .month, value: -1, to: Date()
    ) ?? Date().addingTimeInterval(-30 * 86_400)

    var selectedDateRange: MediaDateRange {
        switch dateRangeMode {
        case .recent: return .recentDays(daysToImport)
        case .custom: return .since(customStartDate)
        case .all: return .all
        }
    }

    /// 是否保留临时文件（调试用）
    var keepTempFiles: Bool = false

    /// 扫描的相机目录列表。PTP 会忽略 Android 存储根路径并匹配目录后缀。
    var selectedCameraDirectories: [String] = [
        "/sdcard/DCIM/Camera",
        "/sdcard/Pictures/Screenshots",
        "/sdcard/DCIM/Screenshots",
        "/sdcard/Pictures",
    ]

    /// 是否扫描并导入独立视频文件
    var includeVideos: Bool = true

    /// 是否仅选择实况照片
    var selectOnlyLivePhotos: Bool = false

    /// 每个目录的最大扫描文件数（0 = 无限制）
    var maxFilesPerDirectory: Int = 0
}
