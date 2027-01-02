import Foundation

struct PairedDevice: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var ip: String
    var port: Int
    var token: String
    var pairedAt: Double
}

struct OutgoingFile {
    let url: URL
    let name: String
    let size: Int64
    let mime: String
}

struct OfferMeta: Equatable {
    let transferId: String
    let fileName: String
    let size: Int64
    let mime: String
    let fromId: String
    let fromName: String
}

enum SendPhase {
    case connecting
    case waitingConfirm
    case sending
}

struct SendProgress {
    let file: OutgoingFile
    let peer: PairedDevice
    let phase: SendPhase
    let bytesDone: Int64
    let speedBps: Double
}

enum SendOutcome {
    case success
    case rejected
    case failed
    case cancelled
}

struct SendResult {
    let outcome: SendOutcome
    let fileName: String
    let peerName: String
    let totalBytes: Int64
    let elapsedMs: Double
    let detail: String?
}

enum SendState {
    case idle
    case chooseDevice(OutgoingFile)
    case progress(SendProgress)
    case finished(SendResult)
}

struct ReceiveProgress {
    let meta: OfferMeta
    let bytesDone: Int64
    let totalBytes: Int64
    let speedBps: Double
}

enum ReceiveOutcome {
    case saved
    case rejected
    case failed
    case cancelled
}

struct ReceiveResult {
    let outcome: ReceiveOutcome
    let meta: OfferMeta?
    let savedPath: String?
    let savedURL: URL?
    let detail: String
}

enum ReceiveState {
    case idle
    case waiting
    case offer(OfferMeta)
    case receiving(ReceiveProgress)
    case finished(ReceiveResult)
}

enum PairingStatus: Equatable {
    case idle
    case searching
    case success(deviceName: String, ip: String)
    case failed(String)
}

// =====================================================================
// 工具箱新增模型
// =====================================================================

struct RingEvent: Equatable {
    let fromName: String
    let fromId: String
    let ts: Double
}

enum SpeedTestState {
    case idle
    case running(peer: PairedDevice, bytesDone: Int64, totalBytes: Int64, speedBps: Double)
    case finished(peer: PairedDevice, mbps: Double, bytes: Int64, elapsedMs: Double)
    case failed(peer: PairedDevice, detail: String)
}
