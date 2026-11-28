// ──────────────────────────────────────────────────────────────
// Agent / Tools / GoalActions.swift
//
// 【层】Tools（工具层）
// 【职责】目标（Goal）的创建、修改、删除和校验。
//        被 create_goal / update_goal / delete_goal 工具调用；
//        每次改动都会写日记（store.log）并重新排系统通知。
// ──────────────────────────────────────────────────────────────

import Foundation

extension AgentActions {

    static func defaultTitle(days: [Int], time: String) -> String {
        "\(TimeUtil.daysLabel(days))\(TimeUtil.period(TimeUtil.split(time).h))燃脂训练"
    }

    func createGoal(title: String?, days: [Int], time: String, videoIds: [String], mode: TrainMode, summary: String? = nil) throws -> Goal {
        try validate(days: days, time: time, videoIds: videoIds)
        let now = Date()
        let start = TimeUtil.nextScheduled(days, from: TimeUtil.addDays(now, 1))
        let g = Goal(id: "g" + String(UUID().uuidString.prefix(6)).lowercased(), section: .goals, kind: .fitness,
                     title: (title?.isEmpty == false ? title! : Self.defaultTitle(days: days, time: time)),
                     subtitle: nil, days: days.sorted(), time: time, videoIds: videoIds, mode: mode,
                     createdAt: TimeUtil.key(now), startDate: TimeUtil.key(start), summary: summary.map(Self.tidy))
        store.state.goals.append(g)
        store.log("建了目标「\(g.title)」：\(TimeUtil.daysLabel(g.days)) \(g.time)，视频 \(g.videoIds.joined(separator: ","))")
        ReminderService.shared.requestPermissionIfNeeded()
        ReminderService.shared.reschedule(goals: store.state.goals)
        return g
    }

    func updateGoal(_ id: String, title: String? = nil, days: [Int]? = nil, time: String? = nil, videoIds: [String]? = nil, mode: TrainMode? = nil, summary: String? = nil) throws -> Goal {
        guard let i = store.state.goals.firstIndex(where: { $0.id == id }) else { throw ToolError(message: "找不到目标 \(id)") }
        var g = store.state.goals[i]
        try validate(days: days ?? g.days, time: time ?? g.time, videoIds: videoIds ?? g.videoIds)
        let autoTitle = g.title == Self.defaultTitle(days: g.days, time: g.time)
        if let days { g.days = days.sorted() }
        if let time { g.time = time }
        if let videoIds { g.videoIds = videoIds }
        if let mode { g.mode = mode }
        if let summary, !summary.isEmpty { g.summary = Self.tidy(summary) }
        if let title, !title.isEmpty { g.title = title } else if autoTitle { g.title = Self.defaultTitle(days: g.days, time: g.time) }
        store.state.goals[i] = g
        store.log("改了目标「\(g.title)」：\(TimeUtil.daysLabel(g.days)) \(g.time)，视频 \(g.videoIds.joined(separator: ","))")
        // 改了时间且今天还没到新时间：允许今天再提醒一次
        if time != nil, TimeUtil.hhmm(Date()) < g.time { store.state.lastReminded[g.id] = nil }
        ReminderService.shared.reschedule(goals: store.state.goals)
        return g
    }

    func deleteGoal(_ id: String) throws -> Goal {
        guard let g = store.goal(id) else { throw ToolError(message: "找不到目标 \(id)") }
        store.state.goals.removeAll { $0.id == id }
        store.state.snoozes.removeAll { $0.goalId == id }
        store.state.records[id] = nil
        store.log("删了目标「\(g.title)」")
        ReminderService.shared.reschedule(goals: store.state.goals)
        return g
    }

    fileprivate func validate(days: [Int], time: String, videoIds: [String]) throws {
        guard !days.isEmpty, days.allSatisfy({ (0...6).contains($0) }) else { throw ToolError(message: "days 需要是 0–6 的非空数组") }
        guard time.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil else { throw ToolError(message: "time 需要是 HH:MM") }
        let bad = videoIds.filter { Library.video($0) == nil }
        guard !videoIds.isEmpty, bad.isEmpty else { throw ToolError(message: "未知的视频 id：\(bad.joined(separator: ","))") }
    }

}
