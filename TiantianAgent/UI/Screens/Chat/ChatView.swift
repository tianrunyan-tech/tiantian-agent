// ──────────────────────────────────────────────────────────────
// UI/Screens/Chat/ChatView.swift
//
// 【层】UI / Screens（页面）
// 【职责】对话页：顶部标题栏、消息列表、输入框、回到底部按钮。
//         往上翻记录时，Agent 的新消息不会把人拽回底部。
// ──────────────────────────────────────────────────────────────

import SwiftUI

struct ChatView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    /// 是否跟随最新消息。只由用户的操作决定（不靠滚动位置测量，避免新卡片出现时误判）：
    /// - 用户手指往上拖 → 关（开始看历史，Agent 的新消息不把人拽回底部）
    /// - 用户自己滚回底部 / 点回到底部按钮 / 自己发消息 → 开
    @State private var following = true
    @State private var viewportHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    // 「…」在整轮 Agent 工作期间一直显示（agentBusy），不随每一步请求闪现闪灭：
                    // 以前每步都要出现再消失，对话高度来回变，画面跟着上下跳
                    MessageList(messages: store.state.messages, typing: store.typing || store.agentBusy)
                        .padding(.horizontal, T.margin)
                        .padding(.top, 8)
                        .padding(.bottom, 12)
                    Color.clear.frame(height: 1).id("bottom")
                        .background(GeometryReader { g in
                            Color.clear.preference(key: BottomMarkerKey.self, value: g.frame(in: .named("chat")).maxY)
                        })
                }
                .coordinateSpace(name: "chat")
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { viewportHeight = g.size.height }
                        .onChange(of: g.size.height) { _, h in viewportHeight = h }
                })
                // 用户自己滚回底部附近 → 重新开始跟随
                .onPreferenceChange(BottomMarkerKey.self) { y in
                    if !following, y <= viewportHeight + 40 { withAnimation(.easeOut(duration: 0.2)) { following = true } }
                }
                // 用户手指往下拖（内容往下走 = 往上翻历史）→ 停止跟随
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { v in
                    if v.translation.height > 24, following { withAnimation(.easeOut(duration: 0.2)) { following = false } }
                })
                .defaultScrollAnchor(.bottom)
                .simultaneousGesture(TapGesture().onEnded { hideKeyboard() })
                .scrollDismissesKeyboard(.interactively)
                // 往上翻看记录时，Agent 的新消息不把人拽回底部；自己发的消息总是滚到底
                .onChange(of: store.state.messages.count) { _, _ in
                    if lastIsUser { following = true }
                    if following { scrollDown(proxy) }
                }
                .onChange(of: store.typing || store.agentBusy) { _, _ in if following { scrollDown(proxy) } }
                // 卡片自己变高变矮（连接卡读收藏中→已连接、选项被选中等）：停在底部时跟着贴底，免得底下空出一块
                .onChange(of: store.state.messages) { _, _ in if following { scrollDown(proxy) } }
                .onChange(of: store.state.records) { _, _ in if following { scrollDown(proxy) } }
                // 初次进入靠 defaultScrollAnchor(.bottom) 停在底部。
                // 不要在 onAppear 里立刻 scrollTo：冷启动时 LazyVStack 还没量完高度，立刻滚会停在空白处、消息整块不显示。
                // 等布局稳定后再轻轻对齐一次。
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                // 键盘弹起后仍停在最新消息
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    if following { scrollDown(proxy) }
                }
                .overlay(alignment: .bottom) {
                    if !following {
                        ScrollToBottomButton { following = true; scrollDown(proxy) }
                            .padding(.bottom, 12)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
            Composer()
        }
        .background(T.bg)
    }

    private var lastIsUser: Bool {
        if case .text(.user, _)? = store.state.messages.last?.kind { return true }
        return false
    }

    /// 新消息带入场动画、LazyVStack 也要先量高度，所以等布局稳定后再滚一次
    private func scrollDown(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image("Avatar").resizable().scaledToFit().frame(width: 38, height: 38)
            Text("天天的个人助理").font(.app(16, .semibold)).foregroundStyle(T.ink)
            Spacer()
            // 设计稿里「更多菜单（待定义）」
            Button { store.showToast("更多功能即将上线") } label: {
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .bold)).foregroundStyle(T.ink)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
        .padding(.leading, 16).padding(.trailing, 8)
        .frame(height: 50)
        .background(T.bg)
    }
}

private struct BottomMarkerKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// 回到底部：往上翻记录时出现在输入框上方正中，点一下滚回最新消息
private struct ScrollToBottomButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(T.ink)
                .frame(width: 36, height: 36)
                .background(T.bg, in: Circle())
                .overlay(Circle().strokeBorder(T.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("回到最新消息")
    }
}

/// 输入框：语音 / 文本 / 相机 / 加号；有文字时加号换成发送
struct Composer: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let q = store.quote { quoteChip(q) }
            inputRow
        }
        .padding(.top, store.quote == nil ? 0 : 6)
        .background(T.surface, in: RoundedRectangle(cornerRadius: store.quote == nil ? 26 : 24, style: .continuous))
        .padding(.horizontal, T.margin)
        .padding(.vertical, 8)
        .background(T.bg)
        .animation(.easeOut(duration: 0.2), value: store.quote)
        // 从详情页点「修改计划」回来：弹出键盘，等天天说想怎么改。
        // 要等返回动画和切换到对话页结束再弹：动画中途就弹键盘，输入框不会跟着键盘上移，被整个挡住
        .onChange(of: store.quote) { _, q in if q != nil { focusSoon() } }
        .onAppear { if store.quote != nil { focusSoon() } }
    }

    private func focusSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if store.quote != nil { focused = true } }
    }

    private var inputRow: some View {
        HStack(spacing: 0) {
            iconButton("voice", label: "按住说话") { store.showToast("语音输入下一版接入") }
            TextField(store.quote == nil ? "发消息或按住说话…" : store.quote?.kind == .goal ? "比如：改成早上 7 点练" : "比如：再加上杭州", text: $text, axis: .vertical)
                .font(.app(15))
                .foregroundStyle(T.ink)
                .lineLimit(1...4)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                iconButton("camera", label: "拍照") { store.showToast("拍照下一版接入") }
                iconButton("plus", label: "添加") { store.showToast("附件下一版接入") }
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(store.agentBusy ? T.dashed : T.primary, in: Circle())
                        .frame(width: 44, height: 44)
                }
                .disabled(store.agentBusy)
                .accessibilityLabel("发送")
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 52)
    }

    /// J6：输入框上方的引用条「修改计划 · 跟进 XX 机会」，右侧 ✕ 取消引用
    private func quoteChip(_ q: AppStore.PlanQuote) -> some View {
        HStack(spacing: 10) {
            Group {
                if q.kind == .goal { ColorDumbbell(size: 36) } else { ColorBriefcase(size: 36) }
            }
            .padding(.leading, -2)
            VStack(alignment: .leading, spacing: 1) {
                Text("修改计划").font(.app(12)).foregroundStyle(T.muted)
                Text(q.title).font(.app(15, .semibold)).foregroundStyle(T.ink).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { store.quote = nil } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(T.muted)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消引用")
        }
        .padding(.leading, 10).padding(.trailing, 2).padding(.vertical, 8)
        .background(T.bg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 6)
        .transition(.opacity)
    }

    private func send() {
        let t = text
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !store.agentBusy else { return }
        text = ""
        agent.send(t)
    }

    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon, size: 20).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}
