import SwiftUI

/// 启动门槛：先检测统一局域网服务是否在线。
///  - 在线 → 直接进入主界面
///  - 离线 → 全屏监测服务状态（每秒自动检测一次），服务生效后自动进入
struct ServiceGateView<Content: View>: View {
    @ObservedObject var monitor = ServiceMonitor.shared
    let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        Group {
            if monitor.online {
                content()
            } else {
                ServiceMonitorView()
            }
        }
        .onAppear {
            monitor.start()
        }
    }
}

struct ServiceMonitorView: View {
    @ObservedObject var monitor = ServiceMonitor.shared
    @State private var checks = 0
    @State private var pulse = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(uiColor: .systemBackground), Color(uiColor: .secondarySystemBackground)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    radarView
                        .padding(.top, 36)

                    Text("局域网服务未启用")
                        .font(.title2.weight(.semibold))
                        .padding(.top, 8)

                    Text("正在全屏监测服务状态：传文件、文档协作、聊天、文件共享都由同一个局域网服务提供，服务上线后会自动进入局域网工具箱。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                        .padding(.top, 10)

                    VStack(spacing: 12) {
                        monitorRow("检测地址", "127.0.0.1:\(String(TransferEngine.tcpPort))")
                        monitorRow("检测方式", "TCP 健康检查（每秒 1 次）")
                        monitorRow("本机 IP", NetUtils.primaryLanIp() ?? "未连接 Wi-Fi")
                        monitorRow(
                            "已监测",
                            checks <= 1 ? "刚开始检测…" : "已自动检测 \(checks) 次",
                            highlight: true
                        )
                    }
                    .padding(18)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemBackground))
                    )
                    .padding(.horizontal, 22)
                    .padding(.top, 24)

                    Button {
                        TransferEngine.shared.start()
                        monitor.start()
                        checks += 1
                    } label: {
                        Text("启用局域网服务")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.horizontal, 22)
                    .padding(.top, 26)

                    Text("点击后会自动开启服务并持续监测，检测到在线将自动进入主界面")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                        .padding(.top, 10)
                        .padding(.bottom, 30)
                }
            }
        }
        .onAppear {
            pulse = true
            TransferEngine.shared.start()
            monitor.start()
        }
        .onReceive(timer) { _ in
            if !monitor.online {
                checks += 1
            }
        }
    }

    private var radarView: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { i in
                Circle()
                    .stroke(Color.brand.opacity(0.5), lineWidth: 2)
                    .frame(width: 96, height: 96)
                    .scaleEffect(pulse ? 2.2 : 0.55)
                    .opacity(pulse ? 0.0 : 0.85)
                    .animation(
                        .easeOut(duration: 1.8)
                            .repeatForever(autoreverses: false)
                            .delay(Double(i) * 0.9),
                        value: pulse
                    )
            }
            Circle()
                .fill(Color.brand.opacity(0.15))
                .frame(width: 112, height: 112)
            Text("LAN")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(Color.brand)
        }
        .frame(width: 230, height: 230)
    }

    private func monitorRow(_ label: String, _ value: String, highlight: Bool = false) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.weight(highlight ? .semibold : .medium))
                .foregroundStyle(highlight ? Color.brand : Color.primary)
                .multilineTextAlignment(.trailing)
        }
    }
}
