// ──────────────────────────────────────────────────────────────
// UI/Screens/Goals/GoalsView.swift
//
// 【层】UI / Screens（页面）
// 【职责】目标 Tab：上面「跟进 Tracking」，下面「目标 Goals」，以及空状态。
// ──────────────────────────────────────────────────────────────

import SwiftUI

struct GoalsView: View {
    @EnvironmentObject var store: AppStore

    /// 目标页的一行：跟进（求职）和目标（健身）共用
    private struct Row: Identifiable {
        let id: String
        let icon: String
        let title: String
        let subtitle: String
        let route: Route?
    }

    var body: some View {
        // 跟进：求职跟进；目标：健身等按时提醒的目标
        let tracking = store.state.trackings.map { t in
            Row(id: t.id, icon: "briefcase", title: t.title,
                subtitle: AgentActions.trackingSubtitle(t, pending: store.leads(of: t.id, .pending).count), route: .tracking(t.id))
        }
        let goals = store.state.goals.map { g in
            Row(id: g.id, icon: g.section == .tracking ? "briefcase" : "dumbbell-line", title: g.title,
                subtitle: g.subtitle ?? "\(TimeUtil.daysLabel(g.days)) \(g.time)", route: g.kind == .fitness ? .goal(g.id) : nil)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("目标").font(.app(28, .bold)).foregroundStyle(T.ink).padding(.top, 8)
                if tracking.isEmpty && goals.isEmpty {
                    VStack(spacing: 14) {
                        ColorDumbbell()
                        Text("还没有目标").font(.app(16, .semibold)).foregroundStyle(T.ink)
                        Text("去对话里告诉我想做什么，我帮你建一个，\n到点提醒你、帮你跟进。").font(.app(13)).foregroundStyle(T.muted).multilineTextAlignment(.center)
                        Button { store.tab = .chat } label: {
                            Text("去对话").font(.app(14, .semibold)).foregroundStyle(T.ink).padding(.horizontal, 20).frame(height: 44)
                                .background(T.surface, in: Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 120)
                } else {
                    VStack(alignment: .leading, spacing: 24) {
                        if !tracking.isEmpty { section("跟进", "Tracking", T.trackingText, T.trackingTint, tracking) }
                        if !tracking.isEmpty && !goals.isEmpty { Rectangle().fill(T.line).frame(height: 1).padding(.horizontal, -T.margin) }
                        if !goals.isEmpty { section("目标", "Goals", T.goalsText, T.goalsTint, goals) }
                    }
                    .padding(.top, 26)
                }
            }
            .padding(.horizontal, T.margin)
            .padding(.bottom, 24)
        }
        .background(T.bg)
    }

    private func section(_ zh: String, _ en: String, _ text: Color, _ tint: Color, _ items: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 20, height: 20).overlay { Circle().fill(text).frame(width: 6, height: 6) }
                (Text(zh + " ").font(.app(15, .semibold)) + Text(en).font(.app(15, .medium))).foregroundStyle(text)
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, r in
                    row(r, last: i == items.count - 1)
                }
            }
            .background(T.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private func row(_ r: Row, last: Bool) -> some View {
        Button {
            if let route = r.route { store.path.append(route) } else { store.showToast("这个目标的详情页下一阶段开放") }
        } label: {
            HStack(spacing: 14) {
                Icon(r.icon, size: 21, color: T.ink)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.title).font(.app(16, .semibold)).foregroundStyle(T.ink)
                        Text(r.subtitle).font(.app(13)).foregroundStyle(T.muted)
                    }
                    Spacer()
                    Icon("chevron-right", size: 16)
                }
                .padding(.vertical, 14)
                .frame(minHeight: 72)
                .overlay(alignment: .bottom) { if !last { Rectangle().fill(T.line).frame(height: 1) } }
            }
            .padding(.leading, 16).padding(.trailing, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}
