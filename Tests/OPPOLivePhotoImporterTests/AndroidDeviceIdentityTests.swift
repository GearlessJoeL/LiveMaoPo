import XCTest
@testable import SafetyCore

final class AndroidDeviceIdentityTests: XCTestCase {
    func testRecognizesPLG110AsOPPOFindX9Pro() {
        XCTAssertTrue(AndroidDeviceIdentity.isOPPOCompatible(
            model: "PLG110", manufacturer: nil, brand: nil, marketName: nil
        ))
        XCTAssertEqual(
            AndroidDeviceIdentity.displayName(model: "PLG110", marketName: nil),
            "OPPO Find X9 Pro"
        )
    }

    func testManufacturerTakesPrecedenceOverOpaqueModelCode() {
        XCTAssertTrue(AndroidDeviceIdentity.isOPPOCompatible(
            model: "CPH9999", manufacturer: "OPPO", brand: "OPPO",
            marketName: "OPPO Find Test"
        ))
    }

    func testRejectsKnownDifferentManufacturer() {
        XCTAssertFalse(AndroidDeviceIdentity.isOPPOCompatible(
            model: "SM-S999", manufacturer: "Samsung", brand: "samsung", marketName: nil
        ))
        XCTAssertTrue(AndroidDeviceIdentity.hasKnownManufacturer(
            manufacturer: "Samsung", brand: nil
        ))
    }

    func testPrefersMarketNameForDisplay() {
        XCTAssertEqual(
            AndroidDeviceIdentity.displayName(model: "PLG110", marketName: "OPPO Find X9 Pro "),
            "OPPO Find X9 Pro"
        )
    }
}
