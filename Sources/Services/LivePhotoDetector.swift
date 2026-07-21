import Foundation

// MARK: - Live Photo 检测器

/// 照片分类结果
enum PhotoClassification {
    case regularPhoto
    case oppoLivePhoto(xmpInfo: OPPOLivePhotoXMPInfo)
}

/// OPPO Live Photo XMP 信息
struct OPPOLivePhotoXMPInfo {
    /// 内嵌视频的字节偏移（从文件开头算起）
    let videoOffset: Int
    /// 视频长度（字节）
    let videoLength: Int
    /// 演示时间戳（微秒）
    let presentationTimestampUs: Int64
    /// OLivePhoto 版本
    let version: String
}

/// Live Photo 检测器：三级检测策略
/// 1. 快速检测: 扫描前 128KB 查找 oplus_8388608 标记
/// 2. XMP 解析: 提取 XMP 数据包验证 GCamera:MotionPhoto=1
/// 3. 二进制扫描: 查找 FFD9 之后的 ftypmp42 标记
final class LivePhotoDetector: @unchecked Sendable {

    /// 快速检测的文件头读取大小 (前 128KB 足够包含 XMP 数据)
    private static let quickScanSize = 128 * 1024

    /// 对本地文件进行分类
    func classify(fileAt url: URL) throws -> PhotoClassification {
        // 读取文件头部进行快速检测
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return .regularPhoto
        }
        defer { try? handle.close() }

        // 1. 快速检测：读取前 128KB
        let headerData = try handle.read(upToCount: Self.quickScanSize) ?? Data()

        let hasOPPOMarker = BinaryDataScanner.containsOPPOMarker(in: headerData)
        let hasOPPOXMP = BinaryDataScanner.containsOPPOXMPNamespace(in: headerData)

        // 如果没有任何 OPPO 标记，直接判定为普通照片
        if !hasOPPOMarker && !hasOPPOXMP {
            return .regularPhoto
        }

        // 2. XMP 解析验证
        if let xmpString = XMPParser.extractXMP(from: headerData),
           XMPParser.isMotionPhoto(in: xmpString) {

            // 使用 Container:Directory MotionPhoto Item:Length（新公式）
            let motionPhotoLength = XMPParser.motionPhotoVideoLength(from: xmpString)
            let presentationTimestamp = XMPParser.presentationTimestampUs(in: xmpString) ?? 0
            let version = XMPParser.oLivePhotoVersion(in: xmpString) ?? "1"

            if let mpLen = motionPhotoLength, mpLen > 1024 {
                // videoOffset = fileSize - MotionPhoto.Item:Length（无需读完整文件）
                let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
                let videoOffset = fileSize > 0 ? Int(fileSize) - mpLen : 0
                let videoLength = mpLen

                return .oppoLivePhoto(xmpInfo: OPPOLivePhotoXMPInfo(
                    videoOffset: videoOffset,
                    videoLength: videoLength,
                    presentationTimestampUs: presentationTimestamp,
                    version: version
                ))
            }
        }

        // 后备：有 OPPO 标记
        if hasOPPOMarker || hasOPPOXMP {
            // 容器信息不完整，仍需标记为可能的 Live Photo（由 Converter 进一步判断）
            return .oppoLivePhoto(xmpInfo: OPPOLivePhotoXMPInfo(
                videoOffset: 0, videoLength: 0,
                presentationTimestampUs: 0, version: "1"
            ))
        }

        return .regularPhoto
    }

    /// 快速批量检测（仅使用文件头部，不读取完整文件）
    /// 返回可能是 Live Photo 的文件列表
    func quickBatchDetect(fileURLs: [URL]) async -> Set<URL> {
        var livePhotoURLs = Set<URL>()

        for url in fileURLs {
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            let data = (try? handle.read(upToCount: Self.quickScanSize)) ?? Data()
            try? handle.close()

            if BinaryDataScanner.containsOPPOMarker(in: data) ||
               BinaryDataScanner.containsOPPOXMPNamespace(in: data) {
                livePhotoURLs.insert(url)
            }
        }

        return livePhotoURLs
    }
}
