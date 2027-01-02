import SwiftUI
import UIKit
import Foundation

// =====================================================================
// 液态玻璃样式（iOS 26 Liquid Glass；旧系统自动回退为超薄材质玻璃）
// =====================================================================

struct GlassPanel<Content: View>: View {
    var cornerRadius: CGFloat = 26
    var tint: Color? = nil
    let content: () -> Content

    init(cornerRadius: CGFloat = 26, tint: Color? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content()
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(glassValue, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            legacy
        }
        #else
        legacy
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var glassValue: Glass {
        if let tint = tint {
            return Glass.regular.tint(tint)
        }
        return Glass.regular
    }
    #endif

    private var legacy: some View {
        content()
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.4), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.08), radius: 14, x: 0, y: 6)
    }
}

/// 胶囊形液态玻璃（悬浮状态条 / 共享提示）
struct LiquidGlassPill: ViewModifier {
    var tint: Color? = nil

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let tint = tint {
                content.glassEffect(.regular.tint(tint), in: Capsule())
            } else {
                content.glassEffect(.regular, in: Capsule())
            }
        } else {
            legacy(content)
        }
        #else
        legacy(content)
        #endif
    }

    private func legacy(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.8))
            .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 4)
    }
}

/// 液态玻璃主按钮（iOS 26 的 .glassProminent，旧系统回退为 .borderedProminent）
struct GlassProminentButton: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
        #else
        content.buttonStyle(.borderedProminent)
        #endif
    }
}

/// 液态玻璃普通按钮（iOS 26 的 .glass，旧系统回退为 .bordered）
struct GlassButton: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
        #else
        content.buttonStyle(.bordered)
        #endif
    }
}

extension View {
    /// 全局浮层：顶部「正在共享屏幕」胶囊 + 全屏「请求查看你的屏幕」确认层
    func screenMirrorOverlays() -> some View {
        self
            .overlay(alignment: .top) {
                ScreenShareBanner()
            }
            .overlay {
                ScreenIncomingOverlay()
            }
    }
}

// =====================================================================
// 查看屏幕（工具页入口）
// =====================================================================

struct ScreenMirrorView: View {
    @ObservedObject var engine = TransferEngine.shared
    @ObservedObject var store = TransferEngine.shared.store
    @ObservedObject var center = ScreenMirrorCenter.shared

    private var isStreaming: Bool {
        if case .streaming = center.viewPhase { return true }
        return false
    }

    private var isRequesting: Bool {
        if case .requesting = center.viewPhase { return true }
        return false
    }

