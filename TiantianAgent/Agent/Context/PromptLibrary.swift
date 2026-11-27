// ──────────────────────────────────────────────────────────────
// Agent/Context/PromptLibrary.swift
//
// 【层】Context（上下文工程）
// 【职责】从 App 包里读取 Prompts/ 下的提示词（.md）和工具定义（tools.json）。
//         改提示词只改 .md 文件，重新运行即生效，不用碰 Swift 代码。
// 【文件】Prompts/Core/        SOUL.md、AGENTS.md、SCENARIOS.md
//         Prompts/Scenarios/   <场景>.chat.md、<场景>.reminder.md
//         Prompts/Background/  REMINDER.md、MEMORY_UPKEEP.md
//         Prompts/Tools/       tools.json
//         （打包进 App 时文件夹会被拍平，所以文件名必须全局唯一）
// ──────────────────────────────────────────────────────────────

import Foundation

enum PromptLibrary {
    static func text(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil),
              let s = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("缺少提示词文件 \(name)")
            return ""
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let soul = text("SOUL.md")
    static let agents = text("AGENTS.md")
    static let scenarios = text("SCENARIOS.md")
    static let reminder = text("REMINDER.md")
    static let memoryUpkeep = text("MEMORY_UPKEEP.md")
    static let tools: JSONValue = .parse(text("tools.json"))
}
