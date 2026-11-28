// ──────────────────────────────────────────────────────────────
// State/JobModels.swift
//
// 【层】State（数据与状态）
// 【职责】找工作场景的数据结构：
//         - JobTracking：一条「跟进」（求职条件 + 每天几点检查）
//         - JobPost：一条招聘帖结构化后的岗位（来自 Integrations/XiaohongshuJobs.swift）
//         - JobLead：某个岗位在这条跟进里的状态（待投递 / 已投递 / 不合适）
// 【规则】岗位状态只有 3 种，没有「收藏」；已投递 / 不合适都可以撤销回待投递。
// ──────────────────────────────────────────────────────────────

import Foundation

/// 一条求职跟进：天天的条件 + 每天检查的时间
struct JobTracking: Codable, Identifiable, Equatable {
    var id: String
    var title: String               // 「跟进 AI 产品经理机会」
    var role: String                // 「AI 产品经理」
    var jobTypes: [String]          // 实习 / 校招 / 社招 / 全职 / 兼职……天天怎么说就怎么记，空 = 不限
    var cities: [String]            // 空 = 不限
    var directions: [String]        // AIGC / Agent / 大模型平台……，空 = 不限
    var companyPref: String? = nil  // 公司偏好，天天的原意：「优先大厂」「只看字节、腾讯」「不看外包」；空 = 不限
    /// 其他要求，用天天的原话记：「每周到岗 4 天」「下个月到岗」「两年 React 经验」「全远程」「每周 10–15 小时」「纯投放不考虑」
    var extras: [String]? = nil
    /// 建跟进时「先找最近几天的」：不为空 = 还在找（JobMonitor 调搜索服务，找完清掉）
    var backfillDays: Int? = nil
    var backfillDueAt: Date? = nil
    var checkTimes: [String]        // ["09:00", "21:00"]
    var createdAt: Date
    var lastCheckAt: Date
}

/// 结构化后的招聘帖（字段对齐 xhs-job-monitor 的提取结果）
struct JobPost: Identifiable, Hashable, Codable {
    enum Pool: Hashable {
        /// 跟进开始前就有的帖子：发布于跟进创建前 N 小时（首次批量查找时用）
        case backfill(hoursAgo: Int)
        /// 之后陆续出现的新帖子：每次定时检查「发现」一个
        case fresh
    }
    let id: String          // note_id
    let company: String
    let title: String       // 干净的岗位名
    let city: String
    let type: String        // 实习 / 校招 / 社招
    let grade: String?      // 「26 届」「每周 4 天」这类补充
    let role: String        // 用来和跟进的岗位匹配：产品 / 运营 / 数据
    let directions: [String]
    let duties: [String]        // 岗位职责
    let requirements: [String]  // 任职要求
    let notes: [String]         // 其他注意事项（原帖没有就为空，页面上不显示这一块）
    let email: String?
    let subject: String?        // 邮件标题
    let url: String             // 小红书原帖
    let highlights: [String]    // 匹配点兜底（模型生成失败时用）
    var pool: Pool = .fresh     // 只有示例数据用；搜索服务返回的帖子都是 .fresh
    /// 真实帖子的发布时间（从小红书抓下来的）；示例数据没有，就按「刚发 2 小时」算
    var publishedAt: Date? = nil

    /// 和搜索服务（Server/job_service.py）返回的 JSON 对应；pool 不存
    enum CodingKeys: String, CodingKey {
        case id, company, title, city, type, grade, role, directions, duties, requirements, notes,
             email, subject, url, highlights, publishedAt
    }
}

enum JobStatus: String, Codable { case pending, applied, rejected }

/// 某个岗位在跟进里的状态
struct JobLead: Codable, Identifiable, Equatable {
    var id: String              // = JobPost.id
    var trackingId: String
    var status: JobStatus = .pending
    var publishedAt: Date
    var foundAt: Date
    var statusAt: Date?         // 标记已投递 / 不合适的时间
    var matchPoints: [String] = []
    var rejectReason: String?
}
