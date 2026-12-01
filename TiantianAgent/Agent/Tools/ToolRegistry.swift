// ──────────────────────────────────────────────────────────────
// Agent / Tools / ToolRegistry.swift
//
// 【层】Tools（工具层）
// 【职责】1. 提供给模型的工具定义（来自 Prompts/Tools/tools.json）
//        2. 把模型的一次工具调用（name + JSON 参数）分发到 AgentActions 的具体动作，
//           并把结果序列化成文本回传给模型
// 【约定】展示类工具（会在对话里放卡片）返回 waitHint，让模型结束本轮、等天天操作；
//        天天操作后 App 会以「【App 事件】」开头的用户消息通知模型。
// 【加工具】1) tools.json 里加定义  2) 下面 switch 里加一个 case  3) 需要的话在对应 Actions 文件里加实现
// ──────────────────────────────────────────────────────────────

import Foundation

extension AgentActions {
    /// 7 → 「一周」，3 → 「3 天」
    static func daysText(_ d: Int) -> String { d == 7 ? "一周" : d == 14 ? "两周" : "\(d) 天" }
}

enum ToolDefs {
    /// OpenAI function 格式的工具清单，原样放进请求的 tools 字段
    static var json: JSONValue { PromptLibrary.tools }

    /// 终结类工具：放出一张需要天天操作的卡片，卡片前的话由工具按定稿文案自己说。
    /// 执行后本轮立刻结束（AgentBrain 不再请求模型），等天天操作后以【App 事件】继续。
    static let endsTurn: Set<String> = ["show_connect_card", "show_video_results", "ask_questions", "create_goal",
                                         "create_job_tracking", "search_recent_jobs", "record_job_feedback", "remind_now"]
}

extension AgentActions {

    /// 执行一次 tool_use，返回 (结果文本, 是否出错)
    func execute(name: String, input: JSONValue) async -> (String, Bool) {
        do {
            let out = try await run(name: name, input: input)
            return (JSONValue.from(out).compactString, false)
        } catch let e as ToolError {
            return (e.message, true)
        } catch {
            return (error.localizedDescription, true)
        }
    }

