// ──────────────────────────────────────────────────────────────
// Integrations/JobService.swift
//
// 【层】Integrations（外部系统）
// 【职责】调本地岗位搜索服务（Server/job_service.py，复用 xhs-job-monitor）：
//         按跟进的条件去小红书搜最近发布的招聘帖，返回已经结构化、并判断过符合条件的岗位。
// 【地址】http://127.0.0.1:8790 —— 模拟器里的 App 能直接访问 Mac 上的服务；真机要换成后端地址。
// 【失败】服务没开 → .unavailable；小红书没登录 → .loginRequired。调用方退回示例数据。
// ──────────────────────────────────────────────────────────────

import Foundation

enum JobService {
    static let base = URL(string: "http://127.0.0.1:8790")!

    enum Result {
        case ok([JobPost])
        case loginRequired
        case unavailable(String)
    }

    /// 搜索服务开着、小红书也登录了：这时才走真实搜索（要几分钟）；否则直接用演示数据（马上出结果）
    static func isReady() async -> Bool {
        var req = URLRequest(url: base.appendingPathComponent("health"))
        req.timeoutInterval = 3
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return j["logged_in"] as? Bool == true
    }

    /// 搜最近 days 天发布、符合跟进条件、不在 exclude 里的岗位，最多 limit 个（按发布时间从新到旧）
    static func search(_ t: JobTracking, days: Int, exclude: [String], limit: Int) async -> Result {
        var req = URLRequest(url: base.appendingPathComponent("search"))
        req.httpMethod = "POST"
        req.timeoutInterval = 600   // 搜索 + 逐条模型提取，可能要几分钟
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "role": t.role, "job_types": t.jobTypes, "cities": t.cities, "directions": t.directions,
            "company_pref": t.companyPref ?? "", "extras": t.extras ?? [],
            "days": days, "exclude_ids": exclude, "limit": limit,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            struct Resp: Decodable { let status: String; let posts: [Post]?; let message: String? }
            /// 服务返回的 publishedAt 是秒级时间戳
            struct Post: Decodable {
                let id, company, title, city, type, role, url: String
                let grade, email, subject: String?
                let directions, duties, requirements, notes, highlights: [String]
                let publishedAt: Double?
            }
            let r = try JSONDecoder().decode(Resp.self, from: data)
            switch r.status {
            case "ok":
                return .ok((r.posts ?? []).map { p in
                    JobPost(id: p.id, company: p.company, title: p.title, city: p.city, type: p.type, grade: p.grade,
                            role: p.role, directions: p.directions, duties: p.duties, requirements: p.requirements,
                            notes: p.notes, email: p.email, subject: p.subject, url: p.url, highlights: p.highlights,
                            publishedAt: p.publishedAt.map { Date(timeIntervalSince1970: $0) })
                })
            case "login_required": return .loginRequired
            default: return .unavailable(r.message ?? "搜索失败")
            }
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }
}
