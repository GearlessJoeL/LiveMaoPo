import XCTest
@testable import SafetyCore

final class JPEGEmbeddedThumbnailTests: XCTestCase {
    func testExtractsLittleEndianIFD1Thumbnail() {
        let thumbnail = Data([0xff, 0xd8, 0x11, 0x22, 0xff, 0xd9])
        let jpeg = makeJPEGWithEXIFThumbnail(thumbnail)

        XCTAssertEqual(JPEGEmbeddedThumbnail.extract(from: jpeg), thumbnail)
    }

    func testRejectsTruncatedThumbnailRange() {
        var jpeg = makeJPEGWithEXIFThumbnail(Data([0xff, 0xd8, 0xff, 0xd9]))
        jpeg.removeLast(3)

        XCTAssertNil(JPEGEmbeddedThumbnail.extract(from: jpeg))
    }

    func testTrimsVendorPaddingAfterJPEGEnd() {
        let thumbnail = Data([0xff, 0xd8, 0x11, 0xff, 0xd9])
        let padded = thumbnail + Data(repeating: 0, count: 32)

        XCTAssertEqual(
            JPEGEmbeddedThumbnail.extract(from: makeJPEGWithEXIFThumbnail(padded)),
            thumbnail
        )
    }

    func testRejectsNonJPEGData() {
        XCTAssertNil(JPEGEmbeddedThumbnail.extract(from: Data("not a jpeg".utf8)))
    }

    func testExtractsOptionalRealCameraSample() throws {
        guard let path = ProcessInfo.processInfo.environment["OPPO_SAMPLE_JPEG"] else {
            throw XCTSkip("Set OPPO_SAMPLE_JPEG to run the camera integration fixture")
        }
        let source = try Data(contentsOf: URL(fileURLWithPath: path))
        let thumbnail = try XCTUnwrap(JPEGEmbeddedThumbnail.extract(from: source))

        XCTAssertGreaterThan(thumbnail.count, 1_024)
        XCTAssertEqual(thumbnail.prefix(2), Data([0xff, 0xd8]))
        XCTAssertEqual(thumbnail.suffix(2), Data([0xff, 0xd9]))
    }

    private func makeJPEGWithEXIFThumbnail(_ thumbnail: Data) -> Data {
        var tiff = Data([0x49, 0x49, 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00])
        tiff.append(contentsOf: [0x00, 0x00, 0x0e, 0x00, 0x00, 0x00])
        tiff.append(contentsOf: [0x02, 0x00])
        appendEntry(tag: 0x0201, value: 44, to: &tiff)
        appendEntry(tag: 0x0202, value: UInt32(thumbnail.count), to: &tiff)
        tiff.append(contentsOf: [0x00, 0x00, 0x00, 0x00])
        tiff.append(thumbnail)

        let payload = Data([0x45, 0x78, 0x69, 0x66, 0, 0]) + tiff
        let segmentLength = UInt16(payload.count + 2)
        var jpeg = Data([0xff, 0xd8, 0xff, 0xe1])
        jpeg.append(UInt8(segmentLength >> 8))
        jpeg.append(UInt8(segmentLength & 0xff))
        jpeg.append(payload)
        jpeg.append(contentsOf: [0xff, 0xd9])
        return jpeg
    }

    private func appendEntry(tag: UInt16, value: UInt32, to data: inout Data) {
        data.append(UInt8(tag & 0xff))
        data.append(UInt8(tag >> 8))
        data.append(contentsOf: [0x04, 0x00, 0x01, 0x00, 0x00, 0x00])
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }
}
