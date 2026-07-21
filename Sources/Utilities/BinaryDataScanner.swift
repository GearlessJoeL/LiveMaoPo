import Foundation

// MARK: - 二进制数据扫描器

struct BinaryDataScanner {

    /// ftypmp42 魔术字节（MP4 文件签名，前面 3 个零字节）
    static let mp4MagicBytes = Data([0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32])

    /// JPEG EOI 标记
    static let jpegEOI = Data([0xFF, 0xD9])

    /// 查找数据中所有匹配模式的位置
    static func findPattern(_ pattern: Data, in data: Data) -> [Int] {
        var offsets: [Int] = []
        guard pattern.count > 0, data.count >= pattern.count else { return offsets }

        let searchRange = data.count - pattern.count + 1
        var index = 0
        while index < searchRange {
            if data[index] == pattern[0] {
                var match = true
                for j in 1..<pattern.count {
                    if data[index + j] != pattern[j] {
                        match = false
                        break
                    }
                }
                if match {
                    offsets.append(index)
                    index += pattern.count
                    continue
                }
            }
            index += 1
        }
        return offsets
    }

    /// 查找最后一个 JPEG EOI 标记 (FF D9)
    /// 从末尾向前搜索以提高效率
    static func findLastEOI(in data: Data) -> Int? {
        // 从末尾向前搜索
        var index = data.count - 2
        while index >= 0 {
            if data[index] == 0xFF && data[index + 1] == 0xD9 {
                return index
            }
            index -= 1
        }
        return nil
    }

    /// 在给定偏移之后查找 MP4 起始位置（匹配多种 ftyp 标识）
    static func findMP4Start(in data: Data, after offset: Int) -> Int? {
        let allPatterns: [Data] = [
            Data([0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32]), // ftypmp42
            Data([0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D]), // ftypisom
            Data([0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x31]), // ftypmp41
            Data([0x66, 0x74, 0x79, 0x70, 0x61, 0x76, 0x63, 0x31]), // ftypavc1
        ]
        let tailData = data.subdata(in: offset..<data.count)
        for pat in allPatterns {
            if let first = findPattern(pat, in: tailData).first {
                let mp4Start = offset + first - 4  // box size 在 ftyp 前 4 字节
                return mp4Start >= offset ? mp4Start : nil
            }
        }
        return nil
    }

    /// 在最后一个 JPEG EOI 后面找视频数据 — 这才是正确的判定逻辑
    /// 返回 (视频起始偏移, 视频长度)
    static func findVideoAfterLastEOI(in data: Data) -> (offset: Int, length: Int)? {
        guard let eoi = findLastEOI(in: data) else { return nil }
        let afterEOI = eoi + 2  // 跳过 FF D9 两个字节
        guard afterEOI < data.count else { return nil }
        guard let mp4Start = findMP4Start(in: data, after: afterEOI) else { return nil }
        let length = data.count - mp4Start
        guard length > 1024 else { return nil }  // 至少 1KB 才合理
        return (offset: mp4Start, length: length)
    }

    /// 检查数据中是否包含 OPPO 的 Exif 标记
    static func containsOPPOMarker(in data: Data) -> Bool {
        let marker = "oplus_8388608".data(using: .utf8)!
        return !findPattern(marker, in: data).isEmpty
    }

    /// 检查数据中是否包含 OPPO XMP 命名空间
    static func containsOPPOXMPNamespace(in data: Data) -> Bool {
        let namespace = "http://ns.oplus.com/photos/1.0/camera/".data(using: .utf8)!
        return !findPattern(namespace, in: data).isEmpty
    }
}
