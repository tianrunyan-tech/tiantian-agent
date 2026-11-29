// ──────────────────────────────────────────────────────────────
// UI/Screens/Chat/MessageViews.swift
//
// 【层】UI / Screens（页面）
// 【职责】对话里的每一种消息怎么画：文字气泡、状态行、连接卡、视频结果卡、
//         选项气泡、目标卡、到点提醒（气泡 + 视频卡 + 打卡）、打卡后的回复。
// 【规则】同一人连发成组：外侧角 22，组内相接的内侧角 6；
//         气泡宽度按网页规则（CSSMaxWidth）：一行放得下就贴着内容，换行就撑满最大宽度，
//         Agent 气泡最宽为内容区 94%，用户气泡 84%（内容区 = 屏宽 − 左右各 16）。
// ──────────────────────────────────────────────────────────────

import SwiftUI
import CoreImage.CIFilterBuiltins
import UIKit

// MARK: - 成组规则
// 同一人连发的消息成一组：外侧角 22，组内相接的内侧角 6。卡片也参与成组。
// 提醒消息 = 气泡 + 横滑视频卡；打卡后的回复是根据打卡数据实时算出来的一个独立块。

private struct Element: Identifiable {
    let id: String
    let msg: ChatMessage
    var carousel = false
}

private enum Block: Identifiable {
    case group(id: String, role: Role, els: [Element])
    case center(ChatMessage)
    case reply(ChatMessage, Reminder)

    var id: String {
        switch self {
        case .group(let id, _, _): return "g" + id
        case .center(let m): return "c" + m.id
        case .reply(let m, _): return "r" + m.id
        }
    }
}

private func makeBlocks(_ messages: [ChatMessage]) -> [Block] {
    var out: [Block] = []
    func append(_ role: Role, _ e: Element) {
        if case let .group(id, r, els)? = out.last, r == role {
            out[out.count - 1] = .group(id: id, role: r, els: els + [e])
        } else {
            out.append(.group(id: e.id, role: role, els: [e]))
        }
    }
    for m in messages {
        switch m.kind {
        case .status, .time, .error:
            out.append(.center(m))
        case .text(.user, _):
            append(.user, Element(id: m.id, msg: m))
        case .reminder(let r):
            append(.agent, Element(id: m.id + "b", msg: m))
            append(.agent, Element(id: m.id + "c", msg: m, carousel: true))
            out.append(.reply(m, r))
        default:
            append(.agent, Element(id: m.id, msg: m))
        }
    }
    return out
}

private func corners(_ role: Role, _ i: Int, _ n: Int) -> Corners {
    if n == 1 { return .all }
    let L = T.bubbleR, S = T.joinR
    let first = i == 0, last = i == n - 1
    if role == .agent { return Corners(tl: first ? L : S, tr: L, br: L, bl: last ? L : S) }
    return Corners(tl: L, tr: first ? L : S, br: last ? L : S, bl: L)
}

struct MessageList: View {
    let messages: [ChatMessage]
    let typing: Bool

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(makeBlocks(messages)) { b in
                switch b {
                case .center(let m): CenterLine(msg: m)
                case .reply(let m, let r): ReminderReply(messageId: m.id, reminder: r)
                case .group(_, let role, let els):
                    VStack(alignment: role == .agent ? .leading : .trailing, spacing: 4) {
                        ForEach(Array(els.enumerated()), id: \.element.id) { i, e in
                            ElementView(el: e, corners: corners(role, i, els.count))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: role == .agent ? .leading : .trailing)
                }
            }
            if typing { TypingBubble() }
        }
    }
}

// MARK: - 单个元素

private struct ElementView: View {
    let el: Element
    let corners: Corners

    var body: some View {
        switch el.msg.kind {
        case .text(let role, let text):
            TextBubble(role: role, text: text, corners: corners)
        case .connect(let state):
            ConnectCard(id: el.msg.id, state: state, corners: corners)
        case .results(let ids, let title, let goalId):
            ResultsCard(ids: ids, title: title, goalId: goalId, corners: corners)
        case .planResults(let groups, let title):
            ResultsCard(ids: groups.flatMap(\.videoIds), title: title, goalId: nil, groups: groups, corners: corners)
        case .options(let prompt, let options, let picked, let closed, _, _):
            OptionsBubble(id: el.msg.id, prompt: prompt, options: options, picked: picked, closed: closed, corners: corners)
        case .goal(let goalId):
            GoalCard(goalId: goalId, corners: corners)
        case .form(let f):
            FormBubble(id: el.msg.id, form: f, corners: corners)
        case .tracking(let tid):
            TrackingCard(trackingId: tid, corners: corners)
        case let .jobPush(tid, pid):
            JobPushCard(trackingId: tid, postId: pid, corners: corners)
        case let .progress(text, _):   // 旧版带「看看进度」的气泡，现在按普通文字显示
            TextBubble(role: .agent, text: text, corners: corners)
        case .reminder(let r):
            if el.carousel { ReminderVideos(id: el.msg.id, reminder: r) } else { ReminderBubble(id: el.msg.id, reminder: r, corners: corners) }
        default:
            EmptyView()
        }
    }
}