    private func run(name: String, input: JSONValue) async throws -> Any {
        let waitHint = "已显示给用户。本轮到此结束：不要再输出任何文字，等天天操作。"
        switch name {
        case "show_connect_card":
            if store.state.connected { return ["ok": true, "note": "已经连接过了，不需要再连接"] }
            showConnectCard(need: input["need"]?.string ?? "减脂", care: input["care"]?.string)
            return ["ok": true, "note": waitHint]

        case "search_favorites":
            guard store.state.connected else { throw ToolError(message: "B 站收藏夹还没连接") }
            let q = input["query"]?.string ?? ""
            let vids = Library.search(q)
            return ["total_favorites": Library.favoritesTotal, "returned": vids.count, "videos": vids.map { v -> [String: Any] in
                var d: [String: Any] = ["id": v.id, "title": v.title, "minutes": v.minutes]
                if !v.reasons.isEmpty { d["features"] = v.reasons }
                if !v.tags.isEmpty { d["tags"] = v.tags }
                if let u = v.upper { d["up"] = u }
                if let i = v.intro, !i.isEmpty { d["intro"] = i }
                return d
            }]

        case "search_bilibili":
            let q = input["query"]?.string ?? ""
            guard !q.isEmpty else { throw ToolError(message: "query 为空") }
            lastBiliSearch = Date()   // 搜失败也算搜过：不再要求先搜，避免一直重试
            var vids: [Video]
            do { vids = try await Bilibili.search(q) } catch {
                throw ToolError(message: "B 站搜索这次没成功（\(error.localizedDescription)），不要再重试。收藏里有符合天天条件的就只给那几个；一个都没有就用一句话告诉天天收藏里没有、B 站搜索这会儿也没连上，请 TA 晚点再跟你说一声（App 不会自己再搜，不要承诺），不要给「去 B 站搜」的选项")
            }
            // 播放量不到 1 万的先不给模型（太冷门），除非剩下的不到 3 个
            let popular = vids.filter { ($0.plays ?? 0) >= 10_000 }
            if popular.count >= 3 { vids = popular }
            Library.remember(vids)
            store.state.foundVideos = Library.found
            store.log("在 B 站搜了「\(q)」，找到 \(vids.count) 个视频")
            return ["returned": vids.count, "videos": vids.map { v -> [String: Any] in
                var d: [String: Any] = ["id": v.id, "title": v.title, "minutes": v.minutes]
                if let u = v.upper { d["up"] = u }
                if let p = v.plays { d["plays"] = p }
                if let i = v.intro, !i.isEmpty, i != v.title { d["intro"] = i }
                return d
            }]

        case "show_video_results":
            // 分天计划：按组给候选（每组 1–3 个），天天每组挑 1 个
            let groups = try Self.parsePlan(input["groups"])
            if let groups {
                guard groups.allSatisfy({ (1...3).contains($0.videoIds.count) }) else { throw ToolError(message: "groups 每组给 1–3 个视频") }
                let all = groups.flatMap(\.videoIds)
                guard Set(all).count == all.count else { throw ToolError(message: "不同组不要放同一个视频") }
                let bad = all.filter { Library.video($0) == nil }
                guard bad.isEmpty else { throw ToolError(message: "未知的视频 id：\(bad.joined(separator: ","))") }
            }
            let ids = (groups?.flatMap(\.videoIds) ?? input["video_ids"]?.stringArray ?? []).filter { Library.video($0) != nil }
            guard !ids.isEmpty else { throw ToolError(message: "video_ids 为空或无效") }
            let goalId = input["goal_id"]?.string
            guard groups != nil || ids.count <= 5 else { throw ToolError(message: "一次最多给 5 个视频，挑最合适的 5 个以内") }
            // 新挑视频时，收藏里合适的不到 3 个（天天要的个数更少时，不够 TA 要的个数）：先去 B 站搜过，搜了还不够才只给这几个
            let wanted = min(3, input["requested_count"]?.int ?? 3)
            if groups == nil, goalId == nil, ids.count < wanted, !ids.contains(where: { Library.video($0)?.fromSearch == true }),
               lastBiliSearch.map({ Date().timeIntervalSince($0) > 600 }) ?? true {
                throw ToolError(message: "收藏里合适的不到 3 个：先用 search_bilibili 在 B 站搜一下（搜索词带上需求和限制），和收藏里合适的一起凑够 3–5 个；搜了也没有合适的，再只放这几个。")
            }
            if let goalId, store.goal(goalId) == nil { throw ToolError(message: "找不到目标 \(goalId)") }
            // 挑选页要显示播放量：之前读的收藏可能还没有播放量，现在补上（最多 5 个，并行，失败就不显示）
            let missing = ids.filter { id in (Library.video(id).map { $0.coverURL != nil && $0.plays == nil }) ?? false }
            if !missing.isEmpty {
                await withTaskGroup(of: (String, Int?).self) { g in
                    for id in missing { g.addTask { (id, await Bilibili.plays(id)) } }
                    for await (id, n) in g { if let n { Library.setPlays(id, n) } }
                }
            }
            // 模型给每个视频写的要点（真实收藏没有现成的特点），存进视频，挑选页和提醒里用
            var usedPicks = Set<String>()
            for n in input["notes"]?.array ?? [] {
                guard let vid = n["id"]?.string else { continue }
                var pick = Self.cleanPick(n["pick"]?.string ?? "", title: Library.video(vid)?.title ?? "")
                if let p = pick, !usedPicks.insert(p).inserted { pick = nil }   // 同一批里重复的区分点没有意义
                Library.setNotes(vid, reasons: pick.map { [$0] } ?? [], short: n["short"]?.string.map(Self.tidy))
            }
            if !Library.real.isEmpty { store.state.favVideos = Library.real }
            if !Library.found.isEmpty { store.state.foundVideos = Library.found }
            if let summary = input["summary"]?.string { say(summary) }
            if let groups { showPlanResults(groups, title: input["title"]?.string ?? "训练计划") }
            else { showResults(ids, title: input["title"]?.string ?? "燃脂跟练", goalId: goalId) }
            return ["ok": true, "note": waitHint]

        case "ask_options":
            let opts = input["options"]?.stringArray ?? []
            guard (2...3).contains(opts.count) else { throw ToolError(message: "options 需要 2–3 个") }
            ask(input["question"]?.string ?? "", opts)
            return ["ok": true, "note": waitHint]

        case "ask_questions":
            let qs: [FormCard.Question] = (input["questions"]?.array ?? []).compactMap { q in
                guard let title = q["question"]?.string, let opts = q["options"]?.stringArray, (2...3).contains(opts.count) else { return nil }
                return FormCard.Question(title: title, options: opts)
            }
            guard (1...3).contains(qs.count) else { throw ToolError(message: "questions 需要 1–3 个，每个 2–3 个选项") }
            askQuestions(qs, videoCount: input["video_count"]?.int, intro: input["intro"]?.string)
            return ["ok": true, "note": waitHint]

        case "create_goal":
            if let existing = store.fitnessGoal {
                throw ToolError(message: "已经有健身目标「\(existing.title)」(goal_id=\(existing.id))，请用 update_goal 修改")
            }
            let plan = try Self.parsePlan(input["plan"])
            let g = try createGoal(title: input["title"]?.string, days: input["days"]?.intArray ?? [],
                                   time: input["time"]?.string ?? "", videoIds: input["video_ids"]?.stringArray ?? [],
                                   // 只有 1 个视频无所谓怎么练；2 个及以上按天天的选择（每次全练 / 轮换）
                                   mode: (input["video_ids"]?.stringArray?.count ?? 0) <= 1 ? .rotate
                                       : TrainMode(rawValue: input["mode"]?.string ?? "") ?? .rotate,
                                   summary: input["summary"]?.string, plan: plan)
            // 定稿的确认语：从哪天开始、哪几天、几点练、提前几分钟叫
            let (h, _) = TimeUtil.split(g.time)
            let start = TimeUtil.relativeDay(TimeUtil.date(g.startDate))
            if let plan = g.plan {
                // 分天计划：说清楚哪几天练什么，例如「周一、三、五燃脂，周二、四、六练腰腹」
                // 加粗的是安排本身（哪几天练什么、几点练），「明天起」不加粗
                let which = plan.map { "**\(TimeUtil.shortDays($0.days))\($0.label)**" }.joined(separator: "，")
                say("建好啦～从\(start)起，\(which)，都是**\(TimeUtil.period(h)) \(TimeUtil.spoken(g.time, withPeriod: false))**练。我会提前 \(TimeUtil.remindLead) 分钟在这里叫你，把当天要练的视频直接发给你。"
                    + Self.assumptionLine(input["assumption"]?.string))
            } else {
                say("建好啦～从**\(start)起，\(TimeUtil.daysLabel(g.days))\(TimeUtil.period(h)) \(TimeUtil.spoken(g.time, withPeriod: false))**练，我会提前 \(TimeUtil.remindLead) 分钟在这里叫你，把当天要练的视频直接发给你。"
                    + Self.assumptionLine(input["assumption"]?.string))
            }
            showGoalCard(g.id)
            return ["ok": true, "goal_id": g.id, "title": g.title, "first_practice_date": g.startDate,
                    "note": "确认语和目标卡已显示。本轮到此结束：不要再输出任何文字。"]

        case "update_goal":
            guard let id = input["goal_id"]?.string else { throw ToolError(message: "缺少 goal_id") }
            // 改了时间、频率、视频或练法，详情页描述也要跟着改，不然会对不上
            let changesPlan = ["days", "time", "video_ids", "mode", "plan"].contains { input[$0] != nil }
            if changesPlan, (input["summary"]?.string ?? "").isEmpty {
                throw ToolError(message: "改了 days / time / video_ids / mode 时，要同时传新的 summary（目标详情页的描述）")
            }
            let g = try updateGoal(id, title: input["title"]?.string, days: input["days"]?.intArray, time: input["time"]?.string,
                                   videoIds: input["video_ids"]?.stringArray, mode: input["mode"]?.string.flatMap(TrainMode.init),
                                   summary: input["summary"]?.string, plan: try Self.parsePlan(input["plan"]))
            return ["ok": true, "goal_id": g.id, "title": g.title, "days": g.days, "time": g.time, "video_ids": g.videoIds, "mode": g.mode.rawValue]

        case "delete_goal":
            guard let id = input["goal_id"]?.string, let goal = store.goal(id) else { throw ToolError(message: "找不到目标") }
            // 敏感操作：App 弹窗确认，不靠模型自觉（仿 Muse 的审批卡）
            let ok = await store.requestApproval(title: "删除「\(goal.title)」？", message: "删除后不再提醒，打卡记录也会一起清掉。", confirm: "删除")
            guard ok else {
                say("好～那先留着。")
                endTurnRequested = true
                return ["ok": false, "note": "天天在确认弹窗里取消了删除，目标保留，已经回复过了。"]
            }
            let g = try deleteGoal(id)
            return ["ok": true, "deleted": g.title]

        case "remind_now":
            guard let id = input["goal_id"]?.string, store.goal(id) != nil else { throw ToolError(message: "找不到目标，先建目标") }
            remindNow?(id)
            return ["ok": true, "note": "提醒卡正在发出（带今天要练的视频和打卡）。本轮到此结束：不要再输出任何文字。"]

        case "show_goal_card":
            guard let id = input["goal_id"]?.string, store.goal(id) != nil else { throw ToolError(message: "找不到目标") }
            showGoalCard(id)
            return ["ok": true]

        case "get_progress":
            guard let id = input["goal_id"]?.string, let g = store.goal(id) else { throw ToolError(message: "找不到目标") }
            let rec = store.records(id)
            let recent: [[String: Any]] = (0..<14).map { i in
                let d = TimeUtil.addDays(Date(), -i)
                let r = rec[TimeUtil.key(d)]
                return ["date": TimeUtil.key(d), "done": r?.done ?? [], "skipped": r?.skipped ?? false, "scheduled": TimeUtil.isScheduled(g, d)]
            }
            return ["streak_days": TimeUtil.streak(g, rec), "total_days": TimeUtil.total(rec), "recent_14_days": recent,
                    "per_video": g.videoIds.map { ["id": $0, "times": TimeUtil.timesPracticed($0, rec)] as [String: Any] }]

        case "record_feeling":
            guard let id = input["goal_id"]?.string, let g = store.goal(id) else { throw ToolError(message: "找不到目标") }
            guard let feeling = input["feeling"]?.string else { throw ToolError(message: "缺少 feeling") }
            let day = TimeUtil.key()
            var rec = store.records(g.id)
            var r = rec[day] ?? DayRecord()
            r.feeling = feeling
            r.feelingNote = input["note"]?.string
            rec[day] = r
            store.state.records[g.id] = rec
            store.log("记录感受：\(feeling)\(r.feelingNote.map { "（\($0)）" } ?? "")")
            let recent = rec.keys.sorted(by: >).compactMap { rec[$0]?.feeling }.prefix(5)
            return ["ok": true, "today_practiced": !r.done.isEmpty, "recent_feelings": Array(recent)]

        // MARK: 找工作

        case "create_job_tracking":
            let t = try createTracking(title: input["title"]?.string, role: input["role"]?.string ?? "",
                                       jobTypes: input["job_types"]?.stringArray ?? [], cities: input["cities"]?.stringArray ?? [],
                                       directions: input["directions"]?.stringArray ?? [], companyPref: input["company_pref"]?.string,
                                       extras: input["extras"]?.stringArray ?? [],
                                       checkTimes: input["check_times"]?.stringArray ?? [])
            let days = input["backfill_days"]?.int ?? 14
            // 确认语「混合」：第一段里「要找什么」由模型用自己的话写（summary），其余文字、加粗、分段由代码拼，保证每次格式一致
            let core = Self.tidy((input["summary"]?.string ?? "")
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " 。.，,")))
            let what = core.isEmpty ? Self.conditions(t) : core
            let summary = "好～我会帮你找" + (what.first?.isASCII == true ? " " : "") + "**\(what)**。"
            let check = "从今天起，我会每天在**\(TimeUtil.clockList(t.checkTimes))** 检查一次，有新岗位符合条件就告诉你。想调整筛选条件或更新时间，随时跟我说～"
            // 只说一段话、只放一张跟进卡：
            // - 搜索服务没开（演示数据，马上有结果）：当场把最近几天的放进跟进，确认语里直接说找到几个，再放卡
            // - 搜索服务开着（真实搜索要几分钟）：先说「去找了」，不放卡；JobMonitor 找完再发结果和跟进卡
            if days > 0, !(await JobService.isReady()) {
                let n = backfillJobs(t.id, days: days)
                let found = n > 0
                    ? "最近\(Self.daysText(days))发布的里，已经帮你找到 **\(n) 个**符合的，整理在下面的跟进卡里，点开就能查看和投递。"
                    : "最近\(Self.daysText(days))还没有符合条件的岗位，有新发布的我第一时间告诉你。"
                store.push(.text(role: .agent, text: [summary, found, check].joined(separator: "\n\n")))
                showTrackingCard(t.id)
                return ["ok": true, "tracking_id": t.id, "found": n, "note": "确认语和跟进卡已显示（已找到最近的岗位）。本轮到此结束：不要再输出任何文字。"]
            }
            if days > 0, let i = store.state.trackings.firstIndex(where: { $0.id == t.id }) {
                store.state.trackings[i].backfillDays = days
                store.state.trackings[i].backfillDueAt = Date()   // 标记「正在找」，JobMonitor 下一次 tick 就开始搜
            }
            let first = days > 0 ? "我先去小红书找最近\(Self.daysText(days))发布的岗位，可能要几分钟，找好了就把跟进卡发给你。" : ""
            store.push(.text(role: .agent, text: [summary, first, check].filter { !$0.isEmpty }.joined(separator: "\n\n")))
            if days == 0 { showTrackingCard(t.id) }
            return ["ok": true, "tracking_id": t.id, "note": "确认语已显示\(days > 0 ? "，跟进卡等找完岗位再放" : "和跟进卡")。本轮到此结束：不要再输出任何文字。"]

