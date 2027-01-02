import Foundation

enum ChatStatus: String, Codable {
    case sending
    case delivered
    case failed
}

struct ChatMessage: Codable, Identifiable {
    let id: String
    let fromMe: Bool
    let senderName: String
    let text: String
    let ts: Double
    var status: ChatStatus
    var detail: String
}

/// 局域网聊天室消息存储（最近 500 条，持久化到 UserDefaults）
final class ChatStore: ObservableObject {
    static let shared = ChatStore()

    @Published var messages: [ChatMessage] = []
    @Published var unread: Int = 0

    private let lock = NSLock()
    private var list: [ChatMessage] = []
    private let defaults = UserDefaults.standard
    private let key = "chat_messages_v1"

    private init() {
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([ChatMessage].self, from: data) {
            list = Array(saved.suffix(500))
            messages = list
        }
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: key)
        }
    }

    func add(_ msg: ChatMessage, incrementUnread: Bool) {
        lock.lock()
        list.append(msg)
        if list.count > 500 {
            list = Array(list.suffix(500))
        }
        persistLocked()
        let snapshot = list
        lock.unlock()
        DispatchQueue.main.async {
            self.messages = snapshot
            if incrementUnread {
                self.unread += 1
            }
        }
    }

    func update(id: String, status: ChatStatus, detail: String) {
        lock.lock()
        guard let idx = list.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        list[idx].status = status
        list[idx].detail = detail
        persistLocked()
        let snapshot = list
        lock.unlock()
        DispatchQueue.main.async {
            self.messages = snapshot
        }
    }

    func markRead() {
        DispatchQueue.main.async {
            if self.unread != 0 {
                self.unread = 0
            }
        }
    }

    func clear() {
        lock.lock()
        list = []
        persistLocked()
        lock.unlock()
        DispatchQueue.main.async {
            self.messages = []
        }
    }
}
