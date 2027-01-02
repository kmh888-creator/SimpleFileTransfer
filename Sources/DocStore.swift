import Foundation

struct DocMeta: Identifiable, Equatable {
    let id: String
    let title: String
    let updatedAt: Double
    let rev: Int
    let size: Int
}

struct Doc {
    let id: String
    let title: String
    let content: String
    let updatedAt: Double
    let rev: Int
}

/// 协作文档存储：每篇文档一个 JSON 文件，网页端与 App 端共用同一份数据
final class DocStore: ObservableObject {
    static let shared = DocStore()

    @Published var docs: [DocMeta] = []

    private let lock = NSLock()
    private let dir: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("docs", isDirectory: true)
        dir = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        refresh()
    }

    private func nowMs() -> Double {
        return Date().timeIntervalSince1970 * 1000.0
    }

    func list() -> [DocMeta] {
        lock.lock()
        defer { lock.unlock() }
        return docs
    }

    func get(_ id: String) -> Doc? {
        guard DocStore.safeId(id) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return parseLocked(id)
    }

    func create(title: String) -> Doc {
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
        lock.lock()
        defer { lock.unlock() }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let doc = Doc(id: id, title: t.isEmpty ? "未命名文档" : t, content: "", updatedAt: nowMs(), rev: 1)
        writeLocked(doc)
        refreshLocked()
        return doc
    }

    func save(_ id: String, title: String?, content: String?) -> Doc? {
        guard DocStore.safeId(id) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let cur = parseLocked(id) else { return nil }
        var newTitle = cur.title
        if let t = title {
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            newTitle = trimmed.isEmpty ? "未命名文档" : trimmed
        }
        let newContent = content ?? cur.content
        let now = max(nowMs(), cur.updatedAt + 1.0)
        let next = Doc(id: cur.id, title: newTitle, content: newContent, updatedAt: now, rev: cur.rev + 1)
        writeLocked(next)
        refreshLocked()
        return next
    }

    func delete(_ id: String) -> Bool {
        guard DocStore.safeId(id) else { return false }
        lock.lock()
        defer { lock.unlock() }
        let url = dir.appendingPathComponent("\(id).json")
        let ok: Bool
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.removeItem(at: url)
                ok = true
            } catch {
                ok = false
            }
        } else {
            ok = false
        }
        refreshLocked()
        return ok
    }

    func refresh() {
        lock.lock()
        refreshLocked()
        lock.unlock()
    }

    private func refreshLocked() {
        var metas: [DocMeta] = []
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for url in items where url.pathExtension == "json" {
                if let d = parseLocked(url.deletingPathExtension().lastPathComponent) {
                    metas.append(DocMeta(id: d.id, title: d.title, updatedAt: d.updatedAt, rev: d.rev, size: d.content.count))
                }
            }
        }
        metas.sort { $0.updatedAt > $1.updatedAt }
        let snapshot = metas
        if Thread.isMainThread {
            docs = snapshot
        } else {
            DispatchQueue.main.async {
                self.docs = snapshot
            }
        }
    }

    private func parseLocked(_ id: String) -> Doc? {
        let url = dir.appendingPathComponent("\(id).json")
        guard let data = try? Data(contentsOf: url),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let titleRaw = obj["title"] as? String ?? ""
        let title = titleRaw.isEmpty ? "未命名文档" : titleRaw
        let content = obj["content"] as? String ?? ""
        let updatedAt = (obj["updatedAt"] as? NSNumber)?.doubleValue ?? 0
        let rev = (obj["rev"] as? NSNumber)?.intValue ?? 1
        return Doc(id: id, title: title, content: content, updatedAt: updatedAt, rev: rev)
    }

    private func writeLocked(_ doc: Doc) {
        let obj: [String: Any] = [
            "title": doc.title,
            "content": doc.content,
            "updatedAt": NSNumber(value: doc.updatedAt),
            "rev": NSNumber(value: doc.rev)
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        let url = dir.appendingPathComponent("\(doc.id).json")
        try? data.write(to: url, options: .atomic)
    }

    private static func safeId(_ id: String) -> Bool {
        if id.isEmpty || id.count > 40 { return false }
        return id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }
}
