import Foundation
import SwiftUI

struct ChatView: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var store: PairingStore
    @ObservedObject var chat = ChatStore.shared

    @State private var input = ""

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if store.paired.isEmpty {
                    Text("还没有已配对设备。聊天消息会发送到所有已配对设备，请先到「配对」页完成配对。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                } else {
                    Text("局域网聊天室 · 消息会发送给全部 \(store.paired.count) 台已配对设备")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                }

                if chat.messages.isEmpty {
                    VStack(spacing: 8) {
                        Spacer()
                        Text("还没有消息").font(.headline)
                        Text("在下方输入文字，发给同一 Wi-Fi 下已配对的其他设备（也可以用来快速分享链接、验证码等文字）")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(chat.messages) { msg in
                                    ChatBubbleView(msg: msg).id(msg.id)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                        .onChange(of: chat.messages.count) { _ in
                            if let last = chat.messages.last {
                                withAnimation {
                                    proxy.scrollTo(last.id, anchor: .bottom)
                                }
                            }
                        }
                    }
                }

                HStack(alignment: .bottom, spacing: 8) {
                    TextField("输入消息…", text: $input, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(10)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    Button {
                        guard canSend else { return }
                        let text = input
                        input = ""
                        engine.sendChat(text)
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 42, height: 42)
                            .background(Color.brand, in: Circle())
                            .foregroundStyle(.white)
                    }
                    .disabled(!canSend)
                    .opacity(canSend ? 1.0 : 0.4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(uiColor: .systemBackground))
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("局域网聊天")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { chat.markRead() }
            .onChange(of: chat.messages.count) { _ in chat.markRead() }
        }
    }
}

struct ChatBubbleView: View {
    let msg: ChatMessage

    var body: some View {
        HStack {
            if msg.fromMe { Spacer(minLength: 40) }
            VStack(alignment: msg.fromMe ? .trailing : .leading, spacing: 3) {
                Text(msg.fromMe ? "我  \(formatClock(msg.ts))" : "\(msg.senderName)  \(formatClock(msg.ts))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(msg.text)
                    .font(.subheadline)
                    .foregroundStyle(msg.fromMe ? Color(uiColor: .label) : Color(uiColor: .label))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        msg.fromMe ? Color.brand.opacity(0.16) : Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                if msg.fromMe && !msg.detail.isEmpty {
                    Text(msg.detail)
                        .font(.caption2)
                        .foregroundStyle(msg.status == .failed ? Color.red : Color.secondary)
                }
            }
            if !msg.fromMe { Spacer(minLength: 40) }
        }
    }
}
