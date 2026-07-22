import XCTest
@testable import SafetyCore

final class ImageThumbnailJPEGTests: XCTestCase {
    func testCreatesJPEGPreviewFromPNGDataAndFile() throws {
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))

        let fromData = try XCTUnwrap(ImageThumbnailJPEG.make(from: png))
        XCTAssertEqual(fromData.prefix(2), Data([0xff, 0xd8]))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".png")
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let fromFile = try XCTUnwrap(ImageThumbnailJPEG.make(fromFileURL: url))
        XCTAssertEqual(fromFile.prefix(2), Data([0xff, 0xd8]))
    }

    func testRejectsInvalidImageData() {
        XCTAssertNil(ImageThumbnailJPEG.make(from: Data("not an image".utf8)))
    }

    func testCreatesPreviewFromOptionalRealScreenshot() throws {
        guard let path = ProcessInfo.processInfo.environment["OPPO_SAMPLE_SCREENSHOT"] else {
            throw XCTSkip("Set OPPO_SAMPLE_SCREENSHOT to run the real screenshot fixture")
        }

        let preview = try XCTUnwrap(
            ImageThumbnailJPEG.make(fromFileURL: URL(fileURLWithPath: path))
        )
        XCTAssertEqual(preview.prefix(2), Data([0xff, 0xd8]))
        XCTAssertLessThan(preview.count, try Data(contentsOf: URL(fileURLWithPath: path)).count)
    }
}
