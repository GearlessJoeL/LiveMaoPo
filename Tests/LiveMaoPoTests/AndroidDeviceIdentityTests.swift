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

    func testRecognizesAdditionalGooglePlayCatalogModels() {
        XCTAssertEqual(
            AndroidDeviceIdentity.displayName(model: "CPH2791", marketName: nil),
            "OPPO Find X9 Pro"
        )
        XCTAssertTrue(AndroidDeviceIdentity.isOPPOCompatible(
            model: "CPH2791", manufacturer: nil, brand: nil, marketName: nil
        ))
        XCTAssertEqual(
            AndroidDeviceIdentity.displayName(model: "OP5E11L1", marketName: nil),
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
        XCTAssertFalse(AndroidDeviceIdentity.isOPPOCompatible(
            model: "C00", manufacturer: "Samsung", brand: "Samsung", marketName: nil
        ))
    }

    func testPrefersMarketNameForDisplay() {
        XCTAssertEqual(
            AndroidDeviceIdentity.displayName(model: "PLG110", marketName: "OPPO Find X9 Pro "),
            "OPPO Find X9 Pro"
        )
    }
}
