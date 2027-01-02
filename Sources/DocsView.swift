import SwiftUI
import UIKit

struct DocsView: View {
    @State private var editingId: String?

    var body: some View {
        NavigationStack {
            if let id = editingId {
                DocEditorView(docId: id, onBack: { editingId = nil })
            } else {
                DocsHomeView(onOpen: { editingId = $0 })
            }
        }
    }
}

struct DocsHomeView: View {
    @ObservedObject var server = WebServer.shared
    @ObservedObject var docStore = DocStore.shared
    let onOpen: (String) -> Void

    @State private var deleteTarget: DocMeta?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                serviceCard

                HStack {
                    Text("协作文档（\(docStore.docs.count)）").font(.headline)
                    Spacer()
                    Button {
                        let d = docStore.create(title: "未命名文档")
                        onOpen(d.id)
                    } label: {
                        Label("新建", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }

                if docStore.docs.isEmpty {
                    Text("还没有文档。点「新建」创建第一篇；也可以启动服务后，在电脑浏览器里新建和编辑。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardBackground(cornerRadius: 18)
                } else {
                    ForEach(docStore.docs) { doc in
                        HStack(spacing: 8) {
                            Button {
                                onOpen(doc.id)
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
                            Button(role: .destructive) {
                                deleteTarget = doc
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("文档协作")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { docStore.refresh() }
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
    }

    private var serviceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("局域网协作服务").font(.headline)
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
                Text("访问地址（文档协作 / 文件共享站共用）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(server.url)
                    .font(.headline)
                    .foregroundStyle(Color.brand)
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = server.url
                    } label: {
                        Label("复制地址", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        if let u = URL(string: server.url) {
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
            Text("在电脑、平板或其他手机的浏览器里打开上面的地址，就能和这台设备一起在线编辑文档（输入自动保存，其他人的修改 1～2 秒内同步）。地址下加 /docs 进入文档协作，加 /files 进入文件共享站。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .cardBackground(cornerRadius: 22)
    }
}

struct DocEditorView: View {
    let docId: String
    let onBack: () -> Void

    @ObservedObject var docStore = DocStore.shared

    @State private var loaded = false
    @State private var title = ""
    @State private var content = ""
    @State private var savedTitle = ""
    @State private var savedContent = ""
    @State private var lastSavedAt: Double = 0
    @State private var lastPulledAt: Double = 0
    @State private var saving = false
    @State private var saveWork: DispatchWorkItem?

    private let pollTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    private var dirty: Bool {
        title != savedTitle || content != savedContent
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    backAndSave()
                } label: {
                    Image(systemName: "chevron.left").font(.headline)
                }
                TextField("文档标题", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(.headline)
                    .onChange(of: title) { _ in scheduleSave() }
                Button("完成") {
                    backAndSave()
                }
                .buttonStyle(.borderedProminent)
            }

            HStack(spacing: 6) {
                if saving {
                    ProgressView().scaleEffect(0.6).frame(width: 14, height: 14)
                }
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    pullLatest(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise").font(.footnote)
                }
            }

            TextEditor(text: $content)
                .font(.body)
                .padding(6)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onChange(of: content) { _ in scheduleSave() }

            Text("提示：启动协作服务后，其他人用浏览器打开「文档协作」也能同时编辑这篇文档")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationBarHidden(true)
        .onAppear { loadInitial() }
        .onReceive(pollTimer) { _ in pullLatest(force: false) }
    }

    private var statusText: String {
        if saving { return "保存中…" }
        if dirty { return "编辑中…（停止输入后自动保存）" }
        if lastSavedAt > 0 { return "已保存 \(formatClock(lastSavedAt))" }
        return "打开即可编辑，停止输入后自动保存"
    }

    private func loadInitial() {
        if loaded { return }
        loaded = true
        guard let d = docStore.get(docId) else { return }
        title = d.title
        content = d.content
        savedTitle = d.title
        savedContent = d.content
        lastSavedAt = d.updatedAt
        lastPulledAt = d.updatedAt
    }

    private func scheduleSave() {
        if !loaded { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func saveNow() {
        if !dirty { return }
        saving = true
        if let saved = docStore.save(docId, title: title, content: content) {
            savedTitle = saved.title
            savedContent = saved.content
            lastSavedAt = saved.updatedAt
            lastPulledAt = saved.updatedAt
        }
        saving = false
    }

    private func pullLatest(force: Bool) {
        if !loaded { return }
        if !force && (dirty || saving) { return }
        guard let remote = docStore.get(docId) else { return }
        if remote.updatedAt > lastPulledAt {
            if !force {
                if title == savedTitle && content == savedContent {
                    title = remote.title
                    content = remote.content
                    savedTitle = remote.title
                    savedContent = remote.content
                }
            }
            lastPulledAt = remote.updatedAt
            lastSavedAt = remote.updatedAt
        }
    }

    private func backAndSave() {
        saveWork?.cancel()
        saveNow()
        onBack()
    }
}
