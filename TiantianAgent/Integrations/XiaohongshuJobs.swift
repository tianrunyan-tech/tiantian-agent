// ──────────────────────────────────────────────────────────────
// Integrations/XiaohongshuJobs.swift
//
// 【层】Integrations（外部系统）
// 【职责】小红书招聘帖的数据来源 + 和跟进条件的匹配。
// 【现状】真实岗位来自本地搜索服务（Integrations/JobService.swift → Server/job_service.py），存在 remote 里；
//         服务没开或小红书没登录时，退回用下面的示例数据（公司名均为虚构），保证演示不断。
//         - pool = .backfill：跟进创建前就发布了的帖子，首次批量查找（最近一周）时用
//         - pool = .fresh：之后陆续出现的新帖子，每次定时检查发现一个
// 【TODO】接入真实链路（参考 github.com/tianrunyan-tech/xhs-job-monitor）：
//         关键词扩写 → 小红书搜索 → 读正文 / 图片 OCR / 首条评论 → LLM 判断是否招聘帖并结构化提取
//         → 按 note_id 去重。接口保持 search(tracking:) 不变即可。
// ──────────────────────────────────────────────────────────────

import Foundation

enum JobLibrary {
    /// 搜索服务找到的真实岗位（AppStore 启动时和每次搜到新岗位时同步进来）
    nonisolated(unsafe) static var remote: [String: JobPost] = [:]

    static func post(_ id: String) -> JobPost? { remote[id] ?? posts.first { $0.id == id } }

    /// 岗位是否符合跟进条件
    static func matches(_ p: JobPost, _ t: JobTracking) -> Bool {
        let any: Set<String> = ["不限", "都可以", "远程", "全国"]
        let types = Set(t.jobTypes.flatMap { $0 == "全职" ? ["校招", "社招"] : [$0] })   // 「全职」= 校招 + 社招
        let typeOK = types.isEmpty || types.contains(p.type)
        let cityOK = t.cities.isEmpty || t.cities.contains { any.contains($0) } || t.cities.contains { p.city.contains($0) || $0.contains(p.city) }
        let dirOK = t.directions.isEmpty || t.directions.contains { d in
            p.directions.contains { $0.localizedCaseInsensitiveContains(d) || d.localizedCaseInsensitiveContains($0) }
        }
        let roleOK = t.role.isEmpty || t.role.contains(p.role)
        return typeOK && cityOK && dirOK && roleOK
    }

    /// 首次批量查找：最近 days 天内发布、符合条件的帖子
    static func backfill(_ t: JobTracking, days: Int) -> [(JobPost, Date)] {
        posts.compactMap { p in
            guard case let .backfill(h) = p.pool, h <= days * 24, matches(p, t) else { return nil }
            return (p, t.createdAt.addingTimeInterval(-Double(h) * 3600))
        }
    }

    /// 定时检查：符合条件、还没出现过的新帖子
    static func nextFresh(_ t: JobTracking, seen: Set<String>) -> JobPost? {
        posts.first { p in
            if case .fresh = p.pool { return matches(p, t) && !seen.contains(p.id) }
            return false
        }
    }

    // MARK: - 演示数据

    /// 退回时用的岗位：优先用 demo_jobs.json（用 xhs-job-monitor 提前搜好的真实小红书帖子），没有才用下面的虚构示例
    static let posts: [JobPost] = demoPosts ?? samplePosts

