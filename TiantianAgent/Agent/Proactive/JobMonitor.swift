// ──────────────────────────────────────────────────────────────
// Agent/Proactive/JobMonitor.swift
//
// 【层】Proactive（主动行为）
// 【职责】找工作场景里 Agent 主动找天天的部分：
//         1. 建跟进后先找最近两周的：调搜索服务（Integrations/JobService.swift），找完发「已经帮你找好了…」+ 跟进卡
//         2. 定时检查：到了跟进的检查时间，调搜索服务找新发的符合条件的招聘帖，
//            有就推送到对话（时间戳 + 一句定稿开场 + 岗位卡）
//         搜索服务没开或小红书没登录时，退回示例数据（XiaohongshuJobs.swift），并记进日记。
//         3. 岗位卡和岗位详情页上的按钮：我已投递 / 不合适
//         检查、去重、状态都由代码负责；只有岗位卡上的 2 条匹配点交给模型写（失败用帖子自带的兜底）。
// 【触发】tickJobs() 跟着 ReminderEngine.tick() 一起，每 20 秒、以及 App 回到前台时调用。
// 【提示词】Prompts/Scenarios/jobSearch.reminder.md（匹配点怎么写）
// ──────────────────────────────────────────────────────────────

import Foundation
import SwiftUI

/// 找工作的时间参数
enum JobMonitorTiming {
    /// 问了「哪里不合适？」之后，最多等多久再恢复推送
    static let reasonWait: TimeInterval = 30 * 60
    /// 定时检查时找最近几天发布的
    static let checkDays = 2
}

/// 正在进行的搜索（只在内存里，避免同一个跟进重复发起）
@MainActor
enum JobSearchState {
    static var backfilling: Set<String> = []
    static var checking: Set<String> = []
}

extension AgentController {

    // MARK: 定时检查

    func tickJobs(now: Date = Date()) {
        // 正在等天天说「哪里不合适」：先不推，等 TA 回答（或等太久）再说；没推的检查不算数，之后补上
        if let since = store.awaitingRejectReasonSince {
            if now.timeIntervalSince(since) < JobMonitorTiming.reasonWait { return }
            store.awaitingRejectReasonSince = nil
        }
        startBackfills()
        for t in store.state.trackings {
            guard let due = lastScheduledCheck(t, before: now), due > t.lastCheckAt else { continue }
            if let i = store.state.trackings.firstIndex(where: { $0.id == t.id }) { store.state.trackings[i].lastCheckAt = now }
            runCheck(t, now: now)
        }
    }

    /// 建跟进时登记的「先找最近几天的」：调搜索服务，找完发一句 + 跟进卡。
    /// App 中途被关掉的话，下次打开会重新找（backfillDays 还在）。
    private func startBackfills() {
        for t in store.state.trackings where t.backfillDays != nil && !JobSearchState.backfilling.contains(t.id) {
            let days = t.backfillDays!
            JobSearchState.backfilling.insert(t.id)
            Task {
                defer { JobSearchState.backfilling.remove(t.id) }
                let (posts, source) = await findPosts(t, days: days, limit: 10)
                await waitUntilQuiet()
                guard let i = store.state.trackings.firstIndex(where: { $0.id == t.id }) else { return }
                store.state.trackings[i].backfillDueAt = nil
                store.state.trackings[i].backfillDays = nil
                let n = actions.addFoundPosts(posts, to: t.id, remote: source == "小红书搜索")
                store.log("找了最近 \(days) 天的岗位（\(source)），放进待投递 \(n) 个")
                let reply = n > 0
                    ? "已经帮你找好了最近\(AgentActions.daysText(days))新发布的岗位，我整理到跟进表里，可以点击查看和投递。"
                    : "最近\(AgentActions.daysText(days))还没有符合条件的岗位，有新发布的我第一时间告诉你。"
                store.push(.text(role: .agent, text: reply), .tracking(trackingId: t.id))
                store.recordAppTurn(event: "「\(t.title)」最近\(AgentActions.daysText(days))的岗位找完了，放进待投递 \(n) 个", reply: reply)
            }
        }
    }

