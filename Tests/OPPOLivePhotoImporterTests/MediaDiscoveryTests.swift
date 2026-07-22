import XCTest
@testable import SafetyCore

final class MediaDiscoveryTests: XCTestCase {
    func testClassifiesSupportedImagesAndVideos() {
        XCTAssertEqual(MediaFileKind(fileName: "IMG.HEIC"), .image)
        XCTAssertEqual(MediaFileKind(fileName: "VID_1.mp4"), .video)
        XCTAssertEqual(MediaFileKind(fileName: "clip.MOV"), .video)
        XCTAssertNil(MediaFileKind(fileName: "notes.txt"))
    }
}
