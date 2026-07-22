import CryptoKit
import Foundation

/// Deterministic boundary helpers for untrusted device paths.
public enum SafePath {
    /// Creates a stable cache key that cannot collide solely because two paths share a basename.
    public static func cacheFileName(for devicePath: String, namespace: String = "") -> String {
        let digest = SHA256.hash(data: Data("\(namespace)\0\(devicePath)".utf8))
        let prefix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(prefix)-\(safeComponent(URL(fileURLWithPath: devicePath).lastPathComponent))"
    }

    /// Produces a single non-empty filename component from an untrusted label.
    public static func safeComponent(_ value: String) -> String {
        let lastComponent = URL(fileURLWithPath: value).lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let scalars = lastComponent.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "_" }
        var result = String(scalars)
        while result.contains("..") {
            result = result.replacingOccurrences(of: "..", with: "_")
        }
        return result.isEmpty || result == "." ? "item" : result
    }
}
