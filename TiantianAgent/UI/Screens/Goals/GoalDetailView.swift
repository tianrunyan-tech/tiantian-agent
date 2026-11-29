// ──────────────────────────────────────────────────────────────
// UI/Screens/Goals/GoalDetailView.swift
//
// 【层】UI / Screens（页面）
// 【职责】目标详情：计划说明、打卡日历（可翻月）、训练视频与已练次数。
// 【原则】设置类修改一律回到对话里由 Agent 完成，这里只有「修改计划」按钮。
// ──────────────────────────────────────────────────────────────

import SwiftUI

struct GoalDetailView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    @Environment(\.openURL) private var openURL
    let goalId: String
    @State private var offset = 0

    var body: some View {
        Group {
            if let g = store.goal(goalId) { content(g) } else {
                VStack(spacing: 12) {
                    Text("这个目标已经删除了").font(.app(15)).foregroundStyle(T.muted)
                    Button("返回") { store.path.removeLast() }.foregroundStyle(T.ink)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(T.bg)
    }

    private func content(_ g: Goal) -> some View {
        let rec = store.records(g.id)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Button { store.path.removeLast() } label: {
                        Icon("chevron-left", size: 22, color: T.ink).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("返回")
                    Spacer()
                    Button { agent.requestModify(g.id) } label: {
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
                    Text(g.title).font(.app(28, .bold)).foregroundStyle(T.ink)
                    Text(description(g)).appText(15, lineHeight: 1.7).foregroundStyle(T.ink2)
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 30)

                VStack(alignment: .leading, spacing: 32) {
                    checkins(g, rec)
                    videos(g, rec)
                    HStack(spacing: 14) {
                        Rectangle().fill(T.line).frame(height: 1)
                        Icon("rose", size: 28, color: T.rose)
                        Rectangle().fill(T.line).frame(height: 1)
                    }
                    .padding(.horizontal, 4)
                    .accessibilityLabel("到底了，坚持得很棒")
                }
                .padding(.horizontal, 16).padding(.bottom, 44)
            }
        }
    }

    /// 模型写的描述优先；旧目标没有就按规则拼（不写视频全名，下面的视频列表会显示）
    private func description(_ g: Goal) -> String {
        if let s = g.summary, !s.isEmpty { return s }
        let vids = g.videoIds.compactMap(Library.video)
        let head = "\(TimeUtil.daysLabel(g.days))\(TimeUtil.optionTime(g.time)) 练，提前 \(TimeUtil.remindLead) 分钟提醒你，"
        if vids.count == 1 { return head + "每次 \(vids[0].minutes) 分钟。" }
        if g.mode == .all { return head + "每次把 \(vids.count) 个视频连着练完，共约 \(vids.map(\.minutes).reduce(0, +)) 分钟。" }
        let mins = vids.map(\.minutes)
        let range = mins.min() == mins.max() ? "\(mins.min() ?? 0)" : "\(mins.min() ?? 0)–\(mins.max() ?? 0)"
        return head + "从收藏的 \(vids.count) 个视频里轮换着练，每次 \(range) 分钟。"
    }

    private func heading(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Icon(icon, size: 18, color: T.detailHeading)
            Text(text).font(.app(15, .semibold)).foregroundStyle(T.detailHeading)
        }
        .padding(.horizontal, 4)
    }

    // MARK: 打卡记录

    private func checkins(_ g: Goal, _ rec: [String: DayRecord]) -> some View {
        let now = Date()
        let base = TimeUtil.cal.date(byAdding: .month, value: offset, to: TimeUtil.cal.date(from: TimeUtil.cal.dateComponents([.year, .month], from: now))!)!
        let comps = TimeUtil.cal.dateComponents([.year, .month], from: base)
        let daysInMonth = TimeUtil.cal.range(of: .day, in: .month, for: base)!.count
        let lead = (TimeUtil.weekday(base) + 6) % 7 // 周一开头
        let created = TimeUtil.date(g.createdAt)
        let createdMonth = TimeUtil.cal.date(from: TimeUtil.cal.dateComponents([.year, .month], from: created))!
        let canPrev = base > createdMonth
        let todayKey = TimeUtil.key(now)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                heading("checkin-record", "打卡记录")
                Spacer()
                (Text("连续") + Text(" \(TimeUtil.streak(g, rec, now: now)) ").font(.app(15, .bold)).foregroundColor(T.ink)
                 + Text("天 · 累计") + Text(" \(TimeUtil.total(rec)) ").font(.app(15, .bold)).foregroundColor(T.ink) + Text("次"))
                    .font(.app(13)).foregroundStyle(T.muted)
                    .padding(.trailing, 4)
            }
            VStack(spacing: 6) {
                HStack {
                    Button { offset -= 1 } label: { Icon("chevron-left", size: 18, color: T.ink).frame(width: 44, height: 44) }
                        .disabled(!canPrev).opacity(canPrev ? 1 : 0.3).accessibilityLabel("上个月")
                    Spacer()
                    Text("\(String(comps.year!)) 年 \(comps.month!) 月").font(.app(15, .semibold)).foregroundStyle(T.ink)
                    Spacer()
                    Button { offset += 1 } label: { Icon("chevron-right", size: 18, color: T.ink).frame(width: 44, height: 44) }
                        .disabled(offset >= 0).opacity(offset >= 0 ? 0.3 : 1).accessibilityLabel("下个月")
                }
                .padding(.horizontal, -10)
                let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { Text($0).font(.app(11)).foregroundStyle(T.muted) }
                }
                LazyVGrid(columns: cols, spacing: 4) {
                    ForEach(0..<(lead + daysInMonth), id: \.self) { i in
                        if i < lead { Color.clear.frame(height: 38) } else {
                            let day = i - lead + 1
                            let key = String(format: "%04d-%02d-%02d", comps.year!, comps.month!, day)
                            let done = !(rec[key]?.done.isEmpty ?? true)
                            let isToday = key == todayKey
                            ZStack {
                                if done { Circle().fill(T.calendarDone) }
                                else if isToday { Circle().strokeBorder(T.ink, lineWidth: 1.5) }
                                Text("\(day)").font(.app(12, .medium)).foregroundStyle(done ? .white : isToday ? T.ink : T.muted)
                            }
                            .frame(width: 34, height: 34).frame(height: 38)
                        }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 18)
            .background(T.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    // MARK: 训练视频

    private func videos(_ g: Goal, _ rec: [String: DayRecord]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("training-video", "训练视频")
            ForEach(g.videoIds.compactMap(Library.video)) { v in
                Button { if let u = URL(string: v.url) { openURL(u) } } label: {
                    HStack(spacing: 14) {
                        Cover(video: v).frame(width: v.coverURL == nil ? 60 : 104, height: v.coverURL == nil ? 80 : 58)   // B 站封面是横的（16:9）
                        VStack(alignment: .leading, spacing: 4) {
                            Text(v.title).font(.app(15, .semibold)).foregroundStyle(T.ink).multilineTextAlignment(.leading)
                            // 分天计划在前面标上周几练：「周一、三、五 · 31 分钟 · 已练 0 次」
                            Text([g.planDays(of: v.id), "\(v.minutes) 分钟", "已练 \(TimeUtil.timesPracticed(v.id, rec)) 次"].compactMap { $0 }.joined(separator: " · "))
                                .font(.app(13)).foregroundStyle(T.muted)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(PressableStyle())
            }
        }
    }
}
