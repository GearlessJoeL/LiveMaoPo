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
        let result = try executeData(
            executableURL: executableURL,
            arguments: arguments,
            timeout: timeout,
            environment: environment
        )
        return (
            stdout: String(data: result.stdout, encoding: .utf8) ?? "",
            stderr: String(data: result.stderr, encoding: .utf8) ?? "",
            exitCode: result.exitCode
        )
    }

    /// Executes a command without decoding stdout. Required for `adb exec-out`,
    /// whose payload may be binary image data rather than UTF-8 text.
    static func executeData(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval = 60,
        environment: [String: String]? = nil
    ) throws -> (stdout: Data, stderr: Data, exitCode: Int32) {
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

        // 异步读取管道缓冲区（避免 Pipe 缓冲满导致子进程死锁 — 这是 Screenshots 扫描卡死的根因）
        // 使用引用类型包装，满足 Swift 6 Sendable 检查
        let box = PipeDataBox()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            box.appendStdout(handle.availableData)
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            box.appendStderr(handle.availableData)
        }

        try process.run()

        // 超时等待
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
            // 给进程 2 秒优雅退出，然后强制 kill
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            // 清理 handler 避免内存泄漏
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw ADBError.timeout
        }

        // 关闭 readabilityHandler，读尽残余数据
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil

        // 读取管道中可能剩余的最终字节
        if let tail = try? stdoutPipe.fileHandleForReading.readToEnd() {
            box.appendStdout(tail)
        }
        if let tail = try? stderrPipe.fileHandleForReading.readToEnd() {
            box.appendStderr(tail)
        }

        return (stdout: box.stdout, stderr: box.stderr, exitCode: process.terminationStatus)
    }
}

// MARK: - 管道数据容器（引用类型，避免 Swift 6 Sendable 警告）

private final class PipeDataBox: @unchecked Sendable {
    private var _stdout = Data()
    private var _stderr = Data()
    private let lock = NSLock()

    var stdout: Data { lock.withLock { _stdout } }
    var stderr: Data { lock.withLock { _stderr } }

    func appendStdout(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { _stdout.append(data) }
    }
    func appendStderr(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { _stderr.append(data) }
    }
}
