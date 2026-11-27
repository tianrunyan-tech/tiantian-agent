// ──────────────────────────────────────────────────────────────
// Utilities/TimeUtil.swift
//
// 【层】Utilities（工具函数）
// 【职责】日期和时间：日期键、星期、口语化时间、连续天数 / 累计次数计算、
//         从中文自由文本里解析时间和频率。
// ──────────────────────────────────────────────────────────────

import Foundation

enum TimeUtil {
    static let cal = Calendar(identifier: .gregorian)
    static let weekNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    static let allDays = [0, 1, 2, 3, 4, 5, 6]
    static let workdays = [1, 2, 3, 4, 5]
    static let weekend = [0, 6]

    static func key(_ d: Date = Date()) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func date(_ key: String) -> Date {
        let p = key.split(separator: "-").compactMap { Int($0) }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))!
    }

    static func addDays(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d)! }
    static func weekday(_ d: Date) -> Int { cal.component(.weekday, from: d) - 1 }
    static func weekdayName(_ d: Date) -> String { weekNames[weekday(d)] }

    static func hhmm(_ d: Date) -> String {
        let c = cal.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }

    /// 连续天数里程碑（到点提醒和打卡回复共用）
    static let milestones: [Int: String] = [3: "连续 3 天", 7: "连续一周", 14: "连续两周", 21: "连续 21 天", 30: "连续一个月", 50: "连续 50 天", 100: "连续 100 天"]

    /// 岗位发布时间：「2 小时前」「昨天」「3 天前」「11 月 20 日」；fresh = 24 小时内（显示为灰绿加粗）
    static func posted(_ d: Date, now: Date = Date()) -> (text: String, fresh: Bool) {
        let s = max(0, now.timeIntervalSince(d))
        if s < 3600 { return ("\(max(1, Int(s / 60))) 分钟前", true) }
        if s < 86400 { return ("\(Int(s / 3600)) 小时前", true) }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 0
        if days <= 1 { return ("昨天", false) }
        if days < 7 { return ("\(days) 天前", false) }
        return (monthDay(d), false)
    }

    /// 「11 月 27 日」
    static func monthDay(_ d: Date) -> String {
        let c = cal.dateComponents([.month, .day], from: d)
        return "\(c.month!) 月 \(c.day!) 日"
    }

    /// 检查时间的口语：["09:00","21:00"] → 「早上 9 点、晚上 9 点」
    static func spokenList(_ times: [String]) -> String {
        times.sorted().map { spoken($0) }.joined(separator: "、")
    }

    /// 提醒比练习时间提前几分钟
    static let remindLead = 5

    /// 练习时间 → 提醒时间（提前 remindLead 分钟；跨到前一天时按 00:00 算）
    static func remindTime(_ practice: String) -> String {
        let (h, m) = split(practice)
        let total = max(0, h * 60 + m - remindLead)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func split(_ t: String) -> (h: Int, m: Int) {
        let p = t.split(separator: ":").compactMap { Int($0) }
        return (p.first ?? 7, p.count > 1 ? p[1] : 0)
    }

    static func period(_ h: Int) -> String {
        h < 5 ? "凌晨" : h < 11 ? "早上" : h < 13 ? "中午" : h < 18 ? "下午" : "晚上"
    }

    /// 早上 7 点 / 晚上 7 点半 / 早上 6:45
    static func spoken(_ t: String, withPeriod: Bool = true) -> String {
        let (h, m) = split(t)
        let h12 = h > 12 ? h - 12 : h
        let core = m == 0 ? "\(h12) 点" : m == 30 ? "\(h12) 点半" : "\(h12):\(String(format: "%02d", m))"
        return withPeriod ? "\(period(h)) \(core)" : core
    }

    /// 早上 6:30
    static func optionTime(_ t: String) -> String {
        let (h, m) = split(t)
        return "\(period(h)) \(h > 12 ? h - 12 : h):\(String(format: "%02d", m))"
    }

    static func daysLabel(_ days: [Int]) -> String {
        let s = Set(days)
        if s == Set(allDays) { return "每天" }
        if s == Set(workdays) { return "工作日" }
        if s == Set(weekend) { return "周末" }
        return "每周" + days.sorted().map { String(weekNames[$0].dropFirst()) }.joined(separator: "、")
    }

    static func isScheduled(_ g: Goal, _ d: Date) -> Bool { g.days.contains(weekday(d)) }

    static func nextScheduled(_ days: [Int], from: Date) -> Date {
        for i in 0..<8 {
            let d = addDays(from, i)
            if days.contains(weekday(d)) { return d }
        }
        return from
    }

    /// 今天 / 明天 / 后天 / 周一
    static func relativeDay(_ d: Date, now: Date = Date()) -> String {
        let diff = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        switch diff {
        case 0: return "今天"
        case 1: return "明天"
        case 2: return "后天"
        default: return weekdayName(d)
        }
    }

    /// 连续天数：从今天往前数。打过卡 +1；今天还没练、主动跳过、本来不用练的日子不打断；其他没练的训练日打断。
    static func streak(_ g: Goal, _ rec: [String: DayRecord]?, now: Date = Date()) -> Int {
        let rec = rec ?? [:]
        let start = date(g.createdAt)
        var n = 0
        for i in 0..<800 {
            let d = addDays(now, -i)
            if d < start { break }
            let r = rec[key(d)]
            if let r, !r.done.isEmpty { n += 1 }
            else if i == 0 || r?.skipped == true || !isScheduled(g, d) { continue }
            else { break }
        }
        return n
    }

    static func total(_ rec: [String: DayRecord]?) -> Int { (rec ?? [:]).values.filter { !$0.done.isEmpty }.count }

    static func timesPracticed(_ videoId: String, _ rec: [String: DayRecord]?) -> Int {
        (rec ?? [:]).values.filter { $0.done.contains(videoId) }.count
    }

    /// 「早上8点」「20:30」「晚上七点半」→ "HH:mm"
    static func parseTime(_ text: String) -> String? {
        var t = text
        let digits: [Character: String] = ["零": "0", "一": "1", "二": "2", "两": "2", "三": "3", "四": "4", "五": "5", "六": "6", "七": "7", "八": "8", "九": "9"]
        // 汉字数字 → 阿拉伯数字：三十 → 30，十五 → 15，二十五 → 25，十 → 10
        var out = ""
        let chars = Array(t)
        for (i, ch) in chars.enumerated() {
            if ch == "十" {
                let prevIsDigit = i > 0 && digits[chars[i - 1]] != nil
                let nextIsDigit = i + 1 < chars.count && digits[chars[i + 1]] != nil
                out += prevIsDigit ? (nextIsDigit ? "" : "0") : (nextIsDigit ? "1" : "10")
            } else if let d = digits[ch] {
                out += d
            } else {
                out.append(ch)
            }
        }
        t = out
        var h: Int, m: Int
        if let r = t.range(of: #"(\d{1,2})\s*[:：]\s*(\d{2})"#, options: .regularExpression) {
            let p = t[r].components(separatedBy: CharacterSet(charactersIn: ":：")).map { Int($0.trimmingCharacters(in: .whitespaces)) ?? -1 }
            h = p[0]; m = p[1]
        } else if let r = t.range(of: #"(\d{1,2})\s*[点時时](半|\d{1,2})?"#, options: .regularExpression) {
            let s = String(t[r])
            let nums = s.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }.compactMap { Int($0) }
            h = nums.first ?? -1
            m = s.contains("半") ? 30 : (nums.count > 1 ? nums[1] : 0)
        } else { return nil }
        if t.range(of: "下午|晚上|傍晚|夜里|晚", options: .regularExpression) != nil, h < 12 { h += 12 }
        if t.contains("中午"), h < 11 { h += 12 }
        guard (0...23).contains(h), (0...59).contains(m) else { return nil }
        return String(format: "%02d:%02d", h, m)
    }

    static func parseDays(_ text: String) -> [Int]? {
        if text.range(of: "工作日|周一到周五|上班", options: .regularExpression) != nil { return workdays }
        if text.range(of: "周末|双休|休息日", options: .regularExpression) != nil { return weekend }
        if text.range(of: "每天|天天|每日|都", options: .regularExpression) != nil { return allDays }
        return nil
    }
}
