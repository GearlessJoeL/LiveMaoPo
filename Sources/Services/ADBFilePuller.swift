import Foundation

/// Centralizes full-file ADB transfers. JPEG/HEIC data is already compressed, so
/// disabling transport compression avoids wasted CPU on both the phone and Mac.
enum ADBFilePuller {
    static func pull(
        phonePath: String,
        localURL: URL,
        adbPath: String,
        serial: String,
        timeout: TimeInterval
    ) throws -> (stdout: String, stderr: String, exitCode: Int32) {
        let uncompressed = try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["-s", serial, "pull", "-Z", phonePath, localURL.path],
            timeout: timeout
        )
        guard uncompressed.exitCode != 0 else { return uncompressed }

        let diagnostic = (uncompressed.stdout + uncompressed.stderr).lowercased()
        guard diagnostic.contains("unknown option")
                || diagnostic.contains("unrecognized option")
                || diagnostic.contains("usage:") else {
            return uncompressed
        }

        // Compatibility path for old platform-tools bundled by users.
        return try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["-s", serial, "pull", phonePath, localURL.path],
            timeout: timeout
        )
    }
}