// MARK: - 气泡宽度

/// 气泡宽度，按网页（设计稿）的规则排：
/// - 内容一行放得下 → 气泡贴着内容
/// - 内容需要换行 → 气泡撑满最大宽度（所以所有多行气泡右边对齐）
/// 最大宽度是「内容区」的百分比：内容区 = 屏宽减去左右各 16 的页边距，
/// 390 宽屏上 Agent 气泡最宽 (390-32)×94% = 337，用户气泡 (390-32)×84% = 301。
/// 注意：气泡里的内容要能被撑开（文字加 .frame(maxWidth: .infinity, alignment: .leading)）。
struct CSSMaxWidth: Layout {
    let fraction: CGFloat
    let trailing: Bool
    /// true = 固定宽度（设计稿里写死 width: 94% 的卡片，如选项气泡、视频结果卡）
    var fill = false

    private func width(_ proposal: ProposedViewSize, _ sub: LayoutSubview) -> (row: CGFloat, bubble: CGFloat) {
        let row = proposal.width ?? .infinity                   // 父级给的就是内容区宽度
        let maxW = row.isFinite ? row * fraction : .infinity
        if fill { return (row, maxW) }
        let natural = sub.sizeThatFits(.unspecified).width     // 不换行时的宽度
        return (row, min(natural, maxW))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let sub = subviews.first else { return .zero }
        let (row, w) = width(proposal, sub)
        let h = sub.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
        return CGSize(width: row.isFinite ? row : w, height: h)  // 占满整行，左右对齐才有意义
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let sub = subviews.first else { return }
        let (_, w) = width(ProposedViewSize(width: bounds.width, height: nil), sub)
        let x = trailing ? bounds.maxX - w : bounds.minX
        sub.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
    }
}

struct MaxWidth: ViewModifier {
    let fraction: CGFloat
    let alignment: Alignment
    var fill = false
    func body(content: Content) -> some View {
        CSSMaxWidth(fraction: fraction, trailing: alignment == .trailing, fill: fill) { content }
    }
}

// MARK: - 文字气泡

struct TextBubble: View {
    let role: Role
    let text: String
    var corners: Corners = .all

    var body: some View {
        let agent = role == .agent
        (agent ? Self.rich(text, size: 15.5) : Text(text))
            .appText(15.5, lineHeight: agent ? 1.6 : 1.55)
            .foregroundStyle(T.ink)
            .frame(maxWidth: .infinity, alignment: .leading)   // 换行时撑满气泡
            .padding(.horizontal, 16).padding(.vertical, 11)
            .bubble(agent ? T.surface : T.userBubble, corners)
            .textSelection(.enabled)
            .modifier(MaxWidth(fraction: agent ? 0.94 : 0.84, alignment: agent ? .leading : .trailing))
    }

    /// Agent 气泡里 **…** 包住的部分加粗（定稿文案里标关键信息用）。
    /// 自定义字体下 fontWeight 不生效，所以每段单独设字体。
    static func rich(_ s: String, size: CGFloat) -> Text {
        let parts = s.components(separatedBy: "**")
        guard parts.count >= 3 else { return Text(s) }
        return parts.enumerated().reduce(Text("")) { acc, p in
            acc + (p.offset % 2 == 1 ? Text(p.element).font(.app(size, .semibold)) : Text(p.element))
        }
    }
}

private struct CenterLine: View {
    let msg: ChatMessage
    var body: some View {
        switch msg.kind {
        case .time(let t):
            Text(t).font(.app(12)).foregroundStyle(T.muted).frame(maxWidth: .infinity)
        case .status(let t):
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(T.primary)
                Text(t).font(.app(12)).foregroundStyle(T.muted)
            }
        // 系统问题（连不上模型等）：和「已连接 B 站收藏夹」一样是一行小提示，不用虚线框（虚线框只给选项）
        case .error(let t):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle").font(.system(size: 11, weight: .semibold)).foregroundStyle(T.muted)
                Text(t).font(.app(12)).foregroundStyle(T.muted)
            }
        default: EmptyView()
        }
    }
}

