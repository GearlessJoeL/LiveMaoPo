import CryptoKit
import Foundation

/// Deterministic boundary helpers for untrusted device paths.
public enum SafePath {
    /// Quotes one value for a POSIX-compatible remote shell.
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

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

    /// Parses toybox/coreutils md5sum output while retaining whitespace in paths.
    public static func parseMD5Output(_ output: String) -> [String: String] {
        var result: [String: String] = [:]

        for rawLine in output.split(whereSeparator: \Character.isNewline) {
            let line = String(rawLine)
            guard line.count >= 34 else { continue }

            let hashEnd = line.index(line.startIndex, offsetBy: 32)
            let hash = String(line[..<hashEnd]).lowercased()
            guard hash.allSatisfy(\.isHexDigit) else { continue }

            var path = String(line[hashEnd...]).trimmingCharacters(in: .whitespaces)
            if path.first == "*" { path.removeFirst() }
            guard !path.isEmpty else { continue }
            result[path] = hash
        }
        return result
    }
}
