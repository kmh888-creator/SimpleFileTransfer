import Foundation
import UIKit
import AVFoundation
import CoreMedia
import CoreImage
import ReplayKit

// =====================================================================
// 查看屏幕（屏幕共享）—— 统一局域网服务（TCP 48970）上的原生协议：
//   screen_req  → 对方在 App 内点「允许」并在系统弹窗确认屏幕录制
//               → screen_ok
//               → 连续帧：[4 字节大端长度 + JPEG 字节]，长度为 0 表示对方停止共享
// 只有「已配对」设备（fromId + token 校验通过）才能发起，本质上和传文件共用同一个服务。
// =====================================================================

// MARK: - 模型

struct ScreenIncomingRequest: Identifiable, Equatable {
    let reqId: String
    let fromId: String
    let fromName: String
    var id: String { reqId }
}

enum ScreenIncomingDecision {
    case reject(String)
    case accept
}

enum ScreenSharePhase: Equatable {
    case idle
    case starting(deviceName: String)
    case sharing(deviceName: String)
}

enum ScreenViewPhase: Equatable {
    case idle
    case requesting(deviceName: String)
    case streaming(deviceName: String, width: Int, height: Int, fps: Double, kbps: Double, frames: Int)
}

final class PendingScreenRequest {
    let reqId: String
    let fromId: String
    let fromName: String
    let peer: PairedDevice
    let condition = NSCondition()
    var decision: ScreenIncomingDecision?

    init(reqId: String, fromId: String, fromName: String, peer: PairedDevice) {
        self.reqId = reqId
        self.fromId = fromId
        self.fromName = fromName
        self.peer = peer
    }

    func resolve(_ d: ScreenIncomingDecision) {
        condition.lock()
        if decision == nil { decision = d }
        condition.broadcast()
        condition.unlock()
    }
}

/// 查看会话（查看方持有；取消时关闭 socket 让阻塞的 recv 立刻返回）
final class ScreenViewSession {
    let gen: Int
    let fd: Int32
    private let lock = NSLock()
    private var cancelled = false

    init(gen: Int, fd: Int32) {
        self.gen = gen
        self.fd = fd
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        _ = shutdown(fd, Int32(SHUT_RDWR))
    }
}

// =====================================================================
// 查看屏幕的全局状态中心（@Published 状态必须放在 ObservableObject 类里）
// =====================================================================

final class ScreenMirrorCenter: ObservableObject {
    static let shared = ScreenMirrorCenter()

    /// 本机收到的查看请求（弹出允许/拒绝）
    @Published var incoming: ScreenIncomingRequest?
    /// 本机正在把屏幕共享出去
    @Published var sharePhase: ScreenSharePhase = .idle
    /// 本机正在查看对方屏幕
    @Published var viewPhase: ScreenViewPhase = .idle
    /// 一次性提示（拒绝原因、对方停止共享等）
    @Published var notice: String?
    /// 最新一帧画面
    @Published var frameImage: UIImage?

    private let lock = NSLock()
    private var pending: PendingScreenRequest?
    private var castActive = false
    private var viewGen = 0
    private var viewSession: ScreenViewSession?
    private var viewDeviceName = ""

    private init() {}

    private func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    // MARK: 服务端（本机被查看）

    /// 尝试接受一个查看请求；正在处理其他请求或正在共享时返回 false
    func beginIncoming(reqId: String, fromId: String, fromName: String, peer: PairedDevice) -> Bool {
        lock.lock()
        if pending != nil || castActive {
            lock.unlock()
            return false
        }
        pending = PendingScreenRequest(reqId: reqId, fromId: fromId, fromName: fromName, peer: peer)
        lock.unlock()
        onMain {
            self.incoming = ScreenIncomingRequest(reqId: reqId, fromId: fromId, fromName: fromName)
        }
        return true
    }

