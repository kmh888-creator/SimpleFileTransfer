import Foundation
import Darwin

struct ScanDevice: Identifiable, Equatable {
    let id: String
    let ip: String
    let name: String
    let isApp: Bool
    let paired: Bool
    let openPorts: [Int]
    let guessedType: String
}

struct ScanState {
    var scanning = false
    var progress = 0
    var phase = ""
    var subnetText = ""
    var gateway: String?
    var appDevices: [ScanDevice] = []
    var otherDevices: [ScanDevice] = []
    var error: String?
}

/// 局域网扫描：
///  - UDP 48972 广播 beacon，发现其他安装了「局域网工具箱」的设备
///  - 对本机所在 /24 网段做 TCP 端口探测，发现路由器、电脑、打印机等在线设备
final class LanScanner: ObservableObject {
    static let beaconPort: UInt16 = 48972
    static let shared = LanScanner()

    @Published var state = ScanState()

    private let engine = TransferEngine.shared
    private let lock = NSLock()
    private var appDevices: [String: ScanDevice] = [:]
    private var otherDevices: [String: ScanDevice] = [:]
    private var scanningFlag = false
    private var scanActive = false
    private var started = false

    private init() {}

    func start() {
        lock.lock()
        if started {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async { self.udpLoop() }
    }

    func scan() {
        lock.lock()
        if scanningFlag {
            lock.unlock()
            return
        }
        appDevices = [:]
        otherDevices = [:]
        guard let info = NetUtils.subnetInfo() else {
            lock.unlock()
            postState(ScanState(error: "没有检测到 Wi-Fi 或局域网连接，请先连接 Wi-Fi"))
            return
        }
        scanningFlag = true
        scanActive = true
        lock.unlock()
        postState(ScanState(
            scanning: true,
            progress: 0,
            phase: "正在搜索局域网设备…",
            subnetText: "\(info.networkBase).1 - \(info.networkBase).254",
            gateway: info.gateway
        ))
        DispatchQueue.global(qos: .userInitiated).async { self.doScan(info) }
    }

    private func postState(_ s: ScanState) {
        DispatchQueue.main.async {
            self.state = s
        }
    }

    private func doScan(_ info: LanSubnet) {
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            self.sendBeacons()
            usleep(2200 * 1000)
            group.leave()
        }

        let base = info.networkBase
        let myIp = info.ip
        let total = 254
        let ports = [80, 443, 22, 445, 139, 3389, 5555, 8080, 9100, 7000]
        let counterLock = NSLock()
        var counter = 0

        for last in 1...254 {
            let ip = "\(base).\(last)"
            if ip == myIp { continue }
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                var open: [Int] = []
                for p in ports {
                    if self.probePort(ip: ip, port: p, timeoutMs: 180) {
                        open.append(p)
                    }
                }
                if !open.isEmpty {
                    let dev = ScanDevice(
                        id: "ip-\(ip)",
                        ip: ip,
                        name: "",
                        isApp: false,
                        paired: false,
                        openPorts: open,
                        guessedType: self.guessType(ip: ip, ports: open, gateway: info.gateway)
                    )
                    self.lock.lock()
                    self.otherDevices[ip] = dev
                    self.lock.unlock()
                    self.publish()
                }
                counterLock.lock()
                counter += 1
                let c = counter
                counterLock.unlock()
                let pct = min(99, 5 + c * 95 / total)
                DispatchQueue.main.async {
                    if self.state.scanning {
                        self.state.progress = pct
                    }
                }
                group.leave()
            }
        }

