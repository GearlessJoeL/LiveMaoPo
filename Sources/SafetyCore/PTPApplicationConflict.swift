import Foundation

/// Public bundle identifiers of macOS apps that can independently subscribe to
/// ImageCaptureCore camera devices and compete with this app for fragile PTP links.
public enum PTPApplicationConflict {
    private static let knownApplications: [String: String] = [
        "com.apple.Preview": "预览",
        "com.apple.Image_Capture": "图像捕捉",
    ]

    public static func displayNames(
        forRunningBundleIdentifiers identifiers: some Sequence<String>
    ) -> [String] {
        Set(identifiers).compactMap { knownApplications[$0] }.sorted()
    }
}
