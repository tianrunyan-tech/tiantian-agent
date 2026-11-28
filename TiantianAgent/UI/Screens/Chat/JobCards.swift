// ──────────────────────────────────────────────────────────────
// UI/Screens/Chat/JobCards.swift
//
// 【层】UI / Screens（页面）
// 【职责】找工作场景在对话里的卡片：
//         - TrackingCard：跟进卡（293，彩色公文包 + 跟进名 + 副标题），点了进跟进详情（J4）
//         - JobPushCard：推送的单个岗位（J3 / J3b）：两行文字 + 2 条匹配点 +「展开详情」，
//           展开后显示岗位职责 / 任职要求 / 其他注意事项 / 投递方式 / 原帖链接，底部「不合适」|「我已投递」二选一
//         - ProgressBubble：带「看看进度」链接的 Agent 气泡
// 【规则】招聘帖不展示封面图，岗位一律文字。第一行「公司（加粗）· 岗位名」，
//         第二行「城市 · 类型 · 发布时间」，24 小时内发布的时间用灰绿加粗。
//         卡片上的状态直接读 store 里的岗位状态，所以在详情页改了状态，这里也会跟着变。
// ──────────────────────────────────────────────────────────────

import SwiftUI

// MARK: - 跟进卡（293）

struct TrackingCard: View {
    @EnvironmentObject var store: AppStore
    let trackingId: String
    var corners: Corners = .all

    var body: some View {
        let t = store.tracking(trackingId)
        Button { if t != nil { store.path.append(.tracking(trackingId)) } } label: {
            HStack(spacing: 14) {
                ColorBriefcase().padding(.leading, -4)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t?.title ?? "跟进已删除").font(.app(16, .semibold)).foregroundStyle(t == nil ? T.muted : T.ink)
                        if let t {
                            Text(AgentActions.trackingSubtitle(t, pending: store.leads(of: t.id, .pending).count))
                                .font(.app(13)).foregroundStyle(T.muted)
                        }
                    }
                    Spacer()
                    if t != nil { Icon("chevron-right", size: 16) }
                }
                .frame(minHeight: 80)
            }
            .padding(.leading, 16).padding(.trailing, 14)
            .frame(width: 293)
            .bubble(T.surface, corners)
        }
        .buttonStyle(PressableStyle())
        .disabled(t == nil)
    }
}

// MARK: - 岗位两行文字（卡片、列表共用）

struct JobTitleLines: View {
    let post: JobPost
    let lead: JobLead?
    var titleSize: CGFloat = 16
    var singleLine = false
    /// 已投递列表里第二行显示「11 月 24 日投递」，不变色
    var showAppliedDate = false

    var body: some View {
        VStack(alignment: .leading, spacing: singleLine ? 1 : 4) {
            // 自定义字体下 fontWeight 不生效，每段单独设字体
            (Text(post.company).font(.app(titleSize, .semibold)) + Text(" · ").font(.app(titleSize)).foregroundColor(T.muted)
             + Text(post.title).font(.app(titleSize)))
                .foregroundStyle(T.ink)
                .lineSpacing(titleSize * 0.4 - 4)
                .lineLimit(singleLine ? 1 : nil)
            secondLine.font(.app(13)).foregroundStyle(T.muted)
        }
    }

    private var secondLine: Text {
        let head = Text("\(post.city) · \(post.type) · ")
        if showAppliedDate, let d = lead?.statusAt { return head + Text("\(TimeUtil.monthDay(d))投递") }
        guard let lead else { return Text("\(post.city) · \(post.type)") }
        let (text, fresh) = TimeUtil.posted(lead.publishedAt)
        return head + (fresh ? Text(text).font(.app(13, .semibold)).foregroundColor(T.trackingText) : Text(text))
    }
}

