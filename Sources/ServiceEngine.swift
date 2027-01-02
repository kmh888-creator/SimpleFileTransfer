import Foundation

// =====================================================================
// 统一局域网服务（v3.0.0）：
// 传文件、文档协作、聊天、文件共享、内网测速、查找响铃共用同一个 TCP 服务（端口 48970）。
// 这里以扩展的形式提供服务端命令处理与客户端调用，全部是原生 JSON 协议，不含任何 HTML / 网页服务。
// =====================================================================

extension TransferEngine {

    static let appVersion = "3.0.0"

    // =====================================================================
    // 健康检测（启动全屏门槛用）
    // =====================================================================

    /// 探测本机统一服务是否在线：连接 127.0.0.1:48970 发送 health，收到 health_ok 即在线
    func pingLocalNow() -> Bool {
        guard var data = try? JSONSerialization.data(withJSONObject: ["type": "health"]) else { return false }
        data.append(10)
        guard let fd = connectTcp(ip: "127.0.0.1", port: TransferEngine.tcpPort, timeoutSeconds: 1) else { return false }
        defer { close(fd) }
        setTimeout(fd: fd, seconds: 1, receive: true)
        guard writeAll(fd: fd, data: data) else { return false }
        let res = readHeaderLine(fd: fd)
        guard let line = res.line, let d = line.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["type"] as? String) == "health_ok"
    }

    // =====================================================================
    // 服务端：文档协作 / 文件共享命令处理
    // =====================================================================

    func handleServiceCommand(fd: Int32, obj: [String: Any]) {
        guard authPeerForService(obj) != nil else {
            _ = writeLine(fd: fd, ["type": "reject", "reason": "unpaired"])
            return
        }
        let kind = obj["type"] as? String ?? ""
        switch kind {
        case "docs_list":
            let arr: [[String: Any]] = DocStore.shared.list().map { m in
                [
                    "id": m.id,
                    "title": m.title,
                    "updatedAt": NSNumber(value: m.updatedAt),
                    "rev": m.rev,
                    "size": m.size
                ]
            }
            _ = writeLine(fd: fd, ["type": "docs_list_ok", "docs": arr])
        case "doc_get":
            let id = obj["id"] as? String ?? ""
            if let d = DocStore.shared.get(id) {
                _ = writeLine(fd: fd, ["type": "doc_get_ok", "doc": docDict(d)])
            } else {
                _ = writeLine(fd: fd, ["type": "doc_err", "reason": "notfound"])
            }
        case "doc_put":
            let id = obj["id"] as? String ?? ""
            if let saved = DocStore.shared.save(id, title: obj["title"] as? String, content: obj["content"] as? String) {
                _ = writeLine(fd: fd, ["type": "doc_put_ok", "doc": docDict(saved)])
            } else {
                _ = writeLine(fd: fd, ["type": "doc_err", "reason": "notfound"])
            }
        case "doc_delete":
            let ok = DocStore.shared.delete(obj["id"] as? String ?? "")
            _ = writeLine(fd: fd, ["type": "doc_delete_ok", "ok": ok])
        case "share_list":
            ShareStore.shared.refresh()
            let arr: [[String: Any]] = ShareStore.shared.list().map { f in
                ["name": f.name, "size": NSNumber(value: f.size), "mtime": NSNumber(value: f.mtime)]
            }
            _ = writeLine(fd: fd, ["type": "share_list_ok", "files": arr])
        case "share_delete":
            let ok = ShareStore.shared.delete(obj["name"] as? String ?? "")
            _ = writeLine(fd: fd, ["type": "share_delete_ok", "ok": ok])
        case "share_download":
            handleShareDownload(fd: fd, obj: obj)
        case "share_upload":
            handleShareUpload(fd: fd, obj: obj)
        default:
            break
        }
    }

    private func authPeerForService(_ obj: [String: Any]) -> PairedDevice? {
        let fromId = obj["fromId"] as? String ?? ""
        let token = obj["token"] as? String ?? ""
        guard let peer = store.find(fromId), peer.token == token else { return nil }
        return peer
    }

    private func docDict(_ d: Doc) -> [String: Any] {
        return [
            "id": d.id,
            "title": d.title,
            "content": d.content,
            "updatedAt": NSNumber(value: d.updatedAt),
            "rev": d.rev
        ]
    }

    private func handleShareDownload(fd: Int32, obj: [String: Any]) {
        let name = obj["name"] as? String ?? ""
        guard let url = ShareStore.shared.fileURL(name),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let sizeNum = attrs[.size] as? NSNumber,
              let fh = try? FileHandle(forReadingFrom: url) else {
            _ = writeLine(fd: fd, ["type": "share_err", "reason": "notfound"])
            return
        }
        defer { try? fh.close() }
        let size = sizeNum.int64Value
        setTimeout(fd: fd, seconds: 30, receive: false)
        guard writeLine(fd: fd, ["type": "share_download_ok", "name": url.lastPathComponent, "size": NSNumber(value: size)]) else { return }
        while true {
            let maybe: Data? = try? fh.read(upToCount: 65536)
            guard let chunk = maybe, !chunk.isEmpty else { break }
            if !writeAll(fd: fd, data: chunk) { break }
        }
    }

    private func handleShareUpload(fd: Int32, obj: [String: Any]) {
        guard let sizeNum = obj["size"] as? NSNumber else {
            _ = writeLine(fd: fd, ["type": "share_err", "reason": "bad"])
            return
        }
        let size = sizeNum.int64Value
        let maxShare: Int64 = 2 * 1024 * 1024 * 1024
        if size < 0 || size > maxShare {
            _ = writeLine(fd: fd, ["type": "share_err", "reason": "bad"])
            return
        }
        let rawName = obj["name"] as? String ?? "未命名文件"
        let share = ShareStore.shared
        let fname = share.uniqueName(share.sanitizeName(rawName))
        let target = share.dir.appendingPathComponent(fname)
        guard writeLine(fd: fd, ["type": "share_upload_ok", "name": fname]) else { return }
        FileManager.default.createFile(atPath: target.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: target) else {
            _ = writeLine(fd: fd, ["type": "share_err", "reason": "io"])
            return
        }
        setTimeout(fd: fd, seconds: 30, receive: true)
        let bufSize = 65536
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { buf.deallocate() }
        var remaining = size
        var ok = true
        while remaining > 0 {
            let want = remaining < Int64(bufSize) ? Int(remaining) : bufSize
            let n = recv(fd, buf, want, 0)
            if n < 0 {
                if errno == EINTR { continue }
                ok = false
                break
            }
            if n == 0 { ok = false; break }
            do {
                try fh.write(contentsOf: Data(bytes: buf, count: n))
            } catch {
                ok = false
                break
            }
            remaining -= Int64(n)
        }
        try? fh.close()
        if ok && remaining == 0 {
            share.refresh()
            _ = writeLine(fd: fd, ["type": "share_upload_done", "name": fname, "size": NSNumber(value: size)])
        } else {
            try? FileManager.default.removeItem(at: target)
            _ = writeLine(fd: fd, ["type": "share_err", "reason": "io"])
        }
    }

    // =====================================================================
    // 客户端：向已配对设备读写文档 / 共享文件（同步阻塞，请放在后台队列调用）
    // =====================================================================

    private func ask(_ device: PairedDevice, _ payload: [String: Any], timeoutSeconds: Int = 8) -> [String: Any]? {
        var p = payload
        p["fromId"] = store.deviceId
        p["token"] = device.token
        return sendCommand(device: device, payload: p, timeoutSeconds: timeoutSeconds)
    }

    private func parseDocDict(_ o: [String: Any]) -> Doc? {
        guard let id = o["id"] as? String, !id.isEmpty else { return nil }
        let rawTitle = o["title"] as? String ?? ""
        let content = o["content"] as? String ?? ""
        let updatedAt = (o["updatedAt"] as? NSNumber)?.doubleValue ?? 0
        let rev = (o["rev"] as? NSNumber)?.intValue ?? 1
        return Doc(id: id, title: rawTitle.isEmpty ? "未命名文档" : rawTitle, content: content, updatedAt: updatedAt, rev: rev)
    }

    func listRemoteDocsSync(_ device: PairedDevice) -> [DocMeta]? {
        guard let reply = ask(device, ["type": "docs_list"]), (reply["type"] as? String) == "docs_list_ok" else { return nil }
        let arr = reply["docs"] as? [[String: Any]] ?? []
        var list: [DocMeta] = []
        for o in arr {
            guard let id = o["id"] as? String, !id.isEmpty else { continue }
            let rawTitle = o["title"] as? String ?? ""
            let updatedAt = (o["updatedAt"] as? NSNumber)?.doubleValue ?? 0
            let rev = (o["rev"] as? NSNumber)?.intValue ?? 1
            let size = (o["size"] as? NSNumber)?.intValue ?? 0
            list.append(DocMeta(id: id, title: rawTitle.isEmpty ? "未命名文档" : rawTitle, updatedAt: updatedAt, rev: rev, size: size))
        }
        return list
    }

    func getRemoteDocSync(_ device: PairedDevice, id: String) -> Doc? {
        guard let reply = ask(device, ["type": "doc_get", "id": id]),
              (reply["type"] as? String) == "doc_get_ok",
              let d = reply["doc"] as? [String: Any] else { return nil }
        return parseDocDict(d)
    }

    func putRemoteDocSync(_ device: PairedDevice, id: String, title: String, content: String) -> Doc? {
        guard let reply = ask(device, ["type": "doc_put", "id": id, "title": title, "content": content]),
              (reply["type"] as? String) == "doc_put_ok",
              let d = reply["doc"] as? [String: Any] else { return nil }
        return parseDocDict(d)
    }

    /// 离开编辑页时在后台完成最后一次保存，不随界面销毁而取消
    func putRemoteDocAsync(_ device: PairedDevice, id: String, title: String, content: String) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            _ = self?.putRemoteDocSync(device, id: id, title: title, content: content)
        }
    }

    func deleteRemoteDocSync(_ device: PairedDevice, id: String) -> Bool {
        guard let reply = ask(device, ["type": "doc_delete", "id": id]),
              (reply["type"] as? String) == "doc_delete_ok" else { return false }
        return (reply["ok"] as? Bool) ?? false
    }

    func listRemoteSharesSync(_ device: PairedDevice) -> [ShareFile]? {
        guard let reply = ask(device, ["type": "share_list"]), (reply["type"] as? String) == "share_list_ok" else { return nil }
        let arr = reply["files"] as? [[String: Any]] ?? []
        var list: [ShareFile] = []
        for o in arr {
            guard let name = o["name"] as? String, !name.isEmpty else { continue }
            let size = (o["size"] as? NSNumber)?.int64Value ?? 0
            let mtime = (o["mtime"] as? NSNumber)?.doubleValue ?? 0
            list.append(ShareFile(name: name, size: size, mtime: mtime))
        }
        return list
    }

    func downloadRemoteShare(_ device: PairedDevice, name: String, onProgress: @escaping (Int64, Int64, String) -> Void, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let result = self.doDownloadRemoteShare(device, name: name) { done, total in
                onProgress(done, total, name)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func doDownloadRemoteShare(_ device: PairedDevice, name: String, onProgress: (Int64, Int64) -> Void) -> String? {
        guard var data = try? JSONSerialization.data(withJSONObject: [
            "type": "share_download",
            "fromId": store.deviceId,
            "token": device.token,
            "name": name
        ]) else { return nil }
        data.append(10)
        guard let fd = connectTcp(ip: device.ip, port: UInt16(clamping: device.port), timeoutSeconds: 5) else { return nil }
        defer { close(fd) }
        setTimeout(fd: fd, seconds: 15, receive: true)
        guard writeAll(fd: fd, data: data) else { return nil }
        let res = readHeaderLine(fd: fd)
        guard let line = res.line, let d = line.data(using: .utf8),
              let reply = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              (reply["type"] as? String) == "share_download_ok" else { return nil }
        let size = (reply["size"] as? NSNumber)?.int64Value ?? -1
        let fname = (reply["name"] as? String) ?? name
        guard let saved = FileSaver.create(fileName: fname.isEmpty ? name : fname) else { return nil }
        guard let fh = try? FileHandle(forWritingTo: saved.url) else {
            FileSaver.delete(saved.url)
            return nil
        }
        let bufSize = 65536
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { buf.deallocate() }
        var done: Int64 = 0
        setTimeout(fd: fd, seconds: 20, receive: true)
        onProgress(0, size)
        var failed = false
        while size < 0 || done < size {
            let want = size < 0 ? bufSize : (size - done < Int64(bufSize) ? Int(size - done) : bufSize)
            if want <= 0 { break }
            let n = recv(fd, buf, want, 0)
            if n < 0 {
                if errno == EINTR { continue }
                failed = true
                break
            }
            if n == 0 { break }
            do {
                try fh.write(contentsOf: Data(bytes: buf, count: n))
            } catch {
                failed = true
                break
            }
            done += Int64(n)
            onProgress(done, size)
        }
        try? fh.close()
        if failed || (size >= 0 && done != size) {
            FileSaver.delete(saved.url)
            return nil
        }
        return saved.displayPath
    }

    func uploadToRemoteShare(_ device: PairedDevice, fileURL: URL, name: String, onProgress: @escaping (Int64, Int64, String) -> Void, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let result = self.doUploadToRemoteShare(device, fileURL: fileURL, name: name) { done, total in
                onProgress(done, total, name)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func doUploadToRemoteShare(_ device: PairedDevice, fileURL: URL, name: String, onProgress: (Int64, Int64) -> Void) -> String? {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }
        guard let fh = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? fh.close() }
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard let fd = connectTcp(ip: device.ip, port: UInt16(clamping: device.port), timeoutSeconds: 5) else { return nil }
        defer { close(fd) }
        setTimeout(fd: fd, seconds: 15, receive: true)
        guard var data = try? JSONSerialization.data(withJSONObject: [
            "type": "share_upload",
            "fromId": store.deviceId,
            "token": device.token,
            "name": name,
            "size": NSNumber(value: size)
        ]) else { return nil }
        data.append(10)
        guard writeAll(fd: fd, data: data) else { return nil }
        let res = readHeaderLine(fd: fd)
        guard let line = res.line, let d = line.data(using: .utf8),
              let reply = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              (reply["type"] as? String) == "share_upload_ok" else { return nil }
        let savedName = reply["name"] as? String ?? name
        var done: Int64 = 0
        onProgress(0, size)
        while true {
            let maybe: Data? = try? fh.read(upToCount: 65536)
            guard let chunk = maybe, !chunk.isEmpty else { break }
            if !writeAll(fd: fd, data: chunk) { return nil }
            done += Int64(chunk.count)
            onProgress(done, size)
        }
        if done != size { return nil }
        let ack = readHeaderLine(fd: fd)
        guard let aLine = ack.line, let ad = aLine.data(using: .utf8),
              let aObj = (try? JSONSerialization.jsonObject(with: ad)) as? [String: Any],
              (aObj["type"] as? String) == "share_upload_done" else { return nil }
        return aObj["name"] as? String ?? savedName
    }
}

/// 启动门槛用的服务状态监测器：每秒对本机统一服务做一次健康检查
final class ServiceMonitor: ObservableObject {
    static let shared = ServiceMonitor()

    @Published var online: Bool = false

    private var started = false
    private let lock = NSLock()

    func start() {
        lock.lock()
        if started {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while true {
                let ok = TransferEngine.shared.pingLocalNow()
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if self.online != ok {
                        self.online = ok
                    }
                }
                Thread.sleep(forTimeInterval: 1.0)
            }
        }
    }
}
