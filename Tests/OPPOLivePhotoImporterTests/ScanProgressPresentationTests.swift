import XCTest
@testable import SafetyCore

final class ScanProgressPresentationTests: XCTestCase {
    func testExplainsZeroCountWhileCatalogIsStillLoading() {
        let progress = ScanProgressPresentation.catalog(
            discoveredCount: 0,
            elapsedSeconds: 72,
            rangeTitle: "最近 7 天",
            isComplete: false
        )

        XCTAssertEqual(progress.primary, "正在建立手机媒体索引…")
        XCTAssertEqual(
            progress.secondary,
            "等待手机返回首批媒体目录（PTP 会话仍在工作） · 已用时 1 分 12 秒 · 完成后筛选最近 7 天"
        )
    }

    func testShowsIncrementalCountAndCompletedPhase() {
        XCTAssertEqual(
            ScanProgressPresentation.catalog(
                discoveredCount: 1534,
                elapsedSeconds: 9,
                rangeTitle: "最近 7 天",
                isComplete: false
            ).secondary,
            "系统已枚举 1534 个媒体文件 · 已用时 9 秒 · 完成后筛选最近 7 天"
        )
        XCTAssertEqual(
            ScanProgressPresentation.catalog(
                discoveredCount: 15134,
                elapsedSeconds: 100,
                rangeTitle: "最近 7 天",
                isComplete: true
            ),
            ScanProgressPresentation(
                primary: "媒体目录已读取，正在筛选最近 7 天…",
                secondary: "系统共枚举 15134 个媒体文件"
            )
        )
    }
}
