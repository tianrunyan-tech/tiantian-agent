// ──────────────────────────────────────────────────────────────
// Agent / Runtime / AgentBrain.swift
//
// 【层】Runtime（运行时）
// 【职责】Agent 循环（agent loop）。每个事件触发一轮：
//        1. 把「实时上下文 + 用户消息 / App 事件」追加进对话历史
//        2. 带上 system prompt 和工具清单请求模型
//        3. 模型说的话 → 显示成气泡；模型调的工具 → 交给 AgentActions 执行，结果回传
//        4. 重复 2–3，直到模型不再调工具（最多 8 步）；
//            调用了「终结类工具」（ToolDefs.endsTurn）时，执行完立刻结束本轮
// 【输入】system prompt：ContextBuilder.systemPrompt（稳定，命中缓存）
//        每轮上下文：ContextBuilder.context(store)（时间、目标、记忆、日记）
// ──────────────────────────────────────────────────────────────

import Foundation

/// Agent 的「大脑」：一轮对话 = 发消息 → 执行工具 → 回传结果 → 直到模型说完。
@MainActor
final class AgentBrain {
    let store: AppStore
    let actions: AgentActions
    private let maxSteps = 8

    init(store: AppStore, actions: AgentActions) {
        self.store = store
        self.actions = actions
    }

    func onUserText(_ text: String) async {
        actions.closePendingOptions()
        await run(text)
    }

    func onOptionPicked(messageId: String, index: Int, label: String) async { await run(label) }

    func onConnected() async {
        await run("【App 事件】用户扫码连接了 B 站收藏夹，已经读好收藏。")
    }

    func onVideosPicked(_ ids: [String], goalId: String?) async {
        // 带上时长：选了多个时要问「每次都练完（共约多少分钟）还是轮换」
        let list = ids.compactMap(Library.video).map { "\($0.id)「\($0.title)」（\($0.minutes) 分钟）" }.joined(separator: "；")
        if let goalId, let g = store.goal(goalId) {
            await run("【App 事件】用户在挑选页给目标「\(g.title)」(goal_id=\(goalId)) 重新选了 \(ids.count) 个视频，App 已经替换好：\(list)。简单确认一下并显示目标卡。")
        } else {
            await run("【App 事件】用户在挑选页选了 \(ids.count) 个视频，点了「加入训练计划」：\(list)。")
        }
    }

    func onPlanPicked(_ groups: [PlanGroup]) async {
        let list = groups.map { g in
            "\(g.label)（days=\(g.days)）：" + g.videoIds.compactMap(Library.video).map { "\($0.id)「\($0.title)」" }.joined(separator: "、")
        }.joined(separator: "；")
        await run("【App 事件】用户在挑选页每组各选了 1 个，点了「加入训练计划」：\(list)。用这些直接 create_goal（传 plan）。")
    }

    func onModifyRequested(goalId: String) async {
        let title = store.goal(goalId)?.title ?? ""
        await run("【App 事件】用户在「\(title)」(goal_id=\(goalId)) 的详情页点了「修改计划」。问问 TA 想怎么改。")
    }

    private func run(_ userText: String) async {
        let client = LLMClient()
        // 实时状态放在用户消息里，历史只追加不改
        store.state.apiHistory.append(.object([
            "role": .string("user"),
            "content": .string(ContextBuilder.context(store) + "\n\n" + userText),
        ]))

        store.agentBusy = true
        defer { store.agentBusy = false; store.typing = false }

        let system: JSONValue = .object([
            "role": .string("system"),
            "content": .string(ContextBuilder.systemPrompt),
        ])
        // 模型调工具时常常先不说话、工具跑完才说。卡片先暂存，回合结束再放出（见 AppStore.holdCards）
        store.holdCards = true
        defer { store.flushHeldCards() }

        var emptyRetries = 0
        for _ in 0..<maxSteps {
            store.typing = true
            let resp: JSONValue
            do {
                resp = try await client.chat(messages: [system] + store.state.apiHistory, tools: ToolDefs.json, effort: "medium")
            } catch {
                store.typing = false
                store.push(.error("连不上模型：\(error.localizedDescription)"))
                return
            }
            store.typing = false

            guard let msg = resp["choices"]?.array?.first?["message"] else {
                store.push(.error("模型返回格式不对"))
                return
            }
            // 模型偶尔会返回空内容（不说话也不调工具，比如推理把 token 用完了）。
            // 以前这里会直接结束这一轮，界面一直停在「稍等哦」。现在不存进历史，原样重试；连着两次都空就明确告诉用户。
            let emptyText = (msg["content"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if emptyText, msg["tool_calls"]?.array?.isEmpty != false, (msg["refusal"]?.string ?? "").isEmpty {
                emptyRetries += 1
                if emptyRetries <= 2 { continue }
                store.push(.error("这一步卡住了，再跟我说一次试试？"))
                return
            }
            // 原样存回历史（tool_calls 必须保留，后面的 tool 消息要对应上）
            var assistant: [String: JSONValue] = ["role": .string("assistant"), "content": msg["content"] ?? .null]
            if let calls = msg["tool_calls"], calls.array?.isEmpty == false { assistant["tool_calls"] = calls }
            store.state.apiHistory.append(.object(assistant))

            let calls = msg["tool_calls"]?.array ?? []
            // 终结类工具（自带定稿文案的卡片）：卡片前的那句话由工具自己说，模型这一步的文字丢弃，避免重复
            let endsTurn = calls.contains { ToolDefs.endsTurn.contains($0["function"]?["name"]?.string ?? "") }

            let text = (msg["content"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, !endsTurn { actions.say(text) }
            if let refusal = msg["refusal"]?.string, !refusal.isEmpty { actions.say("这个我没法帮你处理，换个说法试试？") }

            if calls.isEmpty { return }

            actions.endTurnRequested = false
            var endedByCard = false
            for call in calls {
                let name = call["function"]?["name"]?.string ?? ""
                let argsText = call["function"]?["arguments"]?.string ?? "{}"
                let input = (try? JSONDecoder().decode(JSONValue.self, from: Data(argsText.utf8))) ?? .object([:])
                let (out, isError) = await actions.execute(name: name, input: input)
                store.state.apiHistory.append(.object([
                    "role": .string("tool"),
                    "tool_call_id": call["id"] ?? .null,
                    "content": .string(isError ? "错误：\(out)" : out),
                ]))
                if ToolDefs.endsTurn.contains(name), !isError { endedByCard = true }
            }
            // 放出了终结类卡片，或工具临时要求结束 → 本轮结束，不再请求模型（否则模型常会在后面再补一句话）
            // 终结类工具报错了（比如挑的视频不够、要先搜）就不结束，让模型按报错继续
            if endedByCard || actions.endTurnRequested { return }
        }
    }
}

