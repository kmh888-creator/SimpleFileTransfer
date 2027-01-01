import SwiftUI
import Combine

struct PairView: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var store: PairingStore
    @State private var codeInput = ""
    @State private var now = Date()

    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    private let localIPs: [String] = NetUtils.localIpv4Addresses()

    private var searching: Bool {
        if case .searching = engine.pairingStatus { return true }
        return false
    }

    private var remainingMs: Double {
        max(0, engine.pairCodeExpiresAt.timeIntervalSince(now)) * 1000.0
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    codeCard

                    Text("配对另一台设备")
                        .font(.headline)

                    TextField("对方屏幕上的 6 位配对码", text: $codeInput)
                        .keyboardType(.numberPad)
                        .font(.title3.monospaced())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .disabled(searching)
                        .onChange(of: codeInput) { newValue in
                            let filtered = String(newValue.filter { $0.isNumber }.prefix(6))
                            if filtered != newValue { codeInput = filtered }
                        }

                    Button {
                        engine.requestPair(codeInput)
                    } label: {
                        HStack(spacing: 8) {
                            if searching {
                                ProgressView().tint(.white)
                            }
                            Text(searching ? "正在配对…" : "配对")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(codeInput.count != 6 || searching)

                    statusLine

                    Spacer(minLength: 4)

                    Text("已配对设备（\(store.paired.count)）")
                        .font(.headline)

                    if store.paired.isEmpty {
                        VStack(spacing: 6) {
                            Text("还没有已配对设备").font(.subheadline.weight(.medium))
                            Text("输入另一台设备的临时配对码，或让对方输入本机屏幕上的配对码")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(22)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    } else {
                        ForEach(store.paired) { device in
                            HStack(spacing: 12) {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color.brand)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.name)
                                        .font(.headline)
                                        .lineLimit(1)
                                    Text(device.ip)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    engine.removePairedDevice(device.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(14)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        Text("移除后两台设备需要重新配对才能继续传输")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("配对")
            .navigationBarTitleDisplayMode(.inline)
            .onReceive(timer) { now = $0 }
            .onChange(of: engine.pairingStatus) { status in
                if case .success = status {
                    codeInput = ""
                }
            }
        }
    }

    private var codeCard: some View {
        VStack(spacing: 10) {
            Text("临时配对码")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(formatCode(engine.pairCode))
                .font(.system(size: 44, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.brand)
            HStack(spacing: 10) {
                Text("有效期还剩 \(formatCountdown(remainingMs))")
                    .font(.subheadline)
                    .foregroundStyle(remainingMs < 30000 ? Color.red : Color.secondary)
                Button {
                    engine.rotatePairCode()
                } label: {
                    Label("换一个", systemImage: "arrow.clockwise")
                        .font(.subheadline)
                }
            }
            Text("把本机屏幕上的配对码告诉对方，让对方在「配对」页输入即可完成配对（两台设备需连接同一个 Wi-Fi）")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(localInfoText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var localInfoText: String {
        let ips = localIPs.isEmpty ? "" : " · IP \(localIPs.joined(separator: " / "))"
        return "本机：\(store.deviceName)\(ips)"
    }

    @ViewBuilder
    private var statusLine: some View {
        switch engine.pairingStatus {
        case .searching:
            Text("正在局域网内寻找对方设备…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .success(let name, let ip):
            Text("已与「\(name)」配对成功（\(ip)）")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.green)
        case .failed(let message):
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.red)
        case .idle:
            EmptyView()
        }
    }
}
