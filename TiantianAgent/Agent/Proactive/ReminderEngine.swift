// ──────────────────────────────────────────────────────────────
// Agent / Proactive / ReminderEngine.swift
//
// 【层】Proactive（主动行为）
// 【职责】Agent 主动找天天的部分：到点提醒、打卡、推迟、跳过。
//        这些都是确定性逻辑，由代码保证准时可靠；只有提醒的文案交给模型写（ReminderWriter）。
// 【触发】tick() 每 20 秒、以及 App 回到前台时调用（见 App/TiantianAgentApp.swift）；
//        App 在后台时靠系统通知（Integrations/Notifications.swift）。
// ──────────────────────────────────────────────────────────────

import Foundation
import SwiftUI

extension AgentController {

    func todaysVideos(_ g: Goal, on date: Date = Date()) -> [String] {
        // 分天计划：今天是哪一组，就推那一组的视频（一组里的全部练）
        if let group = g.planGroup(on: TimeUtil.weekday(date)) { return group.videoIds }
        // 今天是休息日（天天又让现在提醒）：用接下来最近的那组
        if g.plan != nil {
            for i in 1...7 { if let group = g.planGroup(on: TimeUtil.weekday(TimeUtil.addDays(date, i))) { return group.videoIds } }
        }
        if g.mode == .all || g.videoIds.count <= 1 { return g.videoIds }
        let days = TimeUtil.cal.dateComponents([.day], from: TimeUtil.date(g.createdAt), to: TimeUtil.cal.startOfDay(for: date)).day ?? 0
        let n = g.videoIds.count
        return [g.videoIds[((days % n) + n) % n]]
    }

    /// 到点提醒：文案由模型按提醒专用 prompt 现写（见 ReminderWriter），失败就用模板
    func pushReminder(_ goalId: String, postponed: Bool = false, requestedNow: Bool = false) {
        guard let g = store.goal(goalId) else { return }
        let now = Date()
        let ids = todaysVideos(g, on: now)
        var facts = ReminderWriter.facts(goal: g, videoIds: ids, store: store, postponed: postponed, requestedNow: requestedNow, now: now)
        // 分天计划在休息日被要求提醒：按推的那组说练什么
        if requestedNow, let plan = g.plan, let group = plan.first(where: { $0.videoIds == ids }) { facts.activity = group.label }
        Task {
            store.typing = true
            let body = await ReminderWriter.write(facts)
            store.typing = false
            store.log("\(postponed ? "推迟后再次" : "")发了提醒「\(g.title)」，今天的视频：\(ids.joined(separator: ","))，今天是 Day \(facts.dayNumber)")
            store.push(.time("\(TimeUtil.weekdayName(now)) \(TimeUtil.hhmm(now))"),
                       .reminder(Reminder(goalId: goalId, date: TimeUtil.key(now), videoIds: ids, text: body, alt: nil)))
        }
    }

    func toggleCheck(_ reminderId: String, _ videoId: String) {
        guard let m = store.message(reminderId), case let .reminder(r) = m.kind, r.alt == nil, r.date == TimeUtil.key() else { return }
        var rec = store.records(r.goalId)
        var day = rec[r.date] ?? DayRecord()
        let title = Library.video(videoId)?.title ?? videoId
        if day.done.contains(videoId) { day.done.removeAll { $0 == videoId }; store.log("取消打卡：\(title)") }
        else { day.done.append(videoId); store.log("打卡：\(title)") }
        day.skipped = false
        rec[r.date] = day
        withAnimation(.easeOut(duration: 0.2)) { store.state.records[r.goalId] = rec }
    }

    func pickAlt(_ reminderId: String, _ i: Int) {
        guard let m = store.message(reminderId), case var .reminder(r) = m.kind, r.alt == nil else { return }
        guard (store.records(r.goalId)[r.date]?.done ?? []).isEmpty else { return }
        r.alt = i
        store.update(reminderId) { $0 = .reminder(r) }
        let g = store.goal(r.goalId)
        Task {
            if i == 0 {
                let at = Date().addingTimeInterval(30 * 60)
                store.state.snoozes.append(Snooze(goalId: r.goalId, at: at, date: r.date))
                ReminderService.shared.scheduleSnooze(at: at, title: g?.title ?? "训练")
                store.log("推迟了 30 分钟")
                store.push(.text(role: .user, text: "推迟 30 分钟"))
                store.typing = true
                try? await Task.sleep(nanoseconds: 600_000_000)
                store.typing = false
                actions.say("好～\(TimeUtil.spoken(TimeUtil.hhmm(at), withPeriod: false)) 我再来叫你。")
            } else {
                var rec = store.records(r.goalId)
                rec[r.date] = DayRecord(done: [], skipped: true)
                store.state.records[r.goalId] = rec
                store.log("今天跳过了训练")
                store.push(.text(role: .user, text: "今天跳过"))
                store.typing = true
                try? await Task.sleep(nanoseconds: 600_000_000)
                store.typing = false
                let next = g.map { TimeUtil.nextScheduled($0.days, from: TimeUtil.addDays(Date(), 1)) } ?? TimeUtil.addDays(Date(), 1)
                let when = g.map { TimeUtil.relativeDay(next) + TimeUtil.period(TimeUtil.split($0.time).h) } ?? "明天"
                actions.say("好～今天就先休息，\(when)见。")
            }
        }
    }

    /// 每 20 秒、以及 App 回到前台时调用：到点就在对话里推提醒
    func tick() {
        let now = Date()
        let today = TimeUtil.key(now)
        let hm = TimeUtil.hhmm(now)
        for g in store.state.goals where g.kind == .fitness {
            guard today >= g.startDate, TimeUtil.isScheduled(g, now), hm >= TimeUtil.remindTime(g.time), store.state.lastReminded[g.id] != today else { continue }
            store.state.lastReminded[g.id] = today
            pushReminder(g.id)
        }
        let due = store.state.snoozes.filter { $0.at <= now }
        if !due.isEmpty {
            store.state.snoozes.removeAll { $0.at <= now }
            for z in due where z.date == today { pushReminder(z.goalId, postponed: true) }
        }
        tickJobs(now: now)
    }
}
