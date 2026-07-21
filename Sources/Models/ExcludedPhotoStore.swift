import Foundation

/// 持久化存储"永不导入"的照片路径
struct ExcludedPhotoStore {
    private static let key = "com.livephoto.oppo-importer.excluded"

    /// 获取所有已排除的路径
    static func all() -> Set<String> {
        guard let data = UserDefaults.standard.data(forKey: key),
              let paths = try? JSONDecoder().decode(Set<String>.self, from: data) else {
            return []
        }
        return paths
    }

    /// 添加路径到排除列表
    static func add(_ path: String) {
        var paths = all()
        paths.insert(path)
        save(paths)
    }

    /// 从排除列表移除
    static func remove(_ path: String) {
        var paths = all()
        paths.remove(path)
        save(paths)
    }

    /// 清空所有
    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static func save(_ paths: Set<String>) {
        guard let data = try? JSONEncoder().encode(paths) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
