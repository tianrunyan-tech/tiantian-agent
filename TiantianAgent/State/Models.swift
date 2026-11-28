// ──────────────────────────────────────────────────────────────
// State/Models.swift
//
// 【层】State（数据与状态）
// 【职责】所有数据结构：视频、目标、打卡记录、对话消息、记忆、持久化状态 AppState。
// 【兼容】AppState 和 DayRecord 是容错解码：以后加字段，旧数据不会被清空
//         （给 AppState 加字段时，记得在 init(from:) 里也加一行）。
// ──────────────────────────────────────────────────────────────

import Foundation

// MARK: - 视频（来自小红书收藏）

struct Video: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    /// 占位封面色；接入真实数据后换成封面图 URL
    let coverHex: UInt32
    let minutes: Int
    let reasons: [String]
    /// 提醒文案里用的一句特点，比如「全程站立不用跳」
    let short: String
    let url: String
    /// 供检索用的标签
    let tags: [String]
}

// MARK: - 目标

enum GoalSection: String, Codable { case tracking, goals }
enum GoalKind: String, Codable { case fitness, placeholder }
enum TrainMode: String, Codable { case rotate, all }

struct Goal: Codable, Identifiable, Equatable {
    var id: String
    var section: GoalSection
    var kind: GoalKind
    var title: String
    var subtitle: String?
    /// 0 = 周日 … 6 = 周六（与 Calendar 的 weekday - 1 一致）
    var days: [Int]
    var time: String // "07:00"
    var videoIds: [String]
    var mode: TrainMode
    var createdAt: String // yyyy-MM-dd
    var startDate: String
}

struct DayRecord: Codable, Equatable {
    var done: [String] = []
    var skipped = false
    /// 练完的感受：太轻松 / 刚刚好 / 太累（天天在对话里说，Agent 用 record_feeling 记下）
    var feeling: String?
    var feelingNote: String?

    init(done: [String] = [], skipped: Bool = false) { self.done = done; self.skipped = skipped }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        done = (try? c.decode([String].self, forKey: .done)) ?? []
        skipped = (try? c.decode(Bool.self, forKey: .skipped)) ?? false
        feeling = try? c.decode(String.self, forKey: .feeling)
        feelingNote = try? c.decode(String.self, forKey: .feelingNote)
    }
}

// MARK: - 对话消息（UI 层）

enum Role: String, Codable { case agent, user }
enum ConnectState: String, Codable { case idle, connecting, done }

/// 选项的用途（旧数据兼容用，Agent 只看用户点了哪句话）
enum OptionPurpose: String, Codable { case frequency, mode, time, modify, free }

struct Reminder: Codable, Equatable {
    var goalId: String
    var date: String
    var videoIds: [String]
    var text: String
    /// nil：未选；0：推迟 30 分钟；1：今天跳过
    var alt: Int?
}

enum MessageKind: Codable, Equatable {
    case text(role: Role, text: String)
    case status(String)
    case time(String)
    case connect(ConnectState)
    case results(videoIds: [String], title: String, goalId: String?)
    case options(prompt: String, options: [String], picked: Int?, closed: Bool, purpose: OptionPurpose, goalId: String?)
    case goal(goalId: String)
    case reminder(Reminder)
    case form(FormCard)
    /// 找工作：跟进卡（293）
    case tracking(trackingId: String)
    /// 找工作：推送的单个新岗位
    case jobPush(trackingId: String, postId: String)
    /// 带「看看进度」链接的 Agent 气泡（点了进跟进详情）
    case progress(text: String, trackingId: String)
    case error(String)
}

/// 问题卡：一个气泡里放 1–3 个问题，每个问题 2–3 个选项。
/// 天天把每个问题都选完后，答案合成一条用户消息自动发出；也可以不选、直接打字回答。
struct FormCard: Codable, Equatable {
    struct Question: Codable, Equatable {
        var title: String
        var options: [String]
        var picked: Int?
    }
    var questions: [Question]
    var submitted = false
    /// 天天直接打字回答了 → 整张卡失效
    var closed = false
    var allAnswered: Bool { questions.allSatisfy { $0.picked != nil } }
}

struct ChatMessage: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var kind: MessageKind
}

// MARK: - 记忆

/// 一条记忆（仿 Muse：每条都带出处，用户写的优先于模型推断的）
enum MemoryKind: String, Codable { case user, note }      // user → USER.md「天天是谁」；note → MEMORY.md 约定/经验
enum MemorySource: String, Codable { case userSaid, inferred, userEdited }

struct MemoryItem: Codable, Identifiable, Equatable {
    var id: String
    var kind: MemoryKind = .user
    var fact: String
    var source: MemorySource = .userSaid
    var confidence: String = "确定"   // 确定 / 可能
    var createdAt: Date
    var updatedAt: Date?
}

// MARK: - 持久化状态

struct Snooze: Codable, Equatable { var goalId: String; var at: Date; var date: String }

struct AppState: Codable, Equatable {
    var version = 1
    var messages: [ChatMessage] = [ChatMessage(kind: .text(role: .agent, text: AppState.greeting))]
    var goals: [Goal] = []
    var records: [String: [String: DayRecord]] = [:]
    var connected = false
    var memory: [MemoryItem] = []
    /// 发给模型的原始对话（Chat Completions 格式，原样保存）
    var apiHistory: [JSONValue] = []
    var snoozes: [Snooze] = []
    var lastReminded: [String: String] = [:]
    /// 按天的日记：App 自动记录发生了什么，供 Agent 检索
    var diary: [String: [String]] = [:]
    /// 上次整理记忆的日期
    var lastUpkeep: String?
    var pendingOptionId: String?
    /// 找工作：跟进 + 岗位状态（key = 岗位 id）
    var trackings: [JobTracking] = []
    var leads: [String: JobLead] = [:]
    /// 搜索服务从小红书找到的真实岗位（key = note_id）
    var remotePosts: [String: JobPost] = [:]

    static let greeting = "嗨～我是你的个人助理，最近有什么想做的事？我来帮你～"
}

extension AppState {
    /// 容错解码：缺字段就用默认值。以后给 AppState 加字段，记得在这里也加一行。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = AppState()
        func get<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil ?? d }
        s.version = get(.version, s.version)
        s.messages = get(.messages, s.messages)
        s.goals = get(.goals, s.goals)
        s.records = get(.records, s.records)
        s.connected = get(.connected, s.connected)
        s.memory = get(.memory, s.memory)
        s.apiHistory = get(.apiHistory, s.apiHistory)
        s.snoozes = get(.snoozes, s.snoozes)
        s.lastReminded = get(.lastReminded, s.lastReminded)
        s.diary = get(.diary, s.diary)
        s.lastUpkeep = get(.lastUpkeep, s.lastUpkeep)
        s.pendingOptionId = get(.pendingOptionId, s.pendingOptionId)
        s.trackings = get(.trackings, s.trackings)
        s.leads = get(.leads, s.leads)
        s.remotePosts = get(.remotePosts, s.remotePosts)
        self = s
    }
}
