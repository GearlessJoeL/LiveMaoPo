import Foundation

// MARK: - Process 扩展：同步执行 ADB 命令

extension Process {
    /// 同步执行命令并返回结果
    /// - Parameters:
    ///   - executableURL: 可执行文件路径
    ///   - arguments: 命令参数
    ///   - timeout: 超时秒数
    ///   - environment: 环境变量（可选）
    /// - Returns: (stdout, stderr, exitCode)
    static func execute(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval = 60,
        environment: [String: String]? = nil
    ) throws -> (stdout: String, stderr: String, exitCode: Int32) {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        if let env = environment {
            process.environment = env
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        // 设置超时
        let deadline = DispatchTime.now() + timeout
        let group = DispatchGroup()
        group.enter()

        DispatchQueue.global().async {
            process.waitUntilExit()
            group.leave()
        }

        let result = group.wait(timeout: deadline)
        if result == .timedOut {
            process.terminate()
            throw ADBError.timeout
        }

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        return (
            stdout: String(data: stdoutData, encoding: .utf8) ?? "",
            stderr: String(data: stderrData, encoding: .utf8) ?? "",
            exitCode: process.terminationStatus
        )
    }
}
