// ──────────────────────────────────────────────────────────────
// App/DebugScript.swift
//
// 【层】App（只在 Debug 构建里存在）
// 【职责】跑对话测试用例：App 启动时如果 Documents 下有 test_script.json（一组用户消息），
//         就按顺序替天天发出去，每发一条都等 Agent 说完再发下一条；跑完把文件删掉。
//         模拟器没法直接输入中文，用这个在真实 App 流程里测中文用例。
// 【格式】test_script.json：["第一条消息", "第二条消息"]
// ──────────────────────────────────────────────────────────────

#if DEBUG
import Foundation

@MainActor
enum DebugScript {
    static func runIfPresent(store: AppStore, agent: AgentController) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("test_script.json")
        guard let data = try? Data(contentsOf: url),
              let messages = try? JSONDecoder().decode([String].self, from: data) else { return }
        try? FileManager.default.removeItem(at: url)
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            for m in messages {
                agent.send(m)
                // 等这一轮开始、再等它结束
                try? await Task.sleep(nanoseconds: 500_000_000)
                while store.agentBusy { try? await Task.sleep(nanoseconds: 300_000_000) }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
}
#endif
