// ──────────────────────────────────────────────────────────────
// State/AppStore.swift
//
// 【层】State（数据与状态）
// 【职责】App 唯一的数据源（ObservableObject）。
//         - state：所有持久化数据（对话、目标、打卡、记忆、日记、模型对话历史）
//           改动后自动存到 Documents/state.json
//         - 界面状态：正在输入、当前 Tab、导航路径、toast、确认弹窗
//         - 回合内暂存卡片（holdCards）：模型一轮说完前，卡片先不显示，
//           保证「文字在上、卡片在下」且卡片不会在手指下跳动
// ──────────────────────────────────────────────────────────────

import Combine
import Foundation
import SwiftUI

enum Route: Hashable {
    /// 挑视频页：只列出 Agent 在结果卡里推荐的那几个
    case videos(ids: [String], title: String, goalId: String?)
    /// 分天计划的挑选页：按组列出候选，每组挑 1 个
    case planVideos(groups: [PlanGroup], title: String)
    case goal(String)
    /// 找工作：跟进详情（J4）、岗位详情（J5）
    case tracking(String)
    case jobPost(String)
}

enum Tab { case chat, goals }

/// App 唯一的数据源。所有持久化数据都在 `state` 里，改动后自动存盘。
@MainActor
final class AppStore: ObservableObject {
    @Published var state: AppState
    @Published var typing = false
    @Published var agentBusy = false
    @Published var tab: Tab = .chat
    @Published var path: [Route] = []
    @Published var toast: String?
    @Published var approval: Approval?
    /// 输入框上方引用的计划（J6：从跟进详情 / 健身目标详情点「修改计划」回到对话，输入框上方引用这条计划）
    @Published var quote: PlanQuote?
    /// 天天在岗位卡上点了「不合适」、App 问了原因，还没回答：这段时间不推新岗位，免得插在问题和回答中间。
    /// 天天发了任何消息就清掉；最多等 JobMonitorTiming.reasonWait。
    var awaitingRejectReasonSince: Date?

    struct PlanQuote: Equatable {
        enum Kind: Equatable { case tracking, goal }
        let kind: Kind
        let id: String
        let title: String
    }

    /// 敏感操作的确认弹窗（仿 Muse：审批发生在 App 里，不在模型手里）
    struct Approval: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let confirm: String
        let resolve: (Bool) -> Void
    }

    func requestApproval(title: String, message: String, confirm: String) async -> Bool {
        await withCheckedContinuation { c in
            approval = Approval(title: title, message: message, confirm: confirm) { ok in c.resume(returning: ok) }
        }
    }

    private var bag = Set<AnyCancellable>()
    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("state.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.fileURL), var s = try? JSONDecoder().decode(AppState.self, from: data) {
            // 中断的「连接中」复原
            s.messages = s.messages.map { m in
                if case let .connect(c) = m.kind, [.qr, .scanned, .connecting].contains(c) { return ChatMessage(id: m.id, kind: .connect(.idle)) }
                return m
            }
            state = s
            JobLibrary.remote = s.remotePosts
            Library.real = s.favVideos
            Library.realTotal = s.favTotal
            Library.found = s.foundVideos
        } else {
            state = AppState()
        }
        $state
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { s in
                if let data = try? JSONEncoder().encode(s) { try? data.write(to: Self.fileURL, options: .atomic) }
            }
            .store(in: &bag)
    }

    // MARK: 消息

    func push(_ kinds: MessageKind...) { pushAll(kinds) }

    func pushAll(_ kinds: [MessageKind]) {
        for k in kinds { pushMessage(ChatMessage(kind: k)) }
    }

    @discardableResult
    func pushMessage(_ m: ChatMessage) -> String {
        if holdCards && Self.isCard(m.kind) {
            heldCards.append(m)
        } else {
            withAnimation(.easeOut(duration: 0.2)) { state.messages.append(m) }
        }
        return m.id
    }

    // MARK: 回合内暂存卡片
    // 有的模型（OpenAI）调工具时不说话、工具跑完才说。如果卡片先出、文字后插到卡片上方，
    // 卡片会在用户手指下跳动（实测点错过选项）。所以回合进行中卡片先暂存，回合结束一起放出：
    // 文字照常实时显示，卡片总在文字下面，且出现后不再移动。

    var holdCards = false
    private var heldCards: [ChatMessage] = []

    static func isCard(_ k: MessageKind) -> Bool {
        switch k {
        case .connect, .results, .options, .goal, .form, .tracking, .jobPush: return true
        default: return false
        }
    }

    /// 最近一条消息（含暂存的卡片）
    var lastMessage: ChatMessage? { heldCards.last ?? state.messages.last }

    func flushHeldCards() {
        holdCards = false
        guard !heldCards.isEmpty else { return }
        let cards = heldCards
        heldCards = []
        withAnimation(.easeOut(duration: 0.2)) { state.messages.append(contentsOf: cards) }
    }

    func insert(_ kind: MessageKind, at index: Int) {
        withAnimation(.easeOut(duration: 0.2)) {
            state.messages.insert(ChatMessage(kind: kind), at: min(max(0, index), state.messages.count))
        }
    }

    func update(_ id: String, _ f: (inout MessageKind) -> Void) {
        if let j = heldCards.firstIndex(where: { $0.id == id }) { f(&heldCards[j].kind); return }
        guard let i = state.messages.firstIndex(where: { $0.id == id }) else { return }
        f(&state.messages[i].kind)
    }

    func message(_ id: String) -> ChatMessage? { state.messages.first { $0.id == id } ?? heldCards.first { $0.id == id } }

    // MARK: 目标

    func goal(_ id: String) -> Goal? { state.goals.first { $0.id == id } }
    func tracking(_ id: String) -> JobTracking? { state.trackings.first { $0.id == id } }
    func leads(of trackingId: String, _ status: JobStatus) -> [JobLead] {
        state.leads.values.filter { $0.trackingId == trackingId && $0.status == status }
    }

    /// 把一次「App 直接处理、没经过模型」的交互补进模型的对话历史，
    /// 这样天天接下来说的话（比如不合适的原因），模型知道在回什么。
    func recordAppTurn(event: String, reply: String) {
        state.apiHistory.append(.object(["role": .string("user"), "content": .string("【App 事件】" + event)]))
        state.apiHistory.append(.object(["role": .string("assistant"), "content": .string(reply)]))
    }

    var fitnessGoal: Goal? { state.goals.first { $0.kind == .fitness } }

    func records(_ goalId: String) -> [String: DayRecord] { state.records[goalId] ?? [:] }

    func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.toast == text { self?.toast = nil }
        }
    }
}
