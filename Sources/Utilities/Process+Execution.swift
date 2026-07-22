import Foundation

enum ProcessExecutionError: LocalizedError {
    case timedOut
    var errorDescription: String? { "系统命令执行超时" }
}

extension Process {
    static func execute(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval = 60,
        environment: [String: String]? = nil
    ) throws -> (stdout: String, stderr: String, exitCode: Int32) {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = environment

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        let box = ProcessPipeBox()
        stdoutPipe.fileHandleForReading.readabilityHandler = { box.appendStdout($0.availableData) }
        stderrPipe.fileHandleForReading.readabilityHandler = { box.appendStderr($0.availableData) }

        try process.run()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            process.waitUntilExit()
            group.leave()
        }
        if group.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw ProcessExecutionError.timedOut
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        if let tail = try? stdoutPipe.fileHandleForReading.readToEnd() { box.appendStdout(tail) }
        if let tail = try? stderrPipe.fileHandleForReading.readToEnd() { box.appendStderr(tail) }
        return (
            String(data: box.stdout, encoding: .utf8) ?? "",
            String(data: box.stderr, encoding: .utf8) ?? "",
            process.terminationStatus
        )
    }
}

private final class ProcessPipeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutData = Data()
    private var stderrData = Data()
    var stdout: Data { lock.withLock { stdoutData } }
    var stderr: Data { lock.withLock { stderrData } }
    func appendStdout(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { stdoutData.append(data) }
    }
    func appendStderr(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { stderrData.append(data) }
    }
}
