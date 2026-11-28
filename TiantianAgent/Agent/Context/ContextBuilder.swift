// ──────────────────────────────────────────────────────────────
// Agent/Context/ContextBuilder.swift
//
// 【层】Context（上下文工程）
// 【职责】拼出模型每次看到的全部内容：
//         1. systemPrompt：SOUL.md + AGENTS.md + SCENARIOS.md（含各场景对话手册）
//            整段稳定不变，放在请求最前面，命中提示词缓存
//         2. context(store)：每轮附在用户消息前面的 <context>，包括当前时间、连接状态、
//            目标与进度、USER.md、MEMORY.md、HEARTBEAT.md、今天的日记
// 【设计】参考 Meta Muse / nanoMuse「记忆即文件」：
//         SOUL.md（人设）→ AGENTS.md（规则）→ 场景手册 → 实时上下文，
//         越往后越常变化，变化的部分都放在用户消息里，历史只追加不改。
// 【相关】PromptLibrary.swift（读 .md 文件）、Memory/（记忆数据）
// ──────────────────────────────────────────────────────────────

import Foundation

enum ContextBuilder {

    /// system = SOUL.md + AGENTS.md（通用）+ SCENARIOS.md（场景手册）。整段稳定不变，命中提示词缓存
    static let systemPrompt: String = {
        let list = Scenario.allCases.map { sc in
            "## \(sc.name)场景（仅当需求属于：\(sc.trigger)）\n\n" + sc.chatPlaybook
        }.joined(separator: "\n\n")
        return "# 你是谁（SOUL.md）\n\n" + PromptLibrary.soul + "\n\n" + PromptLibrary.agents + "\n\n"
            + PromptLibrary.scenarios.replacingOccurrences(of: "{{scenarios}}", with: list)
    }()

    // MARK: 记忆文件渲染（给模型看）

    static func sourceLabel(_ s: MemorySource) -> String {
        switch s { case .userSaid: return "天天说的"; case .inferred: return "推断"; case .userEdited: return "天天改过" }
    }

    static func line(_ m: MemoryItem) -> String {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        return "- [\(m.id)] \(m.fact)（\(sourceLabel(m.source)) · \(df.string(from: m.updatedAt ?? m.createdAt)) · \(m.confidence)）"
    }

    static func userMD(_ s: AppState) -> String {
        let items = s.memory.filter { $0.kind == .user }
        return items.isEmpty ? "（还不了解天天）" : items.map(line).joined(separator: "\n")
    }

    static func memoryMD(_ s: AppState) -> String {
        let items = s.memory.filter { $0.kind == .note }
        return items.isEmpty ? "（暂无）" : items.map(line).joined(separator: "\n")
    }

    /// 求职跟进：条件、检查时间、各状态的岗位数、等原因的岗位
    @MainActor
    static func trackingsText(_ store: AppStore) -> String {
        let ts = store.state.trackings
        guard !ts.isEmpty else { return "暂无" }
        return ts.map { t in
            let pending = store.leads(of: t.id, .pending).count
            let applied = store.leads(of: t.id, .applied).count
            let rejected = store.leads(of: t.id, .rejected)
            var line = "- [找工作] tracking_id=\(t.id)「\(t.title)」条件：\(AgentActions.conditions(t))；每天 \(t.checkTimes.joined(separator: "、")) 检查；待投递 \(pending) 个，已投递 \(applied) 个，不合适 \(rejected.count) 个"
            let reasons = rejected.compactMap(\.rejectReason)
            if !reasons.isEmpty { line += "；不合适的原因：" + reasons.joined(separator: "；") }
            // 最近处理过的岗位（天天说「刚才那个点错了」时用 set_job_status 改回来）
            let handled = store.state.leads.values.filter { $0.trackingId == t.id && $0.status != .pending && $0.statusAt != nil }
                .sorted { $0.statusAt! > $1.statusAt! }.prefix(5)
            if !handled.isEmpty {
                line += "\n  最近处理过的岗位：" + handled.compactMap { l in
                    JobLibrary.post(l.id).map { "post_id=\($0.id)（\($0.company) · \($0.title)，\(l.status == .applied ? "已投递" : "不合适")）" }
                }.joined(separator: "；")
            }
            if let due = t.backfillDueAt {
                line += "\n  最近\(AgentActions.daysText(t.backfillDays ?? 14))的岗位正在找，预计 \(TimeUtil.hhmm(due)) 左右找好，找好后 App 会自动告诉天天"
            }
            // 最近标为不合适、还没说原因的岗位（等天天说原因时用 record_job_feedback）
            if let waiting = rejected.filter({ $0.rejectReason == nil }).max(by: { ($0.statusAt ?? .distantPast) < ($1.statusAt ?? .distantPast) }),
               let p = JobLibrary.post(waiting.id) {
                line += "\n  等原因的岗位：post_id=\(p.id)（\(p.company) · \(p.title) · \(p.city) · \(p.type)）"
            }
            return line
        }.joined(separator: "\n")
    }

