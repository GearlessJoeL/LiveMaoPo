import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

// MARK: - Apple MakerNote 写入器

/// 将 Live Photo 的 Content Identifier UUID 写入 JPEG 的 Apple MakerNote
struct AppleMakerNoteWriter {

    /// MakerNote 中的 Asset Identifier Key
    private let kAssetIdentifierKey = "17"

    /// 将 Content Identifier 写入 JPEG 的 Apple MakerNote
    /// - Parameters:
    ///   - identifier: UUID 字符串
    ///   - sourceURL: 原始 JPEG 文件
    ///   - destinationURL: 输出 JPEG 文件
    func writeAssetIdentifier(
        _ identifier: String,
        from sourceURL: URL,
        to destinationURL: URL
    ) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw MakerNoteError.cannotReadImage
        }

        guard let imageType = CGImageSourceGetType(source) else {
            throw MakerNoteError.unknownImageType
        }

        // 读取现有元数据
        var metadata: [String: Any]
        if let existing = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            metadata = existing
        } else {
            metadata = [:]
        }

        // 注入 Asset Identifier 到 Apple MakerNote 字典 (key "17")
        var makerApple = (metadata[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any]) ?? [:]
        makerApple[kAssetIdentifierKey] = identifier
        metadata[kCGImagePropertyMakerAppleDictionary as String] = makerApple

        // 写入带新元数据的图片
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            imageType,
            1,
            nil
        ) else {
            throw MakerNoteError.cannotCreateDestination
        }

        CGImageDestinationAddImageFromSource(destination, source, 0, metadata as CFDictionary)

        guard CGImageDestinationFinalize(destination) else {
            throw MakerNoteError.cannotFinalize
        }
    }
}

// MARK: - MakerNote 错误

enum MakerNoteError: LocalizedError {
    case cannotReadImage
    case unknownImageType
    case cannotCreateDestination
    case cannotFinalize

    var errorDescription: String? {
        switch self {
        case .cannotReadImage:
            return "无法读取图片文件"
        case .unknownImageType:
            return "未知的图片格式"
        case .cannotCreateDestination:
            return "无法创建输出文件"
        case .cannotFinalize:
            return "写入图片元数据失败"
        }
    }
}
