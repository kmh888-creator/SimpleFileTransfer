import Foundation
import Darwin

/// 局域网文件传输核心（与 Android 版协议完全一致，可互相配对、互传文件）：
///  - UDP 广播（端口 48971）完成「临时配对码」配对
///  - TCP 连接（端口 48970）完成「发送请求 → 接收/拒绝 → 文件流传输」
final class TransferEngine: ObservableObject {

    static let tcpPort: UInt16 = 48970
    static let udpPort: UInt16 = 48971
    static let codeValidSeconds: TimeInterval = 5 * 60
    static let shared = TransferEngine()

    let store = PairingStore()

    // ---------------- 对 UI 发布的状态 ----------------
    @Published var pairCode: String = TransferEngine.generateCode()
    @Published var pairCodeExpiresAt: Date = Date().addingTimeInterval(TransferEngine.codeValidSeconds)
    @Published var pairingStatus: PairingStatus = .idle
    @Published var sendState: SendState = .idle
    @Published var receiveState: ReceiveState = .idle

    // ---------------- 内部状态 ----------------
    private let stateLock = NSLock()
    private var currentCode: String = ""
    private var currentCodeExpiresAt: Date = Date()
    private var pairingSearchActive = false
    private var started = false

    private let sendLock = NSLock()
    private var sendBusy = false
    private var sendCancelled = false
    private var sendSocketFd: Int32 = -1

    private let ioLock = NSLock()
    private var receiveCancelRequested = false
    private var receiveSocketFd: Int32 = -1

    // 仅在主线程访问
    private var receiveMode = false
    private var pending: PendingOffer?

    private final class PendingOffer {
        let meta: OfferMeta
        let fd: Int32
        let condition = NSCondition()
        var decision: Bool?

        init(meta: OfferMeta, fd: Int32) {
            self.meta = meta
            self.fd = fd
        }

        func decide(_ accept: Bool) {
            condition.lock()
            if decision == nil { decision = accept }
            condition.broadcast()
            condition.unlock()
        }
    }

    private init() {
        currentCode = pairCode
        currentCodeExpiresAt = pairCodeExpiresAt
    }

    // =====================================================================
    // 启动
    // =====================================================================

