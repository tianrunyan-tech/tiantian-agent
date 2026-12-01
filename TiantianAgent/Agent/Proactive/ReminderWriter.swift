// ──────────────────────────────────────────────────────────────
// Agent/Proactive/ReminderWriter.swift
//
// 【层】Proactive（主动行为）
// 【职责】写到点提醒的文案。
//         system prompt = REMINDER.md（通用规则）+ <场景>.reminder.md（该场景的写法）
//         user 输入   = 今天的真实数据（Facts：视频、时长、Day N、连续天数、里程碑、感受、记忆）
// 【兜底】请求失败或 25 秒没回来 → fallback()，同样结构的模板，数字全部来自数据，
//         保证提醒一定准时出现。
// ──────────────────────────────────────────────────────────────

import Foundation

@MainActor
enum ReminderWriter {

    // MARK: 提醒的 system prompt = REMINDER.md（通用规则）+ <场景>.reminder.md



    static func system(for scenario: Scenario) -> String {
        PromptLibrary.reminder + "\n\n# \(scenario.name)场景的提醒写法\n\n" + scenario.reminderGuide
    }

    // MARK: 今天的数据

    struct Facts {
        var scenario: Scenario
        var period: String          // 今早 / 中午 / 下午 / 今晚（按练习时间算）
        var practiceTime: String    // 练习时间 HH:MM
        var minutesUntil: Int       // 离练习时间还有几分钟（≤0 表示已经到点或过了）
        var videos: [Video]
        var totalMinutes: Int
        var dayNumber: Int          // 今天练完是第几次（累计）
        var streakBefore: Int       // 截至昨天的连续天数
        var streakIfDone: Int       // 今天练完后的连续天数
        var milestone: String?
        var brokeStreak: Bool
        var skippedYesterday: Bool
        var postponed: Bool
        var recentFeelings: [String]
        var recentDiscomfort: [String]   // 最近 3 天天天说过的不舒服（来自 record_feeling 的 note）
        var memory: [String]
        var goalTitle: String
        /// 天天在对话里说「现在提醒我」：马上发，不说「还有 N 分钟」
        var requestedNow = false
        var activity: String   // 练什么，从目标名里去掉「每天」「工作日晚上」这类时间词，比如「燃脂训练」「跑后拉伸」
    }

