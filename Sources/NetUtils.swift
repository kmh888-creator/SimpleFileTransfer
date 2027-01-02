import Foundation
import Darwin

struct LanSubnet {
    let ip: String
    let prefixLength: Int
    let broadcast: String
    let networkBase: String
    let gateway: String?

    var netmask: String {
        let bits: UInt32 = prefixLength <= 0 ? 0 : (prefixLength >= 32 ? 0xFFFFFFFF : (0xFFFFFFFF << UInt32(32 - prefixLength)))
        return "\((bits >> 24) & 0xFF).\((bits >> 16) & 0xFF).\((bits >> 8) & 0xFF).\(bits & 0xFF)"
    }
}

enum NetUtils {

    private static func addressString(_ addr: in_addr) -> String {
        var a = addr
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buf)
    }

    /// 枚举本机所有可用的 IPv4 广播地址（外加受限广播 255.255.255.255）
    static func broadcastAddresses() -> [String] {
        var result: [String] = ["255.255.255.255"]
        var seen = Set<String>(result)
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            if (flags & IFF_UP) == 0 || (flags & IFF_LOOPBACK) != 0 { continue }
            guard let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            guard let mask = cur.pointee.ifa_netmask, mask.pointee.sa_family == UInt8(AF_INET) else { continue }
            let ipRaw = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let maskRaw = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let broadcastRaw = ipRaw | ~maskRaw
            let b = addressString(in_addr(s_addr: broadcastRaw))
            if !b.isEmpty && !seen.contains(b) {
                seen.insert(b)
                result.append(b)
            }
        }
        return result
    }

    /// 本机局域网 IPv4 地址，用于在配对页展示
    static func localIpv4Addresses() -> [String] {
        var result: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            if (flags & IFF_UP) == 0 || (flags & IFF_LOOPBACK) != 0 { continue }
            guard let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                addressString($0.pointee.sin_addr)
            }
            if !ip.isEmpty && !ip.hasPrefix("169.254.") && !result.contains(ip) {
                result.append(ip)
            }
        }
        return result
    }

    /// 选择局域网接口（Wi-Fi en0 优先）
    private static func pickLanInterface() -> (ip: String, prefix: Int)? {
        var candidates: [(name: String, ip: String, prefix: Int)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            if (flags & IFF_UP) == 0 || (flags & IFF_LOOPBACK) != 0 { continue }
            guard let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                addressString($0.pointee.sin_addr)
            }
            if ip.isEmpty || ip.hasPrefix("169.254.") { continue }
            var prefix = 24
            if let mask = cur.pointee.ifa_netmask, mask.pointee.sa_family == UInt8(AF_INET) {
                let m = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                prefix = m.nonzeroBitCount
            }
            let name = String(cString: cur.pointee.ifa_name)
            candidates.append((name: name, ip: ip, prefix: prefix))
        }
        if candidates.isEmpty { return nil }
        let preferred = ["en0", "en1", "en2"]
        for p in preferred {
            if let hit = candidates.first(where: { $0.name == p }) {
                return (hit.ip, hit.prefix)
            }
        }
        // 排除 pdp_ip（蜂窝）与 awdl / llw（点对点）
        if let hit = candidates.first(where: { !$0.name.hasPrefix("pdp_ip") && !$0.name.hasPrefix("awdl") && !$0.name.hasPrefix("llw") }) {
            return (hit.ip, hit.prefix)
        }
        return (candidates[0].ip, candidates[0].prefix)
    }

    static func primaryLanIp() -> String? {
        return pickLanInterface()?.ip
    }

    static func subnetInfo() -> LanSubnet? {
        guard let picked = pickLanInterface() else { return nil }
        let ip = picked.ip
        let prefix = picked.prefix
        let parts = ip.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4 else { return nil }
        let ipInt = (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3]
        let mask: UInt32 = prefix <= 0 ? 0 : (prefix >= 32 ? 0xFFFFFFFF : (0xFFFFFFFF << UInt32(32 - prefix)))
        let netInt = ipInt & mask
        let bcastInt = netInt | ~mask
        let base3 = ip.split(separator: ".").dropLast().joined(separator: ".")
        let networkBase = base3.isEmpty ? "\(netInt >> 24).\((netInt >> 16) & 0xFF).\((netInt >> 8) & 0xFF)" : base3
        let b = "\((bcastInt >> 24) & 0xFF).\((bcastInt >> 16) & 0xFF).\((bcastInt >> 8) & 0xFF).\(bcastInt & 0xFF)"
        return LanSubnet(ip: ip, prefixLength: prefix, broadcast: b, networkBase: networkBase, gateway: nil)
    }
}
