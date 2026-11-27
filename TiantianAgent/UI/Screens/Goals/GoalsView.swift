// ──────────────────────────────────────────────────────────────
// UI/Screens/Goals/GoalsView.swift
//
// 【层】UI / Screens（页面）
// 【职责】目标 Tab：上面「跟进 Tracking」，下面「目标 Goals」，以及空状态。
// ──────────────────────────────────────────────────────────────

import SwiftUI

struct GoalsView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let tracking = store.state.goals.filter { $0.section == .tracking }
        let goals = store.state.goals.filter { $0.section == .goals }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("目标").font(.app(28, .bold)).foregroundStyle(T.ink).padding(.top, 8)
                if tracking.isEmpty && goals.isEmpty {
                    VStack(spacing: 14) {
                        ColorDumbbell()
                        Text("还没有目标").font(.app(16, .semibold)).foregroundStyle(T.ink)
                        Text("去对话里告诉我想练什么，我帮你建一个，\n到点提醒你。").font(.app(13)).foregroundStyle(T.muted).multilineTextAlignment(.center)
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

    private func section(_ zh: String, _ en: String, _ text: Color, _ tint: Color, _ items: [Goal]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 20, height: 20).overlay { Circle().fill(text).frame(width: 6, height: 6) }
                (Text(zh + " ").fontWeight(.semibold) + Text(en).fontWeight(.medium)).font(.app(15)).foregroundStyle(text)
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, g in
                    row(g, last: i == items.count - 1)
                }
            }
            .background(T.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private func row(_ g: Goal, last: Bool) -> some View {
        Button {
            if g.kind == .fitness { store.path.append(.goal(g.id)) } else { store.showToast("这个目标的详情页下一阶段开放") }
        } label: {
            HStack(spacing: 14) {
                Icon(g.section == .tracking ? "briefcase" : "dumbbell-line", size: 21, color: T.ink)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(g.title).font(.app(16, .semibold)).foregroundStyle(T.ink)
                        Text(g.subtitle ?? "\(TimeUtil.daysLabel(g.days)) \(g.time)").font(.app(13)).foregroundStyle(T.muted)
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
