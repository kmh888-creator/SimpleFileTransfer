import SwiftUI

struct ContentView: View {
    @EnvironmentObject var engine: TransferEngine
    @ObservedObject var chat = ChatStore.shared
    @State private var tab = 0

    private var ringPresented: Binding<Bool> {
        Binding(
            get: { engine.ringEvent != nil },
            set: { newValue in
                if !newValue {
                    engine.stopRing()
                }
            }
        )
    }

    var body: some View {
        TabView(selection: $tab) {
            TransferRootView(engine: engine, store: engine.store, onGoPair: { tab = 4 })
                .tabItem { Label("传文件", systemImage: "arrow.up.arrow.down") }
                .tag(0)
            DocsView(engine: engine)
                .tabItem { Label("文档", systemImage: "doc.text") }
                .tag(1)
            ChatView(engine: engine, store: engine.store)
                .tabItem { Label("聊天", systemImage: "bubble.left.and.bubble.right") }
                .badge(chat.unread)
                .tag(2)
            ToolsView()
                .tabItem { Label("工具", systemImage: "wrench.and.screwdriver") }
                .tag(3)
            PairView(engine: engine, store: engine.store)
                .tabItem { Label("配对", systemImage: "link") }
                .tag(4)
        }
        .alert("查找响铃", isPresented: ringPresented) {
            Button("停止响铃", role: .destructive) {
                engine.stopRing()
            }
        } message: {
            Text("「\(engine.ringEvent?.fromName ?? "对方")」正在找你，设备正在响铃和振动（60 秒后自动停止）")
        }
    }
}
