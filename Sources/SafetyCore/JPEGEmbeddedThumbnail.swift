import Foundation

/// Extracts the JPEG thumbnail referenced by the EXIF IFD1 directory.
/// All offsets are validated before access because camera metadata is untrusted input.
public enum JPEGEmbeddedThumbnail {
    public static func extract(from data: Data) -> Data? {
        guard data.count >= 4, data[0] == 0xff, data[1] == 0xd8 else { return nil }

        var cursor = 2
        while cursor + 4 <= data.count {
            guard data[cursor] == 0xff else { return nil }
            while cursor < data.count, data[cursor] == 0xff { cursor += 1 }
            guard cursor < data.count else { return nil }

            let marker = data[cursor]
            cursor += 1
            if marker == 0xda || marker == 0xd9 { break }
            if marker == 0x01 || (0xd0...0xd7).contains(marker) { continue }

            guard let segmentLength = readUInt16(data, at: cursor, littleEndian: false),
                  segmentLength >= 2 else { return nil }
            let payloadStart = cursor + 2
            let payloadLength = Int(segmentLength) - 2
            guard payloadStart <= data.count,
                  payloadLength <= data.count - payloadStart else { return nil }

            if marker == 0xe1,
               payloadLength >= 14,
               data[payloadStart..<(payloadStart + 6)] == Data([0x45, 0x78, 0x69, 0x66, 0, 0]),
               let thumbnail = extractFromTIFF(data, tiffStart: payloadStart + 6) {
                return thumbnail
            }

            cursor = payloadStart + payloadLength
        }
        return nil
    }

    private static func extractFromTIFF(_ data: Data, tiffStart: Int) -> Data? {
        guard tiffStart >= 0, tiffStart + 8 <= data.count else { return nil }
        let byteOrder = (data[tiffStart], data[tiffStart + 1])
        let littleEndian: Bool
        switch byteOrder {
        case (0x49, 0x49): littleEndian = true
        case (0x4d, 0x4d): littleEndian = false
        default: return nil
        }

        guard readUInt16(data, at: tiffStart + 2, littleEndian: littleEndian) == 42,
              let firstIFDOffset = readUInt32(data, at: tiffStart + 4, littleEndian: littleEndian) else {
            return nil
        }

        var ifdOffset = Int(firstIFDOffset)
        var visited = Set<Int>()
        for _ in 0..<4 {
            guard ifdOffset > 0, visited.insert(ifdOffset).inserted,
                  let directory = readIFD(
                    data,
                    tiffStart: tiffStart,
                    offset: ifdOffset,
                    littleEndian: littleEndian
                  ) else { return nil }

            if let thumbnailOffset = directory.thumbnailOffset,
               let thumbnailLength = directory.thumbnailLength,
               thumbnailOffset >= 0,
               thumbnailLength > 0,
               thumbnailOffset <= data.count - tiffStart,
               thumbnailLength <= data.count - tiffStart - thumbnailOffset {
                let start = tiffStart + thumbnailOffset
                let end = start + thumbnailLength
                let thumbnail = Data(data[start..<end])
                guard thumbnail.count >= 4,
                      thumbnail[0] == 0xff, thumbnail[1] == 0xd8,
                      let jpegEnd = lastJPEGEnd(in: thumbnail) else { return nil }
                // Some OPPO files include zero padding in ThumbnailLength. Trim it
                // so ImageIO receives a canonical JPEG ending at the EOI marker.
                return Data(thumbnail[0...jpegEnd])
            }

            ifdOffset = directory.nextOffset
        }
        return nil
    }

    private struct IFDResult {
        let thumbnailOffset: Int?
        let thumbnailLength: Int?
        let nextOffset: Int
    }

    private static func readIFD(
        _ data: Data,
        tiffStart: Int,
        offset: Int,
        littleEndian: Bool
    ) -> IFDResult? {
        guard offset >= 0, offset <= data.count - tiffStart else { return nil }
        let start = tiffStart + offset
        guard let entryCount = readUInt16(data, at: start, littleEndian: littleEndian) else { return nil }
        let count = Int(entryCount)
        guard count <= 1_024 else { return nil }
        let entriesStart = start + 2
        guard count <= (data.count - entriesStart - 4) / 12 else { return nil }

        var thumbnailOffset: Int?
        var thumbnailLength: Int?
        for index in 0..<count {
            let entry = entriesStart + index * 12
            guard let tag = readUInt16(data, at: entry, littleEndian: littleEndian),
                  let type = readUInt16(data, at: entry + 2, littleEndian: littleEndian),
                  let valueCount = readUInt32(data, at: entry + 4, littleEndian: littleEndian),
                  type == 4, valueCount == 1,
                  let value = readUInt32(data, at: entry + 8, littleEndian: littleEndian) else {
                continue
            }
            if tag == 0x0201 { thumbnailOffset = Int(value) }
            if tag == 0x0202 { thumbnailLength = Int(value) }
        }

        let nextPosition = entriesStart + count * 12
        guard let nextOffset = readUInt32(data, at: nextPosition, littleEndian: littleEndian) else {
            return nil
        }
        return IFDResult(
            thumbnailOffset: thumbnailOffset,
            thumbnailLength: thumbnailLength,
            nextOffset: Int(nextOffset)
        )
    }

    private static func readUInt16(_ data: Data, at offset: Int, littleEndian: Bool) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        if littleEndian {
            return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func lastJPEGEnd(in data: Data) -> Int? {
        guard data.count >= 4 else { return nil }
        for index in stride(from: data.count - 1, through: 3, by: -1) {
            if data[index - 1] == 0xff, data[index] == 0xd9 { return index }
        }
        return nil
    }

    private static func readUInt32(_ data: Data, at offset: Int, littleEndian: Bool) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        if littleEndian {
            return UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }
        return (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }
}
