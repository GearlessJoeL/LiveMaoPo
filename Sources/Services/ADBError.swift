import Foundation

// MARK: - ADB 错误类型

enum ADBError: LocalizedError {
    case notFound
    case noDevice
    case unauthorized(String)
    case commandFailed(String, Int32)
    case timeout
    case deviceNotFound(String)
    case transferFailed(String)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "未找到 ADB 工具"
        case .noDevice:
            return "未检测到已连接的设备"
        case .unauthorized(let serial):
            return "设备 \(serial) 未授权 — 请在手机上确认 USB 调试授权"
        case .commandFailed(let cmd, let code):
            return "ADB 命令执行失败: \(cmd) (退出码: \(code))"
        case .timeout:
            return "ADB 命令执行超时"
        case .deviceNotFound(let serial):
            return "设备 \(serial) 未找到"
        case .transferFailed(let file):
            return "文件传输失败: \(file)"
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .notFound:
            return """
                请确认 Android Platform Tools 已安装：
                • 运行 brew install android-platform-tools
                • 或在设置中指定 ADB 路径
                """
        case .noDevice:
            return """
                请检查：
                1. USB 线缆已正确连接
                2. 手机已开启「开发者选项」→「USB 调试」
                3. 手机已授权此电脑的调试请求
                """
        case .unauthorized:
            return "请在手机上弹出的授权对话框中点击「允许」"
        case .timeout:
            return "USB 连接可能不稳定，请尝试更换线缆或重新连接"
        case .commandFailed:
            return "请尝试重新连接手机或在设置中重启 ADB 服务"
        case .deviceNotFound:
            return "设备可能已断开连接，请检查 USB 连接"
        case .transferFailed:
            return "存储空间可能不足，或文件已被删除"
        }
    }
}
