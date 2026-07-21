import Foundation
import Observation

/// 用户导入偏好设置
@Observable
final class ImportPreferences {
    /// 导入最近几天的照片，默认 7 天
    var daysToImport: Int = 7

    /// 自定义 ADB 路径（为空则自动查找）
    var adbCustomPath: String = ""

    /// 是否保留临时文件（调试用）
    var keepTempFiles: Bool = false

    /// 扫描的相机目录列表
    var selectedCameraDirectories: [String] = [
        "/sdcard/DCIM/Camera",
        "/sdcard/Pictures/Screenshots",
        "/sdcard/DCIM/Screenshots",
        "/sdcard/Pictures",
    ]

    /// 是否跳过独立视频文件（非实况照片的 .mp4 文件）
    var skipVideos: Bool = true

    /// 是否仅选择实况照片
    var selectOnlyLivePhotos: Bool = false

    /// 每个目录的最大扫描文件数（0 = 无限制）
    var maxFilesPerDirectory: Int = 0
}
