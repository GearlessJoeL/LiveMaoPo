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
        var lastResult: (stdout: String, stderr: String, exitCode: Int32)?

        for attempt in 1...3 {
            let result = try performPull(
                phonePath: phonePath,
                localURL: localURL,
                adbPath: adbPath,
                serial: serial,
                timeout: timeout
            )
            guard result.exitCode != 0 else { return result }
            lastResult = result

            guard attempt < 3, isTransientConnectionFailure(result) else { return result }
            try? FileManager.default.removeItem(at: localURL)
            Thread.sleep(forTimeInterval: 0.4 * Double(attempt))
        }

        return lastResult ?? ("", "ADB 文件传输失败", -1)
    }

    private static func performPull(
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

    private static func isTransientConnectionFailure(
        _ result: (stdout: String, stderr: String, exitCode: Int32)
    ) -> Bool {
        let diagnostic = (result.stdout + " " + result.stderr).lowercased()
        return [
            "device offline",
            "device not found",
            "no devices/emulators found",
            "connection reset",
            "connection closed",
            "device disconnected",
            "transport error",
            "closed",
        ].contains { diagnostic.contains($0) }
    }
}
