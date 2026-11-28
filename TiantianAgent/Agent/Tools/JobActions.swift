// ──────────────────────────────────────────────────────────────
// Agent/Tools/JobActions.swift
//
// 【层】Tools（工具层）
// 【职责】找工作场景的动作：建 / 改 / 删跟进、批量查找最近发布的岗位、
//         改岗位状态（待投递 / 已投递 / 不合适）、记录「不合适」的原因。
//         被 ToolRegistry 里的 job 类工具调用，也被岗位卡片和岗位详情页的按钮调用。
// 【相关】State/JobModels.swift、Integrations/XiaohongshuJobs.swift、
//         Agent/Proactive/JobMonitor.swift（定时检查、推送新岗位）
// ──────────────────────────────────────────────────────────────

import Foundation

extension AgentActions {

    // MARK: 跟进

    @discardableResult
    func createTracking(title: String?, role: String, jobTypes: [String], cities: [String],
                        directions: [String], companyPref: String?, extras: [String], checkTimes: [String]) throws -> JobTracking {
        let times = checkTimes.isEmpty ? ["09:00", "14:00", "19:00"] : checkTimes
        guard times.allSatisfy({ $0.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil }) else {
            throw ToolError(message: "check_times 需要是 HH:MM")
        }
        let now = Date()
        let t = JobTracking(id: "t" + String(UUID().uuidString.prefix(6)).lowercased(),
                            title: Self.tidy(title?.isEmpty == false ? title! : Self.defaultTitle(role, jobTypes: jobTypes)),
                            role: role, jobTypes: jobTypes, cities: cities, directions: directions,
                            companyPref: companyPref?.isEmpty == false ? companyPref : nil,
                            extras: extras.isEmpty ? nil : extras,
                            checkTimes: times.sorted(), createdAt: now, lastCheckAt: now)
        store.state.trackings.append(t)
        store.log("建了求职跟进「\(t.title)」：\(Self.conditions(t))，每天 \(t.checkTimes.joined(separator: "、")) 检查")
        return t
    }

    func updateTracking(_ id: String, title: String? = nil, role: String? = nil, jobTypes: [String]? = nil,
                        cities: [String]? = nil, directions: [String]? = nil, companyPref: String? = nil,
                        extras: [String]? = nil, checkTimes: [String]? = nil) throws -> JobTracking {
        guard let i = store.state.trackings.firstIndex(where: { $0.id == id }) else { throw ToolError(message: "找不到跟进 \(id)") }
        var t = store.state.trackings[i]
        if let title, !title.isEmpty { t.title = Self.tidy(title) }
        if let role { t.role = role }
        if let jobTypes { t.jobTypes = jobTypes }
        if let cities { t.cities = cities }
        if let directions { t.directions = directions }
        if let companyPref { t.companyPref = companyPref.isEmpty ? nil : companyPref }
        if let extras { t.extras = extras.isEmpty ? nil : extras }
        if let checkTimes, !checkTimes.isEmpty { t.checkTimes = checkTimes.sorted() }
        store.state.trackings[i] = t
        store.log("改了求职跟进「\(t.title)」：\(Self.conditions(t))，每天 \(t.checkTimes.joined(separator: "、")) 检查")
        return t
    }

    func deleteTracking(_ id: String) throws -> JobTracking {
        guard let t = store.tracking(id) else { throw ToolError(message: "找不到跟进 \(id)") }
        store.state.trackings.removeAll { $0.id == id }
        store.state.leads = store.state.leads.filter { $0.value.trackingId != id }
        store.log("删了求职跟进「\(t.title)」")
        return t
    }

    /// 首次批量：把最近 days 天内符合条件的岗位放进「待投递」，返回新放进去的个数
    @discardableResult
    func backfillJobs(_ trackingId: String, days: Int) -> Int {
        guard let t = store.tracking(trackingId) else { return 0 }
        var added = 0
        for (p, published) in JobLibrary.backfill(t, days: days) where store.state.leads[p.id] == nil {
            store.state.leads[p.id] = JobLead(id: p.id, trackingId: t.id, publishedAt: published, foundAt: Date())
            added += 1
        }
        store.log("找了最近 \(days) 天的岗位，放进待投递 \(added) 个")
        return added
    }

