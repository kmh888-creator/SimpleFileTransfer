import SwiftUI

/// 编辑目标：本机文档（device == nil），或已配对设备上的文档
struct DocEditTarget: Identifiable, Equatable {
    let device: PairedDevice?
    let docId: String

    var id: String {
        return (device?.id ?? "local") + "|" + docId
    }
}

private struct RemoteDeleteTarget: Identifiable {
    let device: PairedDevice
    let meta: DocMeta
    var id: String { device.id + "|" + meta.id }
}

struct DocsView: View {
    @ObservedObject var engine: TransferEngine
    @State private var editing: DocEditTarget?

    var body: some View {
        NavigationStack {
            if let target = editing {
                DocEditorView(engine: engine, target: target, onBack: { editing = nil })
            } else {
                DocsHomeView(engine: engine, store: engine.store, onOpen: { editing = $0 })
            }
        }
    }
}

struct DocsHomeView: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var store: PairingStore
    @ObservedObject var docStore = DocStore.shared
    let onOpen: (DocEditTarget) -> Void

    @State private var deleteTarget: DocMeta?
    @State private var deleteRemote: RemoteDeleteTarget?
    @State private var remoteDocs: [String: [DocMeta]] = [:]
    @State private var remoteFailed: Set<String> = []

    private let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                introCard

                HStack {
                    Text("本机文档（\(docStore.docs.count)）").font(.headline)
                    Spacer()
                    Button {
                        let d = docStore.create(title: "未命名文档")
                        onOpen(DocEditTarget(device: nil, docId: d.id))
                    } label: {
                        Label("新建", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }

                if docStore.docs.isEmpty {
                    Text("本机还没有文档，点「新建」创建一篇。其他已配对设备打开「文档」页就能看到并一起编辑。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardBackground(cornerRadius: 18)
                } else {
                    ForEach(docStore.docs) { doc in
                        HStack(spacing: 8) {
                            Button {
                                onOpen(DocEditTarget(device: nil, docId: doc.id))
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(doc.title).font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(.primary)
                                    Text("\(formatDateTime(doc.updatedAt)) · \(doc.size) 字 · 第 \(doc.rev) 次保存")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button {
                                onOpen(DocEditTarget(device: nil, docId: doc.id))
                            } label: {
                                Text("编辑").font(.footnote)
                            }
                            .buttonStyle(.bordered)
                            Button(role: .destructive) {
                                deleteTarget = doc
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }

                HStack {
                    Text("已配对设备上的文档（\(store.paired.count) 台设备）").font(.headline)
                    Spacer()
                    Button {
                        refreshRemote()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }

                if store.paired.isEmpty {
                    Text("还没有已配对设备。到「配对」页用临时配对码连接另一台设备后，就可以互相查看、共同编辑对方的文档。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardBackground(cornerRadius: 18)
                } else {
                    ForEach(store.paired) { device in
                        deviceSection(device)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("文档协作")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            docStore.refresh()
            refreshRemote()
        }
        .onReceive(timer) { _ in
            refreshRemote()
        }
        .alert(item: $deleteTarget) { target in
            Alert(
                title: Text("删除文档"),
                message: Text("确定删除《\(target.title)》吗？删除后无法恢复。"),
                primaryButton: .destructive(Text("删除")) {
                    _ = docStore.delete(target.id)
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
        .alert(item: $deleteRemote) { target in
            Alert(
                title: Text("删除对方设备上的文档"),
                message: Text("确定从「\(target.device.name)」删除《\(target.meta.title)》吗？删除后无法恢复。"),
                primaryButton: .destructive(Text("删除")) {
                    let device = target.device
                    let docId = target.meta.id
                    DispatchQueue.global(qos: .utility).async {
                        _ = engine.deleteRemoteDocSync(device, id: docId)
                        DispatchQueue.main.async { refreshRemote() }
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("在线文档协作").font(.headline)
            Text("文档通过统一的局域网服务在各设备之间实时同步，打开同一篇文档即可一起编辑，修改 1～2 秒内互相可见，无需浏览器。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 22)
    }

    @ViewBuilder
    private func deviceSection(_ device: PairedDevice) -> some View {
        let failed = remoteFailed.contains(device.id)
        let docs = remoteDocs[device.id]

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("「\(device.name)」 · \(device.ip)")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(failed ? "离线或无法连接" : (docs == nil ? "检测中…" : "在线 · \(docs?.count ?? 0) 篇"))
                    .font(.caption)
                    .foregroundStyle(failed ? Color.secondary : Color.green)
            }

            if failed {
                Text("无法连接到「\(device.name)」：请确认对方已打开 App 且在同一 Wi-Fi，稍后会自动重试。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardBackground(cornerRadius: 16)
            } else if let docs = docs {
                if docs.isEmpty {
                    Text("「\(device.name)」上还没有文档。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardBackground(cornerRadius: 16)
                } else {
                    ForEach(docs) { meta in
                        HStack(spacing: 8) {
                            Button {
                                onOpen(DocEditTarget(device: device, docId: meta.id))
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(meta.title).font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(.primary)
                                    Text("\(formatDateTime(meta.updatedAt)) · \(meta.size) 字 · 第 \(meta.rev) 次保存")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button {
                                onOpen(DocEditTarget(device: device, docId: meta.id))
                            } label: {
                                Text("共同编辑").font(.footnote)
                            }
                            .buttonStyle(.bordered)
                            Button(role: .destructive) {
                                deleteRemote = RemoteDeleteTarget(device: device, meta: meta)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
        }
    }

    private func refreshRemote() {
        let devices = store.paired
        if devices.isEmpty {
            remoteDocs = [:]
            remoteFailed = []
            return
        }
        for d in devices {
            DispatchQueue.global(qos: .utility).async {
                let docs = engine.listRemoteDocsSync(d)
                DispatchQueue.main.async {
                    if let docs = docs {
                        remoteDocs[d.id] = docs
                        remoteFailed.remove(d.id)
                    } else {
                        remoteFailed.insert(d.id)
                    }
                }
            }
        }
    }
}

struct DocEditorView: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var docStore = DocStore.shared
    let target: DocEditTarget
    let onBack: () -> Void

    @State private var loaded = false
    @State private var missing = false
    @State private var title = ""
    @State private var content = ""
    @State private var baseTitle = ""
    @State private var baseContent = ""
    @State private var baseUpdatedAt: Double = 0
    @State private var baseRev = 0
    @State private var saving = false
    @State private var lastSavedAt: Double = 0
    @State private var notice: String?
    @State private var pendingSave: DispatchWorkItem?

    private let pollTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    private var dirty: Bool {
        return loaded && (title != baseTitle || content != baseContent)
    }

    private var deviceName: String {
        return target.device?.name ?? "对方"
    }

    var body: some View {
        Group {
            if missing {
                VStack(spacing: 14) {
                    Text(target.device != nil
                         ? "读取失败：文档不存在，或「\(deviceName)」当前离线"
                         : "文档不存在或已被删除")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Button("返回") { onBack() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !loaded {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(target.device != nil ? "正在从「\(deviceName)」读取文档…" : "正在打开文档…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                editorBody
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(target.device == nil ? "本机文档" : "来自「\(deviceName)」")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("完成") { finish() }
            }
        }
        .onAppear { load() }
        .onDisappear { pendingSave?.cancel() }
        .onReceive(pollTimer) { _ in pollOnce() }
        .onChange(of: title) { _ in scheduleSave() }
        .onChange(of: content) { _ in scheduleSave() }
    }

    private var statusText: String {
        if saving { return "保存中…" }
        if dirty { return "编辑中…（停止输入后自动保存）" }
        return "已保存 \(formatClock(lastSavedAt)) · 第 \(baseRev) 次保存"
    }

    private var editorBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("文档标题", text: $title)
                .textFieldStyle(.roundedBorder)
                .font(.headline)

            HStack(spacing: 6) {
                if saving {
                    ProgressView().scaleEffect(0.6)
                }
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(target.device == nil ? "本机文档" : "来自「\(deviceName)」")
                    .font(.caption)
                    .foregroundStyle(Color.brand)
            }

            if let notice = notice, !notice.isEmpty {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            TextEditor(text: $content)
                .font(.body)
                .padding(6)
                .scrollContentBackground(.hidden)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color(uiColor: .separator).opacity(0.5), lineWidth: 1)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Text(target.device == nil
                 ? "提示：已配对的设备在「文档」页的「已配对设备上的文档」里能看到这篇文档，打开即可一起编辑；修改每 1.5 秒自动同步。"
                 : "正在直接编辑「\(deviceName)」上的文档，对方和共同打开这篇文档的设备都会看到你的修改。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func load() {
        if loaded || missing { return }
        if let device = target.device {
            let docId = target.docId
            DispatchQueue.global(qos: .utility).async {
                var found: Doc? = nil
                for _ in 0..<3 {
                    found = engine.getRemoteDocSync(device, id: docId)
                    if found != nil { break }
                    Thread.sleep(forTimeInterval: 0.7)
                }
                DispatchQueue.main.async {
                    if let d = found {
                        apply(d)
                    } else {
                        missing = true
                    }
                }
            }
        } else if let d = docStore.get(target.docId) {
            apply(d)
        } else {
            missing = true
        }
    }

    private func apply(_ d: Doc) {
        title = d.title
        content = d.content
        baseTitle = d.title
        baseContent = d.content
        baseUpdatedAt = d.updatedAt
        baseRev = d.rev
        lastSavedAt = d.updatedAt
        loaded = true
    }

    private func scheduleSave() {
        if !loaded { return }
        let t = title
        let c = content
        if t == baseTitle && c == baseContent { return }
        pendingSave?.cancel()
        let work = DispatchWorkItem { [t, c] in
            performSave(t, c)
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    private func performSave(_ t: String, _ c: String) {
        if !loaded { return }
        if t == baseTitle && c == baseContent { return }
        saving = true
        if let device = target.device {
            let docId = target.docId
            DispatchQueue.global(qos: .utility).async {
                let saved = engine.putRemoteDocSync(device, id: docId, title: t, content: c)
                DispatchQueue.main.async {
                    saving = false
                    if let saved = saved {
                        baseTitle = t
                        baseContent = c
                        baseUpdatedAt = saved.updatedAt
                        baseRev = saved.rev
                        lastSavedAt = saved.updatedAt
                        notice = nil
                        if title != t || content != c {
                            scheduleSave()
                        }
                    } else {
                        notice = "保存失败：暂时连不上「\(device.name)」，内容仍保留在本页，恢复后会在下次修改时重试"
                    }
                }
            }
        } else {
            if let saved = docStore.save(target.docId, title: t, content: c) {
                saving = false
                baseTitle = t
                baseContent = c
                baseUpdatedAt = saved.updatedAt
                baseRev = saved.rev
                lastSavedAt = saved.updatedAt
                notice = nil
                if title != t || content != c {
                    scheduleSave()
                }
            } else {
                saving = false
                notice = "保存失败：文档可能已被删除"
            }
        }
    }

    private func pollOnce() {
        if !loaded || missing || saving { return }
        if title != baseTitle || content != baseContent { return }
        let docId = target.docId
        if let device = target.device {
            DispatchQueue.global(qos: .utility).async {
                let d = engine.getRemoteDocSync(device, id: docId)
                DispatchQueue.main.async {
                    guard let d = d else { return }
                    if title == baseTitle && content == baseContent && d.updatedAt > baseUpdatedAt {
                        apply(d)
                    }
                }
            }
        } else if let d = docStore.get(docId) {
            if d.updatedAt > baseUpdatedAt && title == baseTitle && content == baseContent {
                apply(d)
            }
        }
    }

    private func finish() {
        let t = title
        let c = content
        if loaded && (t != baseTitle || c != baseContent) {
            pendingSave?.cancel()
            if let device = target.device {
                engine.putRemoteDocAsync(device, id: target.docId, title: t, content: c)
            } else {
                _ = docStore.save(target.docId, title: t, content: c)
            }
        }
        onBack()
    }
}
