import Foundation

public struct ScanProgressPresentation: Equatable, Sendable {
    public let primary: String
    public let secondary: String

    public static func catalog(
        discoveredCount: Int,
        elapsedSeconds: TimeInterval,
        rangeTitle: String,
        isComplete: Bool
    ) -> Self {
        if isComplete {
            return Self(
                primary: "媒体目录已读取，正在筛选\(rangeTitle)…",
                secondary: "系统共枚举 \(discoveredCount) 个媒体文件"
            )
        }

        let elapsed = elapsedText(elapsedSeconds)
        let progress = discoveredCount > 0
            ? "系统已枚举 \(discoveredCount) 个媒体文件"
            : "等待手机返回首批媒体目录（PTP 会话仍在工作）"
        return Self(
            primary: "正在建立手机媒体索引…",
            secondary: "\(progress) · 已用时 \(elapsed) · 完成后筛选\(rangeTitle)"
        )
    }

    private static func elapsedText(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.down)))
        if seconds < 60 { return "\(seconds) 秒" }
        let minutes = seconds / 60
        let remainder = seconds % 60
        return remainder == 0 ? "\(minutes) 分钟" : "\(minutes) 分 \(remainder) 秒"
    }
}
