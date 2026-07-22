import XCTest
@testable import SafetyCore

final class SafePathTests: XCTestCase {
    func testCacheFileNameIsStableAndPathSpecific() {
        let camera = SafePath.cacheFileName(for: "/sdcard/DCIM/Camera/IMG_1.jpg")
        let screenshot = SafePath.cacheFileName(for: "/sdcard/Pictures/Screenshots/IMG_1.jpg")

        XCTAssertEqual(camera, SafePath.cacheFileName(for: "/sdcard/DCIM/Camera/IMG_1.jpg"))
        XCTAssertNotEqual(camera, screenshot)
        XCTAssertTrue(camera.hasSuffix("-IMG_1.jpg"))
        XCTAssertNotEqual(camera, SafePath.cacheFileName(for: "/sdcard/DCIM/Camera/IMG_1.jpg", namespace: "other-device"))
    }

    func testSafeComponentRemovesSeparatorsAndDotSegments() {
        let value = SafePath.safeComponent("../odd/name.jpg")

        XCTAssertFalse(value.contains("/"))
        XCTAssertFalse(value.contains(".."))
        XCTAssertFalse(value.isEmpty)
    }
}