    /// 「工作日晚上跑后拉伸」→「跑后拉伸」；去完是空的就叫「训练」
    static func activity(_ title: String) -> String {
        let p = #"^(每天|每日|工作日|周末|每周[一二三四五六日天、]*|周[一二三四五六日天、]+|[一二三四五六日]{2,})?(早上|上午|中午|下午|晚上|睡前|晨间)?"#
        let a = title.replacingOccurrences(of: p, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return a.isEmpty ? "训练" : a
    }

    static func facts(goal g: Goal, videoIds: [String], store: AppStore, postponed: Bool, requestedNow: Bool = false, now: Date = Date()) -> Facts {
        let rec = store.records(g.id)
        let today = TimeUtil.key(now)
        let yesterday = TimeUtil.addDays(now, -1)
        // 截至昨天的连续天数 = 以「昨天」为终点算
        let endOfYesterday = TimeUtil.cal.startOfDay(for: now).addingTimeInterval(-60)
        var streakBefore = TimeUtil.streak(g, rec, now: endOfYesterday)
        if let r = rec[today], !r.done.isEmpty { streakBefore = TimeUtil.streak(g, rec, now: now) - 1 } // 今天已经练过（推迟后）
        let streakIfDone = streakBefore + 1
        let totalBefore = rec.filter { $0.key != today && !$0.value.done.isEmpty }.count
        let milestones = TimeUtil.milestones
        let ph = TimeUtil.split(g.time).h
        let period = ph < 11 ? "今早" : ph < 13 ? "中午" : ph < 18 ? "下午" : "今晚"
        let (pH, pM) = TimeUtil.split(g.time)
        let nowMin = TimeUtil.cal.component(.hour, from: now) * 60 + TimeUtil.cal.component(.minute, from: now)
        let minutesUntil = postponed || requestedNow ? 0 : pH * 60 + pM - nowMin
        let vids = videoIds.compactMap(Library.video)
        let feelings = rec.keys.sorted(by: >).compactMap { rec[$0]?.feeling }.prefix(3)
        // 只看最近 3 天亲口说过的不舒服；长期记忆里的「膝盖不太好」不算「最近不舒服」
        let recentKeys = (1...3).map { TimeUtil.key(TimeUtil.addDays(now, -$0)) } + [today]
        let discomfort = recentKeys.compactMap { rec[$0]?.feelingNote }.filter { !$0.isEmpty }
        // 昨天本该练、却没练也没主动跳过 → 断了
        let ydRec = rec[TimeUtil.key(yesterday)]
        let hadHistory = totalBefore > 0
        let broke = hadHistory && streakBefore == 0
        return Facts(
            scenario: g.scenario ?? .fitness, period: period, practiceTime: g.time, minutesUntil: minutesUntil, videos: vids, totalMinutes: vids.map(\.minutes).reduce(0, +),
            dayNumber: totalBefore + 1, streakBefore: streakBefore, streakIfDone: streakIfDone,
            milestone: milestones[streakIfDone], brokeStreak: broke,
            skippedYesterday: ydRec?.skipped == true, postponed: postponed,
            recentFeelings: Array(feelings), recentDiscomfort: discomfort, memory: store.state.memory.map(\.fact), goalTitle: g.title,
            requestedNow: requestedNow,
            // 分天计划按今天这组说（「燃脂」「练腰腹」），不说整个计划名
            activity: g.planGroup(on: TimeUtil.weekday(now))?.label ?? activity(g.title))
    }

    static func factsText(_ f: Facts) -> String {
        return """
        目标：\(f.goalTitle)
        训练内容：\(f.activity)
        时段：\(f.period)
        练习时间：\(f.practiceTime)；minutes_until：\(f.minutesUntil)
        今天的视频：\(f.videos.count) 个，共 \(f.totalMinutes) 分钟（标题和封面在卡片上，不用复述）
        day_number：\(f.dayNumber)
        show_howto：\(f.dayNumber <= 2)
        show_feeling_options：\(f.dayNumber <= 3)
        截至昨天连续：\(f.streakBefore) 天；今天练完连续：\(f.streakIfDone) 天
        milestone：\(f.milestone ?? "无")
        broke_streak：\(f.brokeStreak)
        skipped_yesterday：\(f.skippedYesterday)
        postponed：\(f.postponed)
        requested_now：\(f.requestedNow)
        最近的训练感受：\(f.recentFeelings.isEmpty ? "暂无" : f.recentFeelings.joined(separator: "、"))
        最近 3 天说过的不舒服：\(f.recentDiscomfort.isEmpty ? "无" : f.recentDiscomfort.joined(separator: "；"))
        关于天天的记忆：\(f.memory.isEmpty ? "暂无" : f.memory.joined(separator: "；"))
        """
    }

    // MARK: 生成

    /// 模型生成，25 秒内没回来就用模板（提醒本来就提前 5 分钟发，多等几秒不影响）
    static func write(_ f: Facts) async -> String {
        let task = Task { try await LLMText.complete(system: system(for: f.scenario), user: factsText(f)) }
        let timeout = Task { try await Task.sleep(nanoseconds: 25_000_000_000); task.cancel() }
        defer { timeout.cancel() }
        guard let text = try? await task.value else { return fallback(f) }
        // 空行合并成单个换行（和设计样板一致，气泡更紧凑）
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
            .replacingOccurrences(of: #"\n\s*\n+"#, with: "\n", options: .regularExpression)
        return t.isEmpty ? fallback(f) : t
    }

    /// 兜底模板（网络失败或超时时用）：同样的结构，数字全部来自数据
    static func fallback(_ f: Facts) -> String {
        let single = f.videos.count == 1
        let open = f.requestedNow
            ? "好～今天练\(f.activity)，一共 \(f.totalMinutes) 分钟。"
            : f.postponed
            ? "半小时到了，现在开始刚好，今天 \(f.totalMinutes) 分钟。"
            : f.minutesUntil > 0
                ? "还有 \(f.minutesUntil) 分钟就到\(f.period)的 \(f.totalMinutes) 分钟\(f.activity)啦！"
                : "到时间啦，\(f.period)的 \(f.totalMinutes) 分钟\(f.activity)开始！"
        let ready = single ? "视频帮你准备好啦，" : "\(f.videos.count) 个视频已经帮你准备好了，"
        let tip: String
        if single {
            tip = "跟着做就行，中间累了可以放慢，但尽量别停。"
        } else {
            tip = "按顺序来，练到哪算哪，只完成一部分也算今天练过。"
        }
        var extra = ""
        if let m = f.milestone { extra = "今天练完就是\(m)了，真不容易。\n" }
        else if f.brokeStreak { extra = "欢迎回来，今天接上就好。\n" }
        // 前两次训练才教怎么打卡，之后天天已经会用了
        let howto = f.dayNumber <= 2 ? (single ? "练完在视频下面点一下打卡就好，" : "每完成 1 个就在下面点一下打卡，") : ""
        // 前三次才列出感受选项，之后天天已经习惯了
        let options = f.dayNumber <= 3 ? "（太轻松 / 刚刚好 / 太累）" : ""
        let close = "\(howto)\(howto.isEmpty ? "练完" : "也可以")告诉我感觉怎么样\(options)，我帮你记进跟踪表，今天就是 Day \(f.dayNumber)。"
        return open + "\n" + ready + tip + "\n" + extra + close
    }
}