private struct TypingBubble: View {
    @State private var phase = 0.0
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { i in
                Circle().fill(T.dashed).frame(width: 7, height: 7)
                    .opacity(0.35 + 0.65 * max(0, sin(phase - Double(i) * 0.8)))
            }
        }
        .padding(.horizontal, 18).frame(height: 44)
        .bubble(T.surface, .all)
        .onAppear { withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = .pi * 2 } }
        .accessibilityLabel("正在输入")
    }
}

// MARK: - 连接卡（248）

/// 小红书图标：优先用 Assets 里的「XHSLogo」，没有就画一个近似的（找工作那边用）
struct XHSLogo: View {
    var size: CGFloat = 44
    var body: some View {
        if UIImage(named: "XHSLogo") != nil {
            Image("XHSLogo").resizable().scaledToFill().frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(Color(hex: 0xEE2346))
                .frame(width: size, height: size)
                .overlay {
                    Text("小红书").font(.app(size * 0.25, .black)).foregroundStyle(.white)
                        .tracking(-0.5)
                }
                .accessibilityLabel("小红书")
        }
    }
}

/// B 站图标：优先用 Assets 里的「BiliLogo」（放官方图标进去就会用它），没有就画一个近似的：
/// 粉色渐变圆角方块 + 淡淡的电视轮廓 + 白色 bilibili
struct BiliLogo: View {
    var size: CGFloat = 44
    var body: some View {
        if UIImage(named: "BiliLogo") != nil {
            Image("BiliLogo").resizable().scaledToFill().frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0xFF6E9C), Color(hex: 0xF2386F)], startPoint: .top, endPoint: .bottom))
                .frame(width: size, height: size)
                .overlay {
                    // 电视轮廓（两根天线 + 屏幕）
                    Canvas { ctx, sz in
                        let w = sz.width
                        var tv = Path(roundedRect: CGRect(x: w * 0.16, y: w * 0.3, width: w * 0.68, height: w * 0.5), cornerRadius: w * 0.12)
                        tv.move(to: CGPoint(x: w * 0.33, y: w * 0.14)); tv.addLine(to: CGPoint(x: w * 0.42, y: w * 0.28))
                        tv.move(to: CGPoint(x: w * 0.67, y: w * 0.14)); tv.addLine(to: CGPoint(x: w * 0.58, y: w * 0.28))
                        ctx.stroke(tv, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: w * 0.07, lineCap: .round))
                    }
                }
                .overlay {
                    Text("bilibili").font(.system(size: size * 0.24, weight: .black, design: .rounded))
                        .foregroundStyle(.white).tracking(-0.3).offset(y: size * 0.04)
                }
                .accessibilityLabel("B 站")
        }
    }
}

/// 连接卡：一键连接 → 显示二维码（用 B 站 App 扫）→ 手机上确认 → 读收藏 → 已连接
private struct ConnectCard: View {
    @EnvironmentObject var agent: AgentController
    let id: String
    let state: ConnectState
    let corners: Corners

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                BiliLogo()
                Text("B 站收藏夹").font(.app(16, .semibold)).foregroundStyle(T.ink)
            }
            if state == .qr || state == .scanned, let qr = agent.connectQR {
                VStack(spacing: 10) {
                    QRCodeImage(text: qr).frame(width: 168, height: 168)
                        .opacity(state == .scanned ? 0.25 : 1)
                        .overlay { if state == .scanned { Image(systemName: "checkmark.circle.fill").font(.system(size: 36)).foregroundStyle(T.primary) } }
                    Text(state == .scanned ? "已扫码，在手机上点一下确认" : "打开 B 站 App 扫一扫")
                        .font(.app(13)).foregroundStyle(T.muted)
                }
                .frame(maxWidth: .infinity)
            }
            Group {
                switch state {
                case .idle:
                    Button { agent.connect(id) } label: {
                        Text("一键连接").font(.app(15, .semibold)).foregroundStyle(T.ink)
                            .frame(maxWidth: .infinity, minHeight: 46).background(T.bg, in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                case .qr, .scanned:
                    EmptyView()
                case .connecting:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在读收藏…").font(.app(15, .semibold)) }
                        .foregroundStyle(T.muted).frame(maxWidth: .infinity, minHeight: 46).background(T.bg, in: Capsule())
                case .done:
                    HStack(spacing: 6) { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)); Text("已连接").font(.app(15, .semibold)) }
                        .foregroundStyle(T.muted).frame(maxWidth: .infinity, minHeight: 46).background(T.bg, in: Capsule())
                }
            }
        }
        .padding(16)
        .frame(width: 248, alignment: .leading)
        .bubble(T.surface, corners)
    }
}

