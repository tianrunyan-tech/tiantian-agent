// ──────────────────────────────────────────────────────────────
// UI/Screens/Jobs/TrackingDetailView.swift
//
// 【层】UI / Screens（页面）
// 【职责】跟进详情（J4 / J4b）：标题、一句话描述（检查时间 + 条件）、右上「修改计划」、
//         「待投递 N 个 · 已投递 M 个」；「待投递」按发布时间从新到旧，「已投递」按投递时间从新到旧，
//         为 0 时整块不显示；行 = 灰色小圆点 + 两行文字 + 箭头，点了进岗位详情（J5）。
//         「不合适」的岗位不显示。
// 【原则】设置类修改一律回到对话里由 Agent 完成，这里只有「修改计划」。
// ──────────────────────────────────────────────────────────────

import SwiftUI

struct TrackingDetailView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    let trackingId: String

    var body: some View {
        Group {
            if let t = store.tracking(trackingId) { content(t) } else {
                VStack(spacing: 12) {
                    Text("这个跟进已经删除了").font(.app(15)).foregroundStyle(T.muted)
                    Button("返回") { store.path.removeLast() }.foregroundStyle(T.ink)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(T.bg)
    }

    private func content(_ t: JobTracking) -> some View {
        let pending = store.leads(of: t.id, .pending).sorted { $0.publishedAt > $1.publishedAt }
        let applied = store.leads(of: t.id, .applied).sorted { ($0.statusAt ?? .distantPast) > ($1.statusAt ?? .distantPast) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Button { store.path.removeLast() } label: {
                        Icon("chevron-left", size: 22, color: T.ink).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("返回")
                    Spacer()
                    Button { agent.requestModify(tracking: t.id) } label: {
                        HStack(spacing: 8) {
                            Icon("chat", size: 17, color: T.ink)
                            Text("修改计划").font(.app(14, .semibold)).foregroundStyle(T.ink)
                        }
                        .padding(.horizontal, 16).frame(height: 44).background(T.surface, in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                }
                .padding(.leading, 8).padding(.trailing, 16)

                VStack(alignment: .leading, spacing: 12) {
                    Text(t.title).font(.app(28, .bold)).foregroundStyle(T.ink)
                    ParagraphText(text: "每天\(TimeUtil.clockList(t.checkTimes)) 帮你看小红书上新发的招聘帖。条件：\(AgentActions.conditions(t))。",
                                  size: 15, lineHeight: 1.7, color: UIColor(T.ink2))
                    (Text("待投递") + Text(" \(pending.count) ").font(.app(15, .bold)).foregroundColor(T.ink)
                     + Text("个 · 已投递") + Text(" \(applied.count) ").font(.app(15, .bold)).foregroundColor(T.ink) + Text("个"))
                        .font(.app(13)).foregroundStyle(T.muted)
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 30)

                VStack(alignment: .leading, spacing: 32) {
                    if pending.isEmpty && applied.isEmpty {
                        Text(t.backfillDueAt != nil
                             ? "正在找最近\(AgentActions.daysText(t.backfillDays ?? 14))发布的岗位，找好了会在对话里告诉你～"
                             : "还没有符合的岗位，有新的会第一时间在对话里告诉你～")
                            .font(.app(15)).foregroundStyle(T.muted).padding(.horizontal, 4)
                    }
                    if !pending.isEmpty { section("star", "待投递", pending, appliedDate: false) }
                    if !applied.isEmpty { section("send", "已投递", applied, appliedDate: true) }
                    HStack(spacing: 14) {
                        Rectangle().fill(T.line).frame(height: 1)
                        Icon("rose", size: 28, color: T.rose)
                        Rectangle().fill(T.line).frame(height: 1)
                    }
                    .padding(.horizontal, 4)
                    .accessibilityLabel("到底了")
                }
                .padding(.horizontal, 16).padding(.bottom, 44)
            }
        }
    }

    private func section(_ icon: String, _ title: String, _ leads: [JobLead], appliedDate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Icon(icon, size: 18, color: T.detailHeading)
                Text(title).font(.app(15, .semibold)).foregroundStyle(T.detailHeading)
                Spacer()
                Text("\(leads.count) 个").font(.app(12)).foregroundStyle(T.muted)
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(leads) { lead in
                    if let p = JobLibrary.post(lead.id) {
                        Button { store.path.append(.jobPost(p.id)) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Circle().fill(T.dashed).frame(width: 6, height: 6).padding(.top, 9)
                                JobTitleLines(post: p, lead: lead, titleSize: 15, singleLine: true, showAppliedDate: appliedDate)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Icon("chevron-right", size: 16).padding(.top, 12)
                            }
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }
}