    /// 去小红书找岗位：先调搜索服务；服务没开 / 没登录，退回示例数据
    private func findPosts(_ t: JobTracking, days: Int, limit: Int) async -> ([(JobPost, Date)], String) {
        let seen = Array(store.state.leads.keys)
        switch await JobService.search(t, days: days, exclude: seen, limit: limit) {
        case .ok(let posts):
            return (posts.map { ($0, $0.publishedAt ?? Date()) }, "小红书搜索")
        case .loginRequired:
            store.log("岗位搜索服务提示小红书没登录，这次用示例数据")
            return (sample(t, days: days, limit: limit), "示例数据")
        case .unavailable(let why):
            store.log("岗位搜索服务连不上（\(why)），这次用示例数据")
            return (sample(t, days: days, limit: limit), "示例数据")
        }
    }

    private func sample(_ t: JobTracking, days: Int, limit: Int) -> [(JobPost, Date)] {
        let seen = Set(store.state.leads.keys)
        if limit == 1 {   // 定时检查：示例数据里每次「发现」一个新帖子，按刚发 2 小时算
            return JobLibrary.nextFresh(t, seen: seen).map { [($0, $0.publishedAt ?? Date().addingTimeInterval(-2 * 3600))] } ?? []
        }
        return JobLibrary.backfill(t, days: days).filter { !seen.contains($0.0.id) }
    }