/// 把一段文字画成二维码
struct QRCodeImage: View {
    let text: String
    var body: some View {
        if let img = Self.make(text) {
            Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
        } else {
            Color.clear
        }
    }
    static func make(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - 视频结果卡（与 Agent 气泡同宽）

private struct ResultsCard: View {
    @EnvironmentObject var store: AppStore
    let ids: [String]
    let title: String
    let goalId: String?
    /// 分天计划：同一张卡，点进去按组挑；小字写每组几个
    var groups: [PlanGroup]? = nil
    let corners: Corners

    var body: some View {
        let vids = ids.compactMap(Library.video)
        let mins = vids.map(\.minutes)
        // B 站视频封面是横的（16:9）：一排最多 2 个，超过 2 个显示前 2 个 + 「+剩余数」窄格
        // 示例视频（竖版占位）：一排最多 4 格，超过 4 个显示前 3 个 + 「+剩余数」
        let landscape = vids.contains { $0.coverURL != nil }
        let cap = landscape ? 2 : 4
        let shown = vids.count <= cap ? Array(vids) : Array(vids.prefix(cap == 2 ? 2 : 3))
        let more = vids.count - shown.count
        Button {
            if let groups { store.path.append(.planVideos(groups: groups, title: title)) }
            else { store.path.append(.videos(ids: ids, title: title, goalId: goalId)) }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    ForEach(shown) { v in
                        if landscape { Cover(video: v, badge: v.durationText).aspectRatio(16 / 9, contentMode: .fit) }
                        else { Cover(video: v, badge: v.durationText).frame(height: 104) }
                    }
                    if more > 0 {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(T.bg)
                            .frame(width: landscape ? 56 : nil, height: landscape ? nil : 104)
                            .frame(maxHeight: landscape ? .infinity : nil)
                            .overlay { Text("+\(more)").font(.app(15, .semibold)).foregroundStyle(T.muted) }
                    }
                }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.app(16, .semibold)).foregroundStyle(T.ink)
                        Text(groups.map { $0.map { "\($0.label) \($0.videoIds.count) 个" }.joined(separator: " · ") } ?? "\(vids.count) 个视频 · " + (mins.min() == mins.max() ? "\(mins.first ?? 0) 分钟" : "\(mins.min() ?? 0)–\(mins.max() ?? 0) 分钟")).font(.app(12)).foregroundStyle(T.muted)
                    }
                    Spacer()
                    Icon("chevron-right", size: 16)
                }
                .padding(.leading, 6).padding(.trailing, 4).padding(.bottom, 2)
            }
            .padding(14)
            .bubble(T.surface, corners)
        }
        .buttonStyle(PressableStyle())
        .modifier(MaxWidth(fraction: 0.94, alignment: .leading, fill: true))
        .accessibilityLabel("查看\(title)的 \(vids.count) 个视频")
    }
}

// MARK: - 选项（≤3 个，放在 Agent 气泡里）

private struct OptionsBubble: View {
    @EnvironmentObject var agent: AgentController
    let id: String
    let prompt: String
    let options: [String]
    let picked: Int?
    let closed: Bool
    let corners: Corners

    var body: some View {
        let locked = picked != nil || closed
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt).appText(15.5, lineHeight: 1.6).foregroundStyle(T.ink)
            VStack(spacing: 8) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                    let sel = picked == i
                    Button { agent.pickOption(id, i) } label: {
                        HStack {
                            Text(o).font(.app(15)).foregroundStyle(locked && !sel ? T.muted : T.ink).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            if sel {
                                Circle().fill(T.primary).frame(width: 30, height: 30)
                                    .overlay { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white) }
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .padding(.leading, 14).padding(.trailing, 8)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(sel ? T.ink : T.dashed, style: sel ? StrokeStyle(lineWidth: 1.5) : StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(locked)
                    .accessibilityAddTraits(sel ? .isSelected : [])
                }
            }
            .animation(.easeOut(duration: 0.2), value: picked)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
        .bubble(T.surface, corners)
        .modifier(MaxWidth(fraction: 0.94, alignment: .leading, fill: true))
    }
}

