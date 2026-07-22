import Foundation

/// Normalizes Android-style configured folders and matches them against the
/// hierarchy exposed by ImageCaptureCore/PTP (which may include a storage root).
public enum PTPRemotePath {
    public static func normalizedComponents(_ path: String) -> [String] {
        var components = path
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let first = components.first?.lowercased(),
           ["sdcard", "storage", "emulated", "0"].contains(first) {
            while let current = components.first?.lowercased(),
                  ["sdcard", "storage", "emulated", "0"].contains(current) {
                components.removeFirst()
            }
        }
        return components
    }

    public static func matches(itemPath: String, configuredDirectory: String) -> Bool {
        let item = normalizedComponents(itemPath).map { $0.lowercased() }
        let directory = normalizedComponents(configuredDirectory).map { $0.lowercased() }
        guard !directory.isEmpty, item.count > directory.count else { return false }

        // The last component is the filename. Match the directory immediately
        // preceding it, while allowing a PTP storage-volume prefix.
        let itemDirectory = Array(item.dropLast())
        return itemDirectory.suffix(directory.count).elementsEqual(directory)
    }

    public static func joined(folderComponents: [String], fileName: String) -> String {
        "/ptp/" + (folderComponents + [fileName]).joined(separator: "/")
    }

    public static func isDiscardedOrHidden(_ path: String) -> Bool {
        let components = normalizedComponents(path).map { $0.lowercased() }
        guard let fileName = components.last else { return true }
        if fileName.hasPrefix(".") || fileName.hasPrefix("trashed-") { return true }
        let discardedFolders: Set<String> = [
            ".trash", ".trashed", "trash", "trashed", "recycle", "$recycle.bin",
        ]
        return components.dropLast().contains(where: discardedFolders.contains)
    }
}