    /// 别插进正在进行的对话、也别插在「哪里不合适？」和天天的回答中间
    private func waitUntilQuiet() async {
        while store.agentBusy || store.awaitingRejectReasonSince.map({ Date().timeIntervalSince($0) < JobMonitorTiming.reasonWait }) == true {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    /// 今天（或昨天）最近一个已经到了的检查时间
    private func lastScheduledCheck(_ t: JobTracking, before now: Date) -> Date? {
        let today = TimeUtil.cal.startOfDay(for: now)
        let candidates = [0, -1].flatMap { d -> [Date] in
            let day = TimeUtil.addDays(today, d)
            return t.checkTimes.map { s in
                let (h, m) = TimeUtil.split(s)
                return TimeUtil.cal.date(bySettingHour: h, minute: m, second: 0, of: day)!
            }
        }
        return candidates.filter { $0 <= now }.max()
    }

    /// 检查一次：找最近新发的、没推过的符合条件的岗位，推最新的一个
    func runCheck(_ t: JobTracking, now: Date = Date()) {
        guard !JobSearchState.checking.contains(t.id) else { return }
        JobSearchState.checking.insert(t.id)
        Task {
            defer { JobSearchState.checking.remove(t.id) }
            let (found, source) = await findPosts(t, days: JobMonitorTiming.checkDays, limit: 1)
            guard let (p, published) = found.first, store.state.leads[p.id] == nil else {
                store.log("检查了「\(t.title)」（\(source)），没有新的符合的招聘帖")
                return
            }
            if source == "小红书搜索" { actions.rememberRemote(p) }
            store.state.leads[p.id] = JobLead(id: p.id, trackingId: t.id, publishedAt: published, foundAt: now, matchPoints: p.highlights)
            store.log("检查了「\(t.title)」（\(source)），发现新岗位：\(p.company) · \(p.title)")
            store.typing = true
            let points = await JobPushWriter.points(for: p, tracking: t, store: store)
            store.typing = false
            store.state.leads[p.id]?.matchPoints = points
            await waitUntilQuiet()
            let intro = "发现 1 个新机会，和你的条件很匹配，建议尽快投："
            store.push(.time("今天 \(TimeUtil.hhmm(Date()))"), .text(role: .agent, text: intro), .jobPush(trackingId: t.id, postId: p.id))
            store.recordAppTurn(event: "定时检查发现新岗位 post_id=\(p.id)：\(p.company) · \(p.title)，已推送给天天", reply: intro)
        }
    }

    // MARK: 我已投递 / 不合适（对话里的岗位卡、岗位详情页底部，都走这里）
    // 状态的确认一律由 Agent 在对话里说，页面上不放提示和状态条。

    /// 「我已投递」：用户消息 + 定稿回复（不报已投递几个，没用）
    /// fromPage：从岗位详情页点的，对话里看不到是哪个岗位，用户消息里带上岗位名
    func applyFromChat(_ postId: String, fromPage: Bool = false) {
        guard let lead = store.state.leads[postId], lead.status == .pending else { return }
        withAnimation(.easeOut(duration: 0.2)) { actions.setLeadStatus(postId, .applied) }
        let reply = "记上啦～"
        store.push(.text(role: .user, text: fromPage ? "我已投递「\(Self.postName(postId))」" : "我已投递"),
                   .text(role: .agent, text: reply))
        store.recordAppTurn(event: "天天把岗位 post_id=\(postId) 标为已投递", reply: reply)
    }

    /// 「不合适」：用户消息 + 定稿追问原因（不给选项，天天自由回答）
    func rejectFromChat(_ postId: String, fromPage: Bool = false) {
        guard let lead = store.state.leads[postId], lead.status == .pending else { return }
        withAnimation(.easeOut(duration: 0.2)) { actions.setLeadStatus(postId, .rejected) }
        let reply = "好～这条我先帮你跳过，可以跟我说说哪里不太合适，我接着帮你找更符合你偏好的岗位"
        store.push(.text(role: .user, text: fromPage ? "「\(Self.postName(postId))」不合适" : "不合适"),
                   .text(role: .agent, text: reply))
        store.awaitingRejectReasonSince = Date()
        store.recordAppTurn(event: "天天把岗位 post_id=\(postId) 标为不合适", reply: reply)
    }

    /// 岗位详情页底部的按钮：回到对话，走和岗位卡一样的流程
    func markFromPage(_ postId: String, applied: Bool) {
        store.path = []
        store.tab = .chat
        if applied { applyFromChat(postId, fromPage: true) } else { rejectFromChat(postId, fromPage: true) }
    }

    private static func postName(_ id: String) -> String {
        JobLibrary.post(id).map { "\($0.company) · \($0.title)" } ?? id
    }
}
/// 让模型写岗位卡上的 2 条匹配点
@MainActor
enum JobPushWriter {
    static func points(for p: JobPost, tracking t: JobTracking, store: AppStore) async -> [String] {
        let reasons = store.state.leads.values.compactMap { $0.rejectReason }
        let input = """
        天天的条件：\(AgentActions.conditions(t))
        天天说过的「不合适」原因：\(reasons.isEmpty ? "暂无" : reasons.joined(separator: "；"))
        关于天天的记忆：\(store.state.memory.map(\.fact).joined(separator: "；").isEmpty ? "暂无" : store.state.memory.map(\.fact).joined(separator: "；"))

        岗位：\(p.company) · \(p.title)（\(p.city) · \(p.type)）
        方向：\(p.directions.joined(separator: "、"))
        岗位职责：\(p.duties.joined(separator: "；"))
        任职要求：\(p.requirements.joined(separator: "；"))
        其他：\(p.notes.isEmpty ? "无" : p.notes.joined(separator: "；"))
        """
        let task = Task { try await LLMText.complete(system: PromptLibrary.text("jobSearch.reminder.md"), user: input) }
        let timeout = Task { try await Task.sleep(nanoseconds: 25_000_000_000); task.cancel() }
        defer { timeout.cancel() }
        guard let text = try? await task.value,
              let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"),
              let json = try? JSONDecoder().decode(JSONValue.self, from: Data(text[s...e].utf8)),
              let pts = json["points"]?.stringArray, pts.count >= 2 else { return p.highlights }
        return Array(pts.prefix(2))
    }
}
