import XCTest
@testable import SafetyCore

final class MediaDiscoveryTests: XCTestCase {
    func testClassifiesSupportedImagesAndVideos() {
        XCTAssertEqual(MediaFileKind(fileName: "IMG.HEIC"), .image)
        XCTAssertEqual(MediaFileKind(fileName: "VID_1.mp4"), .video)
        XCTAssertEqual(MediaFileKind(fileName: "clip.MOV"), .video)
        XCTAssertNil(MediaFileKind(fileName: "notes.txt"))
    }

    func testParsesMediaStoreRowsWithSpacesAndCommas() {
        let rows = MediaStoreOutputParser.rows(
            from: "Row: 0 _id=12, _data=/storage/emulated/0/DCIM/Camera/My clip, final.mp4, title=My clip"
        )

        XCTAssertEqual(rows.first?["_id"], "12")
        XCTAssertEqual(rows.first?["_data"], "/storage/emulated/0/DCIM/Camera/My clip, final.mp4")
        XCTAssertEqual(rows.first?["title"], "My clip")
    }

    func testJoinsVideoAndThumbnailRowsAndNormalizesStoragePath() {
        let references = MediaStoreOutputParser.thumbnailReferences(
            videoOutput: "Row: 0 _id=7, _data=/storage/emulated/0/DCIM/Camera/VID 7.mp4",
            thumbnailOutput: "Row: 0 _id=41, video_id=7, _data=/storage/emulated/0/DCIM/.thumbnails/41.jpg"
        )

        XCTAssertEqual(
            references["/sdcard/DCIM/Camera/VID 7.mp4"],
            VideoThumbnailReference(
                contentURI: "content://media/external/video/thumbnails/41",
                remotePath: "/sdcard/DCIM/.thumbnails/41.jpg"
            )
        )
    }

    func testIgnoresIncompleteRowsAndHandlesDuplicateVideoIDs() {
        let references = MediaStoreOutputParser.thumbnailReferences(
            videoOutput: """
            Row: 0 _id=7, _data=/storage/emulated/0/DCIM/old.mp4
            Row: 1 _id=7, _data=/storage/emulated/0/DCIM/new.mp4
            Row: 2 _data=/storage/emulated/0/DCIM/missing-id.mp4
            """,
            thumbnailOutput: """
            Row: 0 _id=90, video_id=7, _data=
            Row: 1 _id=91, _data=/storage/emulated/0/DCIM/.thumbnails/orphan.jpg
            """
        )

        XCTAssertNil(references["/sdcard/DCIM/old.mp4"])
        XCTAssertEqual(
            references["/sdcard/DCIM/new.mp4"],
            VideoThumbnailReference(
                contentURI: "content://media/external/video/thumbnails/90",
                remotePath: nil
            )
        )
    }
}
