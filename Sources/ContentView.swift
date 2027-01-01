import SwiftUI

struct ContentView: View {
    @EnvironmentObject var engine: TransferEngine
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            TransferRootView(engine: engine, store: engine.store, onGoPair: { tab = 1 })
                .tabItem { Label("传文件", systemImage: "arrow.up.arrow.down") }
                .tag(0)
            PairView(engine: engine, store: engine.store)
                .tabItem { Label("配对", systemImage: "link") }
                .tag(1)
        }
    }
}
