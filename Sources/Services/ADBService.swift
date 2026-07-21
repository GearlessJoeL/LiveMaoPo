import Foundation

// MARK: - ADB 服务

/// ADB 服务：负责 ADB 二进制定位、服务管理、设备发现和命令执行
final class ADBService: @unchecked Sendable {
    static let shared = ADBService()

    private let identityCacheLock = NSLock()
    private var identityCache: [String: [String: String]] = [:]

    private init() {}

    // MARK: - ADB 定位

    /// 定位 ADB 二进制路径
    func locateADB(customPath: String?) throws -> String {
        // 1. 优先使用自定义路径
        if let custom = customPath, !custom.isEmpty {
            let url = URL(fileURLWithPath: custom)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url.path
            }
        }

        // 2. 检查内嵌 ADB（应用 Bundle Resources）
        if let bundledPath = Bundle.main.path(forResource: "adb", ofType: nil) {
            return bundledPath
        }

        // 3. 检查常见安装路径
        let commonPaths = [
            "/opt/homebrew/bin/adb",           // Apple Silicon Homebrew
            "/usr/local/bin/adb",              // Intel Homebrew
            "/opt/homebrew/share/android-sdk/platform-tools/adb",
            "\(NSHomeDirectory())/Library/Android/sdk/platform-tools/adb",
        ]

        for path in commonPaths {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }

        // 4. 使用 which 命令查找
        let whichResult = try? Process.execute(
            executableURL: URL(fileURLWithPath: "/usr/bin/which"),
            arguments: ["adb"],
            timeout: 5
        )
        if let path = whichResult?.stdout.trimmingCharacters(in: .whitespacesAndNewlines),
           !path.isEmpty,
           FileManager.default.isExecutableFile(atPath: path) {
            return path
        }

        throw ADBError.notFound
    }

    // MARK: - 服务管理

    /// 启动 ADB 服务
    func startServer(adbPath: String) throws {
        let result = try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["start-server"],
            timeout: 15
        )
        if result.exitCode != 0 {
            throw ADBError.commandFailed("adb start-server", result.exitCode)
        }
    }

    /// 停止 ADB 服务
    func killServer(adbPath: String) {
        _ = try? Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["kill-server"],
            timeout: 5
        )
    }

    // MARK: - 设备发现

    /// 列出所有已连接的设备
    func listDevices(adbPath: String) throws -> [DeviceInfo] {
        let result = try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["devices", "-l"],
            timeout: 10
        )

        var devices: [DeviceInfo] = []
        let lines = result.stdout.components(separatedBy: .newlines)
            .dropFirst() // 跳过 "List of devices attached"
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        for line in lines {
            let parts = line.components(separatedBy: .whitespaces)
                .filter { !$0.isEmpty }

            guard parts.count >= 2 else { continue }

            let serial = parts[0]
            let state = parts[1]

            // 解析设备型号
            let model: String? = {
                for part in parts {
                    if part.hasPrefix("model:") {
                        return String(part.dropFirst(6))
                    }
                }
                return nil
            }()

            let status: DeviceStatus = {
                switch state {
                case "device": return .connected
                case "unauthorized": return .unauthorized
                case "offline": return .offline
                default: return .unknown
                }
            }()

            let properties: [String: String]
            if case .connected = status {
                properties = readDeviceIdentity(adbPath: adbPath, serial: serial)
            } else {
                properties = [:]
            }

            devices.append(DeviceInfo(
                serial: serial,
                model: properties["ro.product.model"] ?? model,
                manufacturer: properties["ro.product.manufacturer"],
                brand: properties["ro.product.brand"],
                marketName: properties["ro.product.marketname"]
                    ?? properties["ro.vendor.oplus.market.name"]
                    ?? properties["ro.oplus.market.name"],
                status: status
            ))
        }

        return devices
    }

    private func readDeviceIdentity(adbPath: String, serial: String) -> [String: String] {
        if let cached = identityCacheLock.withLock({ identityCache[serial] }) {
            return cached
        }

        guard let result = try? Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: ["-s", serial, "shell", "getprop"],
            timeout: 5
        ), result.exitCode == 0 else { return [:] }

        let wantedKeys: Set<String> = [
            "ro.product.model",
            "ro.product.manufacturer",
            "ro.product.brand",
            "ro.product.marketname",
            "ro.vendor.oplus.market.name",
            "ro.oplus.market.name",
        ]
        var properties: [String: String] = [:]
        for line in result.stdout.split(whereSeparator: \Character.isNewline) {
            let text = String(line)
            guard text.hasPrefix("["),
                  let separator = text.range(of: "]: ["),
                  text.hasSuffix("]") else { continue }
            let key = String(text[text.index(after: text.startIndex)..<separator.lowerBound])
            guard wantedKeys.contains(key) else { continue }
            let valueStart = separator.upperBound
            let value = String(text[valueStart..<text.index(before: text.endIndex)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { properties[key] = value }
        }
        if !properties.isEmpty {
            identityCacheLock.withLock { identityCache[serial] = properties }
        }
        return properties
    }

    // MARK: - Shell 命令执行

    /// 在设备上执行 shell 命令
    func shell(command: String, adbPath: String, serial: String? = nil, timeout: TimeInterval = 30) throws -> String {
        var args = [String]()

        if let serial = serial {
            args += ["-s", serial]
        }

        args += ["shell", command]

        let result = try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: args,
            timeout: timeout
        )

        // ADB shell 有时把错误写到 stdout，exit code 可能仍为 0
        // 检查是否有 "adb: no devices/emulators found" 等典型错误
        let stderr = result.stderr.trimmingCharacters(in: .whitespaces)
        if !stderr.isEmpty && result.stdout.trimmingCharacters(in: .whitespaces).isEmpty {
            throw ADBError.commandFailed(command, result.exitCode)
        }

        return result.stdout
    }

    /// 在设备上执行 shell 命令并获取退出码
    func shellWithExitCode(command: String, adbPath: String, serial: String?, timeout: TimeInterval = 30) throws -> (output: String, exitCode: Int32) {
        var args = [String]()

        if let serial = serial {
            args += ["-s", serial]
        }

        let fullCommand = "\(command); echo EXIT_CODE:$?"
        args += ["shell", fullCommand]

        let result = try Process.execute(
            executableURL: URL(fileURLWithPath: adbPath),
            arguments: args,
            timeout: timeout
        )

        let output = result.stdout

        // 解析退出码
        var exitCode: Int32 = 0
        if let range = output.range(of: "EXIT_CODE:"),
           let code = Int32(output[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)) {
            exitCode = code
        }

        return (output: output, exitCode: exitCode)
    }
}