// MARK: - 问题卡（一个气泡里 1–3 个问题）

/// 选项样式和 OptionsBubble 一致：未选虚线框，选中实线框 + 右侧深色对勾圆。
/// 提交前可以改选；每个问题都选完后自动提交，未选的项变灰。天天直接打字回答，整张卡变灰。
private struct FormBubble: View {
    @EnvironmentObject var agent: AgentController
    let id: String
    let form: FormCard
    let corners: Corners

    var body: some View {
        let locked = form.submitted || form.closed
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(form.questions.enumerated()), id: \.offset) { q, question in
                VStack(alignment: .leading, spacing: 10) {
                    Text(question.title).appText(15.5, lineHeight: 1.6).foregroundStyle(T.ink)
                    VStack(spacing: 8) {
                        ForEach(Array(question.options.enumerated()), id: \.offset) { i, o in
                            let sel = question.picked == i
                            let dim = locked && !sel
                            Button { agent.pickFormOption(id, question: q, option: i) } label: {
                                HStack {
                                    Text(o).font(.app(15)).foregroundStyle(dim ? T.muted : T.ink).multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    if sel {
                                        Circle().fill(T.primary).frame(width: 30, height: 30)
                                            .overlay { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white) }
                                            .transition(.scale.combined(with: .opacity))
                                    }
                                }
                                .padding(.leading, 14).padding(.trailing, 8)
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(sel ? T.ink : T.dashed, style: sel ? StrokeStyle(lineWidth: 1.5) : StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                }
                            }
                            .buttonStyle(PressableStyle())
                            .disabled(locked)
                            .accessibilityAddTraits(sel ? .isSelected : [])
                        }
                    }
                    .animation(.easeOut(duration: 0.2), value: question.picked)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
        .bubble(T.surface, corners)
        .modifier(MaxWidth(fraction: 0.94, alignment: .leading, fill: true))
    }
}

// MARK: - 目标卡（293）

struct GoalCard: View {
    @EnvironmentObject var store: AppStore
    let goalId: String
    var corners: Corners = .all

    var body: some View {
        let g = store.goal(goalId)
        Button { if g != nil { store.path.append(.goal(goalId)) } } label: {
            HStack(spacing: 14) {
                ColorDumbbell().padding(.leading, -4)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(g?.title ?? "目标已删除").font(.app(16, .semibold)).foregroundStyle(g == nil ? T.muted : T.ink)
                        if let g { Text("\(TimeUtil.daysLabel(g.days)) \(g.time)").font(.app(13)).foregroundStyle(T.muted) }
                    }
                    Spacer()
                    if g != nil { Icon("chevron-right", size: 16) }
                }
                .frame(minHeight: 80)
            }
            .padding(.leading, 16).padding(.trailing, 14)
            .frame(width: 293)
            .bubble(T.surface, corners)
        }
        .buttonStyle(PressableStyle())
        .disabled(g == nil)
    }
}

// MARK: - 到点提醒

