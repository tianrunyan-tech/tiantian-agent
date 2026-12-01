// ──────────────────────────────────────────────────────────────
// Agent / Runtime / AgentController.swift
//
// 【层】Runtime（运行时）
// 【职责】界面调用 Agent 的唯一入口（事件路由）：
//        - 用户发消息、点选项、点连接、挑完视频、点「修改计划」→ 转成事件交给 AgentBrain
//        - 不需要模型判断的确定性操作在这里直接处理（比如连接 B 站收藏夹、提交视频）
//        到点提醒、打卡、推迟、跳过在 Agent/Proactive/ReminderEngine.swift（同一个类的 extension）
// ──────────────────────────────────────────────────────────────

import Foundation
import SwiftUI

@MainActor
final class AgentController: ObservableObject {
    let store: AppStore
    let actions: AgentActions
    /// 连接卡上正在显示的 B 站登录二维码内容（只在内存里，不存盘）
    @Published var connectQR: String?
    private(set) lazy var brain = AgentBrain(store: store, actions: actions)

    init(store: AppStore) {
        self.store = store
        self.actions = AgentActions(store: store)
        actions.remindNow = { [weak self] id in self?.pushReminder(id, requestedNow: true) }
    }

    // MARK: 对话

    func send(_ raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !store.agentBusy else { return }
        store.push(.text(role: .user, text: t))
        store.awaitingRejectReasonSince = nil   // 天天开口了，不用再等「不合适」的原因
        // 输入框上方引用了计划：对话里只显示天天的原话，交给 Agent 时带上引用的是哪条跟进
        if let q = store.quote {
            store.quote = nil
            let ref = q.kind == .goal ? "健身目标「\(q.title)」(goal_id=\(q.id))" : "跟进「\(q.title)」(tracking_id=\(q.id))"
            Task { await brain.onUserText("【引用】天天引用了\(ref) 来修改计划，TA 说：\(t)") }
        } else {
            Task { await brain.onUserText(t) }
        }
    }

    func pickOption(_ id: String, _ index: Int) {
        guard !store.agentBusy, let m = store.message(id),
              case let .options(p, opts, picked, closed, purpose, g) = m.kind, picked == nil, !closed else { return }
        store.update(id) { $0 = .options(prompt: p, options: opts, picked: index, closed: false, purpose: purpose, goalId: g) }
        store.state.pendingOptionId = nil
        store.push(.text(role: .user, text: opts[index]))
        Task { await brain.onOptionPicked(messageId: id, index: index, label: opts[index]) }
    }

    /// 问题卡里点了某个选项。可以改选；每个问题都选完后，答案合成一条用户消息发给 Agent
    func pickFormOption(_ id: String, question q: Int, option i: Int) {
        guard !store.agentBusy, let m = store.message(id), case var .form(f) = m.kind,
              !f.submitted, !f.closed, f.questions.indices.contains(q) else { return }
        f.questions[q].picked = i
        store.update(id) { $0 = .form(f) }
        guard f.allAnswered else { return }
        // 稍等一下再发，让天天看到最后一个选中的状态
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let cur = store.message(id), case var .form(g) = cur.kind, g.allAnswered, !g.submitted else { return }
            g.submitted = true
            store.update(id) { $0 = .form(g) }
            store.state.pendingOptionId = nil
            let answer = g.questions.compactMap { q in q.picked.map { q.options[$0] } }.joined(separator: "，")
            store.push(.text(role: .user, text: answer))
            await brain.onOptionPicked(messageId: id, index: 0, label: answer)
        }
    }

    /// 连接 B 站收藏夹：显示二维码 → 天天用 B 站 App 扫码确认 → 读收藏 → 交给 Agent 挑视频
    func connect(_ id: String) {
        Task {
            do {
                // 之前扫码登录过、B 站登录还有效：直接读收藏，不用再扫
                var confirmed = await Bilibili.isLoggedIn()
                // 二维码 3 分钟过期，过期了自动换一张新的（最多换 3 次，约 10 分钟）；每 1.5 秒问一次扫没扫
                for _ in 0..<4 where !confirmed {
                    let qr = try await Bilibili.qrGenerate()
                    connectQR = qr.url
                    store.update(id) { $0 = .connect(.qr) }
                    poll: while true {
                        try await Task.sleep(nanoseconds: 1_500_000_000)
                        switch try await Bilibili.qrPoll(qr.key) {
                        case .waiting: continue
                        case .scanned: store.update(id) { $0 = .connect(.scanned) }
                        case .confirmed: confirmed = true; break poll
                        case .expired: break poll
                        }
                    }
                }
                connectQR = nil
                guard confirmed else {   // 一直没扫：卡片回到「一键连接」，不额外提示
                    store.update(id) { $0 = .connect(.idle) }
                    return
                }
                store.update(id) { $0 = .connect(.connecting) }
                let fav = try await Bilibili.fetchFavorites()
                Library.real = fav.videos
                Library.realTotal = fav.total
                store.state.favVideos = fav.videos
                store.state.favTotal = fav.total
                store.update(id) { $0 = .connect(.done) }
                store.state.connected = true
                store.log("连接了 B 站收藏夹（\(fav.total) 条收藏，读到 \(fav.videos.count) 个视频）")
                store.push(.status("已连接 B 站收藏夹"))
                // 让模型挑视频要几秒，先由 App 说一句填补等待（固定文案；模型那边会被告知不要重复）
                actions.say("连上啦～我去翻翻你的 \(Library.favoritesTotal) 条收藏，稍等哦！")
                await brain.onConnected()
            } catch {
                connectQR = nil
                store.update(id) { $0 = .connect(.idle) }
                store.push(.error("连不上 B 站：\(error.localizedDescription)"))
            }
        }
    }

    func submitVideos(_ ids: [String], goalId: String?) {
        guard !ids.isEmpty else { return }
        store.path = []
        store.tab = .chat
        if let goalId {
            _ = try? actions.updateGoal(goalId, videoIds: ids)
            store.push(.status("训练视频已更新为 \(ids.count) 个"))
        } else {
            // 这时目标还没建（要先问完频率和时间），不说「已加入计划」，免得天天以为已经加好了
            store.push(.status("选好了 \(ids.count) 个视频"))
        }
        Task { await brain.onVideosPicked(ids, goalId: goalId) }
    }

    /// 分天计划的挑选页：每组选好了 1 个
    func submitPlan(_ groups: [PlanGroup]) {
        guard !groups.isEmpty, groups.allSatisfy({ $0.videoIds.allSatisfy { !$0.isEmpty } }) else { return }
        store.path = []
        store.tab = .chat
        store.push(.status("选好了：" + groups.map { "\($0.label) 1 个" }.joined(separator: "、")))
        Task { await brain.onPlanPicked(groups) }
    }

    /// 健身目标详情页的「修改计划」：和跟进一样，回到对话，输入框上方引用这个目标，等天天自己说想怎么改（不自动发消息）
    func requestModify(_ goalId: String) {
        guard let g = store.goal(goalId) else { return }
        store.quote = .init(kind: .goal, id: goalId, title: g.title)
        store.path = []
        store.tab = .chat
    }

    /// 跟进详情页的「修改计划」（J6）：回到对话，输入框上方引用这条跟进，等天天自己说想怎么改。
    /// 不自动发消息；天天发出的下一条消息会带上这条引用交给 Agent。
    func requestModify(tracking id: String) {
        guard let t = store.tracking(id) else { return }
        store.quote = .init(kind: .tracking, id: id, title: t.title)
        store.path = []
        store.tab = .chat
    }
}
