import Foundation
import ImageIO

/// Decodes an image supported by ImageIO and emits a small, orientation-correct JPEG preview.
/// The file-URL overload lets ImageIO read large PNG/HEIF screenshots without first copying
/// the complete source file into a second in-memory `Data` buffer.
public enum ImageThumbnailJPEG {
    public static func make(from data: Data, maxPixelSize: Int = 300) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return make(from: source, maxPixelSize: maxPixelSize)
    }

    public static func make(fromFileURL url: URL, maxPixelSize: Int = 300) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return make(from: source, maxPixelSize: maxPixelSize)
    }

    private static func make(from source: CGImageSource, maxPixelSize: Int) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary
        ) else { return nil }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData, "public.jpeg" as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: 0.65] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