    /// 阻塞等待本机用户点「允许」或「拒绝」（最多 timeout 秒）；超时返回 nil
    func waitIncoming(reqId: String, timeout: TimeInterval) -> ScreenIncomingDecision? {
        lock.lock()
        guard let p = pending, p.reqId == reqId else {
            lock.unlock()
            return nil
        }
        lock.unlock()
        let deadline = Date().addingTimeInterval(timeout)
        p.condition.lock()
        while p.decision == nil && Date() < deadline {
            _ = p.condition.wait(until: deadline)
        }
        let d = p.decision
        p.condition.unlock()
        clearIncoming(reqId: reqId)
        return d
    }

    func clearIncoming(reqId: String) {
        lock.lock()
        if pending?.reqId == reqId { pending = nil }
        lock.unlock()
        onMain {
            if self.incoming?.reqId == reqId { self.incoming = nil }
        }
    }

    /// UI 调用：本机用户点了「允许」或「拒绝」
    func respondIncoming(allow: Bool, reason: String = "user") {
        lock.lock()
        let p = pending
        lock.unlock()
        onMain {
            if let p = p, self.incoming?.reqId == p.reqId { self.incoming = nil }
        }
        p?.resolve(allow ? .accept : .reject(reason))
    }

    // MARK: 共享状态

    func setShareStarting(deviceName: String) {
        lock.lock()
        castActive = true
        lock.unlock()
        onMain { self.sharePhase = .starting(deviceName: deviceName) }
    }

    func setShareActive(deviceName: String) {
        lock.lock()
        castActive = true
        lock.unlock()
        onMain { self.sharePhase = .sharing(deviceName: deviceName) }
    }

    func setShareIdle() {
        lock.lock()
        castActive = false
        lock.unlock()
        onMain { self.sharePhase = .idle }
    }

    var isSharingActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return castActive
    }

    // MARK: 查看状态

    /// 开始一次新的查看请求，返回本次会话代号（旧会话自动作废）
    func beginView(deviceName: String) -> Int {
        lock.lock()
        viewGen += 1
        let gen = viewGen
        let old = viewSession
        viewSession = nil
        viewDeviceName = deviceName
        lock.unlock()
        old?.cancel()
        onMain {
            self.notice = nil
            self.frameImage = nil
            self.viewPhase = .requesting(deviceName: deviceName)
        }
        return gen
    }

    func isCurrentView(_ gen: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return gen == viewGen
    }

    func attachViewSession(_ session: ScreenViewSession) {
        lock.lock()
        if session.gen != viewGen {
            lock.unlock()
            session.cancel()
            return
        }
        viewSession = session
        lock.unlock()
    }

    func beginStreaming(gen: Int, deviceName: String) {
        guard isCurrentView(gen) else { return }
        onMain {
            self.viewPhase = .streaming(deviceName: deviceName, width: 0, height: 0, fps: 0, kbps: 0, frames: 0)
        }
    }

    func onFrame(gen: Int, deviceName: String, image: UIImage, fps: Double, kbps: Double, frames: Int) {
        guard isCurrentView(gen) else { return }
        let w = Int(image.size.width * image.scale)
        let h = Int(image.size.height * image.scale)
        onMain {
            guard self.isCurrentView(gen) else { return }
            self.frameImage = image
            self.viewPhase = .streaming(deviceName: deviceName, width: w, height: h, fps: fps, kbps: kbps, frames: frames)
        }
    }

    func finishView(gen: Int, detail: String) {
        lock.lock()
        if gen != viewGen {
            lock.unlock()
            return
        }
        viewGen += 1
        viewSession = nil
        lock.unlock()
        onMain {
            self.viewPhase = .idle
            self.frameImage = nil
            self.notice = detail
        }
    }

    /// 查看方主动停止或取消请求
    func cancelView() {
        lock.lock()
        viewGen += 1
        let s = viewSession
        viewSession = nil
        lock.unlock()
        s?.cancel()
        onMain {
            var wasRequesting = false
            if case .requesting = self.viewPhase { wasRequesting = true }
            var wasStreaming = false
            if case .streaming = self.viewPhase { wasStreaming = true }
            guard wasRequesting || wasStreaming else { return }
            self.viewPhase = .idle
            self.frameImage = nil
            self.notice = wasRequesting ? "已取消查看请求" : "已停止查看"
        }
    }

    func clearNotice() {
        onMain { self.notice = nil }
    }
}

