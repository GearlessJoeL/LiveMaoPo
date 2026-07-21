import Foundation

// MARK: - 轻量 XMP 解析器

struct XMPParser {

    /// 从 JPEG 数据中提取 XMP 数据包字符串
    static func extractXMP(from jpegData: Data) -> String? {
        // 搜索 <x:xmpmeta 起始标记
        let xmpStartPattern = "<x:xmpmeta".data(using: .utf8)!
        let xmpEndPattern = "</x:xmpmeta>".data(using: .utf8)!

        guard let startRange = jpegData.range(of: xmpStartPattern) else {
            return nil
        }

        let searchStart = startRange.lowerBound
        guard let endRange = jpegData.range(of: xmpEndPattern,
                                             options: [],
                                             in: searchStart..<jpegData.count) else {
            return nil
        }

        let xmpEnd = endRange.upperBound
        let xmpData = jpegData.subdata(in: searchStart..<xmpEnd)
        return String(data: xmpData, encoding: .utf8)
    }

    /// 从 XMP 字符串中提取指定键的值
    /// 支持格式: key="value" 或 key:value
    static func value(forKey key: String, in xmpString: String) -> String? {
        // 匹配 key="value" 格式
        let pattern = #"\#(key)\s*=\s*"([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let range = NSRange(xmpString.startIndex..<xmpString.endIndex, in: xmpString)
        if let match = regex.firstMatch(in: xmpString, range: range),
           let valueRange = Range(match.range(at: 1), in: xmpString) {
            return String(xmpString[valueRange])
        }
        return nil
    }

    /// 解析 MotionPhoto 标志
    static func isMotionPhoto(in xmpString: String) -> Bool {
        value(forKey: "GCamera:MotionPhoto", in: xmpString) == "1"
    }

    /// 获取 MotionPhoto 版本
    static func motionPhotoVersion(in xmpString: String) -> String? {
        value(forKey: "GCamera:MotionPhotoVersion", in: xmpString)
    }

    /// 获取演示时间戳（微秒）
    static func presentationTimestampUs(in xmpString: String) -> Int64? {
        guard let valueStr = value(forKey: "GCamera:MotionPhotoPresentationTimestampUs", in: xmpString) else {
            return nil
        }
        return Int64(valueStr)
    }

    /// 获取视频长度（字节）
    static func videoLength(in xmpString: String) -> Int? {
        guard let valueStr = value(forKey: "OpCamera:VideoLength", in: xmpString) else {
            return nil
        }
        return Int(valueStr)
    }

    /// 获取 OLivePhoto 版本
    static func oLivePhotoVersion(in xmpString: String) -> String? {
        value(forKey: "OpCamera:OLivePhotoVersion", in: xmpString)
    }

    /// 检查是否为 OPPO 实况照片所有者
    static func isOPPOMotionPhoto(in xmpString: String) -> Bool {
        value(forKey: "OpCamera:MotionPhotoOwner", in: xmpString) == "oplus"
    }

    /// 解析 Container:Directory 中的所有条目（支持跨行 XML 格式）
    /// 返回 [(semantic, mime, length)] 数组
    static func parseContainerItems(from xmpString: String) -> [(semantic: String, mime: String, length: Int)] {
        var items: [(semantic: String, mime: String, length: Int)] = []

        // 从 XMP 中提取 Container:Directory 段
        guard let dirStart = xmpString.range(of: "<Container:Directory>"),
              let dirEnd = xmpString.range(of: "</Container:Directory>") else {
            return items
        }
        let dirSection = String(xmpString[dirStart.lowerBound..<dirEnd.upperBound])

        // 按 rdf:li 分割每个条目
        let liChunks = dirSection.components(separatedBy: "<rdf:li")

        for chunk in liChunks {
            guard chunk.contains("Container:Item") else { continue }

            // 从多行 XML 中提取三个属性
            var semantic: String?
            var mime: String?
            var length: Int?

            // Item:Semantic="xxx"
            if let r = chunk.range(of: #"Item:Semantic="([^"]*)""#, options: .regularExpression) {
                let val = String(chunk[r]).replacingOccurrences(of: "Item:Semantic=", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                semantic = val
            }

            // Item:Mime="xxx"
            if let r = chunk.range(of: #"Item:Mime="([^"]*)""#, options: .regularExpression) {
                let val = String(chunk[r]).replacingOccurrences(of: "Item:Mime=", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                mime = val
            }

            // Item:Length="xxx"
            if let r = chunk.range(of: #"Item:Length="(\d+)""#, options: .regularExpression) {
                let val = String(chunk[r]).replacingOccurrences(of: "Item:Length=", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                length = Int(val)
            }

            if let s = semantic, let m = mime, let l = length {
                items.append((semantic: s, mime: m, length: l))
            }
        }

        return items
    }

    /// 获取 MotionPhoto 视频条目长度
    static func motionPhotoVideoLength(from xmpString: String) -> Int? {
        let items = parseContainerItems(from: xmpString)
        return items.first(where: { $0.semantic == "MotionPhoto" && $0.mime == "video/mp4" })?.length
    }
}
