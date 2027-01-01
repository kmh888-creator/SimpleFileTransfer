import SwiftUI
import UniformTypeIdentifiers

// =====================================================================
// 根视图：根据传输状态切换「传文件」页内容
// =====================================================================

struct TransferRootView: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var store: PairingStore
    let onGoPair: () -> Void

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle("简易文件传输")
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch engine.sendState {
        case .chooseDevice(let file):
            ChooseDeviceView(engine: engine, store: store, file: file, onGoPair: onGoPair)
        case .progress(let p):
            SendProgressView(engine: engine, progress: p)
        case .finished(let r):
            SendResultView(engine: engine, result: r)
        case .idle:
            receiveContent
        }
    }

    @ViewBuilder
    private var receiveContent: some View {
        switch engine.receiveState {
        case .waiting:
            ReceiveWaitingView(engine: engine, store: store)
        case .offer(let meta):
            OfferView(engine: engine, meta: meta)
        case .receiving(let p):
            ReceiveProgressView(engine: engine, progress: p)
        case .finished(let r):
            ReceiveResultView(engine: engine, result: r)
        case .idle:
            TransferHomeView(engine: engine, store: store, onGoPair: onGoPair)
        }
    }
}

// =====================================================================
// 首页：发送 / 接收
// =====================================================================

struct TransferHomeView: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var store: PairingStore
    let onGoPair: () -> Void
    @State private var showPicker = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("同一 Wi-Fi 下直接互传，不耗流量")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    showPicker = true
                } label: {
                    ActionCard(
                        icon: "arrow.up.doc.fill", title: "发送", subtitle: "选择文件，发送给已配对设备",
                        bg: Color.brand.opacity(0.14), fg: Color.brand
                    )
                }
                .buttonStyle(.plain)

                Button {
                    engine.startReceiveMode()
                } label: {
                    ActionCard(
                        icon: "arrow.down.doc.fill", title: "接收", subtitle: "等待其他设备发来文件",
                        bg: Color.brandTeal.opacity(0.14), fg: Color.brandTeal
                    )
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 6) {
                    Text("本机：\(store.deviceName)")
                        .font(.subheadline.weight(.medium))
                    if store.paired.isEmpty {
                        HStack {
                            Text("还没有已配对设备")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("去配对", action: onGoPair)
                                .font(.footnote.weight(.semibold))
                        }
                    } else {
                        Text("已配对 \(store.paired.count) 台设备：\(store.paired.map { $0.name }.joined(separator: "、"))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .cardBackground(cornerRadius: 18)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                handlePicked(url)
            }
        }
    }

    private func handlePicked(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .isRegularFileKey])
        let name = url.lastPathComponent.isEmpty ? "未命名文件" : url.lastPathComponent
        let size = Int64(values?.fileSize ?? 0)
        let mime = values?.contentType?.preferredMIMEType ?? "application/octet-stream"
        engine.prepareSend(OutgoingFile(url: url, name: name, size: size, mime: mime))
    }
}

struct ActionCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let bg: Color
    let fg: Color

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(fg)
                .frame(width: 56, height: 56)
                .background(fg.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .background(bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct FileCard: View {
    let name: String
    let subtitle: String
    var icon: String = "doc.fill"

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.brand)
                .frame(width: 46, height: 46)
                .background(Color.brand.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.headline)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .cardBackground(cornerRadius: 18)
    }
}

// =====================================================================
// 发送流程
// =====================================================================