    /// 搜到的岗位放进「待投递」（真实岗位顺便存下来），返回新放进去的个数
    @discardableResult
    func addFoundPosts(_ found: [(JobPost, Date)], to trackingId: String, remote: Bool) -> Int {
        var added = 0
        for (p, published) in found where store.state.leads[p.id] == nil {
            if remote { rememberRemote(p) }
            store.state.leads[p.id] = JobLead(id: p.id, trackingId: trackingId, publishedAt: published, foundAt: Date())
            added += 1
        }
        return added
    }

    /// 存下搜索服务找到的真实岗位（存盘 + 同步给 JobLibrary，页面上才查得到）
    func rememberRemote(_ p: JobPost) {
        store.state.remotePosts[p.id] = p
        JobLibrary.remote[p.id] = p
    }

    // MARK: 岗位状态

    func setLeadStatus(_ postId: String, _ status: JobStatus) {
        guard var lead = store.state.leads[postId] else { return }
        lead.status = status
        lead.statusAt = status == .pending ? nil : Date()
        store.state.leads[postId] = lead
        let name = JobLibrary.post(postId).map { "\($0.company) · \($0.title)" } ?? postId
        switch status {
        case .applied: store.log("已投递：\(name)")
        case .rejected: store.log("标为不合适：\(name)")
        case .pending: store.log("撤销，回到待投递：\(name)")
        }
    }

    /// 天天说了「不合适」的原因：记在岗位上，同时写进长期记忆，之后挑岗位时参考
    func recordJobFeedback(_ postId: String, reason: String) throws {
        guard var lead = store.state.leads[postId], let p = JobLibrary.post(postId) else { throw ToolError(message: "找不到岗位 \(postId)") }
        lead.rejectReason = reason
        store.state.leads[postId] = lead
        memoryWrite(kind: .note, fact: "找工作：\(p.company)「\(p.title)」不合适，原因是\(reason)", source: .userSaid, confidence: "确定")
    }

    // MARK: 文案辅助

    /// 「跟进 AI 产品经理机会」「跟进算法实习机会」：中文和英文之间留空格，中文和中文之间不留；
    /// 只找实习、岗位名里又没写「实习」时补上「实习」
    static func defaultTitle(_ role: String, jobTypes: [String] = []) -> String {
        guard let first = role.first else { return "跟进求职机会" }
        let r = (jobTypes == ["实习"] && !role.contains("实习")) ? role + "实习" : role
        return "跟进" + (first.isASCII ? " " : "") + r + "机会"
    }

    /// 中文和中文之间不留空格，中文和英文、数字之间留一个：「跟进 内容运营 机会」→「跟进内容运营机会」
    static func tidy(_ s: String) -> String {
        let cjk = "[\\p{Han}，。、：；！？「」（）～]"
        return s.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "(?<=\(cjk))[ \\t]+(?=\(cjk))", with: "", options: .regularExpression)
    }

    /// 天天的筛选条件，用在确认语、跟进详情的描述和 <context> 里：
    /// 「算法 · 实习 · 城市不限 · AI 方向 · 优先大厂」
    /// 天天说了「不限」的也写出来，让 TA 一眼确认我们理解对了。
    static func conditions(_ t: JobTracking) -> String {
        var parts: [String] = []
        if !t.role.isEmpty { parts.append(t.role) }
        parts.append(t.jobTypes.isEmpty ? "实习、校招、社招都看" : t.jobTypes.joined(separator: "、"))
        parts.append(t.cities.isEmpty ? "城市不限" : t.cities.joined(separator: "、"))
        parts.append(t.directions.isEmpty ? "方向不限" : t.directions.joined(separator: "、") + " 方向")
        if let c = t.companyPref, !c.isEmpty { parts.append(c) }
        parts += t.extras ?? []
        return tidy(parts.joined(separator: " · "))
    }

    /// 跟进卡副标题：有待投递时「待投递 8 个 · 每天 2 次」，否则「每天 2 次 · 北京、上海」
    static func trackingSubtitle(_ t: JobTracking, pending: Int) -> String {
        let freq = "每天 \(t.checkTimes.count) 次"
        if pending > 0 { return "待投递 \(pending) 个 · \(freq)" }
        return t.cities.isEmpty ? freq : "\(freq) · \(t.cities.joined(separator: "、"))"
    }

    func showTrackingCard(_ id: String) {
        if case .tracking(id)? = store.lastMessage?.kind { return }
        store.push(.tracking(trackingId: id))
    }
}
