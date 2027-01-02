import Foundation

struct ShareFile: Identifiable, Equatable {
    let name: String
    let size: Int64
    let mtime: Double
    var id: String { name }
}

/// 文件共享站目录：浏览器上传/下载与 App 端「添加文件」都落在这里
/// 目录位于「文件」App → 我的 iPhone → 局域网工具箱 → 共享文件
final class ShareStore: ObservableObject {
    static let shared = ShareStore()

    @Published var files: [ShareFile] = []

    private let lock = NSLock()
    let dir: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("共享文件", isDirectory: true)
        dir = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        refresh()
    }

    func list() -> [ShareFile] {
        lock.lock()
        defer { lock.unlock() }
        return files
    }

    func refresh() {
        lock.lock()
        var result: [ShareFile] = []
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) {
            for url in items {
                if url.lastPathComponent.hasPrefix(".") { continue }
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { continue }
                let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = Int64(vals?.fileSize ?? 0)
                let mtime = (vals?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000.0
                result.append(ShareFile(name: url.lastPathComponent, size: size, mtime: mtime))
            }
        }
        result.sort { $0.mtime > $1.mtime }
        let snapshot = result
        lock.unlock()
        if Thread.isMainThread {
            files = snapshot
        } else {
            DispatchQueue.main.async {
                self.files = snapshot
            }
        }
    }

    /// 校验来自 URL 的文件名，拒绝路径穿越
    func fileURL(_ name: String) -> URL? {
        if name.isEmpty || name.count > 200 { return nil }
        if name.hasPrefix(".") { return nil }
        if name.contains("/") || name.contains("\\") || name.contains("..") { return nil }
        for scalar in name.unicodeScalars where scalar.value < 32 { return nil }
        return dir.appendingPathComponent(name)
    }

    func sanitizeName(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        for scalar in trimmed.unicodeScalars where !bad.contains(scalar) {
            result.unicodeScalars.append(scalar)
        }
        if result.isEmpty || result == "." || result == ".." {
            result = "未命名文件"
        }
        if result.hasPrefix(".") {
            result = "file" + result
        }
        if result.count > 180 {
            result = String(result.prefix(180))
        }
        return result
    }

    func uniqueName(_ name: String) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            return name
        }
        let ns = name as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        var i = 1
        while true {
            let candidate = ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"
            if !fm.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
                return candidate
            }
            i += 1
        }
    }

    /// 把「文件」选择器选中的文件复制到共享目录
    func addFromURL(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = uniqueName(sanitizeName(url.lastPathComponent))
        let target = dir.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: url, to: target)
            refresh()
            return name
        } catch {
            return nil
        }
    }

    func delete(_ name: String) -> Bool {
        guard let url = fileURL(name) else { return false }
        let ok: Bool
        do {
            try FileManager.default.removeItem(at: url)
            ok = true
        } catch {
            ok = false
        }
        refresh()
        return ok
    }
}
