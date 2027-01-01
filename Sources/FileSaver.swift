import Foundation

/// 把接收到的文件保存到 App 的 Documents 目录。
/// 由于 Info.plist 开启了 UIFileSharingEnabled / LSSupportsOpeningDocumentsInPlace，
/// 用户可以在系统「文件」App →「我的 iPhone」→「简易文件传输」里看到这些文件。
enum FileSaver {

    struct SavedFile {
        let url: URL
        let displayName: String
        let displayPath: String
    }

    static func create(fileName: String) -> SavedFile? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let safe = sanitize(fileName)
        let finalName = uniqueName(in: docs, name: safe)
        let url = docs.appendingPathComponent(finalName)
        if !FileManager.default.createFile(atPath: url.path, contents: nil) {
            return nil
        }
        return SavedFile(
            url: url,
            displayName: finalName,
            displayPath: "「文件」App → 我的 iPhone → 简易文件传输 → \(finalName)"
        )
    }

    static func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private static func sanitize(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        for scalar in trimmed.unicodeScalars where !bad.contains(scalar) {
            result.unicodeScalars.append(scalar)
        }
        if result.isEmpty || result == "." || result == ".." {
            result = "未命名文件"
        }
        if result.count > 180 {
            result = String(result.prefix(180))
        }
        return result
    }

    private static func uniqueName(in dir: URL, name: String) -> String {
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
}
