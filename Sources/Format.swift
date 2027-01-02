import Foundation

func formatSize(_ bytes: Int64) -> String {
    if bytes < 0 { return "-" }
    if bytes < 1024 { return "\(bytes) B" }
    let kb = Double(bytes) / 1024.0
    if kb < 1024 { return String(format: "%.1f KB", kb) }
    let mb = kb / 1024.0
    if mb < 1024 { return String(format: "%.1f MB", mb) }
    return String(format: "%.2f GB", mb / 1024.0)
}

func formatSpeed(_ bytesPerSecond: Double) -> String {
    if bytesPerSecond <= 0 || bytesPerSecond.isNaN || bytesPerSecond.isInfinite { return "计算中…" }
    return formatSize(Int64(bytesPerSecond)) + "/s"
}

func formatCountdown(_ ms: Double) -> String {
    let totalSec = Int(max(0, ms) / 1000.0 + 0.999)
    return String(format: "%02d:%02d", totalSec / 60, totalSec % 60)
}

func formatDuration(_ ms: Double) -> String {
    if ms < 1000 { return "\(Int(ms)) 毫秒" }
    let sec = ms / 1000.0
    if sec < 60 { return String(format: "%.1f 秒", sec) }
    let minutes = Int(sec / 60)
    let seconds = Int(sec.truncatingRemainder(dividingBy: 60))
    return "\(minutes) 分 \(seconds) 秒"
}

func formatCode(_ code: String) -> String {
    guard code.count == 6 else { return code }
    return String(code.prefix(3)) + " " + String(code.suffix(3))
}

func formatNumber(_ n: Int64) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.groupingSeparator = ","
    formatter.usesGroupingSeparator = true
    return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
}

func mimeLabel(_ mime: String) -> String {
    let m = mime.lowercased()
    if m.hasPrefix("image/") { return "图片" }
    if m.hasPrefix("video/") { return "视频" }
    if m.hasPrefix("audio/") { return "音频" }
    if m.hasPrefix("text/") { return "文本" }
    if m == "application/pdf" { return "PDF 文档" }
    if m.contains("zip") || m.contains("compressed") || m.contains("rar") || m.contains("7z") { return "压缩包" }
    if m.contains("android.package") || m.contains("java-archive") { return "安装包" }
    if m.hasPrefix("application/") { return "文件" }
    return "未知类型"
}

private let dateTimeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f
}()

private let clockFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
}()

func formatDateTime(_ ms: Double) -> String {
    dateTimeFormatter.string(from: Date(timeIntervalSince1970: ms / 1000.0))
}

func formatClock(_ ms: Double) -> String {
    clockFormatter.string(from: Date(timeIntervalSince1970: ms / 1000.0))
}
