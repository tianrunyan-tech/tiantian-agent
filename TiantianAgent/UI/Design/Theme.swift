// ──────────────────────────────────────────────────────────────
// UI/Design/Theme.swift
//
// 【层】UI / Design（设计系统）
// 【职责】设计 token（颜色、圆角、页边距）和通用小组件：
//         线性图标、气泡圆角、打卡圆圈、视频封面、彩色哑铃、按压效果。
// ──────────────────────────────────────────────────────────────

import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// 设计稿 design-tokens.json 的 Swift 版
enum T {
    static let bg = Color(hex: 0xFAFAF8)
    static let surface = Color(hex: 0xF1F0ED)
    static let line = Color(hex: 0xE4E3DE)
    static let ink = Color(hex: 0x2B2A28)
    static let ink2 = Color(hex: 0x4B4A46)
    static let muted = Color(hex: 0x66655F)
    static let primary = Color(hex: 0x4A4843)
    static let userBubble = Color(hex: 0xDCE4EC)
    static let dashed = Color(hex: 0xA9A69E)
    static let checkStroke = Color(hex: 0x8C8A83)
    static let trackingText = Color(hex: 0x4A7559)
    static let trackingTint = Color(hex: 0xDCE8DE)
    static let goalsText = Color(hex: 0x4C6C8C)
    static let goalsTint = Color(hex: 0xDCE4EC)
    static let detailHeading = Color(hex: 0x5A483A)
    static let calendarDone = Color(hex: 0x4C6C8C)
    static let rose = Color(hex: 0x9E5A66)

    static let margin: CGFloat = 16
    static let bubbleR: CGFloat = 22
    static let joinR: CGFloat = 6
}


/// 设计稿的线性图标（Assets 里的 icon-*，template 渲染）
struct Icon: View {
    let name: String
    var size: CGFloat = 20
    var color: Color = T.muted
    init(_ name: String, size: CGFloat = 20, color: Color = T.muted) {
        self.name = name; self.size = size; self.color = color
    }
    var body: some View {
        Image("icon-\(name)").renderingMode(.template).resizable().scaledToFit()
            .frame(width: size, height: size).foregroundStyle(color)
    }
}

/// 四角独立的圆角（气泡成组时用）
struct Corners: Equatable {
    var tl: CGFloat, tr: CGFloat, br: CGFloat, bl: CGFloat
    static let all = Corners(tl: T.bubbleR, tr: T.bubbleR, br: T.bubbleR, bl: T.bubbleR)
    var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: tl, bottomLeadingRadius: bl, bottomTrailingRadius: br, topTrailingRadius: tr, style: .continuous)
    }
}

extension View {
    func bubble(_ color: Color, _ c: Corners) -> some View {
        background(color, in: c.shape)
    }
}

/// 22px 勾选 / 打卡圆圈
struct CheckCircle: View {
    let on: Bool
    var body: some View {
        ZStack {
            if on {
                Circle().fill(T.primary)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
            } else {
                Circle().strokeBorder(T.checkStroke, lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
        .animation(.easeOut(duration: 0.15), value: on)
    }
}

/// 视频封面（占位色块 + 播放三角 + 角标）
struct Cover: View {
    let video: Video
    var badge: String?
    var badgeLeading = false
    var hint: String?
    var playSize: CGFloat = 16
    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(hex: video.coverHex))
            .overlay {
                // 真实视频有封面图：铺满裁切；加载出来之前是底色
                if let s = video.coverURL, let u = URL(string: s) {
                    RemoteImage(url: u)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                Image(systemName: "play.fill").font(.system(size: playSize))
                    .foregroundStyle(video.coverURL == nil ? T.ink : .white)
                    .shadow(color: .black.opacity(video.coverURL == nil ? 0 : 0.35), radius: 3)
            }
            .overlay(alignment: .topLeading) {
                if let hint { Text(hint).font(.app(11)).foregroundStyle(T.ink2).padding(.leading, 10).padding(.top, 9) }
            }
            .overlay(alignment: badgeLeading ? .bottomLeading : .bottomTrailing) {
                if let badge {
                    Text(badge).font(.app(11, .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background(T.primary, in: RoundedRectangle(cornerRadius: 7))
                        .padding(7)
                }
            }
    }
}

/// 彩色哑铃（目标卡）
struct ColorDumbbell: View {
    var size: CGFloat = 42
    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 40
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x * s, y: y * s, width: w * s, height: h * s), cornerRadius: rad * s)
            }
            let plate = Gradient(stops: [.init(color: Color(hex: 0xD3D1CC), location: 0), .init(color: Color(hex: 0xA9A6A0), location: 0.55), .init(color: Color(hex: 0x85827C), location: 1)])
            let bar = Gradient(colors: [Color(hex: 0x8FA9C9), Color(hex: 0x4E6E95)])
            func fill(_ p: Path, _ g: Gradient) {
                let b = p.boundingRect
                ctx.fill(p, with: .linearGradient(g, startPoint: CGPoint(x: b.midX, y: b.minY), endPoint: CGPoint(x: b.midX, y: b.maxY)))
            }
            fill(r(12, 17.2, 16, 5.6, 2.2), bar)
            for (x, y, w, h, rad) in [(4.0, 12.0, 5.2, 16.0, 2.4), (8.4, 9.5, 5.6, 21.0, 2.6), (26, 9.5, 5.6, 21, 2.6), (30.8, 12, 5.2, 16, 2.4)] {
                fill(r(x, y, w, h, rad), plate)
            }
            ctx.fill(r(9.6, 11, 1.6, 9, 0.8), with: .color(.white.opacity(0.55)))
            ctx.fill(r(27.2, 11, 1.6, 9, 0.8), with: .color(.white.opacity(0.55)))
            ctx.fill(r(14, 18.2, 11, 1.3, 0.65), with: .color(.white.opacity(0.45)))
        }
        .frame(width: size, height: size)
    }
}

