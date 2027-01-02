import SwiftUI
import UIKit
import UniformTypeIdentifiers

// =====================================================================
// 工具首页
// =====================================================================

struct ToolsView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Text("本机 IP：\(NetUtils.primaryLanIp() ?? "未连接 Wi-Fi") · 全部工具都在同一局域网内直接工作，不消耗流量")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)

                    NavigationLink {
                        ScanView()
                    } label: {
                        ToolCardRow(
                            systemImage: "wifi",
                            title: "局域网扫描",
                            subtitle: "发现网络中的手机、电脑、路由器、打印机等在线设备"
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        SpeedTestView()
                    } label: {
                        ToolCardRow(
                            systemImage: "speedometer",
                            title: "内网测速",
                            subtitle: "测量本机与已配对设备之间的实际传输速度"
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        RingToolView()
                    } label: {
                        ToolCardRow(
                            systemImage: "bell.badge.fill",
                            title: "查找设备",
                            subtitle: "让已配对设备响铃并振动，找不到手机时用（60 秒自动停）"
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        ShareFilesView()
                    } label: {
                        ToolCardRow(
                            systemImage: "folder.fill",
                            title: "文件共享站",
                            subtitle: "用浏览器与电脑互传文件，手机当文件服务器"
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        NetInfoView()
                    } label: {
                        ToolCardRow(
                            systemImage: "desktopcomputer",
                            title: "网络信息",
                            subtitle: "查看本机 IP、子网掩码、端口与已配对设备"
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("局域网工具")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct ToolCardRow: View {
    let systemImage: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.brand)
                .frame(width: 38, height: 38)
                .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// =====================================================================
// 局域网扫描
// =====================================================================

struct ScanView: View {
    @ObservedObject var scanner = LanScanner.shared

    private var statusText: String {
        if let err = scanner.state.error, !err.isEmpty { return err }
        if scanner.state.scanning { return scanner.state.phase.isEmpty ? "正在扫描…" : scanner.state.phase }
        if scanner.state.appDevices.isEmpty && scanner.state.otherDevices.isEmpty {
            return "还没有扫描"
        }
        return "扫描完成：发现 \(scanner.state.appDevices.count) 台工具箱设备，\(scanner.state.otherDevices.count) 台其他设备"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(statusText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(scanner.state.error != nil ? Color.red : Color.primary)
                    if scanner.state.scanning {
                        ProgressView(value: Double(scanner.state.progress) / 100.0)
                        Text("\(scanner.state.progress)%").font(.caption2).foregroundStyle(.secondary)
                    }
                    if !scanner.state.subnetText.isEmpty {
                        Text("扫描范围：\(scanner.state.subnetText) · 广播发现 + TCP 端口探测")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .cardBackground(cornerRadius: 18)

                Text("安装了局域网工具箱的设备（\(scanner.state.appDevices.count)）")
                    .font(.subheadline.weight(.semibold))
                if scanner.state.appDevices.isEmpty {
                    Text(scanner.state.scanning ? "正在搜索…" : "没有发现其他安装了局域网工具箱的设备（请确认对方也打开了 App 且连接同一个 Wi-Fi）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(scanner.state.appDevices) { dev in
                        DeviceCardView(dev: dev)
                    }
                }

                Text("网络中的其他设备（\(scanner.state.otherDevices.count)）")
                    .font(.subheadline.weight(.semibold))
                if scanner.state.otherDevices.isEmpty {
                    Text(scanner.state.scanning ? "正在探测端口…" : "没有发现开放常见端口的设备")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(scanner.state.otherDevices) { dev in
                        DeviceCardView(dev: dev)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("局域网扫描")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    scanner.scan()
                } label: {
                    if scanner.state.scanning {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(scanner.state.scanning)
            }
        }
        .onAppear {
            if !scanner.state.scanning && scanner.state.appDevices.isEmpty && scanner.state.otherDevices.isEmpty
                && scanner.state.error == nil && scanner.state.progress == 0 {
                scanner.scan()
            }
        }
    }
}

struct DeviceCardView: View {
    let dev: ScanDevice

    private var typeText: String {
        if !dev.guessedType.isEmpty { return dev.guessedType }
        return dev.isApp ? "局域网工具箱" : "在线设备"
    }

    private var portText: String {
        if dev.openPorts.isEmpty { return "" }
        return "开放端口：" + dev.openPorts.map { String($0) }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: dev.isApp ? "iphone" : "desktopcomputer")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(dev.isApp ? Color.brand : Color.secondary)
                .frame(width: 36, height: 36)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if dev.name.isEmpty {
                        Text(dev.ip).font(.subheadline.weight(.semibold))
                    } else {
                        Text(dev.name).font(.subheadline.weight(.semibold))
                        Text(dev.ip).font(.caption).foregroundStyle(.secondary)
                    }
                    if dev.isApp && dev.paired {
                        Text("已配对")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.brand.opacity(0.15), in: Capsule())
                            .foregroundStyle(Color.brand)
                    }
                }
                Text(typeText).font(.caption).foregroundStyle(.secondary)
                if !portText.isEmpty {
                    Text(portText).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// =====================================================================
// 内网测速
// =====================================================================

struct SpeedTestView: View {
    @ObservedObject var engine = TransferEngine.shared

    var body: some View {
        let paired = engine.store.paired
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                statusCard
                Text("已配对设备（\(paired.count)）").font(.subheadline.weight(.semibold))
                if paired.isEmpty {
                    Text("还没有已配对设备，请先到「配对」页完成配对。测速只会在已配对的设备之间进行。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(paired) { d in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).font(.subheadline.weight(.medium))
                                Text("\(d.ip):\(String(d.port))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("开始测速") {
                                engine.startSpeedTest(d)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isRunning)
                        }
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                Text("测速方式：本机从对方下载 30 MB 数据并计算平均速度。结果受 Wi-Fi 信号、设备性能和双方忙碌程度影响。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("内网测速")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var isRunning: Bool {
        if case .running = engine.speedTest { return true }
        return false
    }

    @ViewBuilder
    private var statusCard: some View {
        switch engine.speedTest {
        case .idle:
            VStack(alignment: .leading, spacing: 4) {
                Text("还没有测速").font(.subheadline.weight(.semibold))
                Text("从下方选择一台已配对设备开始测速").font(.footnote).foregroundStyle(.secondary)
            }
            .cardBackground(cornerRadius: 18)

        case .running(let peer, let bytesDone, let totalBytes, let speedBps):
            VStack(alignment: .leading, spacing: 6) {
                Text("正在测速：\(peer.name)").font(.subheadline.weight(.semibold))
                ProgressView(value: Double(bytesDone), total: Double(max(1, totalBytes)))
                Text("已接收 \(formatSize(bytesDone)) / \(formatSize(totalBytes))")
                    .font(.caption).foregroundStyle(.secondary)
                Text(formatSpeed(speedBps))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.brand)
                Button("取消测速") {
                    engine.cancelSpeedTest()
                }
                .buttonStyle(.bordered)
            }
            .cardBackground(cornerRadius: 18)

        case .finished(let peer, let mbps, let bytes, let elapsedMs):
            let mbyte = elapsedMs > 0 ? Double(bytes) / 1024.0 / 1024.0 / (elapsedMs / 1000.0) : 0
            VStack(alignment: .leading, spacing: 4) {
                Text("测速完成：\(peer.name)").font(.subheadline.weight(.semibold))
                Text(String(format: "%.1f Mbps", mbps))
                    .font(.title.weight(.bold))
                    .foregroundStyle(Color.brand)
                Text(String(format: "约 %.1f MB/s · 共接收 %@ · 用时 %@", mbyte, formatSize(bytes), formatDuration(elapsedMs)))
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("再测一次") {
                        engine.startSpeedTest(peer)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("清除结果") {
                        engine.resetSpeedTest()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .cardBackground(cornerRadius: 18)

        case .failed(let peer, let detail):
            VStack(alignment: .leading, spacing: 6) {
                Text("测速失败：\(peer.name)").font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("重试") {
                        engine.startSpeedTest(peer)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("关闭") {
                        engine.resetSpeedTest()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .cardBackground(cornerRadius: 18)
        }
    }
}

// =====================================================================
// 查找设备（响铃）
// =====================================================================

struct RingToolView: View {
    @ObservedObject var engine = TransferEngine.shared
    @State private var message = ""
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State private var sendingTo: String?

    var body: some View {
        let paired = engine.store.paired
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("让已配对的设备响铃").font(.subheadline.weight(.semibold))
                    Text("适合找不到另一台手机或平板时使用：对方设备会播放响铃并持续振动，60 秒后自动停止，也可以在对方设备上点「停止响铃」。对方设备需要打开着 App 且连接同一个 Wi-Fi。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if !message.isEmpty {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                }
                .cardBackground(cornerRadius: 18)

                Text("已配对设备（\(paired.count)）").font(.subheadline.weight(.semibold))
                if paired.isEmpty {
                    Text("还没有已配对设备，请先到「配对」页完成配对。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(paired) { d in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).font(.subheadline.weight(.medium))
                                Text("\(d.ip):\(String(d.port))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                sendingTo = d.id
                                engine.sendRing(d) { result in
                                    sendingTo = nil
                                    message = result
                                    alertMessage = result
                                    showAlert = true
                                }
                            } label: {
                                Label("响铃", systemImage: "bell.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(sendingTo != nil)
                        }
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("查找设备")
        .navigationBarTitleDisplayMode(.inline)
        .alert(isPresented: $showAlert) {
            Alert(title: Text("查找设备"), message: Text(alertMessage), dismissButton: .default(Text("好的")))
        }
    }
}

// =====================================================================
// 文件共享站
// =====================================================================

struct ShareFilesView: View {
    @ObservedObject var server = WebServer.shared
    @ObservedObject var shareStore = ShareStore.shared

    @State private var showPicker = false
    @State private var deleteTarget: ShareFile?
    @State private var tip = ""
    @State private var exporting: ShareFile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                serverCard

                HStack {
                    Text("共享文件（\(shareStore.files.count)）").font(.headline)
                    Spacer()
                    Button {
                        showPicker = true
                    } label: {
                        Label("添加文件", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }

                if !tip.isEmpty {
                    Text(tip).font(.footnote).foregroundStyle(.secondary)
                }

                if shareStore.files.isEmpty {
                    Text("共享目录还是空的。点「添加文件」把手机里的文件放进共享目录，电脑浏览器打开上面的地址就能下载；电脑上传的文件也会出现在这里。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardBackground(cornerRadius: 18)
                } else {
                    ForEach(shareStore.files) { f in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text("\(formatSize(f.size)) · \(formatDateTime(f.mtime))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button {
                                exporting = f
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                            Button(role: .destructive) {
                                deleteTarget = f
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }

                Text("共享目录位置：文件 App → 我的 iPhone → 局域网工具箱 → 共享文件")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("文件共享站")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { shareStore.refresh() }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    if let name = shareStore.addFromURL(url) {
                        tip = "已添加到共享目录：\(name)"
                    } else {
                        tip = "添加失败：无法读取所选文件"
                    }
                }
            case .failure:
                tip = "没有选择文件"
            }
        }
        .sheet(item: $exporting) { f in
            DocumentExportPicker(url: shareStore.fileURL(f.name) ?? shareStore.dir)
        }
        .alert(item: $deleteTarget) { target in
            Alert(
                title: Text("删除共享文件"),
                message: Text("确定从共享目录删除「\(target.name)」吗？"),
                primaryButton: .destructive(Text("删除")) {
                    if shareStore.delete(target.name) {
                        tip = "已删除：\(target.name)"
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("文件共享服务").font(.headline)
                    Text(server.running ? "正在运行 · 同一 Wi-Fi 下的设备都可以访问" : "已停止 · 启动后其他设备才能通过浏览器访问")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if server.running {
                    Button("停止") { server.stop() }.buttonStyle(.bordered)
                } else {
                    Button("启动服务") { server.start() }.buttonStyle(.borderedProminent)
                }
            }
            if server.running && !server.url.isEmpty {
                Text("文件共享站地址").font(.caption).foregroundStyle(.secondary)
                Text(server.url + "/files").font(.subheadline.weight(.semibold)).foregroundStyle(Color.brand).textSelection(.enabled)
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = server.url + "/files"
                        tip = "已复制地址"
                    } label: {
                        Label("复制地址", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        if let u = URL(string: server.url + "/files") {
                            UIApplication.shared.open(u)
                        }
                    } label: {
                        Label("浏览器打开", systemImage: "safari").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            if let err = server.error, !err.isEmpty {
                Text(err).font(.footnote).foregroundStyle(.red)
            }
            Text("在电脑浏览器里打开上面的地址，就能上传、下载、删除这些文件，不需要在电脑上装任何软件。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .cardBackground(cornerRadius: 22)
    }
}

struct DocumentExportPicker: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        return UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
}

// =====================================================================
// 网络信息
// =====================================================================

struct NetInfoView: View {
    @ObservedObject var server = WebServer.shared
    @ObservedObject var engine = TransferEngine.shared
    @ObservedObject var store = TransferEngine.shared.store
    @State private var tick = 0

    var body: some View {
        let info = NetUtils.subnetInfo()
        let ip = info?.ip ?? "未连接 Wi-Fi"
        let rows: [(String, String)] = [
            ("本机名称", store.deviceName),
            ("局域网 IP", ip),
            ("子网掩码", info?.netmask ?? "-"),
            ("网段", info.map { "\($0.networkBase).0/\($0.prefixLength)" } ?? "-"),
            ("广播地址", info?.broadcast ?? "-"),
            ("文件传输端口", "TCP \(String(TransferEngine.tcpPort))"),
            ("局域网发现端口", "UDP \(String(LanScanner.beaconPort))"),
            ("Web 服务", server.running ? "运行中 · \(server.url)" : "未启动"),
            ("已配对设备", "\(store.paired.count) 台")
        ]

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { idx, item in
                        HStack(alignment: .top) {
                            Text(item.0).font(.subheadline).foregroundStyle(.secondary)
                            Spacer(minLength: 12)
                            Text(item.1)
                                .font(.subheadline.weight(.medium))
                                .multilineTextAlignment(.trailing)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 10)
                        if idx < rows.count - 1 {
                            Divider()
                        }
                    }
                }
                .cardBackground(cornerRadius: 18)

                HStack {
                    Button {
                        tick += 1
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        UIPasteboard.general.string = ip
                    } label: {
                        Label("复制 IP", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(info == nil)
                }

                if !store.paired.isEmpty {
                    Text("已配对设备").font(.subheadline.weight(.semibold))
                    ForEach(store.paired) { d in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(d.name).font(.subheadline.weight(.medium))
                            HStack(spacing: 12) {
                                Text("IP：\(d.ip)").font(.caption).foregroundStyle(.secondary)
                                Text("端口：\(String(d.port))").font(.caption).foregroundStyle(.secondary)
                                Text("配对时间：\(formatDateTime(d.pairedAt))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }

                Text("提示：两台设备要互相传文件，需要连接同一个 Wi-Fi（或同一台手机的热点）。如果公司/学校 Wi-Fi 开启了「AP 隔离」，设备之间互相访问会被禁止，可以改用手机热点。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("网络信息")
        .navigationBarTitleDisplayMode(.inline)
    }
}
