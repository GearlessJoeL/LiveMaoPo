import XCTest
@testable import SafetyCore

final class PTPApplicationConflictTests: XCTestCase {
    func testMapsOnlyKnownCompetingApplications() {
        XCTAssertEqual(
            PTPApplicationConflict.displayNames(forRunningBundleIdentifiers: [
                "com.apple.Preview",
                "com.apple.TextEdit",
                "com.apple.Image_Capture",
                "com.apple.Preview",
            ]),
            ["图像捕捉", "预览"]
        )
    }
}