/// 带小圆点的要点列表
struct DotList: View {
    let items: [String]
    var size: CGFloat = 13
    var lineHeight: CGFloat = 1.5
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(T.dashed).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + size * 0.3 }
                    Text(s).appText(size, lineHeight: lineHeight).foregroundStyle(T.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

// MARK: - 推送的单个岗位（J3 / J3b）

struct JobPushCard: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    @Environment(\.openURL) private var openURL
    let trackingId: String
    let postId: String
    let corners: Corners
    @State private var open = false

    var body: some View {
        if let p = JobLibrary.post(postId) {
            let lead = store.state.leads[postId]
            let status = lead?.status ?? .pending
            VStack(alignment: .leading, spacing: 12) {
                Button { if let u = URL(string: p.url) { openURL(u) } } label: {
                    JobTitleLines(post: p, lead: lead).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(PressableStyle())
                DotList(items: lead?.matchPoints.isEmpty == false ? lead!.matchPoints : p.highlights)
                if open { details(p, status) }
                // 收起时只有「展开详情」；「不合适」「我已投递」放在展开后的详情底部，二选一
                HStack {
                    Spacer()
                    Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                        HStack(spacing: 2) {
                            Text(open ? "收起" : "展开详情").font(.app(13, .semibold)).foregroundStyle(T.ink)
                            Icon(open ? "chevron-up" : "chevron-down", size: 15, color: T.ink)
                        }
                        .frame(height: 32).padding(.horizontal, 2).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .bubble(T.surface, corners)
            .modifier(MaxWidth(fraction: 0.94, alignment: .leading, fill: true))
        }
    }

    /// 详情底部的两个选择：「不合适」|「我已投递」，和岗位详情页底部一致。选过之后换成一行状态。
    @ViewBuilder private func actions(_ status: JobStatus) -> some View {
        switch status {
        case .pending:
            HStack(spacing: 8) {
                Button { agent.rejectFromChat(postId) } label: {
                    HStack(spacing: 6) { Icon("xcircle", size: 17, color: T.ink); Text("不合适").font(.app(14, .semibold)) }
                        .foregroundStyle(T.ink).padding(.horizontal, 16).frame(height: 44)
                        .background(T.bg, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                Button { agent.applyFromChat(postId) } label: {
                    Text("我已投递").font(.app(15, .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44).background(T.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
            }
            .disabled(store.agentBusy)
        case .applied, .rejected:
            HStack(spacing: 6) {
                Image(systemName: status == .applied ? "checkmark" : "xmark").font(.system(size: 12, weight: .bold))
                Text(status == .applied ? "已投递" : "已标记为不合适").font(.app(14, .semibold))
            }
            .foregroundStyle(T.muted)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(T.line.opacity(0.6), in: Capsule())
        }
    }

    @ViewBuilder private func details(_ p: JobPost, _ status: JobStatus) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            section("岗位职责", p.duties)
            section("任职要求", p.requirements)
            if !p.notes.isEmpty { section("其他注意事项", p.notes) }
            if p.email != nil || p.subject != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("投递方式").font(.app(13, .semibold)).foregroundStyle(T.ink)
                    if let e = p.email { applyRow("投递邮箱", e) }
                    if let s = p.subject { applyRow("邮件标题", s) }
                }
            }
            Button { if let u = URL(string: p.url) { openURL(u) } } label: {
                HStack(spacing: 2) { Text("查看小红书原帖").font(.app(13)); Icon("chevron-right", size: 14) }
                    .foregroundStyle(T.muted).frame(minHeight: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            actions(status).padding(.top, 2)
        }
        .padding(.top, 12)
        .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
        .transition(.opacity)
    }

    private func section(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.app(13, .semibold)).foregroundStyle(T.ink)
            DotList(items: items, lineHeight: 1.55)
        }
    }

    private func applyRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(.app(13)).foregroundStyle(T.muted).frame(width: 56, alignment: .leading)
            Text(value).font(.app(13)).foregroundStyle(T.ink).textSelection(.enabled)
        }
    }
}

// MARK: - 带「看看进度」的 Agent 气泡

struct ProgressBubble: View {
    @EnvironmentObject var store: AppStore
    let text: String
    let trackingId: String
    let corners: Corners

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(text + " ")
            Button("看看进度") { store.path.append(.tracking(trackingId)) }
                .font(.app(15.5, .semibold)).foregroundStyle(T.ink).underline()
        }
        .appText(15.5, lineHeight: 1.6).foregroundStyle(T.ink)
        .padding(.horizontal, 16).padding(.vertical, 11)
        .bubble(T.surface, corners)
        .modifier(MaxWidth(fraction: 0.94, alignment: .leading))
    }
}
