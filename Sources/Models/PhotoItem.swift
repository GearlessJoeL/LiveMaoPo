import Foundation
#if canImport(SafetyCore)
import SafetyCore
#endif

/// 照片元数据模型
struct PhotoItem: Identifiable, Hashable, Sendable {
    /// 手机上的绝对路径，作为唯一 ID
    var id: String { phonePath }

    /// 手机上的完整路径
    let phonePath: String

    /// 文件名
    var fileName: String {
        URL(fileURLWithPath: phonePath).lastPathComponent
    }

    /// 文件大小（字节）
    let fileSize: Int64

    /// 修改日期
    let modificationDate: Date

    /// 文件的媒体类型。视频不走图片 EXIF/Live Photo 检测流程。
    var mediaKind: MediaFileKind = .image

    /// Android MediaStore 提供的小尺寸视频首帧引用。
    var videoThumbnailURI: String?
    var videoThumbnailPath: String?

    /// 是否为 OPPO 实况照片（检测后设置）
    var isLivePhoto: Bool = false

    /// 缩略图数据（优先使用 JPEG EXIF 内嵌预览）
    var thumbnailData: Data?

    /// 是否已经存在于 Mac 相册中
    var isAlreadyImported: Bool = false

    /// 用户是否选中导入（已导入的默认不选）
    var isSelected: Bool = true

    /// 用户标记为"永不导入"
    var isExcluded: Bool = false

    /// Pass 1 标记：疑似 Live Photo 重复（文件名+日期匹配，大小不匹配）
    var possibleLiveDuplicate: Bool = false

    /// 匹配到的 Photos.app 中已有照片的 ID（Pass 2 用）
    var matchedPhotosAppID: String?

    /// 相册中存在同名静态图（非 Live Photo），导入时需替换升级
    var staticDuplicateInPhotosID: String?

    /// 检测状态
    var detectionStatus: DetectionStatus = .pending

    /// 传输到本地的缓存文件路径（缩略图加载时已下载）
    var localCacheURL: URL?

    /// 实况照片转换后的静态图路径
    var convertedStillURL: URL?

    /// 实况照片转换后的视频路径
    var convertedVideoURL: URL?

    /// 导入状态
    var importStatus: ImportItemStatus = .pending

    /// 格式化文件大小
    var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }

    /// 格式化日期
    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = Locale(identifier: "zh-Hans")
        return formatter.string(from: modificationDate)
    }

    /// 缩略图上显示的拍摄时间。昨天和前天使用更易扫读的相对日期。
    var previewTimestamp: String {
        MediaTimestampFormatter.string(for: modificationDate)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(phonePath)
    }

    static func == (lhs: PhotoItem, rhs: PhotoItem) -> Bool {
        lhs.phonePath == rhs.phonePath
    }
}

/// 检测状态
enum DetectionStatus: Sendable {
    case pending
    case detecting
    case detected
    case failed(String)
}

/// 导入项目状态
enum ImportItemStatus: Sendable {
    case pending
    case transferring
    case converting
    case importing
    case completed
    case failed(String)
}