struct ChooseDeviceView: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var store: PairingStore
    let file: OutgoingFile
    let onGoPair: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button {
                    engine.cancelChooseDevice()
                } label: {
                    Label("重新选择", systemImage: "chevron.left")
                        .font(.subheadline.weight(.medium))
                }

                FileCard(name: file.name, subtitle: "\(formatSize(file.size)) · \(mimeLabel(file.mime))")

                Text("发送到已配对设备")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if store.paired.isEmpty {
                    VStack(spacing: 10) {
                        Text("还没有已配对的设备").font(.headline)
                        Text("请先到「配对」页，用另一台设备屏幕上的临时配对码完成配对")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("去配对", action: onGoPair)
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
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
                            Button {
                                engine.startSend(device)
                            } label: {
                                Label("发送", systemImage: "arrow.up.doc")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }
}

struct SendProgressView: View {
    @ObservedObject var engine: TransferEngine
    let progress: SendProgress

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                FileCard(
                    name: progress.file.name,
                    subtitle: "\(formatSize(progress.file.size)) · \(mimeLabel(progress.file.mime))"
                )

                VStack(spacing: 14) {
                    switch progress.phase {
                    case .connecting:
                        ProgressView().controlSize(.large)
                        Text("正在连接「\(progress.peer.name)」…")
                            .font(.headline)
                    case .waitingConfirm:
                        ProgressView().controlSize(.large)
                        Text("等待对方确认").font(.headline)
                        Text("请对方打开 App 的「接收」界面，并选择接收或拒绝")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    case .sending:
                        sendProgressBody
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                Button(role: .cancel) {
                    engine.cancelSend()
                } label: {
                    Text("取消发送").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    @ViewBuilder
    private var sendProgressBody: some View {
        let total = max(progress.file.size, 1)
        let ratio = min(max(Double(progress.bytesDone) / Double(total), 0), 1)
        Text("\(Int(ratio * 100))%")
            .font(.system(size: 42, weight: .bold, design: .rounded))
            .foregroundStyle(Color.brand)
        ProgressView(value: ratio)
            .progressViewStyle(.linear)
            .tint(Color.brand)
        HStack {
            Text("\(formatSize(progress.bytesDone)) / \(formatSize(progress.file.size))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(formatSpeed(progress.speedBps))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brand)
        }
        Text("正在发送给「\(progress.peer.name)」")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

struct SendResultView: View {
    @ObservedObject var engine: TransferEngine
    let result: SendResult

    private var visual: (icon: String, color: Color, title: String, detail: String) {
        switch result.outcome {
        case .success:
            let avg = result.elapsedMs > 0 ? Double(result.totalBytes) / (result.elapsedMs / 1000.0) : 0
            return (
                "checkmark.circle.fill", .green, "发送成功",
                "「\(result.peerName)」已接收\n用时 \(formatDuration(result.elapsedMs)) · 平均 \(formatSpeed(avg))"
            )
        case .rejected:
            return ("hand.raised.fill", .red, "对方已拒绝", "对方拒绝了接收请求，发送已停止")
        case .failed:
            return ("exclamationmark.triangle.fill", .red, "发送失败", result.detail ?? "传输出现问题，请重试")
        case .cancelled:
            return ("info.circle.fill", .secondary, "已取消发送", "已停止向「\(result.peerName)」发送文件")
        }
    }

    var body: some View {
        ResultLayout(
            icon: visual.icon,
            color: visual.color,
            title: visual.title,
            detail: visual.detail,
            savedURL: nil,
            primaryText: "完成",
            onPrimary: { engine.resetSend() },
            secondaryText: nil,
            onSecondary: nil
        )
    }
}

// =====================================================================
// 接收流程
// =====================================================================

struct ReceiveWaitingView: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var store: PairingStore
    @State private var pulsing = false

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button {
                    engine.leaveReceive()
                } label: {
                    Label("返回", systemImage: "chevron.left")
                }
                Spacer()
            }
            .padding(.horizontal, 20)

            Spacer()
            Image(systemName: "arrow.down.doc.fill")
                .font(.system(size: 50, weight: .semibold))
                .foregroundStyle(Color.brandTeal)
                .frame(width: 112, height: 112)
                .background(Color.brandTeal.opacity(0.14), in: Circle())
                .opacity(pulsing ? 1.0 : 0.4)
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulsing)
            Text("等待对方发送文件…")
                .font(.title2.bold())
            Text("请让对方在「传文件」中选择本机并点击发送\n收到请求后这里会显示文件详细信息")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if store.paired.isEmpty {
                Text("本机还没有已配对设备，请先到「配对」页完成配对")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            } else {
                Text("已配对设备：\(store.paired.map { $0.name }.joined(separator: "、"))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()

            Button {
                engine.leaveReceive()
            } label: {
                Text("取消等待").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .onAppear { pulsing = true }
    }
}

struct OfferView: View {
    @ObservedObject var engine: TransferEngine
    let meta: OfferMeta

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("收到文件请求")
                .font(.title3.bold())
                .padding(.horizontal, 20)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: "doc.fill")
                        .font(.title2)
                        .foregroundStyle(Color.brand)
                        .frame(width: 52, height: 52)
                        .background(Color.brand.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meta.fileName)
                            .font(.headline)
                            .lineLimit(3)
                        Text(formatSize(meta.size))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 14)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    DetailLine("文件名", meta.fileName)
                    DetailLine("文件大小", "\(formatSize(meta.size))（\(formatNumber(meta.size)) 字节）")
                    DetailLine("文件类型", "\(mimeLabel(meta.mime))（\(meta.mime)）")
                    DetailLine("发送方", meta.fromName)
                    DetailLine("保存位置", "「文件」App → 我的 iPhone → 简易文件传输")
                }
                .padding(.top, 12)
            }
            .padding(20)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 20)

            Spacer()

            Text("接收后文件会保存到「文件」App 的「简易文件传输」中，拒绝后对方会停止发送")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)

            HStack(spacing: 12) {
                Button {
                    engine.rejectOffer()
                } label: {
                    Text("拒绝").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button {
                    engine.acceptOffer()
                } label: {
                    Text("接收").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .padding(.top, 8)
    }
}

struct DetailLine: View {
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ReceiveProgressView: View {
    @ObservedObject var engine: TransferEngine
    let progress: ReceiveProgress

    private var ratio: Double {
        let total = max(progress.totalBytes, 1)
        return min(max(Double(progress.bytesDone) / Double(total), 0), 1)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                FileCard(
                    name: progress.meta.fileName,
                    subtitle: "\(formatSize(progress.meta.size)) · \(mimeLabel(progress.meta.mime))"
                )

                VStack(spacing: 14) {
                    Text("\(Int(ratio * 100))%")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.brand)
                    ProgressView(value: ratio)
                        .progressViewStyle(.linear)
                        .tint(Color.brand)
                    HStack {
                        Text("\(formatSize(progress.bytesDone)) / \(formatSize(progress.totalBytes))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(formatSpeed(progress.speedBps))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.brand)
                    }
                    Text("正在接收 · 来自「\(progress.meta.fromName)」")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                Button(role: .cancel) {
                    engine.cancelReceive()
                } label: {
                    Text("取消接收").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }
}

struct ReceiveResultView: View {
    @ObservedObject var engine: TransferEngine
    let result: ReceiveResult

    private var visual: (icon: String, color: Color, title: String) {
        switch result.outcome {
        case .saved:
            return ("checkmark.circle.fill", .green, "接收完成")
        case .rejected:
            return ("hand.raised.fill", .red, "已拒绝接收")
        case .failed:
            return ("exclamationmark.triangle.fill", .red, "接收失败")
        case .cancelled:
            return ("info.circle.fill", .secondary, "已取消接收")
        }
    }

    private var detailText: String {
        if result.outcome == .saved {
            return "\(result.detail)\n可在「文件」App → 我的 iPhone → 简易文件传输 中找到"
        }
        return result.detail
    }

    var body: some View {
        ResultLayout(
            icon: visual.icon,
            color: visual.color,
            title: visual.title,
            detail: detailText,
            savedURL: result.savedURL,
            primaryText: "完成",
            onPrimary: { engine.leaveReceive() },
            secondaryText: result.outcome == .saved ? "继续接收" : nil,
            onSecondary: result.outcome == .saved ? { engine.startReceiveMode() } : nil
        )
    }
}

// =====================================================================
// 公共结果页
// =====================================================================

struct ResultLayout: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String
    var savedURL: URL?
    let primaryText: String
    let onPrimary: () -> Void
    var secondaryText: String?
    var onSecondary: (() -> Void)?

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 50, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 96, height: 96)
                .background(color.opacity(0.12), in: Circle())
            Text(title)
                .font(.title2.bold())
            Text(detail)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let url = savedURL {
                ShareLink(item: url) {
                    Label("分享或导出文件", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .padding(.top, 4)
            }
            Spacer()
            if let secondaryText = secondaryText, let onSecondary = onSecondary {
                Button(action: onSecondary) {
                    Text(secondaryText).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            Button(action: onPrimary) {
                Text(primaryText).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(24)
    }
}
