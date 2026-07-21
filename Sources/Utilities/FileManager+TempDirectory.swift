import Foundation

// MARK: - FileManager 临时目录管理

extension FileManager {
    /// 为导入会话创建临时目录
    static func createSessionTempDirectory(sessionID: String = UUID().uuidString) -> URL {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("com.livephoto.oppo-importer")
            .appendingPathComponent(sessionID)

        try? FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
        return baseURL
    }

    /// 清理指定会话的临时文件
    static func cleanupSessionDirectory(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// 清理所有过期的临时目录
    static func cleanupAllTempDirectories() {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("com.livephoto.oppo-importer")

        guard let contents = try? FileManager.default
            .contentsOfDirectory(at: baseURL, includingPropertiesForKeys: [.creationDateKey])
        else { return }

        let oneDayAgo = Date().addingTimeInterval(-86400)
        for url in contents {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let creationDate = attrs[.creationDate] as? Date,
               creationDate < oneDayAgo {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
