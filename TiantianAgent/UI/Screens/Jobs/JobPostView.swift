// ──────────────────────────────────────────────────────────────
// UI/Screens/Jobs/JobPostView.swift
//
// 【层】UI / Screens（页面）
// 【职责】岗位详情（J5 / J5b / J5c）：岗位名、公司、标签（城市、类型、发布时间）；
//         岗位职责 / 任职要求 / 其他注意事项（原帖有才显示）/ 投递方式（可一键复制）；
//         「查看小红书原帖」卡；底部固定「不合适」+「我已投递」。
//         标记后不弹提示，标签下方出现状态条「11 月 27 日已投递 · 撤销」，底部按钮消失。
// ──────────────────────────────────────────────────────────────

import SwiftUI
import UIKit

struct JobPostView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    @Environment(\.openURL) private var openURL
    let postId: String

    var body: some View {
        Group {
            if let p = JobLibrary.post(postId) { content(p) } else {
                Text("找不到这个岗位").font(.app(15)).foregroundStyle(T.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(T.bg)
    }

    private func content(_ p: JobPost) -> some View {
        let lead = store.state.leads[postId]
        let status = lead?.status ?? .pending
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button { store.path.removeLast() } label: {
                    Icon("chevron-left", size: 22, color: T.ink).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("返回跟进详情")
                .padding(.leading, 8)

                VStack(alignment: .leading, spacing: 10) {
                    Text(p.title).font(.app(28, .bold)).foregroundStyle(T.ink).lineSpacing(2)
                    Text(p.company).font(.app(15)).foregroundStyle(T.ink2)
                    tags(p, lead).padding(.top, 4)
                    if status != .pending, let lead { statusBar(lead).padding(.top, 6) }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 24)

                VStack(alignment: .leading, spacing: 28) {
                    section("doc", "岗位职责") { DotList(items: p.duties, size: 15, lineHeight: 1.55) }
                    section("checklist", "任职要求") { DotList(items: p.requirements, size: 15, lineHeight: 1.55) }
                    if !p.notes.isEmpty { section("info", "其他注意事项") { DotList(items: p.notes, size: 15, lineHeight: 1.55) } }
                    if p.email != nil || p.subject != nil {
                        section("mail", "投递方式") {
                            VStack(spacing: 0) {
                                if let e = p.email { copyRow("投递邮箱", e, divider: p.subject != nil) }
                                if let s = p.subject { copyRow("邮件标题", s, divider: false) }
                            }
                        }
                    }
                    Button { if let u = URL(string: p.url) { openURL(u) } } label: {
                        HStack {
                            Text("查看小红书原帖").font(.app(15, .semibold)).foregroundStyle(T.ink)
                            Spacer()
                            Icon("chevron-right", size: 16)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .background(T.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                }
                .padding(.horizontal, 16).padding(.bottom, 32)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if status == .pending, lead != nil { bottomBar }
        }
        .animation(.easeOut(duration: 0.2), value: status)
    }

    // MARK: 标签

    private func tags(_ p: JobPost, _ lead: JobLead?) -> some View {
        HStack(spacing: 6) {
            tag(p.city)
            tag(p.grade.map { "\(p.type) · \($0)" } ?? p.type)
            if let lead {
                let (text, fresh) = TimeUtil.posted(lead.publishedAt)
                tag("\(text)发布", fresh: fresh)
            }
        }
    }

    private func tag(_ s: String, fresh: Bool = false) -> some View {
        Text(s).font(.app(12, fresh ? .semibold : .regular))
            .foregroundStyle(fresh ? T.trackingText : T.ink2)
            .padding(.horizontal, 10).frame(height: 26)
            .background(fresh ? T.trackingTint : T.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    // MARK: 已投递 / 不合适 状态条

    private func statusBar(_ lead: JobLead) -> some View {
        HStack(spacing: 10) {
            CheckCircle(on: true)
            Text(lead.status == .applied ? "\(lead.statusAt.map(TimeUtil.monthDay) ?? "")已投递" : "已标记为不合适")
                .font(.app(15, .semibold)).foregroundStyle(T.ink)
            Spacer()
            Button("撤销") { agent.setLeadFromPage(postId, .pending) }
                .font(.app(13)).foregroundStyle(T.muted)
                .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 4)
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 48)
        .background(T.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: 分区

    private func section<C: View>(_ icon: String, _ title: String, @ViewBuilder _ body: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Icon(icon, size: 18, color: T.detailHeading)
                Text(title).font(.app(15, .semibold)).foregroundStyle(T.detailHeading)
            }
            .padding(.horizontal, 4)
            body().padding(.horizontal, 4)
        }
    }

    private func copyRow(_ label: String, _ value: String, divider: Bool) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.app(13)).foregroundStyle(T.muted).frame(width: 64, alignment: .leading)
            Text(value).font(.app(15)).foregroundStyle(T.ink).frame(maxWidth: .infinity, alignment: .leading)
            Button {
                UIPasteboard.general.string = value
                store.showToast("已复制")
            } label: { Icon("copy", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("复制\(label)")
            .padding(.trailing, -10)
        }
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) { if divider { Rectangle().fill(T.line).frame(height: 1) } }
    }

    // MARK: 底部按钮

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button { agent.setLeadFromPage(postId, .rejected) } label: {
                HStack(spacing: 6) { Icon("xcircle", size: 18, color: T.ink); Text("不合适").font(.app(14, .semibold)) }
                    .foregroundStyle(T.ink).padding(.horizontal, 16).frame(height: 54)
                    .background(T.surface, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            Button { agent.setLeadFromPage(postId, .applied) } label: {
                Text("我已投递").font(.app(15, .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54).background(T.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .padding(.horizontal, T.margin).padding(.top, 12).padding(.bottom, 8)
        .background(T.bg)
        .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
    }
}