// =====================================================================
// 屏幕采集转发（ReplayKit 应用内录制 → JPEG 帧 → 统一服务 TCP 连接）
// =====================================================================

final class ScreenCaptureRelay {
    static let shared = ScreenCaptureRelay()

    private let recorder = RPScreenRecorder.shared()
    private let ciContext = CIContext(options: nil)
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var deviceName: String = ""
    private var running = false
    private var lastSent: Double = 0
    private var frames = 0

    private init() {}

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    /// 开始屏幕录制；completion(true) 表示系统已开始出帧，false 表示失败/被拒绝
    func start(fd: Int32, deviceName: String, completion: @escaping (Bool) -> Void) {
        lock.lock()
        if running {
            lock.unlock()
            completion(false)
            return
        }
        self.fd = fd
        self.deviceName = deviceName
        self.lastSent = 0
        self.frames = 0
        self.running = true
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            guard let self = self else {
                completion(false)
                return
            }
            self.recorder.isMicrophoneEnabled = false
            self.recorder.isCameraEnabled = false
            self.recorder.startCapture(handler: { [weak self] sampleBuffer, sampleType, _ in
                guard sampleType == .video else { return }
                self?.handleVideo(sampleBuffer)
                _ = CMSampleBufferInvalidate(sampleBuffer)
            }, completionHandler: { [weak self] error in
                if error != nil {
                    self?.finish(sendEnd: false)
                    completion(false)
                } else {
                    completion(true)
                }
            })
        }
    }

    /// 停止共享；sendEnd 为 true 时先写一帧「长度 0」的结束标记
    func stop(sendEnd: Bool) {
        finish(sendEnd: sendEnd)
    }

    private func finish(sendEnd: Bool) {
        lock.lock()
        let was = running
        if !was {
            lock.unlock()
            return
        }
        running = false
        let f = fd
        fd = -1
        lock.unlock()
        if sendEnd && f >= 0 {
            var zero: UInt32 = 0
            let data = Data(bytes: &zero, count: 4)
            _ = TransferEngine.shared.writeAll(fd: f, data: data)
        }
        recorder.stopCapture { _ in }
    }

    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        if !running || fd < 0 || now - lastSent < 0.14 {
            lock.unlock()
            return
        }
        lastSent = now
        let f = fd
        lock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ci = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ci.extent
        guard extent.width > 1, extent.height > 1 else { return }
        let maxDim: CGFloat = 900
        let longest = max(extent.width, extent.height)
        let scale: CGFloat = longest > maxDim ? maxDim / longest : 1
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = ciContext.createCGImage(scaled, from: scaled.extent) else { return }
        let image = UIImage(cgImage: cg)
        guard let jpeg = image.jpegData(compressionQuality: 0.5) else { return }
        var headerBE = UInt32(jpeg.count).bigEndian
        let header = Data(bytes: &headerBE, count: 4)
        let engine = TransferEngine.shared
        if !engine.writeAll(fd: f, data: header) || !engine.writeAll(fd: f, data: jpeg) {
            // 连接已断开：停止共享
            DispatchQueue.main.async {
                TransferEngine.shared.stopScreenCast()
            }
            return
        }
        lock.lock()
        frames += 1
        lock.unlock()
    }
}

// =====================================================================
// TransferEngine 扩展：screen_req 服务端处理 + 查看方客户端
// =====================================================================

extension TransferEngine {

    // MARK: 服务端

