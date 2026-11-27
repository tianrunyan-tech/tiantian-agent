// ──────────────────────────────────────────────────────────────
// Integrations/XiaohongshuLibrary.swift
//
// 【层】Integrations（外部系统）
// 【职责】小红书收藏夹的数据来源。
// 【现状】目前是模拟数据（6 个跟练视频，312 条收藏）。
// 【TODO】接入真实的小红书授权和收藏夹读取后，替换这里；
//         search_favorites 工具和挑视频页都从这里取数据，接口保持不变即可。
// ──────────────────────────────────────────────────────────────

import Foundation

enum Library {
    static let favoritesTotal = 312

    static let videos: [Video] = [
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

    static func video(_ id: String) -> Video? { videos.first { $0.id == id } }

    /// 极简检索：标签 / 标题命中任意关键词即返回；没命中就全给
    static func search(_ query: String) -> [Video] {
        let q = query.lowercased()
        let hits = videos.filter { v in
            v.tags.contains { q.contains($0.lowercased()) } || q.contains(v.title.lowercased())
        }
        return hits.isEmpty ? videos : hits
    }
}

func fmtDuration(_ min: Int) -> String { String(format: "%02d:00", min) }
