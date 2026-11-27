// ──────────────────────────────────────────────────────────────
// Agent/Memory/MemoryUpkeep.swift
//
// 【层】Memory（记忆层）
// 【职责】后台记忆整理（参考 Muse 的 memory upkeep）：在对话之外运行，Agent 自己不能触发。
//         每天第一次打开 App 时跑一次：合并重复、删掉过时的推断、
//         根据日记把「可能」升级为「确定」。
// 【规则】只动出处为「推断」的记忆；天天亲口说的 / 改过的永远不删不改（prompt 要求 + 代码兜底）。
// 【提示词】Prompts/Background/MEMORY_UPKEEP.md
// ──────────────────────────────────────────────────────────────

import Foundation

@MainActor
enum MemoryUpkeep {


    static func runIfDue(store: AppStore) {
        let today = TimeUtil.key()
        guard store.state.lastUpkeep != today,
              store.state.memory.contains(where: { $0.source == .inferred }) else { return }
        store.state.lastUpkeep = today
        Task { await run(store: store) }
    }

    @discardableResult
    static func run(store: AppStore) async -> String {
        let s = store.state
        let days = (0..<7).map { TimeUtil.key(TimeUtil.addDays(Date(), -$0)) }
        let diary = days.reversed().map { d in "### \(d)\n" + (s.diary[d] ?? []).joined(separator: "\n") }.joined(separator: "\n")
        let input = "## 记忆\n" + s.memory.map(ContextBuilder.line).joined(separator: "\n") + "\n\n## 最近 7 天日记\n" + diary
        do {
            let text = try await LLMText.complete(system: PromptLibrary.memoryUpkeep, user: input)
            guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
                  let json = try? JSONDecoder().decode(JSONValue.self, from: Data(text[start...end].utf8)) else { return "整理结果解析失败" }
            return apply(json["ops"]?.array ?? [], store: store)
        } catch {
            return "整理失败：\(error.localizedDescription)"
        }
    }

    /// 应用整理结果，代码层面再兜一次底：只动「推断」的记忆
    private static func apply(_ ops: [JSONValue], store: AppStore) -> String {
        func inferred(_ id: String) -> Int? {
            store.state.memory.firstIndex { $0.id == id && $0.source == .inferred }
        }
        var changed = 0
        for op in ops {
            switch op["op"]?.string {
            case "drop":
                if let id = op["id"]?.string, let i = inferred(id) {
                    store.log("整理记忆：删掉「\(store.state.memory[i].fact)」")
                    store.state.memory.remove(at: i); changed += 1
                }
            case "update":
                if let id = op["id"]?.string, let i = inferred(id), let fact = op["fact"]?.string {
                    store.state.memory[i].fact = fact
                    store.state.memory[i].confidence = op["confidence"]?.string ?? store.state.memory[i].confidence
                    store.state.memory[i].updatedAt = Date(); changed += 1
                }
            case "merge":
                let ids = op["ids"]?.stringArray ?? []
                guard ids.count >= 2, ids.allSatisfy({ inferred($0) != nil }), let fact = op["fact"]?.string,
                      let first = inferred(ids[0]) else { continue }
                store.state.memory[first].fact = fact
                store.state.memory[first].updatedAt = Date()
                store.state.memory.removeAll { ids.dropFirst().contains($0.id) }
                store.log("整理记忆：合并为「\(fact)」"); changed += 1
            default: break
            }
        }
        return changed == 0 ? "记忆不需要整理" : "整理了 \(changed) 处记忆"
    }
}