    func handleScreenRequest(fd: Int32, obj: [String: Any]) {
        let fromId = obj["fromId"] as? String ?? ""
        let token = obj["token"] as? String ?? ""
        guard !fromId.isEmpty, let peer = store.find(fromId), peer.token == token else {
            _ = writeLine(fd: fd, ["type": "reject", "reason": "unpaired"])
            return
        }
        let rawName = obj["fromName"] as? String ?? ""
        let fromName = rawName.isEmpty ? peer.name : rawName
        let rawReqId = obj["reqId"] as? String ?? ""
        let reqId = rawReqId.isEmpty ? UUID().uuidString : rawReqId
        let center = ScreenMirrorCenter.shared
        guard center.beginIncoming(reqId: reqId, fromId: fromId, fromName: fromName, peer: peer) else {
            _ = writeLine(fd: fd, ["type": "screen_busy"])
            return
        }
        let decision = center.waitIncoming(reqId: reqId, timeout: 60)
        if let d = decision {
            switch d {
            case .reject(let reason):
                _ = writeLine(fd: fd, ["type": "screen_reject", "reason": reason])
            case .accept:
                runScreenCast(fd: fd, peer: peer)
            }
        } else {
            _ = writeLine(fd: fd, ["type": "screen_reject", "reason": "timeout"])
        }
    }

    private func runScreenCast(fd: Int32, peer: PairedDevice) {
        let center = ScreenMirrorCenter.shared
        center.setShareStarting(deviceName: peer.name)
        let relay = ScreenCaptureRelay.shared
        let done = DispatchSemaphore(value: 0)
        var started = false
        relay.start(fd: fd, deviceName: peer.name) { ok in
            started = ok
            done.signal()
        }
        _ = done.wait(timeout: .now() + 40)
        if !started {
            relay.stop(sendEnd: false)
            _ = writeLine(fd: fd, ["type": "screen_reject", "reason": "denied"])
            center.setShareIdle()
            return
        }
        guard writeLine(fd: fd, ["type": "screen_ok", "fromName": store.deviceName, "version": TransferEngine.appVersion]) else {
            relay.stop(sendEnd: false)
            center.setShareIdle()
            return
        }
        center.setShareActive(deviceName: peer.name)
        while relay.isRunning && center.isSharingActive {
            usleep(120_000)
        }
        relay.stop(sendEnd: false)
        center.setShareIdle()
    }

    /// 被查看方：本机用户点「停止共享」
    func stopScreenCast() {
        let center = ScreenMirrorCenter.shared
        let active = center.isSharingActive
        ScreenCaptureRelay.shared.stop(sendEnd: active)
        center.setShareIdle()
    }

    // MARK: 查看方