    /// demo_jobs.json：搜索服务返回的岗位 JSON，外加 pool（backfill / fresh）和 hoursAgo（首批结果里显示「几小时前发布」）。
    /// 发布时间按 hoursAgo 相对跟进创建时间算，不用帖子的真实时间，演示哪天跑都像刚发的。
    static let demoPosts: [JobPost]? = {
        guard let url = Bundle.main.url(forResource: "demo_jobs", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let posts: [JobPost] = items.compactMap { item in
            var clean = item
            clean["publishedAt"] = nil
            guard let d = try? JSONSerialization.data(withJSONObject: clean),
                  var p = try? JSONDecoder().decode(JobPost.self, from: d) else { return nil }
            if item["pool"] as? String == "fresh" { p.pool = .fresh }
            else { p.pool = .backfill(hoursAgo: item["hoursAgo"] as? Int ?? 24) }
            return p
        }
        return posts.isEmpty ? nil : posts
    }()

    static let samplePosts: [JobPost] = [
        // —— 最近一周就有的帖子 ——
        JobPost(id: "n01", company: "星河智能", title: "AI 产品经理 · AIGC 方向", city: "上海", type: "校招", grade: "26 届", role: "产品",
                directions: ["AIGC"],
                duties: ["负责 AI 创作工具的产品规划和迭代", "设计 AIGC 能力的产品形态和交互", "和算法团队一起定义效果评测指标"],
                requirements: ["2026 届本科及以上，专业不限", "对 AIGC 产品有热情，有相关项目或实习经历", "有模型评测、Prompt 设计经验优先"],
                notes: ["12 月 10 日前投递，招满即止", "附上作品集或项目链接，会优先看"],
                email: "hr@xinghe.example", subject: "姓名-学校-AI 产品经理", url: "https://www.xiaohongshu.com",
                highlights: ["做 AI 创作工具，和你的 AIGC 方向一致", "要求有模型评测或 Prompt 经验"], pool: .backfill(hoursAgo: 5)),
        JobPost(id: "n02", company: "知行 AI", title: "Agent 产品经理", city: "北京", type: "校招", grade: "26 届", role: "产品",
                directions: ["Agent"],
                duties: ["负责通用 Agent 产品的任务规划与工具调用体验", "拆解用户场景，定义 Agent 能力边界", "跟进线上数据，持续优化任务完成率"],
                requirements: ["2026 届硕士优先，计算机或相关专业", "用过主流 Agent 产品，能说清它们的差异", "逻辑清晰，文档能力强"],
                notes: [],
                email: "join@zhixing.example", subject: "Agent 产品-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["做通用 Agent 产品，正好是你想要的方向", "北京团队，校招岗"], pool: .backfill(hoursAgo: 20)),
        JobPost(id: "n03", company: "跃迁科技", title: "大模型应用产品经理", city: "上海", type: "校招", grade: "26 届", role: "产品",
                directions: ["AIGC", "大模型平台"],
                duties: ["负责大模型在办公场景的落地，比如写作和总结", "梳理客户需求，转成可落地的产品方案", "和研发、算法一起推进上线"],
                requirements: ["2026 届本科及以上", "有 B 端产品或 AI 应用相关实习经历", "能独立写 PRD"],
                notes: ["base 上海徐汇，可提供住房补贴"],
                email: "hr@yueqian.example", subject: "姓名-学校-大模型应用产品", url: "https://www.xiaohongshu.com",
                highlights: ["大模型写作类应用，偏 AIGC", "上海，校招"], pool: .backfill(hoursAgo: 46)),
        JobPost(id: "n04", company: "云帆智能", title: "内容生成产品经理", city: "北京", type: "校招", grade: "26 届", role: "产品",
                directions: ["AIGC"],
                duties: ["负责文生图、文生视频产品的功能设计", "调研创作者需求，规划模板和工作流", "跟踪生成效果和用户留存数据"],
                requirements: ["2026 届本科及以上", "熟悉主流 AIGC 创作工具", "有内容平台实习经历优先"],
                notes: ["可以内推，邮件标题注明「小红书内推」"],
                email: "aigc@yunfan.example", subject: "小红书内推-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["做文生图、文生视频，AIGC 方向", "可以内推"], pool: .backfill(hoursAgo: 60)),
        JobPost(id: "n05", company: "光年互动", title: "AIGC 产品经理", city: "上海", type: "校招", grade: "26 届", role: "产品",
                directions: ["AIGC"],
                duties: ["负责游戏内 AIGC 能力的产品化，比如 AI 捏脸和剧情生成", "和美术、算法一起打磨生成效果", "设计用户反馈和评测机制"],
                requirements: ["2026 届本科及以上", "爱玩游戏，对 AIGC 在游戏里的应用有想法"],
                notes: [],
                email: "campus@guangnian.example", subject: "AIGC 产品-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["游戏里的 AIGC 应用", "上海，校招"], pool: .backfill(hoursAgo: 78)),
        JobPost(id: "n06", company: "拾光科技", title: "AI 产品经理", city: "上海", type: "校招", grade: "26 届", role: "产品",
                directions: ["Agent", "AIGC"],
                duties: ["负责 AI 助手产品的对话体验和记忆能力", "设计多轮对话里的工具调用流程", "分析用户反馈，推动模型迭代"],
                requirements: ["2026 届本科及以上", "对 AI 助手类产品有深度体验", "有产品或运营实习经历"],
                notes: ["先笔试再面试，笔试题会发到邮箱"],
                email: "hr@shiguang.example", subject: "姓名-学校-AI 产品", url: "https://www.xiaohongshu.com",
                highlights: ["做 AI 助手，涉及 Agent 工具调用", "上海，校招"], pool: .backfill(hoursAgo: 100)),
        JobPost(id: "n07", company: "灵犀智能", title: "Agent 平台产品经理", city: "北京", type: "校招", grade: "26 届", role: "产品",
                directions: ["Agent", "大模型平台"],
                duties: ["负责企业级 Agent 搭建平台的功能规划", "设计工作流编排和插件接入", "支持重点客户落地"],
                requirements: ["2026 届硕士优先", "有开发背景或懂基本的 API 概念", "沟通能力强"],
                notes: [],
                email: "agent@lingxi.example", subject: "Agent 平台-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["Agent 搭建平台，偏 B 端", "北京，校招"], pool: .backfill(hoursAgo: 120)),
        JobPost(id: "n08", company: "若水科技", title: "AI 搜索产品经理", city: "北京", type: "校招", grade: "26 届", role: "产品",
                directions: ["AIGC", "AI 搜索"],
                duties: ["负责 AI 搜索的答案生成和引用体验", "设计搜索结果的追问和多轮交互", "跟踪满意度和点击数据"],
                requirements: ["2026 届本科及以上", "对搜索和信息获取产品有兴趣", "数据分析能力好"],
                notes: [],
                email: "search@ruoshui.example", subject: "AI 搜索产品-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["AI 搜索的答案生成，偏 AIGC", "北京，校招"], pool: .backfill(hoursAgo: 150)),
        JobPost(id: "n09", company: "白鲸智能", title: "AI 产品经理实习生", city: "上海", type: "实习", grade: "每周 4 天", role: "产品",
                directions: ["AIGC"],
                duties: ["协助产品经理做竞品分析和需求整理", "参与 AI 写作功能的设计和测试", "整理用户反馈"],
                requirements: ["2026、2027 届在校生", "每周至少 4 天，实习 3 个月以上"],
                notes: ["表现好可以转正"],
                email: "intern@baijing.example", subject: "实习-姓名-学校-到岗时间", url: "https://www.xiaohongshu.com",
                highlights: ["AI 写作功能，AIGC 方向", "可以转正"], pool: .backfill(hoursAgo: 30)),
        JobPost(id: "n10", company: "知行 AI", title: "Agent 产品实习生", city: "北京", type: "实习", grade: "每周 4 天", role: "产品",
                directions: ["Agent"],
                duties: ["参与 Agent 产品的需求调研和评测", "整理 bad case，推动效果优化"],
                requirements: ["在校生，每周至少 4 天", "用过 2 个以上 Agent 产品"],
                notes: [],
                email: "intern@zhixing.example", subject: "Agent 实习-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["Agent 方向实习", "北京"], pool: .backfill(hoursAgo: 52)),
        JobPost(id: "n11", company: "北斗星图", title: "大模型平台产品经理", city: "深圳", type: "社招", grade: "1–3 年", role: "产品",
                directions: ["大模型平台"],
                duties: ["负责模型训练和部署平台的产品规划", "对接内部算法团队，提升研发效率"],
                requirements: ["1–3 年 B 端或平台产品经验", "了解模型训练和推理的基本流程"],
                notes: [],
                email: "hr@beidou.example", subject: "平台产品-姓名-年限", url: "https://www.xiaohongshu.com",
                highlights: ["大模型平台方向", "深圳，社招"], pool: .backfill(hoursAgo: 40)),
        JobPost(id: "n12", company: "青藤数据", title: "AI 数据运营", city: "杭州", type: "校招", grade: "26 届", role: "运营",
                directions: ["数据", "AIGC"],
                duties: ["负责大模型训练数据的标注规范和质检", "和算法一起分析数据问题"],
                requirements: ["2026 届本科及以上", "细心，有数据处理经验"],
                notes: [],
                email: "hr@qingteng.example", subject: "数据运营-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["大模型数据方向", "杭州，校招"], pool: .backfill(hoursAgo: 70)),

        // —— 算法实习（演示「找算法实习」用）——
        JobPost(id: "a01", company: "星图智能", title: "大模型算法实习生", city: "北京", type: "实习", grade: "每周 4 天", role: "算法",
                directions: ["大模型", "LLM", "AI"],
                duties: ["参与大模型后训练，包括 SFT 和 RLHF 数据构建", "跑评测、分析 bad case，推动模型效果迭代"],
                requirements: ["硕士在读优先，计算机、数学相关专业", "熟悉 PyTorch，读过主流大模型论文", "每周至少 4 天，实习 3 个月以上"],
                notes: ["表现好可转正"],
                email: "llm-intern@xingtu.example", subject: "大模型实习-姓名-学校-到岗时间", url: "https://www.xiaohongshu.com",
                highlights: ["大模型后训练方向", "可转正"], pool: .backfill(hoursAgo: 20)),
        JobPost(id: "a02", company: "远帆科技", title: "推荐算法实习生", city: "上海", type: "实习", grade: "每周 4 天", role: "算法",
                directions: ["推荐", "AI"],
                duties: ["负责内容推荐的召回和排序策略", "做线上 AB 实验并分析数据"],
                requirements: ["熟悉常见推荐模型", "会 Python 和 SQL", "每周至少 4 天"],
                notes: [],
                email: "rec-intern@yuanfan.example", subject: "推荐实习-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["推荐召回和排序", "上海"], pool: .backfill(hoursAgo: 46)),
        JobPost(id: "a03", company: "澜舟智能", title: "多模态算法实习生", city: "杭州", type: "实习", grade: "每周 5 天", role: "算法",
                directions: ["多模态", "大模型", "AI"],
                duties: ["参与图文多模态模型的训练和评测", "构建多模态指令数据"],
                requirements: ["熟悉 CLIP、视觉语言模型", "有顶会论文或竞赛经历优先"],
                notes: ["可远程两周后到岗"],
                email: "mm-intern@lanzhou.example", subject: "多模态实习-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["图文多模态模型", "有论文或竞赛优先"], pool: .backfill(hoursAgo: 96)),

        // —— 之后陆续出现的新帖子（定时检查时发现）——
        JobPost(id: "f01", company: "晨曦智能", title: "AI 产品经理 · 多模态方向", city: "上海", type: "校招", grade: "26 届", role: "产品",
                directions: ["AIGC", "多模态"],
                duties: ["负责多模态生成能力的产品规划，比如图文和视频理解", "设计创作者工具里的 AI 功能", "和算法一起定义评测集"],
                requirements: ["2026 届本科及以上", "对多模态模型有了解，做过相关项目优先", "有好的审美"],
                notes: ["12 月 15 日前投递，简历请附作品"],
                email: "campus@chenxi.example", subject: "姓名-学校-多模态产品", url: "https://www.xiaohongshu.com",
                highlights: ["多模态生成，属于 AIGC 方向", "要求有好的审美和相关项目"], pool: .fresh),
        JobPost(id: "f02", company: "远山 AI", title: "Agent 产品经理", city: "北京", type: "校招", grade: "26 届", role: "产品",
                directions: ["Agent"],
                duties: ["负责编程 Agent 的产品体验", "设计任务拆解、执行和回滚的交互", "跟进开发者社区反馈"],
                requirements: ["2026 届本科及以上，计算机相关专业优先", "会写代码，用过 AI 编程工具"],
                notes: [],
                email: "hr@yuanshan.example", subject: "Agent 产品-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["编程 Agent，正好是 Agent 方向", "需要会写代码"], pool: .fresh),
        JobPost(id: "f03", company: "繁星科技", title: "AIGC 产品经理", city: "上海", type: "校招", grade: "26 届", role: "产品",
                directions: ["AIGC"],
                duties: ["负责 AI 音乐生成产品的功能设计", "和音乐人、算法一起打磨生成效果"],
                requirements: ["2026 届本科及以上", "懂一点乐理或做过音乐相关项目优先"],
                notes: ["可以内推"],
                email: "aigc@fanxing.example", subject: "AIGC 产品-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["AI 音乐生成，AIGC 方向", "可以内推"], pool: .fresh),
        JobPost(id: "f04", company: "赤兔智能", title: "AI 产品实习生", city: "北京", type: "实习", grade: "每周 4 天", role: "产品",
                directions: ["Agent", "AIGC"],
                duties: ["参与 AI 助手的功能设计和评测"],
                requirements: ["在校生，每周至少 4 天"],
                notes: [],
                email: "intern@chitu.example", subject: "实习-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["AI 助手方向实习", "北京"], pool: .fresh),
        JobPost(id: "f05", company: "澄明科技", title: "大模型应用产品经理", city: "北京", type: "校招", grade: "26 届", role: "产品",
                directions: ["AIGC", "Agent", "大模型平台"],
                duties: ["负责教育场景的大模型应用，比如 AI 批改和答疑", "设计学习路径里的 Agent 辅导流程"],
                requirements: ["2026 届本科及以上", "对教育产品有兴趣"],
                notes: [],
                email: "hr@chengming.example", subject: "姓名-学校-大模型应用", url: "https://www.xiaohongshu.com",
                highlights: ["教育场景的大模型应用", "北京，校招"], pool: .fresh),
        JobPost(id: "a04", company: "云栖智能", title: "Agent 算法实习生", city: "北京", type: "实习", grade: "每周 4 天", role: "算法",
                directions: ["Agent", "大模型", "AI"],
                duties: ["研究大模型的工具调用和多步规划", "搭建 Agent 评测集"],
                requirements: ["熟悉大模型推理和 Prompt 工程", "有 Agent 相关项目优先"],
                notes: [],
                email: "agent-intern@yunqi.example", subject: "Agent 实习-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["Agent 规划和工具调用", "有项目经验优先"], pool: .fresh),
        JobPost(id: "a05", company: "深蓝视觉", title: "CV 算法实习生", city: "深圳", type: "实习", grade: "每周 4 天", role: "算法",
                directions: ["CV", "多模态", "AI"],
                duties: ["负责视频理解模型的训练和部署", "优化模型推理速度"],
                requirements: ["熟悉检测、分割等常见视觉任务", "会 C++ 优先"],
                notes: ["实习期至少 4 个月"],
                email: "cv-intern@shenlan.example", subject: "CV 实习-姓名-学校", url: "https://www.xiaohongshu.com",
                highlights: ["视频理解方向", "会 C++ 优先"], pool: .fresh),
    ]
}