        group.notify(queue: .global(qos: .utility)) {
            self.publish()
            self.lock.lock()
            self.scanActive = false
            self.scanningFlag = false
            self.lock.unlock()
            DispatchQueue.main.async {
                self.state.scanning = false
                self.state.progress = 100
                self.state.phase = "扫描完成"
            }
        }
    }

    private func publish() {
        lock.lock()
        let apps = appDevices.values.sorted { LanScanner.ipLast($0.ip) < LanScanner.ipLast($1.ip) }
        let others = otherDevices.values.sorted { LanScanner.ipLast($0.ip) < LanScanner.ipLast($1.ip) }
        lock.unlock()
        DispatchQueue.main.async {
            self.state.appDevices = apps
            self.state.otherDevices = others
        }
    }

    private static func ipLast(_ ip: String) -> Int {
        return Int(ip.split(separator: ".").last ?? "0") ?? 0
    }

    private func guessType(ip: String, ports: [Int], gateway: String?) -> String {
        if let gw = gateway, !gw.isEmpty, gw == ip {
            return "路由器 / 网关"
        }
        if ports.contains(445) || ports.contains(139) { return "Windows 电脑 / 文件共享" }
        if ports.contains(5555) { return "Android 设备（ADB）" }
        if ports.contains(7000) { return "Apple 设备（AirPlay）" }
        if ports.contains(9100) { return "网络打印机" }
        if ports.contains(22) { return "Linux / SSH 设备" }
        if ports.contains(3389) { return "Windows 远程桌面" }
        if ports.contains(80) || ports.contains(443) || ports.contains(8080) { return "Web 设备 / 路由器" }
        return "在线设备"
    }

    private func probePort(ip: String, port: Int, timeoutMs: Int32) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 { return false }
        defer { close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        addr.sin_addr.s_addr = inet_addr(ip)
        let r = withUnsafePointer(to: &addr) { (p: UnsafePointer<sockaddr_in>) -> Int32 in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { (sa: UnsafePointer<sockaddr>) -> Int32 in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r == 0 { return true }
        if errno != EINPROGRESS { return false }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pr = poll(&pfd, 1, timeoutMs)
        if pr <= 0 { return false }
        var soError: Int32 = 0
        var soLen = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &soLen)
        return soError == 0
    }

    private static func ipString(_ addr: in_addr) -> String {
        var a = addr
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buf)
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

    private func sendBeacons() {
        let payload: [String: Any] = [
            "type": "beacon",
            "id": engine.store.deviceId,
            "name": engine.store.deviceName,
            "port": Int(TransferEngine.tcpPort)
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let targets = NetUtils.broadcastAddresses()
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        if fd < 0 { return }
        defer { close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        for _ in 0..<3 {
            for ip in targets {
                sendUdp(fd: fd, data: data, ip: ip, port: LanScanner.beaconPort)
            }
            usleep(350 * 1000)
        }
    }

    private func udpLoop() {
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
            addr.sin_port = LanScanner.beaconPort.bigEndian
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
            var buf = [UInt8](repeating: 0, count: 4096)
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
                let ip = LanScanner.ipString(from.sin_addr)
                let port = UInt16(bigEndian: from.sin_port)
                handlePacket(fd: fd, data: data, ip: ip, port: port)
            }
            close(fd)
            sleep(1)
        }
    }

    private func handlePacket(fd: Int32, data: Data, ip: String, port: UInt16) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let type = obj["type"] as? String ?? ""
        if type == "beacon" {
            let id = obj["id"] as? String ?? ""
            if id.isEmpty || id == engine.store.deviceId { return }
            let paired = engine.store.find(id) != nil
            let reply: [String: Any] = [
                "type": "beacon_reply",
                "id": engine.store.deviceId,
                "name": engine.store.deviceName,
                "port": Int(TransferEngine.tcpPort),
                "paired": paired
            ]
            if let replyData = try? JSONSerialization.data(withJSONObject: reply) {
                sendUdp(fd: fd, data: replyData, ip: ip, port: port)
            }
        } else if type == "beacon_reply" {
            lock.lock()
            let active = scanActive
            lock.unlock()
            if !active { return }
            let id = obj["id"] as? String ?? ""
            if id.isEmpty || id == engine.store.deviceId { return }
            let rawName = obj["name"] as? String ?? ""
            let name = rawName.isEmpty ? "未知设备" : rawName
            let paired = (obj["paired"] as? Bool ?? false) || engine.store.find(id) != nil
            let dev = ScanDevice(id: "app-\(id)", ip: ip, name: name, isApp: true, paired: paired, openPorts: [], guessedType: "局域网工具箱")
            lock.lock()
            appDevices[id] = dev
            lock.unlock()
            publish()
        }
    }
}
