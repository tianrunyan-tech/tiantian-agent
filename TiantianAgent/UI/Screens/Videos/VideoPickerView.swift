// ──────────────────────────────────────────────────────────────
// UI/Screens/Videos/VideoPickerView.swift
//
// 【层】UI / Screens（页面）
// 【职责】挑视频页：列出 Agent 在结果卡里推荐的视频，天天勾选后加入训练计划。
//         goalId 非空 = 给已有目标换视频。
// ──────────────────────────────────────────────────────────────

import SwiftUI

struct VideoPickerView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    @Environment(\.openURL) private var openURL
    let ids: [String]
    let title: String
    let goalId: String?
    /// 分天计划：按组列出候选，每组挑 1 个（nil = 普通挑选，可以多选）
    var groups: [PlanGroup]? = nil
    private var videos: [Video] { ids.compactMap(Library.video) }
    /// 副标题：说清楚视频从哪来（收藏 / B 站搜索 / 都有），只有 1 个时换个说法
    private var subtitle: String {
        if let groups {
            let names = groups.map(\.label).joined(separator: "和")
            return "\(names)各挑 1 个，按你的喜好来"
        }
        let searched = videos.filter { $0.fromSearch == true }.count
        let from = searched == 0 ? "从你的 B 站收藏里挑出" : searched == videos.count ? "在 B 站上帮你找了" : "从收藏和 B 站上帮你找了"
        return videos.count == 1 ? "\(from) 1 个，觉得合适就加进计划" : "\(from) \(videos.count) 个，选几个想练的"
    }
    @State private var picked: [String] = []
    /// 分天计划：每组选中的视频（组序号 → 视频 id）
    @State private var pickedByGroup: [Int: String] = [:]
    private var allGroupsPicked: Bool { groups.map { pickedByGroup.count == $0.count } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Button { store.path.removeLast() } label: {
                    Icon("chevron-left", size: 22, color: T.ink).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("返回对话")
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.app(28, .bold)).foregroundStyle(T.ink)
                    Text(subtitle).font(.app(13)).foregroundStyle(T.muted)
                }
                .padding(.leading, 8)
            }
            .padding(.leading, 8).padding(.trailing, 20).padding(.bottom, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let groups {
                        // 每组一个小标题：「燃脂 · 周一、三、五 · 挑 1 个」，下面是这组的候选（同样的行）
                        ForEach(Array(groups.enumerated()), id: \.offset) { gi, g in
                            Text("\(g.label) · \(TimeUtil.shortDays(g.days))\(g.videoIds.count > 1 ? " · 挑 1 个" : "")")
                                .font(.app(13, .semibold)).foregroundStyle(T.muted)
                                .padding(.top, gi == 0 ? 6 : 22)
                            ForEach(g.videoIds.compactMap(Library.video)) { v in
                                row(v, on: pickedByGroup[gi] == v.id) { pickedByGroup[gi] = v.id }
                            }
                        }
                    } else {
                        ForEach(videos) { v in
                            row(v, on: picked.contains(v.id)) {
                                if picked.contains(v.id) { picked.removeAll { $0 == v.id } } else { picked.append(v.id) }
                            }
                        }
                    }
                }
                .padding(.horizontal, T.margin).padding(.bottom, 20)
            }

            VStack {
                Button {
                    if let groups {
                        agent.submitPlan(groups.enumerated().map { gi, g in PlanGroup(label: g.label, days: g.days, videoIds: [pickedByGroup[gi] ?? ""]) })
                    } else { agent.submitVideos(picked, goalId: goalId) }
                } label: {
                    HStack(spacing: 10) {
                        Text(goalId == nil ? "加入训练计划" : "换成这些视频").font(.app(15.5, .semibold))
                        Text("\(groups == nil ? picked.count : pickedByGroup.count)").font(.app(13, .bold)).foregroundStyle(T.ink)
                            .frame(minWidth: 24, minHeight: 24).padding(.horizontal, 4)
                            .background(T.bg, in: Capsule())
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(canSubmit ? T.primary : T.dashed, in: Capsule())
                }
                .disabled(!canSubmit)
                .buttonStyle(PressableStyle())
            }
            .padding(.horizontal, T.margin).padding(.top, 12).padding(.bottom, 8)
            .background(T.bg)
            .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
        }
        .background(T.bg)
        .onAppear {
            if let goalId, picked.isEmpty { picked = store.goal(goalId)?.videoIds ?? [] }
            // 只有 1 个候选的组直接选上
            for (gi, g) in (groups ?? []).enumerated() where g.videoIds.count == 1 && pickedByGroup[gi] == nil { pickedByGroup[gi] = g.videoIds[0] }
        }
    }

    /// 普通挑选：至少选 1 个；分天计划：每组都选了
    private var canSubmit: Bool { groups == nil ? !picked.isEmpty : allGroupsPicked }

    /// 「282 万播放 · 你收藏过」：都没有就不显示
    static func meta(_ v: Video) -> String? {
        var parts: [String] = []
        if let n = v.plays {
            func fmt(_ x: Double) -> String { x >= 100 ? String(Int(x.rounded())) : String(format: "%.1f", x).replacingOccurrences(of: ".0", with: "") }
            parts.append(n >= 100_000_000 ? "\(fmt(Double(n) / 1e8)) 亿播放" : n >= 10_000 ? "\(fmt(Double(n) / 1e4)) 万播放" : "\(n) 播放")
        }
        if v.fromSearch != true, Library.real.contains(where: { $0.id == v.id }) { parts.append("你收藏过") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 一行视频：点封面 = 想看这个视频（播放）；点封面以外的地方（标题、要点、圆圈）= 选中 / 取消
    private func row(_ v: Video, on: Bool, toggle: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // 播放：跳到 B 站原视频，之后可以改成在这里直接展开播放
            Button { if let u = URL(string: v.url) { openURL(u) } } label: {
                // B 站视频封面是横的（16:9），按原比例显示，不裁成竖的；示例视频没有封面图，保持竖版占位
                Cover(video: v, badge: v.durationText, hint: v.coverURL == nil ? "封面" : nil, playSize: 20)
                    .frame(width: v.coverURL == nil ? 92 : 144, height: v.coverURL == nil ? 122 : 81)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("播放「\(v.title)」")

            Button {
                withAnimation(.easeOut(duration: 0.15)) { toggle() }
            } label: {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        // 横封面占的宽度多，标题最多 3 行，免得 B 站的长标题把一行撑得很高
                        Text(v.title).appText(15, .semibold, lineHeight: 1.45).foregroundStyle(T.ink).multilineTextAlignment(.leading)
                            .lineLimit(3)
                        // 两行小字，帮天天在这一批里快速选：
                        //   1. 区分点（模型写）：这个视频在这批里最突出的地方
                        //   2. 客观信息（代码生成）：播放量、是不是天天收藏过的
                        VStack(alignment: .leading, spacing: 4) {
                            if v.coverURL != nil {
                                if let pick = v.reasons.first { Text(pick).font(.app(13)).foregroundStyle(T.ink2) }
                                if let meta = Self.meta(v) { Text(meta).font(.app(12)).foregroundStyle(T.muted) }
                            } else {
                                // 示例视频：还是原来的要点
                                ForEach(v.reasons, id: \.self) { r in Text(r).font(.app(12)).foregroundStyle(T.ink2) }
                            }
                        }
                    }
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    CheckCircle(on: on).padding(.top, 3)
                }
                // 封面右侧到行底的整块都能点选，不只是文字
                .frame(maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
    }
}
