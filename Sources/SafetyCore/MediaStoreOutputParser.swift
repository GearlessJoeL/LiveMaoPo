import Foundation

public struct VideoThumbnailReference: Equatable, Sendable {
    public let contentURI: String
    public let remotePath: String?

    public init(contentURI: String, remotePath: String?) {
        self.contentURI = contentURI
        self.remotePath = remotePath
    }
}

public enum MediaStoreOutputParser {
    /// Parses Android's `content query` output without splitting values that contain spaces or commas.
    public static func rows(from output: String) -> [[String: String]] {
        let pattern = #"(?:^|,\s+)([A-Za-z0-9_]+)="#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        return output.components(separatedBy: .newlines).compactMap { rawLine in
            let line = rawLine.replacingOccurrences(
                of: #"^\s*Row:\s*\d+\s*"#,
                with: "",
                options: .regularExpression
            )
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            let matches = regex.matches(in: line, range: range)
            guard !matches.isEmpty else { return nil }

            var row: [String: String] = [:]
            for (index, match) in matches.enumerated() {
                guard let keyRange = Range(match.range(at: 1), in: line),
                      let matchRange = Range(match.range, in: line) else { continue }
                let valueStart = matchRange.upperBound
                let valueEnd: String.Index
                if index + 1 < matches.count,
                   let nextRange = Range(matches[index + 1].range, in: line) {
                    valueEnd = nextRange.lowerBound
                } else {
                    valueEnd = line.endIndex
                }
                let value = line[valueStart..<valueEnd]
                    .trimmingCharacters(in: CharacterSet(charactersIn: ", "))
                row[String(line[keyRange])] = value
            }
            return row.isEmpty ? nil : row
        }
    }

    public static func normalizedStoragePath(_ path: String) -> String {
        for prefix in ["/storage/emulated/0/", "/storage/self/primary/"] where path.hasPrefix(prefix) {
            return "/sdcard/" + path.dropFirst(prefix.count)
        }
        return path
    }

    public static func thumbnailReferences(
        videoOutput: String,
        thumbnailOutput: String
    ) -> [String: VideoThumbnailReference] {
        var videoPathsByID: [String: String] = [:]
        for row in rows(from: videoOutput) {
            guard let id = row["_id"], let path = row["_data"], !path.isEmpty else { continue }
            videoPathsByID[id] = normalizedStoragePath(path)
        }

        var result: [String: VideoThumbnailReference] = [:]
        for row in rows(from: thumbnailOutput) {
            guard let thumbnailID = row["_id"],
                  let videoID = row["video_id"],
                  let videoPath = videoPathsByID[videoID] else { continue }
            let remotePath = row["_data"].flatMap { $0.isEmpty ? nil : normalizedStoragePath($0) }
            result[videoPath] = VideoThumbnailReference(
                contentURI: "content://media/external/video/thumbnails/\(thumbnailID)",
                remotePath: remotePath
            )
        }
        return result
    }
}
