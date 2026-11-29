// ──────────────────────────────────────────────────────────────
// App/TiantianAgentApp.swift
//
// 【层】App（入口与配置）
// 【职责】App 入口和根视图：
//         - 创建 AppStore（数据）和 AgentController（Agent 入口），注入整个界面
//         - 注册字体和系统通知
//         - 定时（每 20 秒、回到前台时）驱动 Agent 的主动行为：到点提醒、后台记忆整理
//         - 敏感操作的确认弹窗（删除目标等，由 Agent 发起、天天在这里确认）
//         - 底部两个 Tab：对话 / 目标
// ──────────────────────────────────────────────────────────────

import SwiftUI

@main
struct TiantianAgentApp: App {
    @StateObject private var store: AppStore
    @StateObject private var agent: AgentController

    init() {
        let s = AppStore()
        _store = StateObject(wrappedValue: s)
        _agent = StateObject(wrappedValue: AgentController(store: s))
        AppFont.register()
        ReminderService.shared.setup()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(agent)
                .preferredColorScheme(.light)
                .font(.app(15))
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    @Environment(\.scenePhase) private var phase
    private let timer = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack(path: $store.path) {
            TabContainer()
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { r in
                    Group {
                        switch r {
                        case let .videos(ids, title, goalId): VideoPickerView(ids: ids, title: title, goalId: goalId)
                        case let .planVideos(groups, title): VideoPickerView(ids: groups.flatMap(\.videoIds), title: title, goalId: nil, groups: groups)
                        case .goal(let id): GoalDetailView(goalId: id)
                        case .tracking(let id): TrackingDetailView(trackingId: id)
                        case .jobPost(let id): JobPostView(postId: id)
                        }
                    }
                    .toolbar(.hidden, for: .navigationBar)
                }
        }
        .tint(T.ink)
        .overlay(alignment: .top) {
            if let t = store.toast {
                Text(t).font(.app(14, .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(T.primary.opacity(0.95), in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.toast)
        .onReceive(timer) { _ in agent.tick() }
        .onChange(of: phase) { _, p in
            if p == .active { agent.tick(); MemoryUpkeep.runIfDue(store: store) }
        }
        .onAppear {
            agent.tick(); MemoryUpkeep.runIfDue(store: store)
            #if DEBUG
            DebugScript.runIfPresent(store: store, agent: agent)
            #endif
        }
        // 敏感操作确认（删除目标等）
        .alert(store.approval?.title ?? "", isPresented: Binding(get: { store.approval != nil }, set: { if !$0 { resolveApproval(false) } }),
               presenting: store.approval) { a in
            Button(a.confirm, role: .destructive) { resolveApproval(true) }
            Button("取消", role: .cancel) { resolveApproval(false) }
        } message: { a in Text(a.message) }
    }
}

extension RootView {
    func resolveApproval(_ ok: Bool) {
        guard let a = store.approval else { return }
        store.approval = nil
        a.resolve(ok)
    }
}

struct TabContainer: View {
    @EnvironmentObject var store: AppStore
    @State private var keyboardUp = false
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch store.tab {
                case .chat: ChatView()
                case .goals: GoalsView()
                }
            }
            .frame(maxHeight: .infinity)
            // 键盘弹起时隐藏底部导航，输入框直接贴着键盘
            if !keyboardUp { BottomNav() }
        }
        .background(T.bg)
        // 设计稿底部导航总高 76（含 Home 指示条区域），所以让它延伸到屏幕底边
        .ignoresSafeArea(.container, edges: keyboardUp ? [] : .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// 底部导航：两个「图标 + 文字」，当前项包在胶囊里
struct BottomNav: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        // 设计稿：justify-content: space-around; padding: 8px 40px 22px; height: 76
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            item(.chat, icon: "chat", label: "对话")
            Spacer(minLength: 0); Spacer(minLength: 0)
            item(.goals, icon: "goal-todo", label: "目标")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40)
        .padding(.top, 8)
        .padding(.bottom, 22)
        .frame(height: 76, alignment: .top)
        .background(T.bg)
        .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
    }

    private func item(_ tab: Tab, icon: String, label: String) -> some View {
        let on = store.tab == tab
        return Button { store.tab = tab } label: {
            HStack(spacing: 8) {
                Icon(icon, size: 21, color: on ? T.ink : T.muted)
                Text(label).font(.app(14, on ? .semibold : .medium)).foregroundStyle(on ? T.ink : T.muted)
            }
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(on ? T.surface : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
