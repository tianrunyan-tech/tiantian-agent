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
    let ids: [String]
    let title: String
    let goalId: String?
    private var videos: [Video] { ids.compactMap(Library.video) }
    @State private var picked: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Button { store.path.removeLast() } label: {
                    Icon("chevron-left", size: 22, color: T.ink).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("返回对话")
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.app(28, .bold)).foregroundStyle(T.ink)
                    Text("从你的小红书收藏里挑出 \(videos.count) 个，选几个想练的").font(.app(13)).foregroundStyle(T.muted)
                }
                .padding(.leading, 8)
            }
            .padding(.leading, 8).padding(.trailing, 20).padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(videos) { v in row(v) }
                }
                .padding(.horizontal, T.margin).padding(.bottom, 20)
            }

            VStack {
                Button { agent.submitVideos(picked, goalId: goalId) } label: {
                    HStack(spacing: 10) {
                        Text(goalId == nil ? "加入训练计划" : "换成这些视频").font(.app(15.5, .semibold))
                        Text("\(picked.count)").font(.app(13, .bold)).foregroundStyle(T.ink)
                            .frame(minWidth: 24, minHeight: 24).padding(.horizontal, 4)
                            .background(T.bg, in: Capsule())
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(picked.isEmpty ? T.dashed : T.primary, in: Capsule())
                }
                .disabled(picked.isEmpty)
                .buttonStyle(PressableStyle())
            }
            .padding(.horizontal, T.margin).padding(.top, 12).padding(.bottom, 8)
            .background(T.bg)
            .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
        }
        .background(T.bg)
        .onAppear { if let goalId, picked.isEmpty { picked = store.goal(goalId)?.videoIds ?? [] } }
    }

    private func row(_ v: Video) -> some View {
        let on = picked.contains(v.id)
        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                if on { picked.removeAll { $0 == v.id } } else { picked.append(v.id) }
            }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Cover(video: v, badge: fmtDuration(v.minutes), hint: "封面", playSize: 20).frame(width: 92, height: 122)
                VStack(alignment: .leading, spacing: 8) {
                    Text(v.title).appText(15, .semibold, lineHeight: 1.45).foregroundStyle(T.ink).multilineTextAlignment(.leading)
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(v.reasons, id: \.self) { r in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(T.dashed).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                                Text(r).font(.app(12)).foregroundStyle(T.ink2)
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                CheckCircle(on: on).padding(.top, 3)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
