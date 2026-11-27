// ──────────────────────────────────────────────────────────────
// Integrations/Notifications.swift
//
// 【层】Integrations（外部系统）
// 【职责】iOS 系统通知：App 不在前台时也能到点提醒。
//         目标变化时 reschedule 重新排期；推迟 30 分钟时单独排一条。
//         App 在前台时不弹横幅（提醒直接出现在对话里）。
// ──────────────────────────────────────────────────────────────

import Foundation
import UserNotifications

// MARK: - 系统通知：App 不在前台时也能到点提醒

final class ReminderService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderService()
    private let center = UNUserNotificationCenter.current()

    func setup() { center.delegate = self }

    func requestPermissionIfNeeded() {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// 每个目标、每个训练日一个重复的日历触发器
    func reschedule(goals: [Goal]) {
        center.removeAllPendingNotificationRequests()
        for g in goals where g.kind == .fitness {
            let (h, m) = TimeUtil.split(TimeUtil.remindTime(g.time))   // 练习时间前 5 分钟
            for d in g.days {
                let content = UNMutableNotificationContent()
                content.title = "天天的个人助理"
                content.body = "还有 \(TimeUtil.remindLead) 分钟就到「\(g.title)」时间啦，今天的视频已经发到对话里～"
                content.sound = .default
                var dc = DateComponents()
                dc.weekday = d + 1
                dc.hour = h
                dc.minute = m
                let req = UNNotificationRequest(identifier: "goal-\(g.id)-\(d)", content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: true))
                center.add(req)
            }
        }
    }

    func scheduleSnooze(at: Date, title: String) {
        let content = UNMutableNotificationContent()
        content.title = "天天的个人助理"
        content.body = "30 分钟到了，开练「\(title)」吧。"
        content.sound = .default
        let t = UNTimeIntervalNotificationTrigger(timeInterval: max(1, at.timeIntervalSinceNow), repeats: false)
        center.add(UNNotificationRequest(identifier: "snooze-\(at.timeIntervalSince1970)", content: content, trigger: t))
    }

    // 前台时不弹系统横幅，对话里会直接出现提醒
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }
}
