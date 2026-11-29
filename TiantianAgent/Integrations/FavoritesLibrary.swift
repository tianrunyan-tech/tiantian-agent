// ──────────────────────────────────────────────────────────────
// Integrations/FavoritesLibrary.swift
//
// 【层】Integrations（外部系统）
// 【职责】健身视频的数据来源：search_favorites 工具、挑视频页、目标、提醒都从这里取视频。
// 【来源】连接了 B 站收藏夹 → real（BilibiliFavorites.swift 读到的真实视频，存在 AppState.favVideos）；
//         收藏里没有合适的 → found（search_bilibili 从 B 站搜来的，存在 AppState.foundVideos）；
//         没连接 → samples（6 个示例跟练视频，旧目标里的 a–f 也靠它显示）。
// ──────────────────────────────────────────────────────────────

import Foundation

enum Library {
    /// B 站收藏夹里读到的真实视频和收藏总数（AppStore 启动时、连接后赋值）
    nonisolated(unsafe) static var real: [Video] = []
    nonisolated(unsafe) static var realTotal = 0
    /// 从 B 站搜索找来的视频
    nonisolated(unsafe) static var found: [Video] = []

    /// 记下搜到的视频（去重，最多留 100 个）
    static func remember(_ vids: [Video]) {
        for v in vids where !found.contains(where: { $0.id == v.id }) { found.append(v) }
        if found.count > 100 { found.removeFirst(found.count - 100) }
    }

    static var favoritesTotal: Int { real.isEmpty ? 312 : realTotal }
    static var videos: [Video] { real.isEmpty ? samples : real }

    static let samples: [Video] = [
        Video(id: "a", title: "20分钟站立燃脂｜无跳跃不扰邻", coverHex: 0xF4DCCF, minutes: 20,
              reasons: ["20 分钟 · 无需器械", "全程站立，膝盖友好", "无跳跃，早晚练都不吵"], short: "全程站立不用跳",
              url: "https://www.xiaohongshu.com", tags: ["燃脂", "减脂", "站立", "无跳跃", "膝盖友好", "有氧"]),
        Video(id: "b", title: "15分钟 HIIT 暴汗燃脂，新手也能跟", coverHex: 0xDDE6DC, minutes: 15,
              reasons: ["15 分钟 · 中高强度", "每组之间有休息提示", "适合时间紧的早晨"], short: "每组之间有休息",
              url: "https://www.xiaohongshu.com", tags: ["燃脂", "减脂", "HIIT", "跳跃", "高强度"]),
        Video(id: "c", title: "30分钟有氧操，跟着节奏就出汗", coverHex: 0xE0DCEF, minutes: 30,
              reasons: ["30 分钟 · 中等强度", "需要约 2㎡ 空间", "适合周末加练"], short: "跟着节奏就出汗",
              url: "https://www.xiaohongshu.com", tags: ["燃脂", "减脂", "有氧", "操"]),
        Video(id: "d", title: "10分钟腹部燃脂，垫上就能完成", coverHex: 0xF1E5C2, minutes: 10,
              reasons: ["10 分钟 · 需要瑜伽垫", "强度低，适合入门", "可接在其他训练后"], short: "垫上就能完成",
              url: "https://www.xiaohongshu.com", tags: ["燃脂", "腹部", "核心", "瑜伽垫", "低强度"]),
        Video(id: "e", title: "12分钟手臂塑形，徒手就能练", coverHex: 0xD9E4EC, minutes: 12,
              reasons: ["12 分钟 · 无需器械", "针对手臂和肩背", "可以和燃脂视频搭配"], short: "徒手就能练",
              url: "https://www.xiaohongshu.com", tags: ["塑形", "手臂", "肩背", "力量"]),
        Video(id: "f", title: "8分钟全身拉伸，练后放松", coverHex: 0xEAD9D9, minutes: 8,
              reasons: ["8 分钟 · 低强度", "适合练完收尾", "睡前做也可以"], short: "强度低，练完放松",
              url: "https://www.xiaohongshu.com", tags: ["拉伸", "放松", "低强度", "睡前"]),
    ]

    static func video(_ id: String) -> Video? {
        real.first { $0.id == id } ?? found.first { $0.id == id } ?? samples.first { $0.id == id }
    }

    /// 检索。真实收藏：标题 / 简介命中关键词的排前面，最多给 limit 个，让模型自己挑（标题五花八门，关键词匹配不靠谱）。
    /// 示例数据：标签 / 标题命中任意关键词即返回；没命中就全给
    /// 模型挑视频时写的要点存进真实视频（示例数据自带要点，不改）
    static func setNotes(_ id: String, reasons: [String], short: String?) {
        func apply(_ v: inout Video) {
            v.reasons = reasons   // 可以是空的：标题已经说清楚了就不另外写要点
            if let short, !short.isEmpty { v.short = short }
        }
        if let i = real.firstIndex(where: { $0.id == id }) { apply(&real[i]) }
        if let i = found.firstIndex(where: { $0.id == id }) { apply(&found[i]) }
    }

    static func setPlays(_ id: String, _ n: Int) {
        if let i = real.firstIndex(where: { $0.id == id }) { real[i].plays = n }
        if let i = found.firstIndex(where: { $0.id == id }) { found[i].plays = n }
    }

    static func search(_ query: String, limit: Int = 80) -> [Video] {
        let q = query.lowercased()
        if !real.isEmpty {
            let words = q.split(whereSeparator: { " ，,、".contains($0) }).map(String.init).filter { !$0.isEmpty }
            func score(_ v: Video) -> Int {
                let text = (v.title + " " + (v.intro ?? "")).lowercased()
                return words.filter { text.contains($0) }.count
            }
            return Array(real.enumerated().sorted { (score($0.element), -$0.offset) > (score($1.element), -$1.offset) }.map(\.element).prefix(limit))
        }
        let hits = videos.filter { v in
            v.tags.contains { q.contains($0.lowercased()) } || q.contains(v.title.lowercased())
        }
        return hits.isEmpty ? videos : hits
    }
}

func fmtDuration(_ min: Int) -> String { String(format: "%02d:00", min) }
