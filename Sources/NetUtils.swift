import Foundation
import Darwin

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
}