/// 彩色公文包（求职跟进卡），路径来自设计稿 briefcase-color.svg
struct ColorBriefcase: View {
    var size: CGFloat = 42
    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 40
            func sc(_ p: Path) -> Path { p.applying(CGAffineTransform(scaleX: s, y: s)) }
            func vgrad(_ p: Path, _ a: UInt32, _ b: UInt32) {
                let r = p.boundingRect
                ctx.fill(p, with: .linearGradient(Gradient(colors: [Color(hex: a), Color(hex: b)]),
                                                  startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
            }
            // 提手
            var handle = Path()
            handle.move(to: CGPoint(x: 15, y: 12.5)); handle.addLine(to: CGPoint(x: 15, y: 10.3))
            handle.addArc(center: CGPoint(x: 17.8, y: 10.3), radius: 2.8, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            handle.addLine(to: CGPoint(x: 22.2, y: 7.5))
            handle.addArc(center: CGPoint(x: 22.2, y: 10.3), radius: 2.8, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            handle.addLine(to: CGPoint(x: 25, y: 12.5))
            ctx.stroke(sc(handle), with: .color(Color(hex: 0x7E5A39)), style: StrokeStyle(lineWidth: 2.4 * s, lineCap: .round))
            // 箱体
            vgrad(sc(Path(roundedRect: CGRect(x: 5, y: 12, width: 30, height: 20), cornerRadius: 4.5)), 0xD2AE86, 0xA47A52)
            // 盖
            var flap = Path()
            flap.move(to: CGPoint(x: 5, y: 16.5))
            flap.addArc(center: CGPoint(x: 9.5, y: 16.5), radius: 4.5, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            flap.addLine(to: CGPoint(x: 30.5, y: 12))
            flap.addArc(center: CGPoint(x: 30.5, y: 16.5), radius: 4.5, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            flap.addLine(to: CGPoint(x: 35, y: 19.8))
            flap.addQuadCurve(to: CGPoint(x: 5, y: 19.8), control: CGPoint(x: 20, y: 25.8))
            flap.closeSubpath()
            vgrad(sc(flap), 0xBE9670, 0x9A7049)
            // 扣
            ctx.fill(sc(Path(roundedRect: CGRect(x: 17.6, y: 19.6, width: 4.8, height: 5), cornerRadius: 1.4)), with: .color(Color(hex: 0xF2E3CC)))
            ctx.fill(sc(Path(roundedRect: CGRect(x: 8, y: 14.2, width: 10, height: 1.4), cornerRadius: 0.7)), with: .color(.white.opacity(0.35)))
        }
        .frame(width: size, height: size)
    }
}

/// 点按时轻微变暗，不改变布局
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: - 网络图片（视频封面）

/// 代替 AsyncImage：AsyncImage 没有缓存、失败或被取消（列表刷新、滚动时常发生）后不会重试，封面会一直空着。
/// 这里下载过的图存进内存缓存，再出现直接显示；失败自动重试几次。
struct RemoteImage: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.clear }
        }
        .task(id: url) {
            if let hit = ImageCache.object(forKey: url as NSURL) { image = hit; return }
            image = await ImageLoader.load(url)
        }
    }
}

/// 封面的内存缓存
private let ImageCache: NSCache<NSURL, UIImage> = {
    let c = NSCache<NSURL, UIImage>()
    c.countLimit = 200
    return c
}()

enum ImageLoader {
    /// 同一张图同时只下载一次（结果卡、挑选页、详情页可能同时要同一张封面）
    @MainActor private static var inflight: [URL: Task<UIImage?, Never>] = [:]

    @MainActor static func load(_ url: URL) async -> UIImage? {
        if let hit = ImageCache.object(forKey: url as NSURL) { return hit }
        if let t = inflight[url] { return await t.value }
        // 下载放在独立的 Task 里：看图的视图消失（被取消）也不会把下载一起取消，下次直接用缓存
        // B 站封面原图可能有 3000 多像素宽、几百 KB；要 480×270 的缩略图（二十几 KB），快很多
        let fetchURL = url.host?.hasSuffix("hdslb.com") == true && !url.path.contains("@")
            ? URL(string: url.absoluteString + "@480w_270h_1c.jpg") ?? url : url
        let t = Task<UIImage?, Never>.detached {
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 800_000_000) }
                var req = URLRequest(url: fetchURL, timeoutInterval: 20)
                req.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   (resp as? HTTPURLResponse)?.statusCode == 200,
                   let img = UIImage(data: data) {
                    return img.preparingForDisplay() ?? img
                }
            }
            return nil
        }
        inflight[url] = t
        let img = await t.value
        inflight[url] = nil
        if let img { ImageCache.setObject(img, forKey: url as NSURL) }
        return img
    }
}
