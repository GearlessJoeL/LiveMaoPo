import XCTest
@testable import SafetyCore

final class PTPRemotePathTests: XCTestCase {
    func testMatchesAndroidDirectoryBehindStorageRoot() {
        XCTAssertTrue(PTPRemotePath.matches(
            itemPath: "/ptp/Internal shared storage/DCIM/Camera/IMG_001.jpg",
            configuredDirectory: "/sdcard/DCIM/Camera"
        ))
    }

    func testMatchesEmulatedStorageConfiguration() {
        XCTAssertTrue(PTPRemotePath.matches(
            itemPath: "/ptp/Phone/Pictures/Screenshots/a.png",
            configuredDirectory: "/storage/emulated/0/Pictures/Screenshots"
        ))
    }

    func testDoesNotMatchNestedOrSiblingDirectory() {
        XCTAssertFalse(PTPRemotePath.matches(
            itemPath: "/ptp/Phone/DCIM/Camera/Edited/a.jpg",
            configuredDirectory: "/sdcard/DCIM/Camera"
        ))
        XCTAssertFalse(PTPRemotePath.matches(
            itemPath: "/ptp/Phone/DCIM/Other/a.jpg",
            configuredDirectory: "/sdcard/DCIM/Camera"
        ))
    }

    func testRecognizesDiscardedAndHiddenMedia() {
        XCTAssertTrue(PTPRemotePath.isDiscardedOrHidden(
            "/ptp/Phone/DCIM/Camera/.trashed-123-IMG.jpg"
        ))
        XCTAssertTrue(PTPRemotePath.isDiscardedOrHidden(
            "/ptp/Phone/DCIM/.Trash/IMG.jpg"
        ))
        XCTAssertFalse(PTPRemotePath.isDiscardedOrHidden(
            "/ptp/Phone/DCIM/Camera/IMG_20260722.jpg"
        ))
    }
}