    static func heartbeatMD(_ s: AppState) -> String {
        let gs = s.goals.filter { $0.kind == .fitness }
        let jobs = s.trackings.map { "- 每天 \($0.checkTimes.joined(separator: "、"))：检查「\($0.title)」有没有新的招聘帖，有就推送" }
        guard !gs.isEmpty || !jobs.isEmpty else { return "（暂无例行任务）" }
        return gs.map { g in
            "- \(TimeUtil.daysLabel(g.days)) \(TimeUtil.remindTime(g.time))（练习时间 \(g.time) 前 \(TimeUtil.remindLead) 分钟）：提醒「\(g.title)」，推送当天视频（\(g.mode == .rotate ? "轮换一个" : "全部 \(g.videoIds.count) 个")），等打卡"
        }.joined(separator: "\n") + (jobs.isEmpty ? "" : (gs.isEmpty ? "" : "\n") + jobs.joined(separator: "\n"))
    }

    static func diaryMD(_ s: AppState, day: String) -> String {
        let lines = s.diary[day] ?? []
        return lines.isEmpty ? "（今天还没有记录）" : lines.map { "- " + $0 }.joined(separator: "\n")
    }

    /// 每轮放在用户消息前面的上下文
    @MainActor
    static func context(_ store: AppStore, now: Date = Date()) -> String {
        let s = store.state
        var goalsText = "暂无"
        let fitness = s.goals.filter { $0.kind == .fitness }
        if !fitness.isEmpty {
            goalsText = fitness.map { g in
                let rec = store.records(g.id)
                let today = rec[TimeUtil.key(now)]
                let todayText: String
                if let today, today.skipped { todayText = "已跳过" }
                else if let today, !today.done.isEmpty { todayText = "已练 \(today.done.count) 个" }
                else { todayText = TimeUtil.isScheduled(g, now) ? "还没练" : "今天不用练" }
                let feel = rec.keys.sorted(by: >).compactMap { k in rec[k]?.feeling.map { "\(k.suffix(5)) \($0)" } }.prefix(3)
                let feelText = feel.isEmpty ? "" : "；最近感受：" + feel.joined(separator: "，")
                return "- [\(g.scenario?.name ?? "其他")] goal_id=\(g.id)「\(g.title)」\(TimeUtil.daysLabel(g.days)) \(g.time) 练（提前 \(TimeUtil.remindLead) 分钟提醒）；视频 \(g.videoIds.joined(separator: ","))；\(g.mode == .rotate ? "每次一个轮换" : "每次全部连着练")；\(g.startDate) 开始；连续 \(TimeUtil.streak(g, rec, now: now)) 天，累计 \(TimeUtil.total(rec)) 次；今天：\(todayText)\(feelText)"
            }.joined(separator: "\n")
        }
        return """
        <context>
        现在：\(TimeUtil.key(now)) \(TimeUtil.weekdayName(now)) \(TimeUtil.hhmm(now))
        小红书收藏夹：\(s.connected ? "已连接（共 \(Library.favoritesTotal) 条收藏）" : "未连接")
        目标：
        \(goalsText)
        求职跟进：
        \(trackingsText(store))

        ## USER.md（天天是谁）
        \(userMD(s))

        ## MEMORY.md（约定与经验）
        \(memoryMD(s))

        ## HEARTBEAT.md（你的例行任务）
        \(heartbeatMD(s))

        ## 今天的日记
        \(diaryMD(s, day: TimeUtil.key(now)))
        </context>
        """
    }
}
