import Foundation

public enum MediaFileKind: String, Codable, Sendable {
    case image
    case video

    public init?(fileName: String) {
        switch URL(fileURLWithPath: fileName).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "heif", "dng":
            self = .image
        case "mp4", "mov", "m4v", "3gp":
            self = .video
        default:
            return nil
        }
    }

    public var isVideo: Bool { self == .video }
}