        case "search_recent_jobs":
            guard let id = input["tracking_id"]?.string, let t = store.tracking(id) else { throw ToolError(message: "找不到跟进") }
            let days = max(1, input["days"]?.int ?? 7)
            let n = backfillJobs(id, days: days)
            say(n > 0
                ? "最近\(Self.daysText(days))发布的里，又找到 \(n) 个符合的，已经按发布时间整理进跟进里，点开就能看～"
                : "最近\(Self.daysText(days))发布的里，暂时没有新的符合的。之后每天\(TimeUtil.clockList(t.checkTimes)) 继续帮你看～")
            showTrackingCard(id)
            return ["ok": true, "added": n, "note": "确认语和跟进卡已显示。本轮到此结束：不要再输出任何文字。"]

        case "update_job_tracking":
            guard let id = input["tracking_id"]?.string else { throw ToolError(message: "缺少 tracking_id") }
            let t = try updateTracking(id, title: input["title"]?.string, role: input["role"]?.string,
                                       jobTypes: input["job_types"]?.stringArray, cities: input["cities"]?.stringArray,
                                       directions: input["directions"]?.stringArray, companyPref: input["company_pref"]?.string,
                                       extras: input["extras"]?.stringArray, checkTimes: input["check_times"]?.stringArray)
            return ["ok": true, "tracking_id": t.id, "conditions": Self.conditions(t), "check_times": t.checkTimes,
                    "check_times_spoken": TimeUtil.clockList(t.checkTimes)]

