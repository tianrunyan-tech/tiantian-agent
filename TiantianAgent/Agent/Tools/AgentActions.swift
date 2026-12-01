// ──────────────────────────────────────────────────────────────
// Agent / Tools / AgentActions.swift
//
// 【层】Tools（工具层）
// 【职责】Agent 能对 App 做的所有「动作」的执行者。模型调用工具、
//        App 的确定性逻辑（提醒、打卡）都通过这里改数据、往对话里放东西。
// 【组成】按职责拆在几个文件里，都是 AgentActions 的 extension：
//        - AgentActions.swift   本文件：类定义 + 对话展示类动作（说话、卡片、选项）
//        - GoalActions.swift    目标的增删改
//        - MemoryStore.swift    记忆的读写检索（Agent/Memory）
//        - ToolRegistry.swift   工具定义 + 「模型调用 → 动作」的分发
// ──────────────────────────────────────────────────────────────

import Foundation

@MainActor
final class AgentActions {
    let store: AppStore
    init(store: AppStore) { self.store = store }

    /// 工具执行时临时决定「这一轮到此为止」（比如天天在弹窗里取消了删除，工具已经回了一句定稿）
    var endTurnRequested = false
    /// 马上推一张到点提醒卡（AgentController.pushReminder），由 AgentController 设置
    var remindNow: ((String) -> Void)?
    /// 上次在 B 站搜视频的时间：收藏里挑不够 3 个时，要先搜过才能只给这几个
    var lastBiliSearch: Date?

    /// 工具执行失败时抛出，message 会作为 tool 结果回传给模型（is_error）
    struct ToolError: Error { let message: String }
}

// MARK: - 对话展示类动作

extension AgentActions {

    func say(_ text: String) {
        // 去掉行尾空格；多个空行合并成一个（保留分段）
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[ \t]+\n"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"\n\s*\n+"#, with: "\n\n", options: .regularExpression)
        guard !t.isEmpty else { return }
        store.push(.text(role: .agent, text: Self.tidy(t)))   // 中文和中文之间不留空格
    }

    /// 连接卡 + 卡片前的定稿文案（产品确定的原话，只替换需求词）
    /// care：天天提到身体情况等限制时，模型写的一句回应，插在引导语中间
    func showConnectCard(need: String, care: String? = nil) {
        let c = care.map { Self.tidy($0) }.flatMap { $0.isEmpty ? nil : $0 }
        say("好呀～想\(need)的话，我先从你 B 站收藏过的视频里帮你挑，都是你自己存过的，会更合你口味。" + (c ?? "") + "\n需要先连一下你的 B 站收藏夹，我只看你的收藏，不会发布或改动任何东西～")
        store.push(.connect(store.state.connected ? .done : .idle))
    }

    func showPlanResults(_ groups: [PlanGroup], title: String) {
        store.push(.planResults(groups: groups, title: title))
    }

    func showResults(_ ids: [String], title: String = "燃脂跟练", goalId: String? = nil) {
        store.push(.results(videoIds: ids, title: title, goalId: goalId))
    }

    @discardableResult
    func ask(_ prompt: String, _ options: [String], purpose: OptionPurpose = .free, goalId: String? = nil) -> String {
        closePendingOptions()
        let m = ChatMessage(kind: .options(prompt: prompt, options: options, picked: nil, closed: false, purpose: purpose, goalId: goalId))
        store.pushMessage(m)
        store.state.pendingOptionId = m.id
        return m.id
    }

    /// 用户直接打字作答后，之前的选项 / 问题卡整体失效
    func closePendingOptions() {
        guard let id = store.state.pendingOptionId else { return }
        store.update(id) { k in
            if case let .options(p, o, picked, _, purpose, g) = k, picked == nil {
                k = .options(prompt: p, options: o, picked: nil, closed: true, purpose: purpose, goalId: g)
            }
            if case var .form(f) = k, !f.submitted {
                f.closed = true
                k = .form(f)
            }
        }
        store.state.pendingOptionId = nil
    }

    /// 问题卡 + 卡片前的定稿开场白（产品确定的原话，只替换视频个数和问题个数）
    func askQuestions(_ questions: [FormCard.Question], videoCount: Int?, intro: String? = nil) {
        closePendingOptions()
        if let intro, !intro.isEmpty {
            // 还没选视频就先问（比如排分天计划前先问每次练多久）：开场白由模型写
            say(Self.tidy(intro))
        } else {
            let what = videoCount.map { $0 == 1 ? "这个视频" : "这 \($0) 个视频" } ?? "这几个视频"
            let how = questions.count == 1 ? "还有个问题" : "还有几个问题"
            say("好～\(what)我记下了，\(how)想跟你确认一下，可以直接选，也可以用语音或文字告诉我～")
        }
        let m = ChatMessage(kind: .form(FormCard(questions: questions)))
        store.pushMessage(m)
        store.state.pendingOptionId = m.id
    }

    func showGoalCard(_ id: String) {
        // 同一张目标卡不连着出现两次（create_goal 已自动显示，模型可能又调一次 show_goal_card）
        if case .goal(id)? = store.lastMessage?.kind { return }
        store.push(.goal(goalId: id))
    }

}
