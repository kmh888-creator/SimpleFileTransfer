import Foundation
import AVFoundation
import AudioToolbox
import UIKit

/// 「查找设备」响铃：循环播放程序生成的蜂鸣音并持续振动，直到用户停止
final class RingPlayer {
    static let shared = RingPlayer()

    private var player: AVAudioPlayer?
    private var timer: Timer?

    private init() {}

    func start() {
        DispatchQueue.main.async {
            self.stopInternal()
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, options: [.defaultToSpeaker])
                try session.setActive(true)
            } catch {
            }
            if let data = RingPlayer.makeBeepWav() {
                do {
                    let p = try AVAudioPlayer(data: data)
                    p.numberOfLoops = -1
                    p.volume = 1.0
                    p.prepareToPlay()
                    p.play()
                    self.player = p
                } catch {
                }
            }
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            self.timer = Timer.scheduledTimer(withTimeInterval: 1.1, repeats: true) { _ in
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
        }
    }

    func stop() {
        DispatchQueue.main.async {
            self.stopInternal()
        }
    }

    private func stopInternal() {
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// 生成一段 0.5 秒、880Hz 的 WAV 蜂鸣音
    private static func makeBeepWav() -> Data? {
        let sampleRate = 44100
        let duration = 0.5
        let frames = Int(Double(sampleRate) * duration)
        let freq = 880.0
        var samples = [Int16](repeating: 0, count: frames)
        for i in 0..<frames {
            let t = Double(i) / Double(sampleRate)
            let attack = min(1.0, t / 0.02)
            let release = min(1.0, (duration - t) / 0.05)
            let env = max(0.0, attack * release)
            let v = sin(2.0 * Double.pi * freq * t) * env * 0.85
            let clamped = max(-1.0, min(1.0, v))
            samples[i] = Int16(clamped * 32767.0)
        }
        let dataSize = UInt32(frames * 2)
        var data = Data()
        data.append(contentsOf: Array("RIFF".utf8))
        appendU32(&data, 36 + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendU32(&data, 16)
        appendU16(&data, 1)
        appendU16(&data, 1)
        appendU32(&data, UInt32(sampleRate))
        appendU32(&data, UInt32(sampleRate * 2))
        appendU16(&data, 2)
        appendU16(&data, 16)
        data.append(contentsOf: Array("data".utf8))
        appendU32(&data, dataSize)
        samples.withUnsafeBufferPointer { (buf: UnsafeBufferPointer<Int16>) in
            if let base = buf.baseAddress {
                let raw = UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self)
                data.append(UnsafeBufferPointer(start: raw, count: frames * 2))
            }
        }
        return data
    }

    private static func appendU32(_ data: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendU16(_ data: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