        case "delete_job_tracking":
            guard let id = input["tracking_id"]?.string, let t = store.tracking(id) else { throw ToolError(message: "找不到跟进") }
            let ok = await store.requestApproval(title: "删除「\(t.title)」？", message: "删除后不再帮你看新的招聘帖，待投递和已投递的记录也会一起清掉。", confirm: "删除")
            guard ok else {
                say("好～那先留着。")
                endTurnRequested = true
                return ["ok": false, "note": "天天在确认弹窗里取消了删除，跟进保留，已经回复过了。"]
            }
            let d = try deleteTracking(id)
            return ["ok": true, "deleted": d.title]

        case "show_tracking_card":
            guard let id = input["tracking_id"]?.string, store.tracking(id) != nil else { throw ToolError(message: "找不到跟进") }
            showTrackingCard(id)
            return ["ok": true]

        case "set_job_status":
            guard let id = input["post_id"]?.string, store.state.leads[id] != nil,
                  let raw = input["status"]?.string, let st = JobStatus(rawValue: raw) else { throw ToolError(message: "缺少 post_id 或 status 不对") }
            setLeadStatus(id, st)
            let tid = store.state.leads[id]!.trackingId
            return ["ok": true, "post": JobLibrary.post(id).map { "\($0.company) · \($0.title)" } ?? id,
                    "pending": store.leads(of: tid, .pending).count, "applied": store.leads(of: tid, .applied).count]