    func start() {
        stateLock.lock()
        if started {
            stateLock.unlock()
            return
        }
        started = true
        stateLock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in self?.codeTicker() }
        DispatchQueue.global(qos: .utility).async { [weak self] in self?.udpListenerLoop() }
        DispatchQueue.global(qos: .utility).async { [weak self] in self?.tcpServerLoop() }
    }

    private func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private func onMainSync(_ block: () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.sync(execute: block)
        }
    }

    // =====================================================================
    // 配对：临时配对码 + UDP 广播
    // =====================================================================

    static func generateCode() -> String {
        return String(Int.random(in: 100000...999999))
    }

    private func rotateCodeInternal() {
        let code = TransferEngine.generateCode()
        let exp = Date().addingTimeInterval(TransferEngine.codeValidSeconds)
        stateLock.lock()
        currentCode = code
        currentCodeExpiresAt = exp
        stateLock.unlock()
        onMain {
            self.pairCode = code
            self.pairCodeExpiresAt = exp
        }
    }

    func rotatePairCode() {
        let code = TransferEngine.generateCode()
        let exp = Date().addingTimeInterval(TransferEngine.codeValidSeconds)
        stateLock.lock()
        currentCode = code
        currentCodeExpiresAt = exp
        stateLock.unlock()
        pairCode = code
        pairCodeExpiresAt = exp
    }

    private func codeTicker() {
        while true {
            usleep(500_000)
            stateLock.lock()
            let expired = Date() >= currentCodeExpiresAt
            stateLock.unlock()
            if expired {
                rotateCodeInternal()
            }
        }
    }

    private func setPairStatus(_ status: PairingStatus) {
        var searching = false
        if case .searching = status { searching = true }
        stateLock.lock()
        pairingSearchActive = searching
        stateLock.unlock()
        onMain { self.pairingStatus = status }
    }

    private func isPairingSearching() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return pairingSearchActive
    }

    func requestPair(_ rawCode: String) {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.count == 6, code.allSatisfy({ $0.isNumber }) else {
            setPairStatus(.failed("请输入 6 位数字配对码"))
            return
        }
        setPairStatus(.searching)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let payload: [String: Any] = [
                "type": "pair",
                "code": code,
                "id": self.store.deviceId,
                "name": self.store.deviceName,
                "port": Int(TransferEngine.tcpPort)
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
            let targets = NetUtils.broadcastAddresses()
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else {
                self.setPairStatus(.failed("无法创建网络连接"))
                return
            }
            defer { close(fd) }
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
            for _ in 0..<4 {
                if !self.isPairingSearching() { return }
                for ip in targets {
                    self.sendUdp(fd: fd, data: data, ip: ip, port: TransferEngine.udpPort)
                }
                usleep(600_000)
            }
            usleep(3_200_000)
            if self.isPairingSearching() {
                self.setPairStatus(.failed("未找到配对设备：请确认对方已打开 App、两台设备连接同一个 Wi-Fi，且配对码正确"))
            }
        }
    }

    func removePairedDevice(_ id: String) {
        store.remove(id)
    }

    private func sendUdp(fd: Int32, data: Data, ip: String, port: UInt16) {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr(ip)
        _ = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            withUnsafePointer(to: &addr) { (p: UnsafePointer<sockaddr_in>) -> Int in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafePointer<sockaddr>) -> Int in
                    sendto(fd, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func udpListenerLoop() {
        while true {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            if fd < 0 {
                sleep(1)
                continue
            }
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = TransferEngine.udpPort.bigEndian
            addr.sin_addr.s_addr = INADDR_ANY
            let bindResult = withUnsafePointer(to: &addr) { (p: UnsafePointer<sockaddr_in>) -> Int32 in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafePointer<sockaddr>) -> Int32 in
                    bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if bindResult != 0 {
                close(fd)
                sleep(1)
                continue
            }
            var buf = [UInt8](repeating: 0, count: 8192)
            while true {
                var from = sockaddr_in()
                var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = buf.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Int in
                    withUnsafeMutablePointer(to: &from) { (p: UnsafeMutablePointer<sockaddr_in>) -> Int in
                        p.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafeMutablePointer<sockaddr>) -> Int in
                            recvfrom(fd, raw.baseAddress, raw.count, 0, sa, &fromLen)
                        }
                    }
                }
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    break
                }
                let data = Data(buf[0..<n])
                let ip = Self.ipString(from.sin_addr)
                let port = UInt16(bigEndian: from.sin_port)
                handleUdpPacket(data: data, ip: ip, port: port)
            }
            close(fd)
            sleep(1)
        }
    }

    private static func ipString(_ addr: in_addr) -> String {
        var a = addr
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buf)
    }

    private func handleUdpPacket(data: Data, ip: String, port: UInt16) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let type = obj["type"] as? String ?? ""
        switch type {
        case "pair":
            let id = obj["id"] as? String ?? ""
            let rawName = obj["name"] as? String ?? ""
            let name = rawName.isEmpty ? "未知设备" : rawName
            let code = obj["code"] as? String ?? ""
            let peerPort = (obj["port"] as? NSNumber)?.intValue ?? Int(TransferEngine.tcpPort)
            if id.isEmpty || id == store.deviceId { return }
            stateLock.lock()
            let activeCode = currentCode
            let expires = currentCodeExpiresAt
            stateLock.unlock()
            if code != activeCode || Date() > expires { return }
            let token = UUID().uuidString
            store.upsert(PairedDevice(
                id: id, name: name, ip: ip, port: peerPort,
                token: token, pairedAt: Date().timeIntervalSince1970
            ))
            let reply: [String: Any] = [
                "type": "pair_ok",
                "id": store.deviceId,
                "name": store.deviceName,
                "token": token,
                "port": Int(TransferEngine.tcpPort)
            ]
            if let replyData = try? JSONSerialization.data(withJSONObject: reply) {
                let fd = socket(AF_INET, SOCK_DGRAM, 0)
                if fd >= 0 {
                    sendUdp(fd: fd, data: replyData, ip: ip, port: port)
                    close(fd)
                }
            }
        case "pair_ok":
            guard isPairingSearching() else { return }
            let id = obj["id"] as? String ?? ""
            let rawName = obj["name"] as? String ?? ""
            let name = rawName.isEmpty ? "未知设备" : rawName
            let token = obj["token"] as? String ?? ""
            let peerPort = (obj["port"] as? NSNumber)?.intValue ?? Int(TransferEngine.tcpPort)
            if id.isEmpty || id == store.deviceId || token.isEmpty { return }
            store.upsert(PairedDevice(
                id: id, name: name, ip: ip, port: peerPort,
                token: token, pairedAt: Date().timeIntervalSince1970
            ))
            setPairStatus(.success(deviceName: name, ip: ip))
        default:
            break
        }
    }

    // =====================================================================
    // 底层 socket 工具
    // =====================================================================

    private func setNoSigPipe(_ fd: Int32) {
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    }

    private func setTimeout(fd: Int32, seconds: Int, receive: Bool) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, receive ? SO_RCVTIMEO : SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    private func clearTimeout(fd: Int32, receive: Bool) {
        var tv = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, receive ? SO_RCVTIMEO : SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    private func writeAll(fd: Int32, data: Data) -> Bool {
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

    @discardableResult
    private func writeLine(fd: Int32, _ obj: [String: Any]) -> Bool {
        guard var data = try? JSONSerialization.data(withJSONObject: obj) else { return false }
        data.append(10)
        return writeAll(fd: fd, data: data)
    }

    private struct HeaderReadResult {
        let line: String?
        let timedOut: Bool
    }

    /// 逐字节读取到 '\n' 为止的一行 UTF-8 文本（不会多读，保证后续二进制数据完整）
    private func readHeaderLine(fd: Int32) -> HeaderReadResult {
        var bytes: [UInt8] = []
        while true {
            var b: UInt8 = 0
            let n = recv(fd, &b, 1, 0)
            if n == 1 {
                if b == 10 { break }
                if b == 13 { continue }
                bytes.append(b)
                if bytes.count > 16 * 1024 {
                    return HeaderReadResult(line: nil, timedOut: false)
                }
            } else if n == 0 {
                return HeaderReadResult(line: nil, timedOut: false)
            } else {
                let e = errno
                if e == EINTR { continue }
                if e == EAGAIN {
                    return HeaderReadResult(line: nil, timedOut: true)
                }
                return HeaderReadResult(line: nil, timedOut: false)
            }
        }
        return HeaderReadResult(line: String(decoding: bytes, as: UTF8.self), timedOut: false)
    }

    private func connectTcp(ip: String, port: UInt16, timeoutSeconds: Int) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        setNoSigPipe(fd)
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr(ip)
        let r = withUnsafePointer(to: &addr) { (p: UnsafePointer<sockaddr_in>) -> Int32 in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafePointer<sockaddr>) -> Int32 in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r != 0 {
            if errno != EINPROGRESS {
                close(fd)
                return nil
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let pr = poll(&pfd, 1, Int32(timeoutSeconds * 1000))
            if pr <= 0 {
                close(fd)
                return nil
            }
            var soError: Int32 = 0
            var soLen = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &soLen)
            if soError != 0 {
                close(fd)
                return nil
            }
        }
        _ = fcntl(fd, F_SETFL, flags)
        var one: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    // =====================================================================
    // 发送
    // =====================================================================

    func prepareSend(_ file: OutgoingFile) {
        if case .idle = sendState {
            sendState = .chooseDevice(file)
        } else if case .finished = sendState {
            sendState = .chooseDevice(file)
        }
    }

    func cancelChooseDevice() {
        if case .chooseDevice = sendState {
            sendState = .idle
        }
    }

    func resetSend() {
        sendLock.lock()
        let busy = sendBusy
        sendLock.unlock()
        if busy { return }
        if case .progress = sendState { return }
        sendState = .idle
    }

    func startSend(_ device: PairedDevice) {
        guard case .chooseDevice(let file) = sendState else { return }
        sendLock.lock()
        if sendBusy {
            sendLock.unlock()
            return
        }
        sendBusy = true
        sendCancelled = false
        sendLock.unlock()

        sendState = .progress(SendProgress(file: file, peer: device, phase: .connecting, bytesDone: 0, speedBps: 0))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.doSend(file: file, device: device)
        }
    }

    func cancelSend() {
        sendLock.lock()
        sendCancelled = true
        let fd = sendSocketFd
        sendSocketFd = -1
        sendLock.unlock()
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
    }

    private func isSendCancelled() -> Bool {
        sendLock.lock()
        defer { sendLock.unlock() }
        return sendCancelled
    }

    private static func rejectDetail(_ reason: String) -> String {
        switch reason {
        case "busy": return "对方正在处理其他传输，请稍后再试"
        case "unpaired": return "对方没有本机的配对信息，请双方重新配对后再发送"
        case "timeout": return "等待对方确认超时：对方未及时处理接收请求"
        case "bad": return "对方无法识别该文件信息"
        default: return "对方拒绝了传输（\(reason.isEmpty ? "未知原因" : reason)）"
        }
    }

    private func doSend(file: OutgoingFile, device: PairedDevice) {
        let startedNs = DispatchTime.now().uptimeNanoseconds
        var fd: Int32 = -1
        var outcome: SendOutcome = .failed
        var detail: String?
        var speed = 0.0
        var lastBytes: Int64 = 0
        var lastTimeNs = startedNs

        func update(_ phase: SendPhase, _ bytes: Int64) {
            let p = SendProgress(file: file, peer: device, phase: phase, bytesDone: bytes, speedBps: speed)
            self.onMain { self.sendState = .progress(p) }
        }

        defer {
            self.sendLock.lock()
            if self.sendSocketFd == fd { self.sendSocketFd = -1 }
            self.sendBusy = false
            self.sendLock.unlock()
            if fd >= 0 { close(fd) }
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - startedNs) / 1_000_000.0
            let result = SendResult(
                outcome: outcome, fileName: file.name, peerName: device.name,
                totalBytes: file.size, elapsedMs: elapsedMs, detail: detail
            )
            self.onMain { self.sendState = .finished(result) }
        }

        if isSendCancelled() {
            outcome = .cancelled
            return
        }
        update(.connecting, 0)
        guard let s = connectTcp(ip: device.ip, port: UInt16(device.port), timeoutSeconds: 6) else {
            if isSendCancelled() {
                outcome = .cancelled
            } else {
                outcome = .failed
                detail = "连接失败：请确认对方已打开 App，且两台设备在同一 Wi-Fi"
            }
            return
        }
        fd = s
        sendLock.lock()
        sendSocketFd = s
        sendLock.unlock()
        if isSendCancelled() {
            outcome = .cancelled
            return
        }

        let offer: [String: Any] = [
            "type": "offer",
            "transferId": UUID().uuidString,
            "fromId": store.deviceId,
            "fromName": store.deviceName,
            "token": device.token,
            "fileName": file.name,
            "size": NSNumber(value: file.size),
            "mime": file.mime
        ]
        guard writeLine(fd: s, offer) else {
            if isSendCancelled() { outcome = .cancelled } else {
                outcome = .failed
                detail = "无法向对方发送请求"
            }
            return
        }
        update(.waitingConfirm, 0)

        setTimeout(fd: s, seconds: 60, receive: true)
        let replyRes = readHeaderLine(fd: s)
        if isSendCancelled() {
            outcome = .cancelled
            return
        }
        guard let replyLine = replyRes.line,
              let replyData = replyLine.data(using: .utf8),
              let reply = (try? JSONSerialization.jsonObject(with: replyData)) as? [String: Any] else {
            if replyRes.timedOut {
                outcome = .failed
                detail = "等待对方确认超时：请让对方打开「接收」界面后重试"
            } else {
                outcome = .failed
                detail = "对方已断开连接"
            }
            return
        }
        let replyType = reply["type"] as? String ?? ""
        if replyType == "reject" {
            let reason = reply["reason"] as? String ?? ""
            if reason == "user" {
                outcome = .rejected
            } else {
                outcome = .failed
                detail = TransferEngine.rejectDetail(reason)
            }
            return
        }
        guard replyType == "accept" else {
            outcome = .failed
            detail = "对方返回了无法识别的响应"
            return
        }
        if isSendCancelled() {
            outcome = .cancelled
            return
        }

        clearTimeout(fd: s, receive: true)

        let scoped = file.url.startAccessingSecurityScopedResource()
        defer { if scoped { file.url.stopAccessingSecurityScopedResource() } }

        guard let stream = InputStream(url: file.url) else {
            outcome = .failed
            detail = "无法读取所选文件"
            return
        }
        stream.open()
        defer { stream.close() }

        let bufSize = 64 * 1024
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { buf.deallocate() }

        update(.sending, 0)
        var done: Int64 = 0
        lastBytes = 0
        lastTimeNs = DispatchTime.now().uptimeNanoseconds
        while true {
            if isSendCancelled() {
                outcome = .cancelled
                return
            }
            let n = stream.read(buf, maxLength: bufSize)
            if n < 0 {
                outcome = .failed
                detail = "读取文件失败：\(stream.streamError?.localizedDescription ?? "未知错误")"
                return
            }
            if n == 0 { break }
            let chunk = Data(bytes: buf, count: n)
            guard writeAll(fd: s, data: chunk) else {
                if isSendCancelled() {
                    outcome = .cancelled
                } else {
                    outcome = .failed
                    detail = "传输中断：连接已断开"
                }
                return
            }
            done += Int64(n)
            let now = DispatchTime.now().uptimeNanoseconds
            if now - lastTimeNs >= 120_000_000 {
                let dt = Double(now - lastTimeNs) / 1e9
                if dt > 0 {
                    let inst = Double(done - lastBytes) / dt
                    speed = speed <= 0 ? inst : speed * 0.6 + inst * 0.4
                }
                update(.sending, done)
                lastBytes = done
                lastTimeNs = now
            }
        }
        update(.sending, done)
        if done != file.size {
            outcome = .failed
            detail = "文件大小在发送过程中发生了变化"
            return
        }

        setTimeout(fd: s, seconds: 20, receive: true)
        let ackRes = readHeaderLine(fd: s)
        if let line = ackRes.line,
           let d = line.data(using: .utf8),
           let ack = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
           (ack["type"] as? String) == "done" {
            outcome = .success
        } else {
            outcome = .failed
            detail = "未收到接收方的保存确认，文件可能没有保存成功"
        }
    }

    // =====================================================================
    // 接收（对 UI 的入口，均在主线程调用）
    // =====================================================================

    func startReceiveMode() {
        receiveMode = true
        if let p = pending {
            receiveState = .offer(p.meta)
        } else {
            receiveState = .waiting
        }
    }

    func leaveReceive() {
        receiveMode = false
        var wasReceiving = false
        if case .receiving = receiveState { wasReceiving = true }
        if wasReceiving {
            ioLock.lock()
            receiveCancelRequested = true
            let fd = receiveSocketFd
            ioLock.unlock()
            if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        }
        receiveState = .idle
    }

    func acceptOffer() {
        guard receiveMode,
              case .offer(let meta) = receiveState,
              let p = pending,
              p.meta.transferId == meta.transferId else { return }
        p.decide(true)
    }

    func rejectOffer() {
        guard receiveMode,
              case .offer(let meta) = receiveState,
              let p = pending,
              p.meta.transferId == meta.transferId else { return }
        p.decide(false)
        let detail = "已拒绝来自「\(p.meta.fromName)」的文件，对方会收到被拒绝的提示"
        receiveState = .finished(ReceiveResult(outcome: .rejected, meta: p.meta, savedPath: nil, savedURL: nil, detail: detail))
    }

    func cancelReceive() {
        ioLock.lock()
        receiveCancelRequested = true
        let fd = receiveSocketFd
        ioLock.unlock()
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
    }

    private func setReceiveIfActive(_ state: ReceiveState) {
        onMain {
            if self.receiveMode {
                self.receiveState = state
            }
        }
    }

    private func installPending(_ p: PendingOffer) -> Bool {
        var installed = false
        onMainSync {
            if self.pending == nil {
                self.pending = p
                installed = true
                if self.receiveMode {
                    switch self.receiveState {
                    case .waiting, .finished:
                        self.receiveState = .offer(p.meta)
                    default:
                        break
                    }
                }
            }
        }
        return installed
    }

    private func clearPending(_ p: PendingOffer) {
        onMainSync {
            if self.pending === p {
                self.pending = nil
            }
        }
    }

    private func isReceiveCancelled() -> Bool {
        ioLock.lock()
        defer { ioLock.unlock() }
        return receiveCancelRequested
    }

    // =====================================================================
    // 接收：TCP 服务
    // =====================================================================

    private func tcpServerLoop() {
        while true {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            if fd < 0 {
                sleep(1)
                continue
            }
            setNoSigPipe(fd)
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = TransferEngine.tcpPort.bigEndian
            addr.sin_addr.s_addr = INADDR_ANY
            let bindResult = withUnsafePointer(to: &addr) { (p: UnsafePointer<sockaddr_in>) -> Int32 in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafePointer<sockaddr>) -> Int32 in
                    bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if bindResult != 0 || listen(fd, 8) != 0 {
                close(fd)
                sleep(1)
                continue
            }
            while true {
                var clientAddr = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let cfd = withUnsafeMutablePointer(to: &clientAddr) { (p: UnsafeMutablePointer<sockaddr_in>) -> Int32 in
                    p.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafeMutablePointer<sockaddr>) -> Int32 in
                        accept(fd, sa, &len)
                    }
                }
                if cfd < 0 {
                    if errno == EINTR { continue }
                    break
                }
                let ip = TransferEngine.ipString(clientAddr.sin_addr)
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    self?.handleIncoming(fd: cfd, remoteIp: ip)
                }
            }
            close(fd)
            sleep(1)
        }
    }

    private func handleIncoming(fd: Int32, remoteIp: String) {
        setNoSigPipe(fd)
        var pendingLocal: PendingOffer?
        defer {
            if let p = pendingLocal {
                clearPending(p)
            }
            ioLock.lock()
            if receiveSocketFd == fd { receiveSocketFd = -1 }
            ioLock.unlock()
            close(fd)
        }

        setTimeout(fd: fd, seconds: 15, receive: true)
        let headerRes = readHeaderLine(fd: fd)
        guard let header = headerRes.line,
              let headerData = header.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: headerData)) as? [String: Any],
              (obj["type"] as? String) == "offer" else { return }

        let fromId = obj["fromId"] as? String ?? ""
        let token = obj["token"] as? String ?? ""
        guard let peer = store.find(fromId), peer.token == token, !fromId.isEmpty else {
            writeLine(fd: fd, ["type": "reject", "reason": "unpaired"])
            return
        }
        guard let sizeNum = obj["size"] as? NSNumber else {
            writeLine(fd: fd, ["type": "reject", "reason": "bad"])
            return
        }
        let size = sizeNum.int64Value
        if size < 0 {
            writeLine(fd: fd, ["type": "reject", "reason": "bad"])
            return
        }
        let rawName = obj["fileName"] as? String ?? ""
        let fileName = rawName.isEmpty ? "未命名文件" : rawName
        let rawMime = obj["mime"] as? String ?? ""
        let mime = rawMime.isEmpty ? "application/octet-stream" : rawMime
        let transferIdRaw = obj["transferId"] as? String ?? ""
        let fromNameRaw = obj["fromName"] as? String ?? ""
        let meta = OfferMeta(
            transferId: transferIdRaw.isEmpty ? UUID().uuidString : transferIdRaw,
            fileName: fileName,
            size: size,
            mime: mime,
            fromId: fromId,
            fromName: fromNameRaw.isEmpty ? peer.name : fromNameRaw
        )

        if !remoteIp.isEmpty && remoteIp != peer.ip {
            store.updateIp(fromId, ip: remoteIp)
        }

        let newPending = PendingOffer(meta: meta, fd: fd)
        guard installPending(newPending) else {
            writeLine(fd: fd, ["type": "reject", "reason": "busy"])
            return
        }
        pendingLocal = newPending

        // 等待用户点「接收」或「拒绝」，最多 60 秒
        let deadline = Date().addingTimeInterval(60)
        newPending.condition.lock()
        while newPending.decision == nil && Date() < deadline {
            _ = newPending.condition.wait(until: deadline)
        }
        let decision = newPending.decision
        newPending.condition.unlock()

        clearPending(newPending)

        if decision == nil {
            writeLine(fd: fd, ["type": "reject", "reason": "timeout"])
            let metaCopy = meta
            onMain {
                if self.receiveMode,
                   case .offer(let m) = self.receiveState,
                   m.transferId == metaCopy.transferId {
                    self.receiveState = .finished(ReceiveResult(
                        outcome: .failed, meta: metaCopy, savedPath: nil, savedURL: nil,
                        detail: "超过 60 秒未处理，已自动拒绝该请求"
                    ))
                }
            }
            return
        }
        if decision == false {
            writeLine(fd: fd, ["type": "reject", "reason": "user"])
            return
        }

        // ---- 用户点了接收：开始落地文件 ----
        ioLock.lock()
        receiveCancelRequested = false
        receiveSocketFd = fd
        ioLock.unlock()

        setTimeout(fd: fd, seconds: 30, receive: true)
        setReceiveIfActive(.receiving(ReceiveProgress(meta: meta, bytesDone: 0, totalBytes: size, speedBps: 0)))
        guard writeLine(fd: fd, ["type": "accept"]) else {
            setReceiveIfActive(.finished(ReceiveResult(
                outcome: .failed, meta: meta, savedPath: nil, savedURL: nil,
                detail: "发送方已取消或断开连接"
            )))
            return
        }
        guard let saved = FileSaver.create(fileName: meta.fileName) else {
            setReceiveIfActive(.finished(ReceiveResult(
                outcome: .failed, meta: meta, savedPath: nil, savedURL: nil,
                detail: "无法创建接收文件"
            )))
            return
        }
        guard let out = OutputStream(url: saved.url, append: false) else {
            FileSaver.delete(saved.url)
            setReceiveIfActive(.finished(ReceiveResult(
                outcome: .failed, meta: meta, savedPath: nil, savedURL: nil,
                detail: "无法写入接收文件"
            )))
            return
        }
        out.open()
        var outClosed = false
        var keepFile = false
        defer {
            if !outClosed { out.close() }
            if !keepFile { FileSaver.delete(saved.url) }
        }

        let bufSize = 64 * 1024
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { buf.deallocate() }

        var done: Int64 = 0
        var lastBytes: Int64 = 0
        var lastTimeNs = DispatchTime.now().uptimeNanoseconds
        var speed = 0.0
        var failureDetail: String?

        receiveLoop: while done < size {
            if isReceiveCancelled() {
                failureDetail = "已取消接收，未保存文件"
                break receiveLoop
            }
            let n = recv(fd, buf, bufSize, 0)
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN {
                    failureDetail = isReceiveCancelled() ? "已取消接收，未保存文件" : "接收超时：连接长时间没有数据"
                } else {
                    failureDetail = isReceiveCancelled() ? "已取消接收，未保存文件" : "接收中断：连接已断开"
                }
                break receiveLoop
            }
            if n == 0 {
                failureDetail = isReceiveCancelled() ? "已取消接收，未保存文件" : "接收中断：发送方中断了传输"
                break receiveLoop
            }
            let remaining = size - done
            let take = n < Int(remaining) ? n : Int(remaining)
            var written = 0
            var writeFailed = false
            while written < take {
                let w = out.write(buf.advanced(by: written), maxLength: take - written)
                if w <= 0 {
                    writeFailed = true
                    break
                }
                written += w
            }
            if writeFailed {
                failureDetail = "写入文件失败，请检查存储空间"
                break receiveLoop
            }
            done += Int64(take)
            let now = DispatchTime.now().uptimeNanoseconds
            if now - lastTimeNs >= 120_000_000 || done == size {
                let dt = Double(now - lastTimeNs) / 1e9
                if dt > 0 {
                    let inst = Double(done - lastBytes) / dt
                    speed = speed <= 0 ? inst : speed * 0.6 + inst * 0.4
                }
                setReceiveIfActive(.receiving(ReceiveProgress(meta: meta, bytesDone: done, totalBytes: size, speedBps: speed)))
                lastBytes = done
                lastTimeNs = now
            }
        }

        if let failure = failureDetail {
            out.close()
            outClosed = true
            let wasCancelled = isReceiveCancelled()
            setReceiveIfActive(.finished(ReceiveResult(
                outcome: wasCancelled ? .cancelled : .failed,
                meta: meta,
                savedPath: nil,
                savedURL: nil,
                detail: wasCancelled ? "已取消接收，未保存文件" : failure
            )))
            return
        }

        out.close()
        outClosed = true
        keepFile = true
        writeLine(fd: fd, ["type": "done", "transferId": meta.transferId])
        setReceiveIfActive(.finished(ReceiveResult(
            outcome: .saved,
            meta: meta,
            savedPath: saved.displayPath,
            savedURL: saved.url,
            detail: "已保存到「\(saved.displayPath)」"
        )))
    }
}
