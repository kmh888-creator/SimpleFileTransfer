import Foundation
import Darwin

/// 局域网 Web 服务：一个端口同时提供
///  - /docs  文档协作网页（多设备在线编辑）
///  - /files 文件共享站（浏览器上传 / 下载）
final class WebServer: ObservableObject {
    static let shared = WebServer()
    static let defaultPort: UInt16 = 8080

    @Published var running = false
    @Published var port: Int = 8080
    @Published var url = ""
    @Published var error: String?

    let docStore = DocStore.shared
    let shareStore = ShareStore.shared

    private let stateLock = NSLock()
    private var serverFd: Int32 = -1
    private var runningFlag = false

    private init() {}

    func start() {
        stateLock.lock()
        if runningFlag {
            stateLock.unlock()
            return
        }
        runningFlag = true
        stateLock.unlock()
        DispatchQueue.main.async { self.error = nil }
        DispatchQueue.global(qos: .utility).async { self.serveLoop() }
    }

    func stop() {
        stateLock.lock()
        runningFlag = false
        let fd = serverFd
        stateLock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
        }
        DispatchQueue.main.async { self.running = false }
    }

    func toggle() {
        stateLock.lock()
        let isRunning = runningFlag
        stateLock.unlock()
        if isRunning {
            stop()
        } else {
            start()
        }
    }

    // =====================================================================
    // 服务循环
    // =====================================================================

    private func serveLoop() {
        var bound: Int32 = -1
        var chosen = 0
        for p in Int(WebServer.defaultPort)...(Int(WebServer.defaultPort) + 9) {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            if fd < 0 { continue }
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = UInt16(p).bigEndian
            addr.sin_addr.s_addr = INADDR_ANY
            let r = withUnsafePointer(to: &addr) { (ptr: UnsafePointer<sockaddr_in>) -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafePointer<sockaddr>) -> Int32 in
                    bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if r == 0 && listen(fd, 16) == 0 {
                bound = fd
                chosen = p
                break
            }
            close(fd)
        }
        if bound < 0 {
            stateLock.lock()
            runningFlag = false
            stateLock.unlock()
            DispatchQueue.main.async {
                self.error = "无法启动服务：端口 8080-8089 都被占用了"
                self.running = false
            }
            return
        }
        stateLock.lock()
        serverFd = bound
        stateLock.unlock()
        let ip = NetUtils.primaryLanIp() ?? "127.0.0.1"
        DispatchQueue.main.async {
            self.port = chosen
            self.url = "http://\(ip):\(chosen)"
            self.running = true
        }

        while true {
            stateLock.lock()
            let stillRunning = runningFlag
            stateLock.unlock()
            if !stillRunning { break }

            var pfd = pollfd(fd: bound, events: Int16(POLLIN), revents: 0)
            let pr = poll(&pfd, 1, 300)
            if pr <= 0 { continue }
            var caddr = sockaddr_in()
            var clen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &caddr) { (p: UnsafeMutablePointer<sockaddr_in>) -> Int32 in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafeMutablePointer<sockaddr>) -> Int32 in
                    accept(bound, sa, &clen)
                }
            }
            if cfd < 0 { continue }
            var one: Int32 = 1
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 30, tv_usec: 0)
            setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            DispatchQueue.global(qos: .utility).async {
                self.handleClient(cfd)
                close(cfd)
            }
        }
        close(bound)
        stateLock.lock()
        if serverFd == bound { serverFd = -1 }
        runningFlag = false
        stateLock.unlock()
        DispatchQueue.main.async {
            self.running = false
        }
    }

    // =====================================================================
    // 请求处理
    // =====================================================================

    private func handleClient(_ fd: Int32) {
        guard let requestLine = readHttpLine(fd: fd) else { return }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true).map { String($0) }
        if parts.count < 2 {
            sendJson(fd: fd, code: 400, obj: ["error": "bad_request"])
            return
        }
        let method = parts[0].uppercased()
        let target = parts[1]
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map { String($0) } ?? target
        var contentLength = -1
        while true {
            guard let line = readHttpLine(fd: fd) else { break }
            if line.isEmpty { break }
            if let idx = line.firstIndex(of: ":") {
                let key = line[line.startIndex..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                if key == "content-length" {
                    contentLength = Int(value) ?? -1
                }
            }
        }

        if method == "GET" && (path == "/" || path == "/index.html") {
            let name = escapeHtml(TransferEngine.shared.store.deviceName)
            let html = WebPages.index
                .replacingOccurrences(of: "__DEVICE__", with: name)
                .replacingOccurrences(of: "__PORT__", with: String(port))
            sendText(fd: fd, code: 200, contentType: "text/html; charset=utf-8", text: html)
            return
        }
        if method == "GET" && (path == "/docs" || path == "/docs/") {
            sendText(fd: fd, code: 200, contentType: "text/html; charset=utf-8", text: WebPages.docs)
            return
        }
        if method == "GET" && (path == "/files" || path == "/files/") {
            sendText(fd: fd, code: 200, contentType: "text/html; charset=utf-8", text: WebPages.files)
            return
        }
        if method == "GET" && path == "/api/info" {
            sendJson(fd: fd, code: 200, obj: ["device": TransferEngine.shared.store.deviceName, "port": port])
            return
        }
        if method == "GET" && path == "/api/docs" {
            sendText(fd: fd, code: 200, contentType: "application/json; charset=utf-8", text: docsJson())
            return
        }
        if method == "POST" && path == "/api/docs" {
            var title = "未命名文档"
            if let body = readBodyAny(fd: fd, contentLength: contentLength, max: MAX_DOC_BODY),
               let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
               let t = obj["title"] as? String {
                title = t
            }
            let doc = docStore.create(title: title)
            sendJson(fd: fd, code: 200, obj: ["id": doc.id])
            return
        }
        if path.hasPrefix("/api/docs/") {
            let id = decodePath(String(path.dropFirst("/api/docs/".count)))
            handleDocsApi(fd: fd, method: method, id: id, contentLength: contentLength)
            return
        }
        if method == "GET" && path == "/api/files" {
            sendText(fd: fd, code: 200, contentType: "application/json; charset=utf-8", text: filesJson())
            return
        }
        if path.hasPrefix("/api/files/") {
            let name = decodePath(String(path.dropFirst("/api/files/".count)))
            if method == "DELETE" {
                let ok = shareStore.delete(name)
                sendJson(fd: fd, code: ok ? 200 : 404, obj: ["ok": ok])
            } else {
                sendJson(fd: fd, code: 405, obj: ["error": "method_not_allowed"])
            }
            return
        }
        if path.hasPrefix("/upload/") && (method == "PUT" || method == "POST") {
            let name = decodePath(String(path.dropFirst("/upload/".count)))
            handleUpload(fd: fd, rawName: name, contentLength: contentLength)
            return
        }
        if path.hasPrefix("/f/") && method == "GET" {
            let name = decodePath(String(path.dropFirst("/f/".count)))
            handleDownload(fd: fd, name: name)
            return
        }
        if method == "OPTIONS" {
            sendResponse(fd: fd, code: 204, contentType: "text/plain", body: Data())
            return
        }
        sendJson(fd: fd, code: 404, obj: ["error": "not_found"])
    }

    private func handleDocsApi(fd: Int32, method: String, id: String, contentLength: Int) {
        if method == "GET" {
            guard let d = docStore.get(id) else {
                sendJson(fd: fd, code: 404, obj: ["error": "not_found"])
                return
            }
            sendJson(fd: fd, code: 200, obj: [
                "id": d.id,
                "title": d.title,
                "content": d.content,
                "updatedAt": d.updatedAt,
                "rev": d.rev
            ])
            return
        }
        if method == "PUT" || method == "POST" {
            if contentLength > MAX_DOC_BODY {
                sendJson(fd: fd, code: 413, obj: ["error": "too_large"])
                return
            }
            guard let body = readBodyAny(fd: fd, contentLength: contentLength, max: MAX_DOC_BODY),
                  let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
                sendJson(fd: fd, code: 400, obj: ["error": "bad_json"])
                return
            }
            let title = obj["title"] as? String
            let content = obj["content"] as? String
            guard let saved = docStore.save(id, title: title, content: content) else {
                sendJson(fd: fd, code: 404, obj: ["error": "not_found"])
                return
            }
            sendJson(fd: fd, code: 200, obj: ["ok": true, "rev": saved.rev, "updatedAt": saved.updatedAt])
            return
        }
        if method == "DELETE" {
            let ok = docStore.delete(id)
            if ok {
                sendJson(fd: fd, code: 200, obj: ["ok": true])
            } else {
                sendJson(fd: fd, code: 404, obj: ["error": "not_found"])
            }
            return
        }
        sendJson(fd: fd, code: 405, obj: ["error": "method_not_allowed"])
    }

    private func handleUpload(fd: Int32, rawName: String, contentLength: Int) {
        if contentLength < 0 {
            sendJson(fd: fd, code: 411, obj: ["error": "length_required"])
            return
        }
        if Int64(contentLength) > MAX_UPLOAD_BYTES {
            sendJson(fd: fd, code: 413, obj: ["error": "too_large"])
            return
        }
        let safe = shareStore.sanitizeName(rawName)
        let target = shareStore.dir.appendingPathComponent(safe)
        FileManager.default.createFile(atPath: target.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: target) else {
            sendJson(fd: fd, code: 500, obj: ["error": "write_failed"])
            return
        }
        var writeOk = true
        var remaining = contentLength
        var buf = [UInt8](repeating: 0, count: 65536)
        while remaining > 0 {
            let want = min(buf.count, remaining)
            let n = buf.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Int in
                recv(fd, raw.baseAddress, want, 0)
            }
            if n < 0 {
                if errno == EINTR { continue }
                writeOk = false
                break
            }
            if n == 0 {
                writeOk = false
                break
            }
            do {
                try fh.write(contentsOf: Data(buf[0..<n]))
            } catch {
                writeOk = false
                break
            }
            remaining -= n
        }
        try? fh.close()
        shareStore.refresh()
        if writeOk {
            sendJson(fd: fd, code: 200, obj: ["ok": true, "name": safe])
        } else {
            sendJson(fd: fd, code: 500, obj: ["error": "write_failed"])
        }
    }

    private func handleDownload(fd: Int32, name: String) {
        guard let fileURL = shareStore.fileURL(name),
              FileManager.default.fileExists(atPath: fileURL.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let sizeNum = attrs[.size] as? NSNumber,
              let fh = try? FileHandle(forReadingFrom: fileURL) else {
            sendJson(fd: fd, code: 404, obj: ["error": "not_found"])
            return
        }
        let size = sizeNum.int64Value
        let encoded = fileURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileURL.lastPathComponent
        let head = "HTTP/1.1 200 OK\r\n" +
            "Content-Type: application/octet-stream\r\n" +
            "Content-Length: \(size)\r\n" +
            "Content-Disposition: attachment; filename*=UTF-8''\(encoded)\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"
        _ = writeAllText(fd: fd, head)
        while true {
            let chunk: Data?
            do {
                chunk = try fh.read(upToCount: 65536)
            } catch {
                break
            }
            guard let c = chunk, !c.isEmpty else { break }
            if !writeAllData(fd: fd, data: c) { break }
        }
        try? fh.close()
    }

    // =====================================================================
    // JSON 构造
    // =====================================================================

    private func docsJson() -> String {
        var arr: [[String: Any]] = []
        for m in docStore.list() {
            arr.append([
                "id": m.id,
                "title": m.title,
                "updatedAt": m.updatedAt,
                "rev": m.rev,
                "size": m.size
            ])
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["docs": arr]),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return "{\"docs\":[]}"
    }

    private func filesJson() -> String {
        shareStore.refresh()
        var arr: [[String: Any]] = []
        for f in shareStore.list() {
            arr.append(["name": f.name, "size": f.size, "mtime": f.mtime])
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["files": arr]),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return "{\"files\":[]}"
    }

    // =====================================================================
    // HTTP 读写工具
    // =====================================================================

    private func readHttpLine(fd: Int32, max: Int = 16 * 1024) -> String? {
        var bytes: [UInt8] = []
        while true {
            var b: UInt8 = 0
            let n = recv(fd, &b, 1, 0)
            if n == 1 {
                if b == 10 { break }
                if b == 13 { continue }
                bytes.append(b)
                if bytes.count > max { return nil }
            } else if n == 0 {
                return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
            } else {
                if errno == EINTR { continue }
                return nil
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func readBodyAny(fd: Int32, contentLength: Int, max: Int) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        if contentLength < 0 {
            while true {
                let n = buf.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Int in
                    recv(fd, raw.baseAddress, raw.count, 0)
                }
                if n < 0 {
                    if errno == EINTR { continue }
                    return nil
                }
                if n == 0 { break }
                data.append(contentsOf: buf[0..<n])
                if data.count > max { return nil }
            }
            return data
        }
        if contentLength > max { return nil }
        var remaining = contentLength
        while remaining > 0 {
            let want = min(buf.count, remaining)
            let n = buf.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Int in
                recv(fd, raw.baseAddress, want, 0)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            data.append(contentsOf: buf[0..<n])
            remaining -= n
        }
        return data
    }

    private func writeAllData(fd: Int32, data: Data) -> Bool {
        var ok = true
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let n = send(fd, base.advanced(by: sent), raw.count - sent, 0)
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    ok = false
                    break
                }
                sent += n
            }
        }
        return ok
    }

    private func writeAllText(fd: Int32, _ text: String) -> Bool {
        guard let data = text.data(using: .utf8) else { return false }
        return writeAllData(fd: fd, data: data)
    }

    private func sendResponse(fd: Int32, code: Int, contentType: String, body: Data) {
        let head = "HTTP/1.1 \(code) \(reasonText(code))\r\n" +
            "Content-Type: \(contentType)\r\n" +
            "Content-Length: \(body.count)\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"
        _ = writeAllText(fd: fd, head)
        _ = writeAllData(fd: fd, data: body)
    }

    private func sendText(fd: Int32, code: Int, contentType: String, text: String) {
        sendResponse(fd: fd, code: code, contentType: contentType, body: text.data(using: .utf8) ?? Data())
    }

    private func sendJson(fd: Int32, code: Int, obj: Any) {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        sendResponse(fd: fd, code: code, contentType: "application/json; charset=utf-8", body: data)
    }

    private func reasonText(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 500: return "Internal Server Error"
        default: return "OK"
        }
    }

    private func decodePath(_ s: String) -> String {
        if !s.contains("%") { return s }
        let bytes = Array(s.utf8)
        var out: [UInt8] = []
        var i = 0
        while i < bytes.count {
            if bytes[i] == 37 && i + 2 < bytes.count {
                let hex = String(bytes: [bytes[i + 1], bytes[i + 2]], encoding: .utf8) ?? ""
                if let v = UInt8(hex, radix: 16) {
                    out.append(v)
                    i += 3
                    continue
                }
            }
            out.append(bytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    private func escapeHtml(_ s: String) -> String {
        return s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private let MAX_DOC_BODY = 2 * 1024 * 1024
    private let MAX_UPLOAD_BYTES: Int64 = 2 * 1024 * 1024 * 1024
}