        case "record_job_feedback":
            guard let id = input["post_id"]?.string, let reason = input["reason"]?.string, !reason.isEmpty else { throw ToolError(message: "缺少 post_id 或 reason") }
            try recordJobFeedback(id, reason: reason)
            say("好嘞！记上啦～")
            return ["ok": true]

        case "memory_write":
            guard let fact = input["fact"]?.string, !fact.isEmpty else { throw ToolError(message: "fact 为空") }
            let m = memoryWrite(kind: input["kind"]?.string == "note" ? .note : .user, fact: fact,
                                source: input["source"]?.string == "inferred" ? .inferred : .userSaid,
                                confidence: input["confidence"]?.string ?? "确定")
            return ["ok": true, "memory_id": m.id]

        case "memory_update":
            guard let id = input["memory_id"]?.string, let fact = input["fact"]?.string else { throw ToolError(message: "缺少 memory_id 或 fact") }
            let m = try memoryUpdate(id, fact: fact, source: input["source"]?.string == "inferred" ? .inferred : .userSaid,
                                     confidence: input["confidence"]?.string ?? "确定")
            return ["ok": true, "memory_id": m.id]

        case "memory_forget":
            guard let id = input["memory_id"]?.string else { throw ToolError(message: "缺少 memory_id") }
            let m = try memoryForget(id)
            return ["ok": true, "forgot": m.fact]