    /// 请求查看某台已配对设备的屏幕
    func requestScreenView(_ device: PairedDevice) {
        let center = ScreenMirrorCenter.shared
        let gen = center.beginView(deviceName: device.name)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            guard let fd = self.connectTcp(ip: device.ip, port: UInt16(clamping: device.port), timeoutSeconds: 5) else {
                center.finishView(gen: gen, detail: "无法连接「\(device.name)」：请确认对方已打开 App 且在同一 Wi-Fi")
                return
            }
            let session = ScreenViewSession(gen: gen, fd: fd)
            center.attachViewSession(session)
            if session.isCancelled {
                close(fd)
                return
            }
            self.setTimeout(fd: fd, seconds: 75, receive: true)
            let req: [String: Any] = [
                "type": "screen_req",
                "fromId": self.store.deviceId,
                "fromName": self.store.deviceName,
                "token": device.token,
                "reqId": UUID().uuidString
            ]
            guard self.writeLine(fd: fd, req) else {
                close(fd)
                if session.isCancelled { return }
                center.finishView(gen: gen, detail: "发送查看请求失败，请重试")
                return
            }
            let res = self.readHeaderLine(fd: fd)
            guard let line = res.line, let lineData = line.data(using: .utf8),
                  let reply = ((try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any]) else {
                close(fd)
                if session.isCancelled { return }
                if res.timedOut {
                    center.finishView(gen: gen, detail: "「\(device.name)」没有响应：请确认对方已打开 App 并在 60 秒内点「允许」")
                } else {
                    center.finishView(gen: gen, detail: "连接已断开：对方可能已关闭 App")
                }
                return
            }
            let type = reply["type"] as? String ?? ""
            if type != "screen_ok" {
                let reason = reply["reason"] as? String ?? ""
                close(fd)
                center.finishView(gen: gen, detail: TransferEngine.screenRejectDetail(name: device.name, type: type, reason: reason))
                return
            }
            self.setTimeout(fd: fd, seconds: 12, receive: true)
            center.beginStreaming(gen: gen, deviceName: device.name)
            var frames = 0
            var windowFrames = 0
            var windowBytes = 0
            var windowStart = Date().timeIntervalSince1970
            var fps = 0.0
            var kbps = 0.0
            var endDetail = "「\(device.name)」已停止共享屏幕"
            while !session.isCancelled {
                guard let lenData = self.readExact(fd: fd, count: 4) else {
                    if !session.isCancelled { endDetail = "连接中断：对方可能已停止共享或离开" }
                    break
                }
                let b = [UInt8](lenData)
                let len = (Int(b[0]) << 24) | (Int(b[1]) << 16) | (Int(b[2]) << 8) | Int(b[3])
                if len == 0 { break }
                if len > 8 * 1024 * 1024 {
                    endDetail = "收到的画面数据异常，已停止查看"
                    break
                }
                guard let jpeg = self.readExact(fd: fd, count: len) else {
                    if !session.isCancelled { endDetail = "连接中断：对方可能已停止共享或离开" }
                    break
                }
                if let image = UIImage(data: jpeg) {
                    frames += 1
                    windowFrames += 1
                    windowBytes += len
                    let now = Date().timeIntervalSince1970
                    let dt = now - windowStart
                    if dt >= 1.0 {
                        fps = Double(windowFrames) / dt
                        kbps = Double(windowBytes) * 8.0 / 1000.0 / dt
                        windowFrames = 0
                        windowBytes = 0
                        windowStart = now
                    }
                    center.onFrame(gen: gen, deviceName: device.name, image: image, fps: fps, kbps: kbps, frames: frames)
                }
            }
            close(fd)
            if session.isCancelled { return }
            center.finishView(gen: gen, detail: endDetail)
        }
    }

    /// 查看方：停止查看或取消请求
    func stopScreenView() {
        ScreenMirrorCenter.shared.cancelView()
    }

    static func screenRejectDetail(name: String, type: String, reason: String) -> String {
        if type == "screen_busy" { return "「\(name)」正在向其他设备共享屏幕，请稍后再试" }
        if type == "reject" && reason == "unpaired" { return "「\(name)」没有本机的配对记录，请双方重新配对" }
        if type == "screen_reject" {
            switch reason {
            case "user": return "「\(name)」拒绝了查看请求"
            case "timeout": return "「\(name)」超过 60 秒未处理，请求已自动取消"
            case "denied": return "「\(name)」未能开启屏幕共享（未授予系统屏幕录制权限）"
            case "system": return "「\(name)」的设备不支持或拒绝了屏幕录制"
            default: break
            }
        }
        return "「\(name)」未能允许查看屏幕"
    }

    /// 精确读取 count 字节（超时或断开返回 nil）
    func readExact(fd: Int32, count: Int) -> Data? {
        if count <= 0 { return Data() }
        var data = Data(count: count)
        let ok = data.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return false }
            var got = 0
            while got < count {
                let n = recv(fd, base.advanced(by: got), count - got, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { return false }
                got += n
            }
            return true
        }
        return ok ? data : nil
    }
}
