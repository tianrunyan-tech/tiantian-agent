// ──────────────────────────────────────────────────────────────
// Integrations/BilibiliFavorites.swift
//
// 【层】Integrations（外部系统）
// 【职责】连接 B 站收藏夹：扫码登录 → 读天天建的所有收藏夹（含私密的「默认收藏夹」）→ 变成 App 里的 Video。
// 【接口】B 站网页端接口（非官方，可能会变；出错时连接卡回到「一键连接」，模型那边不受影响）：
//         - 扫码：passport.bilibili.com/x/passport-login/web/qrcode/generate、/poll
//           天天用 B 站 App 扫码确认后，登录 cookie 由 URLSession 自动存进系统的 cookie 存储，App 自己不保存、不打印。
//         - 当前账号：api.bilibili.com/x/web-interface/nav → mid
//         - 收藏夹列表：/x/v3/fav/folder/created/list-all?up_mid=
//         - 收藏夹内容：/x/v3/fav/resource/list?media_id=&pn=&ps=20 → 标题、封面、时长（秒）、UP 主、简介
//         - 搜视频（收藏里没有合适的时）：/x/web-interface/search/type?search_type=video&keyword=
//           不用登录，但要先打开一次 www.bilibili.com 拿访客 cookie（buvid3），否则会被拦
// 【限制】只读，不改动收藏；最多读 maxVideos 个；失效视频跳过。
// ──────────────────────────────────────────────────────────────

import Foundation

enum Bilibili {
    static let maxVideos = 300
    private static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpCookieStorage = .shared
        c.httpShouldSetCookies = true
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    private static func get(_ url: String) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        // 用桌面浏览器的 UA：手机 UA 会被搜索接口拦成一个 HTML 页面
        req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
        let (data, _) = try await session.data(for: req)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw BiliError("B 站这次没返回数据（可能被拦了）") }
        return obj
    }

    struct BiliError: LocalizedError {
        let message: String
        init(_ m: String) { message = m }
        var errorDescription: String? { message }
    }

    // MARK: 扫码登录

    /// 返回二维码内容（给 B 站 App 扫的链接）和轮询用的 key
    static func qrGenerate() async throws -> (url: String, key: String) {
        let r = try await get("https://passport.bilibili.com/x/passport-login/web/qrcode/generate")
        guard let d = r["data"] as? [String: Any], let url = d["url"] as? String, let key = d["qrcode_key"] as? String
        else { throw BiliError("拿不到 B 站登录二维码") }
        return (url, key)
    }

    enum PollState { case waiting, scanned, confirmed, expired }

    static func qrPoll(_ key: String) async throws -> PollState {
        let r = try await get("https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key=\(key)")
        let code = ((r["data"] as? [String: Any])?["code"] as? Int) ?? -1
        switch code {
        case 0: return .confirmed          // cookie 已经由 URLSession 存好
        case 86090: return .scanned        // 扫了，还没在手机上点确认
        case 86038: return .expired
        default: return .waiting           // 86101：还没扫
        }
    }

    /// 系统 cookie 里的 B 站登录还有效吗（之前扫过码）
    static func isLoggedIn() async -> Bool {
        guard let r = try? await get("https://api.bilibili.com/x/web-interface/nav") else { return false }
        return ((r["data"] as? [String: Any])?["isLogin"] as? Bool) == true
    }

    // MARK: 搜视频

    /// 在 B 站搜视频，返回前 limit 个（去掉广告位）
    static func search(_ keyword: String, limit: Int = 15) async throws -> [Video] {
        let hasBuvid = HTTPCookieStorage.shared.cookies(for: URL(string: "https://www.bilibili.com")!)?.contains { $0.name == "buvid3" } ?? false
        if !hasBuvid {
            var req = URLRequest(url: URL(string: "https://www.bilibili.com/")!)
            req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
            _ = try? await session.data(for: req)
        }
        let kw = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let r = try await get("https://api.bilibili.com/x/web-interface/search/type?search_type=video&keyword=\(kw)&page=1")
        guard (r["code"] as? Int) == 0 else { throw BiliError("B 站搜索暂时用不了") }
        let items = ((r["data"] as? [String: Any])?["result"] as? [[String: Any]]) ?? []
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
        }
        func seconds(_ d: String) -> Int {
            d.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }
        }
        return items.compactMap { m -> Video? in
            guard let bvid = m["bvid"] as? String, !bvid.isEmpty, let title = m["title"] as? String else { return nil }
            let sec = seconds(m["duration"] as? String ?? "")
            let pic = (m["pic"] as? String).map { $0.hasPrefix("//") ? "https:" + $0 : $0.replacingOccurrences(of: "http://", with: "https://") }
            return Video(id: bvid, title: clean(title), coverHex: 0xE9E4DC, minutes: max(1, Int((Double(sec) / 60).rounded())),
                         reasons: [], short: "", url: "https://www.bilibili.com/video/\(bvid)", tags: [],
                         coverURL: pic, seconds: sec, upper: m["author"] as? String,
                         intro: (m["description"] as? String).map { String(clean($0).prefix(120)) },
                         fromSearch: true, plays: m["play"] as? Int)
        }.prefix(limit).map { $0 }
    }

    // MARK: 读收藏

    /// 读天天所有收藏夹里的视频（按收藏夹顺序、每个收藏夹里从新到旧），返回总收藏数和视频
    static func fetchFavorites() async throws -> (total: Int, videos: [Video]) {
        let nav = try await get("https://api.bilibili.com/x/web-interface/nav")
        guard let mid = (nav["data"] as? [String: Any])?["mid"] as? Int, mid > 0 else { throw BiliError("B 站登录没成功，再扫一次试试") }
        let fl = try await get("https://api.bilibili.com/x/v3/fav/folder/created/list-all?up_mid=\(mid)")
        let folders = ((fl["data"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []
        let total = folders.compactMap { $0["media_count"] as? Int }.reduce(0, +)
        var videos: [Video] = [], seen = Set<String>()
        for f in folders {
            guard let fid = f["id"] as? Int else { continue }
            var pn = 1
            while videos.count < maxVideos {
                let r = try await get("https://api.bilibili.com/x/v3/fav/resource/list?media_id=\(fid)&pn=\(pn)&ps=20&platform=web")
                let d = r["data"] as? [String: Any]
                let medias = (d?["medias"] as? [[String: Any]]) ?? []
                for m in medias {
                    guard (m["type"] as? Int) == 2, let bvid = m["bvid"] as? String, !seen.contains(bvid),
                          let title = m["title"] as? String, title != "已失效视频" else { continue }
                    seen.insert(bvid)
                    let sec = m["duration"] as? Int ?? 0
                    let cover = (m["cover"] as? String)?.replacingOccurrences(of: "http://", with: "https://")
                    let upper = (m["upper"] as? [String: Any])?["name"] as? String
                    let intro = (m["intro"] as? String).map { String($0.prefix(120)) }
                    videos.append(Video(id: bvid, title: title, coverHex: 0xE9E4DC, minutes: max(1, Int((Double(sec) / 60).rounded())),
                                        reasons: [], short: "", url: "https://www.bilibili.com/video/\(bvid)", tags: [],
                                        coverURL: cover, seconds: sec, upper: upper, intro: intro))
                }
                if (d?["has_more"] as? Bool) != true || medias.isEmpty { break }
                pn += 1
            }
            if videos.count >= maxVideos { break }
        }
        return (total, videos)
    }
}
