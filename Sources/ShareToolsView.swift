import SwiftUI
import UIKit
import UniformTypeIdentifiers

// =====================================================================
// 文件共享（原生 App 之间，通过统一局域网服务，端口 48970）
// =====================================================================

struct ShareFilesView: View {
    @ObservedObject var engine = TransferEngine.shared
    @ObservedObject var store = TransferEngine.shared.store
    @ObservedObject var shareStore = ShareStore.shared

    @State private var showLocalPicker = false
    @State private var showUploadPicker = false
    @State private var uploadTarget: PairedDevice?
    @State private var deleteTarget: ShareFile?
    @State private var tip = ""
    @State private var exporting: ShareFile?
    @State private var remoteShares: [String: [ShareFile]] = [:]
    @State private var remoteFailed: Set<String> = []
    @State private var taskActive = false
    @State private var taskLabel = ""
    @State private var taskProgress: Double = 0
    @State private var taskKey = ""

    private let timer = Timer.publish(every: 4, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                introCard

                HStack {
                    Text("本机共享（\(shareStore.files.count)）").font(.headline)
                    Spacer()
                    Button {
                        showLocalPicker = true
                    } label: {
                        Label("添加文件", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }

                if !tip.isEmpty {
                    Text(tip).font(.footnote).foregroundStyle(.secondary)
                }

                if shareStore.files.isEmpty {
                    Text("本机共享目录是空的。点「添加文件」把手机里的文件放进共享目录，已配对设备就能在下面看到并下载。")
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

                HStack {
                    Text("已配对设备的共享（\(store.paired.count) 台设备）").font(.headline)
                    Spacer()
                    Button {
                        refreshRemote()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }

                if store.paired.isEmpty {
                    Text("还没有已配对设备。到「配对」页完成配对后，就能浏览、下载对方的共享文件，也能把文件上传到对方设备。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardBackground(cornerRadius: 18)
                } else {
                    ForEach(store.paired) { device in
                        deviceSection(device)
                    }
                }

                Text("接收/下载的文件保存在「文件」App → 我的 iPhone → 局域网工具箱；本机共享目录在「共享文件」文件夹。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("文件共享")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            shareStore.refresh()
            refreshRemote()
        }
        .onReceive(timer) { _ in
            refreshRemote()
        }
        .fileImporter(isPresented: $showLocalPicker, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    if let name = shareStore.addFromURL(url) {
                        tip = "已添加到本机共享：\(name)"
                        refreshRemote()
                    } else {
                        tip = "添加失败：无法读取所选文件"
                    }
                }
            case .failure:
                tip = "没有选择文件"
            }
        }
        .fileImporter(isPresented: $showUploadPicker, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            let device = uploadTarget
            uploadTarget = nil
            guard let device = device, case .success(let urls) = result, let url = urls.first else {
                return
            }
            startUpload(device, url)
        }
        .sheet(item: $exporting) { f in
            DocumentExportPicker(url: shareStore.fileURL(f.name) ?? shareStore.dir)
        }
        .alert(item: $deleteTarget) { target in
            Alert(
                title: Text("删除共享文件"),
                message: Text("确定从本机共享目录删除「\(target.name)」吗？"),
                primaryButton: .destructive(Text("删除")) {
                    if shareStore.delete(target.name) {
                        tip = "已删除：\(target.name)"
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("设备间文件共享").font(.headline)
            Text("把文件放进本机共享目录，其他已配对设备就能看到并下载；也可以把文件直接上传到对方设备的共享目录。全部走统一的局域网服务，不需要浏览器。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if taskActive {
                Text(taskLabel).font(.footnote.weight(.medium))
                ProgressView(value: taskProgress)
                Text("\(Int(taskProgress * 100))%").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 22)
    }

    @ViewBuilder
    private func deviceSection(_ device: PairedDevice) -> some View {
        let failed = remoteFailed.contains(device.id)
        let files = remoteShares[device.id]

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("「\(device.name)」 · \(device.ip)")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(failed ? "离线或无法连接" : (files == nil ? "检测中…" : "在线 · \(files?.count ?? 0) 个共享文件"))
                        .font(.caption)
                        .foregroundStyle(failed ? Color.secondary : Color.green)
                }
                Spacer(minLength: 4)
                Button("上传文件") {
                    uploadTarget = device
                    showUploadPicker = true
                }
                .buttonStyle(.bordered)
                .disabled(taskActive)
            }

            if failed {
                Text("无法连接到「\(device.name)」：请确认对方已打开 App 且在同一 Wi-Fi，稍后会自动重试。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardBackground(cornerRadius: 16)
            } else if let files = files {
                if files.isEmpty {
                    Text("「\(device.name)」的共享目录是空的。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardBackground(cornerRadius: 16)
                } else {
                    ForEach(files) { f in
                        let rowKey = "download|\(device.id)|\(f.name)"
                        let busy = taskActive && taskKey == rowKey
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.name).font(.subheadline.weight(.medium)).lineLimit(2)
                                    Text("\(formatSize(f.size)) · \(formatDateTime(f.mtime))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                if busy {
                                    Text("\(Int(taskProgress * 100))%")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Color.brand)
                                } else {
                                    Button("下载") {
                                        startDownload(device, f)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(taskActive)
                                }
                            }
                            if busy {
                                ProgressView(value: taskProgress)
                            }
                        }
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
        }
    }

    private func refreshRemote() {
        shareStore.refresh()
        let devices = store.paired
        if devices.isEmpty {
            remoteShares = [:]
            remoteFailed = []
            return
        }
        for d in devices {
            DispatchQueue.global(qos: .utility).async {
                let list = engine.listRemoteSharesSync(d)
                DispatchQueue.main.async {
                    if let list = list {
                        remoteShares[d.id] = list
                        remoteFailed.remove(d.id)
                    } else {
                        remoteFailed.insert(d.id)
                    }
                }
            }
        }
    }

    private func startDownload(_ device: PairedDevice, _ f: ShareFile) {
        taskActive = true
        taskKey = "download|\(device.id)|\(f.name)"
        taskLabel = "正在下载「\(f.name)」"
        taskProgress = 0
        engine.downloadRemoteShare(device, name: f.name, onProgress: { done, total, _ in
            let p = total > 0 ? min(1.0, Double(done) / Double(total)) : 0
            DispatchQueue.main.async { taskProgress = p }
        }, completion: { path in
            taskActive = false
            taskKey = ""
            if let path = path {
                tip = "已保存：\(path)"
            } else {
                tip = "下载失败：对方离线或连接中断"
            }
        })
    }

    private func startUpload(_ device: PairedDevice, _ url: URL) {
        taskActive = true
        taskKey = "upload|\(device.id)"
        taskLabel = "正在上传「\(url.lastPathComponent)」到「\(device.name)」"
        taskProgress = 0
        engine.uploadToRemoteShare(device, fileURL: url, name: url.lastPathComponent, onProgress: { done, total, _ in
            let p = total > 0 ? min(1.0, Double(done) / Double(total)) : 0
            DispatchQueue.main.async { taskProgress = p }
        }, completion: { saved in
            taskActive = false
            taskKey = ""
            if let saved = saved {
                tip = "已上传到「\(device.name)」：\(saved)"
                refreshRemote()
            } else {
                tip = "上传失败：请确认「\(device.name)」在线且在同一 Wi-Fi"
            }
        })
    }
}

// =====================================================================
// 网络信息（统一服务端口与状态）
// =====================================================================

struct NetInfoView: View {
    @ObservedObject var engine = TransferEngine.shared
    @ObservedObject var store = TransferEngine.shared.store
    @ObservedObject var monitor = ServiceMonitor.shared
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
            ("统一服务状态", monitor.online ? "在线（健康检测通过）" : "离线"),
            ("统一服务端口", "TCP \(String(TransferEngine.tcpPort))（传文件/文档/聊天/共享共用）"),
            ("配对广播端口", "UDP \(String(TransferEngine.udpPort))"),
            ("设备发现端口", "UDP \(String(LanScanner.beaconPort))"),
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