private struct ReminderBubble: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    let id: String
    let reminder: Reminder
    let corners: Corners

    var body: some View {
        let done = store.records(reminder.goalId)[reminder.date]?.done ?? []
        let canAlt = reminder.alt == nil && done.isEmpty && reminder.date == TimeUtil.key()
        VStack(alignment: .leading, spacing: 10) {
            Text(reminder.text).appText(15.5, lineHeight: 1.6).foregroundStyle(T.ink)
            // 次要操作：视觉上弱于打卡
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { altLabel; alts(canAlt) }
                VStack(alignment: .leading, spacing: 6) { altLabel; HStack(spacing: 6) { alts(canAlt) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)   // 换行时撑满气泡
        .padding(.horizontal, 16).padding(.top, 11).padding(.bottom, 12)
        .bubble(T.surface, corners)
        .modifier(MaxWidth(fraction: 0.94, alignment: .leading))
    }

    private var altLabel: some View { Text("不方便的话").font(.app(13)).foregroundStyle(T.muted).padding(.trailing, 2) }

    @ViewBuilder private func alts(_ enabled: Bool) -> some View {
        ForEach(Array(["推迟 30 分钟", "今天跳过"].enumerated()), id: \.offset) { i, t in
            let sel = reminder.alt == i
            Button { agent.pickAlt(id, i) } label: {
                Text(t).font(.app(13))
                    .foregroundStyle(reminder.alt == nil ? T.ink2 : (sel ? T.ink : T.muted))
                    .padding(.horizontal, 12).frame(height: 32)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(sel ? T.ink : T.dashed, style: sel ? StrokeStyle(lineWidth: 1.5) : StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .disabled(!enabled)
        }
    }
}

private struct ReminderVideos: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentController
    @Environment(\.openURL) private var openURL
    let id: String
    let reminder: Reminder

    var body: some View {
        let done = store.records(reminder.goalId)[reminder.date]?.done ?? []
        let editable = reminder.alt == nil && reminder.date == TimeUtil.key()
        let n = reminder.videoIds.count
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(reminder.videoIds.enumerated()), id: \.element) { i, vid in
                    if let v = Library.video(vid) {
                        let on = done.contains(vid)
                        VStack(alignment: .leading, spacing: 8) {
                            Button { if let u = URL(string: v.url) { openURL(u) } } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Cover(video: v, badge: n > 1 ? "\(i + 1)/\(n)" : v.durationText, badgeLeading: true, hint: v.coverURL == nil ? "视频封面" : nil, playSize: 22)
                                        .aspectRatio(v.coverURL == nil ? 3 / 4 : 16 / 9, contentMode: .fit)   // B 站封面是横的
                                    Text(v.title).appText(13, .semibold, lineHeight: 1.45).foregroundStyle(T.ink)
                                        .lineLimit(2, reservesSpace: true).padding(.horizontal, 6)
                                }
                            }
                            .buttonStyle(PressableStyle())
                            Button { agent.toggleCheck(id, vid) } label: {
                                HStack(spacing: 8) {
                                    CheckCircle(on: on)
                                    Text(on ? "已打卡" : "完成打卡").font(.app(14, .semibold)).foregroundStyle(T.ink)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 6).frame(height: 40).contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                            .disabled(!editable)
                            .padding(.top, -4)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                        .padding(6)
                        .frame(width: 144)
                        .background(T.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
            }
            .padding(.trailing, T.margin)
        }
        .padding(.trailing, -T.margin)
    }
}

/// 打卡后的回复：根据打卡数据实时计算，再点可取消
private struct ReminderReply: View {
    @EnvironmentObject var store: AppStore
    let messageId: String
    let reminder: Reminder

    /// 打卡后的定稿文案（开头统一「记上啦～」）
    static func copy(done n: Int, total: Int, streak: Int, isFirst: Bool) -> String {
        if n < total { return "记上啦，今天练了 \(n) / \(total)，已经算练过了～还想接着练的话，做完再点就好" }
        if isFirst { return "记上啦～从今天开始就是 Day 1。" }
        if let m = TimeUtil.milestones[streak] { return "记上啦～已经\(m.replacingOccurrences(of: "连续", with: "连着坚持"))了。" }
        if total > 1 { return "记上啦～\(total) 个都打卡了，连续 \(streak) 天了。" }
        return "记上啦～连续 \(streak) 天了。"
    }

    var body: some View {
        let done = store.records(reminder.goalId)[reminder.date]?.done ?? []
        let n = reminder.videoIds.filter(done.contains).count
        let total = reminder.videoIds.count
        if n > 0, reminder.alt == nil, let g = store.goal(reminder.goalId) {
            let endOfDay = TimeUtil.addDays(TimeUtil.date(reminder.date), 1).addingTimeInterval(-60)
            let streak = TimeUtil.streak(g, store.records(g.id), now: endOfDay)
            let allDone = n == total
            let text = Self.copy(done: n, total: total, streak: streak,
                                 isFirst: TimeUtil.total(store.records(g.id)) == 1)
            let showLink = allDone
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                (Text(text) + Text(showLink ? " " : ""))
                if showLink {
                    Button("看看进度") { store.path.append(.goal(g.id)) }
                        .font(.app(15.5, .semibold)).foregroundStyle(T.ink).underline()
                }
            }
            .appText(15.5, lineHeight: 1.6).foregroundStyle(T.ink)
            .frame(maxWidth: .infinity, alignment: .leading)   // 换行时撑满气泡
            .padding(.horizontal, 16).padding(.vertical, 11)
            .bubble(T.surface, .all)
            .modifier(MaxWidth(fraction: 0.94, alignment: .leading))
            .transition(.opacity)
        }
    }
}
