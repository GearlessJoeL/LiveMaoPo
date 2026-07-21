import Foundation
import AVFoundation

// MARK: - Live Photo 转换器

/// 将 OPPO Live Photo（单文件 JPEG 内嵌 MP4）转换为 Apple Live Photo 配对
final class LivePhotoConverter: @unchecked Sendable {
    private let makerNoteWriter = AppleMakerNoteWriter()
    private let metadataWriter = AppleLivePhotoMetadataWriter()

    func convert(sourceURL: URL, outputDirectory: URL) async throws -> (stillImageURL: URL, videoURL: URL) {
        let fileData = try Data(contentsOf: sourceURL)
        let fileSize = fileData.count

        // 解析 XMP 获取视频长度
        let headerSize = min(128 * 1024, fileSize)
        let headerData = Data(fileData.prefix(headerSize))

        guard let xmp = XMPParser.extractXMP(from: headerData) else {
            throw ConverterError.noVideoFound
        }

        // OPPO Live Photo 结构: Primary JPEG | GainMap | MotionPhoto(MP4)
        // MotionPhoto 紧贴文件末尾：videoOffset = fileSize - motionPhotoLength
        let containerItems = XMPParser.parseContainerItems(from: xmp)
        guard let motionItem = containerItems.first(where: { $0.semantic == "MotionPhoto" }),
              motionItem.length > 1024,
              motionItem.length <= fileSize else {
            throw ConverterError.noVideoFound
        }

        let motionPhotoLength = motionItem.length
        let videoOffset = fileSize - motionPhotoLength

        guard videoOffset > 2, videoOffset < fileSize else {
            throw ConverterError.invalidVideoOffset
        }

        // 从 XMP 获取时间戳
        let presentationTimestampUs = XMPParser.presentationTimestampUs(in: xmp) ?? 0

        // GainMap 长度（如果有）
        let gainMapLength = containerItems.first(where: { $0.semantic == "GainMap" })?.length ?? 0

        // JPEG 结束位置 = videoOffset - gainMapLength（GainMap 在视频前面）
        guard gainMapLength >= 0, gainMapLength < videoOffset else {
            throw ConverterError.invalidVideoOffset
        }
        let jpegEnd = videoOffset - gainMapLength
        guard jpegEnd > 2, jpegEnd <= fileSize else {
            throw ConverterError.invalidVideoOffset
        }
        let jpegData = fileData.prefix(jpegEnd)

        // 提取 MP4 视频
        let endPos = min(videoOffset + motionPhotoLength, fileSize)
        let mp4Data = fileData.subdata(in: videoOffset..<endPos)

        guard jpegData.starts(with: [0xFF, 0xD8]),
              mp4Data.count >= 12,
              String(data: mp4Data.subdata(in: 4..<8), encoding: .ascii) == "ftyp" else {
            throw ConverterError.extractionFailed("容器边界或媒体签名无效")
        }

        print("📐 视频偏移: \(videoOffset), 长度: \(mp4Data.count), JPEG结束: \(jpegEnd)")

        // 生成共享 UUID
        let assetIdentifier = UUID().uuidString

        // 确保输出目录
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let tempJPEGURL = outputDirectory.appendingPathComponent("still_\(assetIdentifier).jpg")
        let tempMP4URL = outputDirectory.appendingPathComponent("video_\(assetIdentifier).mp4")
        let finalJPEGURL = outputDirectory.appendingPathComponent("live_\(assetIdentifier).jpg")
        let finalMOVURL = outputDirectory.appendingPathComponent("live_\(assetIdentifier).mov")

        try jpegData.write(to: tempJPEGURL)
        try mp4Data.write(to: tempMP4URL)

        // 验证 MP4 有效
        let mp4Asset = AVURLAsset(url: tempMP4URL)
        let tracks = (try? await mp4Asset.loadTracks(withMediaType: .video)) ?? []
        if tracks.isEmpty {
            print("❌ MP4 无 video track: \(tempMP4URL.path)")
            try? FileManager.default.removeItem(at: tempMP4URL)
            try? FileManager.default.removeItem(at: tempJPEGURL)
            throw ConverterError.noValidVideo
        }
        print("✅ MP4 验证通过: \(tracks.count) video tracks")

        // 写入 MakerNote
        try makerNoteWriter.writeAssetIdentifier(assetIdentifier, from: tempJPEGURL, to: finalJPEGURL)

        // 封装 MOV
        try await metadataWriter.writeLivePhotoMOV(
            from: tempMP4URL, to: finalMOVURL,
            assetIdentifier: assetIdentifier,
            stillImageTimeUs: presentationTimestampUs
        )

        // 清理临时文件
        try? FileManager.default.removeItem(at: tempJPEGURL)
        try? FileManager.default.removeItem(at: tempMP4URL)

        return (stillImageURL: finalJPEGURL, videoURL: finalMOVURL)
    }
}

// MARK: - 错误

enum ConverterError: LocalizedError {
    case noVideoFound
    case noValidVideo
    case invalidVideoOffset
    case extractionFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoFound: return "文件中没有视频数据"
        case .noValidVideo: return "视频数据无效"
        case .invalidVideoOffset: return "视频偏移量无效"
        case .extractionFailed(let d): return "视频提取失败: \(d)"
        }
    }
}
