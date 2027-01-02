import SwiftUI

@main
struct SimpleFileTransferApp: App {
    @StateObject private var engine = TransferEngine.shared

    var body: some Scene {
        WindowGroup {
            ServiceGateView {
                ContentView()
            }
            .environmentObject(engine)
                .tint(Color.brand)
                .onAppear {
                    engine.start()
                    LanScanner.shared.start()
                }
        }
    }
}
