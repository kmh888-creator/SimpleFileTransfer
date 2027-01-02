import Foundation
import UIKit

/// 本机身份与已配对设备的本地存储（UserDefaults + JSON）
final class PairingStore: ObservableObject {

    let deviceId: String
    let deviceName: String
    @Published private(set) var paired: [PairedDevice] = []

    private let defaults = UserDefaults.standard
    private let lock = NSLock()

    private enum Keys {
        static let deviceId = "device_id"
        static let deviceName = "device_name"
        static let paired = "paired_devices"
    }

    init() {
        if let id = defaults.string(forKey: Keys.deviceId), !id.isEmpty {
            deviceId = id
        } else {
            let id = UUID().uuidString
            defaults.set(id, forKey: Keys.deviceId)
            deviceId = id
        }
        if let name = defaults.string(forKey: Keys.deviceName), !name.isEmpty {
            deviceName = name
        } else {
            let raw = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = raw.isEmpty ? "iPhone" : raw
            defaults.set(name, forKey: Keys.deviceName)
            deviceName = name
        }
        if let data = defaults.data(forKey: Keys.paired),
           let list = try? JSONDecoder().decode([PairedDevice].self, from: data) {
            paired = list.filter { !$0.id.isEmpty && !$0.token.isEmpty && !$0.ip.isEmpty }
        }
    }

    func find(_ id: String) -> PairedDevice? {
        lock.lock()
        defer { lock.unlock() }
        return paired.first { $0.id == id }
    }

    func upsert(_ device: PairedDevice) {
        DispatchQueue.main.async {
            self.lock.lock()
            var list = self.paired
            if let idx = list.firstIndex(where: { $0.id == device.id }) {
                list[idx] = device
            } else {
                list.append(device)
            }
            self.paired = list
            self.persist(list)
            self.lock.unlock()
        }
    }

    func remove(_ id: String) {
        DispatchQueue.main.async {
            self.lock.lock()
            let list = self.paired.filter { $0.id != id }
            self.paired = list
            self.persist(list)
            self.lock.unlock()
        }
    }

    func updateIp(_ id: String, ip: String) {
        lock.lock()
        guard let idx = paired.firstIndex(where: { $0.id == id }), paired[idx].ip != ip else {
            lock.unlock()
            return
        }
        var list = paired
        list[idx].ip = ip
        lock.unlock()
        DispatchQueue.main.async {
            self.lock.lock()
            var cur = self.paired
            if let i = cur.firstIndex(where: { $0.id == id }) {
                cur[i].ip = ip
                self.paired = cur
                self.persist(cur)
            }
            self.lock.unlock()
        }
    }

    private func persist(_ list: [PairedDevice]) {
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: Keys.paired)
        }
    }
}