        case "memory_search":
            return memorySearch(input["query"]?.string ?? "")

        default:
            throw ToolError(message: "未知工具 \(name)")
        }
    }
}

extension AgentActions {
    /// 挑选页的亮点：空的、整句照抄标题的、只写了时长的都不显示
    static func cleanPick(_ raw: String, title: String) -> String? {
        let p = tidy(raw)
        func norm(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace && !"·|｜-–—,，、/()（）【】。！!".contains($0) } }
        let n = norm(p)
        if n.isEmpty || norm(title) == n { return nil }   // 用标题里的词提炼亮点可以，整句照抄标题不行
        if p.range(of: #"^约?\s*\d+\s*(分钟|min|分)$"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
        return p
    }
}

extension AgentActions {
    /// create_goal / update_goal 的 plan：[{label, days, video_ids}]；没传返回 nil
    static func parsePlan(_ v: JSONValue?) throws -> [PlanGroup]? {
        guard let arr = v?.array, !arr.isEmpty else { return nil }
        return try arr.map { g in
            guard let label = g["label"]?.string, let days = g["days"]?.intArray, let ids = g["video_ids"]?.stringArray else {
                throw ToolError(message: "plan 的每一组需要 label、days、video_ids")
            }
            return PlanGroup(label: label, days: days.sorted(), videoIds: ids)
        }
    }
}

extension AgentActions {
    /// 模型替天天定了的地方（推断的 / 用了默认值的），另起一行接在确认语后面，方便天天改
    static func assumptionLine(_ raw: String?) -> String {
        let t = tidy((raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        return t.isEmpty ? "" : "\n" + t
    }
}
