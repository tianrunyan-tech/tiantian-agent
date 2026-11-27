// ──────────────────────────────────────────────────────────────
// Agent/Scenarios/Scenario.swift
//
// 【层】Scenarios（场景）
// 【职责】场景注册表。个人助理是通用 Agent，通用规则写在 Prompts/Core/；
//         每个具体场景（健身、找工作、租房……）有自己的手册，只在识别到该场景时使用：
//         - Prompts/Scenarios/<场景>.chat.md      对话流程、工具用法、场景规则
//         - Prompts/Scenarios/<场景>.reminder.md  到点提醒的写法
// 【加场景】1) 这里加一个 case（rawValue = 文件名前缀）并写好 name / trigger
//          2) 写两个 .md  3) 接上该场景需要的工具（tools.json + ToolRegistry）和数据
// ──────────────────────────────────────────────────────────────

import Foundation

enum Scenario: String, CaseIterable {
    case fitness
    case jobSearch
    // 下一阶段：case housing ……

    var name: String {
        switch self {
        case .fitness: return "健身"
        case .jobSearch: return "找工作"
        }
    }

    /// 什么样的需求算这个场景（写给模型看，用来判断该用哪份手册）
    var trigger: String {
        switch self {
        case .fitness: return "健身、减脂、塑形、跟练视频、训练计划、打卡、运动后的感受"
        case .jobSearch: return "找工作、找实习、校招、社招、招聘帖、投简历、岗位推荐、不合适的岗位"
        }
    }

    /// 对话手册：Prompts/<场景>.chat.md
    var chatPlaybook: String { PromptLibrary.text("\(rawValue).chat.md") }

    /// 提醒手册：Prompts/<场景>.reminder.md
    /// （健身 = 到点提醒怎么写；找工作 = 推送新岗位时匹配点怎么写）
    var reminderGuide: String { PromptLibrary.text("\(rawValue).reminder.md") }
}

extension Goal {
    /// 目标属于哪个场景（目前只有健身）
    var scenario: Scenario? {
        switch kind {
        case .fitness: return .fitness
        case .placeholder: return nil
        }
    }
}