    var body: some View {
        ZStack {
            // 液态玻璃需要背后有内容可折射：用带品牌色的柔和渐变作底
            LinearGradient(
                colors: [
                    Color.brand.opacity(0.20),
                    Color(uiColor: .systemGroupedBackground),
                    Color.brandTeal.opacity(0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 14) {
                    introPanel

                    if case .starting(let name) = center.sharePhase {
                        sharingPanel(name: name, text: "已允许对方的查看请求，正在启动系统屏幕录制…")
                    }
                    if case .sharing(let name) = center.sharePhase {
                        sharingPanel(name: name, text: "正在共享屏幕，对方只能看到画面；你可以随时停止共享。")
                    }
                    if case .requesting(let name) = center.viewPhase {
                        requestingPanel(name: name)
                    }
                    if let notice = center.notice {
                        noticePanel(notice)
                    }

                    pairedSection
                    footnote
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("查看屏幕")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: Binding(get: { isStreaming }, set: { newValue in
            if !newValue { engine.stopScreenView() }
        })) {
            ScreenViewerCover(engine: engine)
        }
    }

    // MARK: 面板

    private var introPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.inset.filled.and.person.filled")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.brand)
                    Text("实时查看已配对设备的屏幕").font(.headline)
                }
                Text("只能查看已配对设备的屏幕。发出请求后，对方会在 App 内看到提示并手动点「允许」，共享期间对方可随时停止。画面通过统一的局域网服务点对点传输，不经过任何服务器，也不保存。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func sharingPanel(name: String, text: String) -> some View {
        GlassPanel(tint: Color.red.opacity(0.22)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.red)
                    Text("正在向「\(name)」共享屏幕").font(.subheadline.weight(.semibold))
                }
                Text(text).font(.footnote).foregroundStyle(.secondary)
                Button {
                    engine.stopScreenCast()
                } label: {
                    Label("停止共享", systemImage: "stop.circle.fill").frame(maxWidth: .infinity)
                }
                .modifier(GlassProminentButton())
                .tint(.red)
            }
        }
    }

    private func requestingPanel(name: String) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在请求查看「\(name)」的屏幕").font(.subheadline.weight(.semibold))
                }
                Text("等待对方在 App 内点「允许」（最多 60 秒）；对方允许后可能还需要在系统弹窗中确认屏幕录制授权。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("取消请求") {
                    engine.stopScreenView()
                }
                .modifier(GlassButton())
            }
        }
    }

    private func noticePanel(_ text: String) -> some View {
        GlassPanel(cornerRadius: 20) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundStyle(Color.brand)
                Text(text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    center.clearNotice()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 已配对设备

    @ViewBuilder
    private var pairedSection: some View {
        let busy = isRequesting || isStreaming
        VStack(alignment: .leading, spacing: 10) {
            Text("已配对设备（\(store.paired.count)）")
                .font(.headline)
                .padding(.horizontal, 4)
                .padding(.top, 4)
            if store.paired.isEmpty {
                GlassPanel(cornerRadius: 22) {
                    Text("还没有已配对设备。请先到「配对」页用临时配对码连接另一台设备，然后回来就能查看它的屏幕。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(store.paired) { dev in
                    GlassPanel(cornerRadius: 22) {
                        HStack(spacing: 12) {
                            Image(systemName: "rectangle.on.rectangle.angled")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Color.brand)
                                .frame(width: 40, height: 40)
                                .background(Color.brand.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(dev.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text("已配对 · \(dev.ip)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Button("查看屏幕") {
                                engine.requestScreenView(dev)
                            }
                            .modifier(GlassProminentButton())
                            .disabled(busy)
                        }
                    }
                }
            }
        }
    }

    private var footnote: some View {
        Text("提示：两台设备需在同一 Wi-Fi。被查看的安卓设备允许后还需在系统「开始录制或投放」窗口确认；iPhone / iPad 被查看时系统会询问屏幕录制授权，且共享期间需要停留在本 App。")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }
}

// =====================================================================
// 查看画面（全屏，液态玻璃状态胶囊 + 停止按钮）
// =====================================================================

struct ScreenViewerCover: View {
    @ObservedObject var engine: TransferEngine
    @ObservedObject var center = ScreenMirrorCenter.shared

    private var streamTitle: String {
        if case .streaming(let name, _, _, _, _, _) = center.viewPhase {
            return "正在接收「\(name)」的画面…"
        }
        return "正在连接…"
    }

    @ViewBuilder
    private var statusPill: some View {
        if case .streaming(let name, let w, let h, let fps, let kbps, let frames) = center.viewPhase {
            VStack(alignment: .leading, spacing: 2) {
                Text("正在查看「\(name)」的屏幕")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Text(frames > 0
                     ? "\(w)×\(h) · \(String(format: "%.1f", fps)) 帧/秒 · \(String(format: "%.0f", kbps)) kbps"
                     : "已连接，等待第一帧画面…")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .modifier(LiquidGlassPill(tint: Color.black.opacity(0.38)))
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let img = center.frameImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
            } else {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text(streamTitle)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }

            VStack {
                HStack(spacing: 10) {
                    statusPill
                    Spacer(minLength: 0)
                }
                Spacer()
                Button {
                    engine.stopScreenView()
                } label: {
                    Label("停止查看", systemImage: "stop.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                }
                .modifier(GlassProminentButton())
                .tint(.red)
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }
}

// =====================================================================
// 全局浮层：本机正在共享屏幕时的顶部胶囊 + 收到查看请求时的确认层
// =====================================================================

struct ScreenShareBanner: View {
    @ObservedObject var center = ScreenMirrorCenter.shared
    @ObservedObject var engine = TransferEngine.shared

    var body: some View {
        if case .sharing(let name) = center.sharePhase {
            Button {
                engine.stopScreenCast()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .foregroundStyle(.red)
                    Text("正在向「\(name)」共享屏幕")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("停止")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.red)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .modifier(LiquidGlassPill(tint: Color.red.opacity(0.2)))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        } else if case .starting(let name) = center.sharePhase {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("正在向「\(name)」准备共享屏幕…")
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .modifier(LiquidGlassPill(tint: Color.brand.opacity(0.2)))
            .padding(.top, 4)
        }
    }
}

struct ScreenIncomingOverlay: View {
    @ObservedObject var center = ScreenMirrorCenter.shared

    var body: some View {
        if let req = center.incoming {
            ZStack {
                Color.black.opacity(0.32).ignoresSafeArea()
                GlassPanel(cornerRadius: 30, tint: Color.brand.opacity(0.12)) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Image(systemName: "eye.circle.fill")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(Color.brand)
                            Text("请求查看你的屏幕")
                                .font(.title3.weight(.semibold))
                        }
                        Text("「\(req.fromName)」请求实时查看这台设备的屏幕。\n\n允许后，对方只能看到屏幕画面，你可以随时在顶部点「停止共享」；拒绝则不会共享任何内容。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            Button {
                                center.respondIncoming(allow: false)
                            } label: {
                                Text("拒绝").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                            }
                            .modifier(GlassButton())

                            Button {
                                center.respondIncoming(allow: true)
                            } label: {
                                Text("允许").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                            }
                            .modifier(GlassProminentButton())
                        }
                    }
                }
                .padding(.horizontal, 26)
            }
        }
    }
}
