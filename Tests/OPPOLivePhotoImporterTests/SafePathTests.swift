import XCTest
@testable import SafetyCore

final class SafePathTests: XCTestCase {
    func testShellQuoteHandlesWhitespaceAndSingleQuotes() {
        XCTAssertEqual(SafePath.shellQuote("/sdcard/My Photos/a'b.jpg"), "'/sdcard/My Photos/a'\"'\"'b.jpg'")
    }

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

    func testParseMD5OutputPreservesSpacesInPath() {
        let output = "d41d8cd98f00b204e9800998ecf8427e  /sdcard/My Photos/a b.jpg\n"

        XCTAssertEqual(
            SafePath.parseMD5Output(output),
            ["/sdcard/My Photos/a b.jpg": "d41d8cd98f00b204e9800998ecf8427e"]
        )
    }
}
