// ──────────────────────────────────────────────────────────────
// Agent / Memory / MemoryStore.swift
//
// 【层】Memory（记忆层）
// 【职责】长期记忆和日记的读写与检索。
//        - 长期记忆（MemoryItem）：USER.md（天天是谁）/ MEMORY.md（约定与经验）
//          每条带出处（天天说的 / 推断 / 天天改过）、日期、把握程度
//        - 日记（diary）：App 自动记下每天发生的事，保留 60 天
// 【规则】天天亲口说的记忆，模型不能用推断覆盖（memoryUpdate 里代码拦截）。
// 【相关】MemoryUpkeep.swift（后台整理）、ContextBuilder.swift（渲染进上下文）
// ──────────────────────────────────────────────────────────────

import Foundation

// MARK: - 长期记忆

extension AgentActions {

    @discardableResult
    func memoryWrite(kind: MemoryKind, fact: String, source: MemorySource, confidence: String) -> MemoryItem {
        // 同样的话不重复记
        if let dup = store.state.memory.first(where: { $0.fact == fact }) { return dup }
        let n = (store.state.memory.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
        let item = MemoryItem(id: "m\(n)", kind: kind, fact: fact, source: source, confidence: confidence, createdAt: Date())
        store.state.memory.append(item)
        store.log("记住：\(fact)")
        return item
    }

    func memoryUpdate(_ id: String, fact: String, source: MemorySource, confidence: String) throws -> MemoryItem {
        guard let i = store.state.memory.firstIndex(where: { $0.id == id }) else { throw ToolError(message: "找不到记忆 \(id)") }
        let old = store.state.memory[i]
        // 用户写的 / 改过的记忆，不能被模型的推断覆盖
        if old.source != .inferred && source == .inferred {
            throw ToolError(message: "这条是天天亲口说的，不能用推断覆盖。先问问天天。")
        }
        store.state.memory[i].fact = fact
        store.state.memory[i].source = source
        store.state.memory[i].confidence = confidence
        store.state.memory[i].updatedAt = Date()
        store.log("改记忆：\(old.fact) → \(fact)")
        return store.state.memory[i]
    }

    func memoryForget(_ id: String) throws -> MemoryItem {
        guard let m = store.state.memory.first(where: { $0.id == id }) else { throw ToolError(message: "找不到记忆 \(id)") }
        store.state.memory.removeAll { $0.id == id }
        store.log("忘掉：\(m.fact)")
        return m
    }

    func memorySearch(_ query: String) -> [String: Any] {
        let words = query.split(whereSeparator: { $0 == " " || $0 == "，" || $0 == "," }).map(String.init).filter { !$0.isEmpty }
        func hit(_ text: String) -> Bool { words.isEmpty || words.contains { text.localizedCaseInsensitiveContains($0) } }
        let mem = store.state.memory.filter { hit($0.fact) }.map(ContextBuilder.line)
        var diary: [[String: Any]] = []
        for day in store.state.diary.keys.sorted(by: >) {
            let lines = (store.state.diary[day] ?? []).filter { hit($0) || hit(day) }
            if !lines.isEmpty { diary.append(["date": day, "entries": lines]) }
            if diary.count >= 20 { break }
        }
        return ["memory": mem, "diary": diary]
    }

}

// MARK: - 日记

extension AppStore {
    /// 往今天的日记里记一笔。App 在建目标、提醒、打卡、跳过、改记忆等时候自动调用；
    /// 今天的日记会放进每轮上下文，更早的用 memory_search 查。
    func log(_ text: String, at date: Date = Date()) {
        let k = TimeUtil.key(date)
        state.diary[k, default: []].append("\(TimeUtil.hhmm(date)) \(text)")
        // 只保留最近 60 天
        if state.diary.count > 60, let oldest = state.diary.keys.sorted().first { state.diary[oldest] = nil }
    }
}
