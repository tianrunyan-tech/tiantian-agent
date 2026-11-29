# 天天的个人助理 · Agent 架构说明

一个跑在 iPhone 上的通用私人 Agent。用户在对话里说出想做的事，Agent 理解意图、调用工具完成，并在之后的日子里主动跟进。
当前开放的场景：
- **健身**：从 B 站收藏夹里挑跟练视频 → 建训练目标 → 每天到点提醒 → 打卡 → 记录感受。
- **找工作**：问清还不知道的类型、城市、方向（再留一句「还有什么想法」）→ 建求职跟进（岗位、类型、城市、方向、公司偏好 + 用原话记的「其他要求」；确认语里「要找什么」由模型写，其余由代码拼）→ 默认先找最近两周发布的岗位 → 每天定时看小红书新发的招聘帖，有符合的推送到对话 → 已投递 / 不合适，不合适的原因记进记忆，之后少推这类。

下一步场景：租房（对话里已能识别并记下需求，能力还没开放）。

---

## 1. 一句话架构

```
用户事件 ──▶ AgentController ──▶ AgentBrain（ReAct 循环）──▶ LLMClient ──▶ 模型
                 │                     │  ▲
                 │                     ▼  │ 工具结果
                 │               ToolRegistry ──▶ AgentActions ──▶ AppStore（数据）──▶ 界面
                 │
                 └──▶ ReminderEngine（定时、主动）──▶ ReminderWriter ──▶ 模型
                           └──▶ JobMonitor（定时检查招聘帖）──▶ JobPushWriter ──▶ 模型
```

- **模型负责判断**：理解意图、选视频、决定问什么、什么时候建目标 / 跟进、记住什么、岗位卡上写哪两条匹配点。
- **代码负责兑现**：所有改数据、放卡片、定时提醒、打卡计数、招聘帖的检查去重和岗位状态都由代码执行，模型只能通过工具间接操作。
- **提示词与代码分离**：所有提示词是 `Prompts/` 下的 .md 文件，改语气、改流程不用碰 Swift。

---

## 2. 架构选型：为什么自己写，而不是用 Agent 框架

| 选项 | 结论 | 原因 |
|---|---|---|
| LangChain / LangGraph / CrewAI 等 | 不用 | 都是 Python / TypeScript 框架，iOS 端用不了；要用就得多搭一个后端服务，链路变长，演示和调试成本都更高。 |
| OpenAI Agents SDK / Claude Agent SDK | 不用 | 同上，没有 Swift 版本；而且我们需要的能力（工具调用 + 循环）它们帮不上太多。 |
| **原生函数调用 + 自己写 ReAct 循环** | **采用** | Agent 的核心只有「模型想 → 调工具 → 看结果 → 再想」这一个循环，用模型原生的 function calling 实现，`AgentBrain.swift` 不到 150 行。 |

**我们用的就是 ReAct 模式**（Reasoning + Acting）。不需要框架，是因为现在的模型原生支持工具调用，ReAct 循环本身很简单：

1. 模型看到上下文和用户消息，决定是直接回答还是调用工具（Reason）
2. App 执行工具（Act），把结果作为 tool 消息回传（Observe）
3. 模型根据结果继续，直到不再调用工具

**什么时候该引入框架**：场景多到 10 个以上、需要多个 Agent 协作（比如一个负责找工作、一个负责改简历）、需要可视化编排或复杂的状态机回滚时，再把 Agent 移到后端，用 LangGraph 之类的框架。现在 2 个场景，一个循环 + 场景手册就够了，自己写反而更透明、更好调。

**为什么是「场景手册」而不是「每个场景一个 Agent」**：场景之间共享人设、记忆、目标和提醒，拆成多个 Agent 会让记忆和上下文割裂。一个 Agent + 按场景切换手册（类似 Muse 的 skills），既共享上下文，又保持各场景规则独立。

---

## 3. 目录结构

```
TiantianAgent/
├─ App/                        入口与配置
│  ├─ TiantianAgentApp.swift     App 入口、根视图、定时驱动主动行为、确认弹窗、底部 Tab
│  └─ Secrets.swift              模型 Key 和模型名（.gitignore，不提交）
│
├─ Agent/                      ★ Agent 本体
│  ├─ Runtime/                   运行时
│  │  ├─ AgentController.swift     界面调用 Agent 的唯一入口（事件路由）
│  │  ├─ AgentBrain.swift          ReAct 循环：请求模型 → 执行工具 → 回传结果
│  │  └─ LLMClient.swift           和模型通信的唯一出口（OpenRouter）
│  ├─ Context/                   上下文工程
│  │  ├─ ContextBuilder.swift      拼 system prompt 和每轮的 <context>
│  │  └─ PromptLibrary.swift       读取 Prompts/ 下的 .md 和 tools.json
│  ├─ Tools/                     工具
│  │  ├─ ToolRegistry.swift        工具定义 + 「模型调用 → 动作」分发
│  │  ├─ AgentActions.swift        动作执行者：说话、放卡片、出选项
│  │  ├─ GoalActions.swift         目标的增删改
│  │  └─ JobActions.swift          求职跟进的增删改、找最近岗位、岗位状态、不合适原因
│  ├─ Memory/                    记忆
│  │  ├─ MemoryStore.swift         长期记忆读写检索 + 日记
│  │  └─ MemoryUpkeep.swift        后台记忆整理（每天一次）
│  ├─ Proactive/                 主动行为
│  │  ├─ ReminderEngine.swift      到点提醒、打卡、推迟、跳过（确定性逻辑）
│  │  ├─ ReminderWriter.swift      让模型写提醒文案，失败用模板兜底
│  │  └─ JobMonitor.swift          定时检查招聘帖并推送；岗位卡和详情页上的按钮
│  └─ Scenarios/
│     └─ Scenario.swift            场景注册表（目前：健身、找工作）
│
├─ Prompts/                    ★ 提示词（纯文本，改了重新运行即生效）
│  ├─ Core/                      所有场景通用
│  │  ├─ SOUL.md                   人设
│  │  └─ AGENTS.md                 工作方式：App 怎么运作、怎么判断场景、记忆、说话方式、分寸
│  ├─ Scenarios/                 场景手册
│  │  ├─ fitness.chat.md           健身：对话流程、训练感受
│  │  ├─ fitness.reminder.md       健身：到点提醒写法（语气样板、结构、里程碑）
│  │  ├─ jobSearch.chat.md         找工作：怎么问条件、建跟进、什么时候找最近的、不合适的原因
│  │  └─ jobSearch.reminder.md     找工作：推送岗位卡上的 2 条匹配点怎么写
│  ├─ Background/                后台任务
│  │  ├─ REMINDER.md               到点提醒的通用规则
│  │  └─ MEMORY_UPKEEP.md          后台记忆整理
│  └─ Tools/
│     └─ tools.json                给模型的 22 个工具定义
│
├─ State/                      数据与状态
│  ├─ AppStore.swift             唯一数据源，自动存盘
│  ├─ Models.swift               对话、目标、记忆等数据结构
│  ├─ JobModels.swift            求职跟进、招聘帖、岗位状态
│  └─ JSONValue.swift            任意 JSON 的类型安全表示
├─ Integrations/               外部系统
│  ├─ BilibiliFavorites.swift    B 站收藏夹：扫码登录（已登录过就直接读）+ 读收藏（标题、封面、时长、UP 主、简介）
│  ├─ FavoritesLibrary.swift     健身视频来源：连接后是 B 站真实视频，没连接是 6 个示例视频
│  ├─ XiaohongshuJobs.swift      小红书招聘帖（目前是模拟数据）
│  └─ Notifications.swift        iOS 系统通知
├─ UI/                         界面（Agent 的「身体」，不含业务判断）
│  ├─ Design/                    设计 token、字体、通用组件
│  └─ Screens/                   对话（含岗位卡）、目标、目标详情、挑视频、跟进详情、岗位详情
├─ Utilities/TimeUtil.swift    日期时间、连续天数、口语化时间
└─ Resources/Fonts/            Plus Jakarta Sans、Noto Sans SC
```

每个 Swift 文件顶部都有统一格式的说明：所在层、职责、相关文件。

---

## 4. 一次对话是怎么跑的

以用户说「最近想减脂」为例：

1. **ChatView** 把文字交给 `AgentController.send()`，对话里先显示用户气泡。
2. **AgentBrain** 往对话历史里追加一条 user 消息，内容是 `<context>`（实时状态）加上用户原话。
3. 带上 system prompt（SOUL + AGENTS + 场景手册）和 22 个工具请求模型。
4. 模型判断这是健身场景，按 `fitness.chat.md` 的流程，发现还没连小红书，于是说一句话，然后调用 `show_connect_card`。
5. **ToolRegistry** 把调用分发给 `AgentActions.showConnectCard()`，卡片先暂存，工具结果「已显示，请等用户操作」回传给模型。
6. 模型不再调工具，这一轮结束。暂存的卡片放到文字下面。
7. 用户点「一键连接」后，`AgentController.connect()` 完成连接，再以「【App 事件】已连接」的形式开始新一轮。

**卡片暂存**：模型常常先调工具、最后才说话。如果卡片先出、文字后插到上面，卡片会在用户手指下跳动。所以一轮进行中卡片先暂存，结束后统一放出（`AppStore.holdCards`）。

---

## 5. 上下文工程

模型每次看到的内容，从稳定到多变排列：

| 部分 | 来源 | 位置 | 变化频率 |
|---|---|---|---|
| 人设 | `Prompts/Core/SOUL.md` | system | 不变 |
| 工作方式 | `Prompts/Core/AGENTS.md` | system | 不变 |
| 场景手册 | `<场景>.chat.md`（怎么判断用哪份写在 AGENTS.md） | system | 不变 |
| 工具清单 | `Prompts/Tools/tools.json` | tools | 不变 |
| 实时状态 | `ContextBuilder.context()` | 每条用户消息前 | 每轮 |
| 对话历史 | `AppStore.state.apiHistory` | messages | 只追加 |

- **不变的放前面、变化的放后面**：system 和 tools 每次逐字节相同，可以命中提示词缓存，省钱也更快。
- **实时状态放进用户消息，而不是改 system**：包括当前时间、连接状态、目标与进度、求职跟进（条件、待投递 / 已投递数、说过的不合适原因、等原因的岗位）、USER.md、MEMORY.md、HEARTBEAT.md、今天的日记。

---

## 6. 记忆

参考 Meta Muse / nanoMuse 的「记忆即文件」设计。

| 「文件」 | 内容 | 谁写 |
|---|---|---|
| USER.md | 天天是谁（作息、身体、住处、偏好） | Agent 用 `memory_write(kind=user)` |
| MEMORY.md | 约定、经验，以及还没开放场景的需求 | Agent 用 `memory_write(kind=note)` |
| HEARTBEAT.md | Agent 的例行任务（由目标和求职跟进自动生成） | 代码 |
| 日记 | 每天发生了什么（建目标、提醒、打卡、跳过、感受、检查招聘帖、投递、不合适） | 代码自动记，保留 60 天 |

- **每条记忆带出处**：天天说的 / 推断 / 天天改过，外加日期和把握程度。
- **天天说的优先**：模型不能用推断覆盖天天亲口说的（`MemoryStore.memoryUpdate` 里代码拦截）。
- **先查再答**：问到以前的事、日期、偏好，先看上下文，不够再用 `memory_search` 查日记。
- **后台整理**：`MemoryUpkeep` 每天第一次打开 App 时跑一次，只合并、删除、确认「推断」类记忆，从不动天天说的。

---

## 7. 工具（22 个）

| 类别 | 工具 | 说明 |
|---|---|---|
| 展示 | `ask_options` | 气泡里放 2–3 个选项 |
| 展示 | `ask_questions` | 一个气泡里问 1–3 个问题；全部选完后答案合成一条消息发出，也可以直接打字回答 |
| 展示 | `show_goal_card` | 显示目标卡 |
| 目标 | `create_goal` / `update_goal` / `delete_goal` | 删除需天天在弹窗里确认 |
| 目标 | `get_progress` | 连续天数、累计次数、最近 14 天 |
| 记忆 | `memory_write` / `memory_update` / `memory_forget` / `memory_search` | 见第 6 节 |
| 健身 | `show_connect_card` / `search_favorites` / `show_video_results` | B 站收藏夹 |
| 健身 | `record_feeling` | 记录练后感受 |
| 找工作 | `create_job_tracking` / `update_job_tracking` / `delete_job_tracking` | 求职跟进；删除需天天确认 |
| 找工作 | `search_recent_jobs` | 找最近 N 天发布的符合岗位，放进「待投递」（只在天天要求时） |
| 找工作 | `show_tracking_card` | 显示跟进卡 |
| 找工作 | `set_job_status` | 天天在对话里说点错了 / 已经投了时改岗位状态 |
| 找工作 | `record_job_feedback` | 记下某个岗位不合适的原因（同时写进记忆） |

- **展示类工具**会返回「已显示，请结束本轮」，让模型等用户操作；用户操作后 App 以「【App 事件】」开头的消息继续。
- **终结类工具**（`ToolDefs.endsTurn`：`show_connect_card`、`show_video_results`、`ask_questions`、`create_goal`、`create_job_tracking`、`search_recent_jobs`、`record_job_feedback`）：卡片前那句话是产品定稿的文案，由工具自己说（连接卡只让模型填需求词，结果卡让模型按定稿句式填 `summary`），执行完立刻结束本轮，不再请求模型。这样文案一字不差、顺序固定，模型也没机会在卡片后面多补一句话。
- **参考写法，而不是死文案**：找工作场景里，问条件、改条件后的回复由模型来写，手册（`jobSearch.chat.md`）给的是产品定好的「参考写法」：能复用的句子直接复用，按天天的情况改，但不加参考里没有的东西。这样语气一致、不啰嗦，又能跟着用户的话走（比如用户说了「兼职」「远程」就不再问）。工具只负责把事实（条件摘要、检查时间）返回给模型。
- **固定格式的消息用「混合」**：建跟进的确认语格式固定（加粗、分段、检查时间），只靠提示词模型做不稳定。所以模型只写「要找什么」那一句（`summary`），开头、加粗、后两段由代码拼。所有助理消息在显示前统一去掉中文和中文之间的空格（`AgentActions.tidy`）。
- **加粗是通用规则**（`AGENTS.md`）：尽量少用，只在两种情况下加：创建或修改目标、跟进时需要天天确认我们理解对了的信息（要找的内容、定下来的条件和时间；日常沟通里顺带说的时间不加粗），或者问一个很关键的问题时加粗关键的那几个字；一条最多一两处，数字进度、客套话不加粗。代码里的定稿文案也按这条来（建目标、建跟进时的关键信息）。气泡里用 `**…**` 表示加粗。
- **推理强度**：对话轮用 `medium`（要判断用户说过什么、该问什么），后台任务（提醒文案、岗位匹配点、记忆整理）用 `low`。
- **App 直接说的固定文案**：连上小红书后的「连上啦～我去翻翻你的 N 条收藏，稍等哦！」由代码立刻发出，填补搜索收藏的几秒等待。岗位卡上点「我已投递」「不合适」时的回复也由代码直接发出（`JobMonitor.swift`），不经过模型。
- **修改计划（J6）**：跟进详情点「修改计划」回到对话，输入框上方出现引用条（`AppStore.quote`），天天发的下一条消息带着「【引用】…tracking_id」交给 Agent，直接改那条跟进。
- **系统问题**（连不上模型等）和「已连接 B 站收藏夹」一样，是对话里的一行小提示，不用虚线框（虚线框只给选项）。
- **敏感操作**（删除目标、删除跟进）由 App 弹系统确认框，不靠模型自觉。天天点取消，工具就返回「取消了」，模型照常继续。

---

## 8. 主动行为（Agent 主动找人）

- **触发**：`ReminderEngine.tick()` 每 20 秒、以及 App 回到前台时检查；App 在后台时靠系统通知。
- **提前 5 分钟**：目标里存的是练习时间，提醒和系统通知在练习时间前 5 分钟发出（`TimeUtil.remindLead`）。
- **确定性部分由代码负责**：几点提醒、今天练哪个视频、打卡、推迟 30 分钟、今天跳过、连续天数怎么算。
- **文案交给模型**：`ReminderWriter` 用「REMINDER.md 通用规则 + `<场景>.reminder.md`」作为 system，今天的真实数据作为输入，让模型写提醒。数字只能用给的。
- **兜底**：请求失败或 25 秒没回来，就用同样结构的模板，保证提醒一定准时出现。
- **节点**：连续 3 / 7 / 14 / 21 / 30 / 50 / 100 天时多鼓励一句；第一天、断了之后回来、推迟后再提醒各有写法。

### 找工作：定时检查招聘帖（`JobMonitor.swift`）

- **触发**：跟在 `ReminderEngine.tick()` 后面。每个跟进有检查时间（默认 09:00、14:00、19:00）；到了最近一个检查时间、且上次检查早于它，就检查一次。错过的检查（比如 App 没打开）在下次打开时补一次，不会连发。
- **岗位从哪来**：`Integrations/JobService.swift` 调本地岗位搜索服务 `Server/job_service.py`（127.0.0.1:8790）。服务复用 xhs-job-monitor：按条件拼搜索词 → `xhs` CLI 按最新搜小红书 → 读帖子 → 模型判断是不是真实招聘帖、符不符合条件（`Server/xhs_extract.py`；帖子没提到的不算冲突）→ 返回岗位。提取结果按 note_id + 条件缓存在 `Server/.cache/`。找到的真实岗位存在 `AppState.remotePosts`。服务没开或小红书没登录时，退回示例数据（`XiaohongshuJobs.swift`），并记进日记。
- **先找最近两周的**：建跟进时只登记（`backfillDays`），`startBackfills` 马上调搜索服务（要几分钟），找完把岗位放进「待投递」，再发「已经帮你找好了最近两周新发布的岗位…」+ 跟进卡。等待期间跟进详情显示「正在找…」，<context> 里也会告诉模型还在找。
- **代码负责**：找符合条件、没推过的帖子，放进「待投递」，推送「时间戳 + 定稿开场 + 岗位卡」，写日记，并用 `recordAppTurn` 把这次推送补进对话历史，模型之后聊天时知道推过什么。
- **模型只写 2 条匹配点**：`JobPushWriter` 用 `jobSearch.reminder.md` 作为 system，输入天天的条件、说过的不合适原因、记忆和帖子全文。比如天天说过不想要需要作品集的岗位，下一条推送会写「不要求作品集」。失败或 25 秒没回来，用帖子自带的要点兜底。
- **岗位状态**：待投递 / 已投递 / 不合适。对话里的岗位卡和岗位详情页读的是同一份状态。状态的确认都由 Agent 在对话里说，页面上不放提示、状态条和撤销按钮：详情页点「我已投递」「不合适」会回到对话，走和岗位卡一样的流程；想撤销就在对话里说，模型用 `set_job_status` 改回来。
- **岗位卡的按钮**：收起时只有「展开详情」；展开后底部「不合适」|「我已投递」二选一，选过之后按钮消失。
- **等原因时不推新岗位**：点了「不合适」、App 问了原因之后，天天说话前（最多 30 分钟，`JobMonitorTiming.reasonWait`）不推新岗位和「找好了」的消息，免得插在问题和回答中间；没推的检查之后补上。
- **不合适 → 记忆**：对话里点「不合适」，App 直接问原因；天天说了原因，模型调 `record_job_feedback`，原因记在岗位上并写进 MEMORY.md，之后的匹配点和推荐都会参考。

---

## 9. 加一个新场景（以租房为例）

找工作就是按这个步骤加进来的，可以对照着看。

1. `Agent/Scenarios/Scenario.swift` 里加 `case rental`，写好 `name`（租房）和 `trigger`（什么需求算这个场景）。
2. 写 `Prompts/Scenarios/rental.chat.md`（对话流程）和 `rental.reminder.md`（主动推送怎么写）。文件名要全局唯一，因为打包后 Prompts 下的文件会被放平。
3. 在 `tools.json` 里加这个场景的工具，在 `ToolRegistry` 里接上实现；动作写在 `Agent/Tools/<场景>Actions.swift`。卡片前要说定稿文案的工具，放进 `ToolDefs.endsTurn`，文案由工具自己说。
4. 需要新数据的话，新建 `State/<场景>Models.swift`，在 `AppState` 里加字段，并在 `AppState.init(from:)` 里用 `decodeIfPresent` 加一行，老数据也能读。
5. 需要定时主动做事的话，在 `Agent/Proactive/` 加一个 monitor，挂在 `ReminderEngine.tick()` 后面。
6. 在 `ContextBuilder.context()` 里把这个场景的实时状态放进 `<context>`。
7. 把 `AGENTS.md`「场景」一节里「还没开放的场景」中的租房去掉。

人设、记忆、提醒机制、对话界面都不用动。

---

## 10. 运行

1. 用 Xcode 打开 `TiantianAgent.xcodeproj`，选 iPhone 模拟器，按 ⌘R。
2. 模型配置在 `TiantianAgent/App/Secrets.swift`（OpenRouter 的 Key 和模型名）。这个文件不进 git；新拉下来的代码先执行 `cp Secrets.example.swift TiantianAgent/App/Secrets.swift`，再填入自己的 Key。
3. 改提示词：直接改 `TiantianAgent/Prompts/` 下的 .md 文件，重新运行即可。

## 11. 已知限制

- **B 站收藏夹**：点「一键连接」后连接卡上显示 B 站登录二维码，天天用 B 站 App 扫码确认，App 读所有自建收藏夹（含私密的默认收藏夹），最多 300 个视频，存在 `AppState.favVideos`。登录 cookie 只在系统 cookie 存储里，App 不另存。用的是 B 站网页端非官方接口，可能会变；出错时连接卡回到「一键连接」并提示一行。收藏里的视频没有现成的「要点」，由模型在 `show_video_results` 的 `notes` 里按标题、简介、时长写。真机上没法扫自己屏幕上的二维码，之后要加「跳转 B 站 App 授权」或改成贴收藏夹链接。
- **B 站搜索**：收藏里合适的跟练视频不到 3 个时，模型用 `search_bilibili` 去 B 站搜（`/x/web-interface/wbi/search/type`，桌面浏览器 UA + 访客 cookie）。挑出的不到 3 个又没搜过，`show_video_results` 会报错让模型先搜；搜索失败也算搜过，不会反复重试。请求按 B 站网页的做法带 wbi 签名（`Bilibili.wbiSign`：nav 接口的 wbi_img 两个文件名打乱成 mixin key，参数排序后 md5 得 w_rid，key 缓存 6 小时）。实测：扫码登录后的会话能正常搜到；没登录的请求签名能通过，但会被风控要求人机验证（返回 v_voucher、结果为空），这时按「搜不到」处理。B 站改签名规则后可能失效。
- **目标描述**：目标详情页顶部的描述由模型在 `create_goal` / `update_goal` 的 `summary` 里写（总结需求 + 什么时候练、多久、提前提醒，不写视频全名）；改时间、频率、视频时必须一起传新的 summary。旧目标没有 summary 时按规则拼。
- **小红书**：招聘帖走本地搜索服务（见第 8 节），只在 Mac + 模拟器上能用；真机要把服务部署到后端，并换掉 `JobService.base`。服务还没读图片 OCR 和首条评论（xhs-job-monitor 支持），JD 只写在图片里的帖子会漏。
- **运行搜索服务**：`python3 Server/job_service.py`。前提是装了 xhs-job-monitor（`~/.claude/skills/xhs-job-monitor`），并且 `xhs login --qrcode` 登录过小红书。没登录时可以用 `--links <链接>` 跳过搜索、把给定帖子当搜索结果，测后面的流程。单条帖子试提取：`python3 Server/xhs_extract.py <链接>`。
- **岗位推送只在 App 打开时出现**：检查跑在 App 里，没有接系统通知；真实上线要放到后端定时检查，再发推送。
- **Key 打包在 App 里**：只适合演示，上线前要改成自己的后端转发。
- **对话历史没有压缩**：长期使用会越来越长。
- **记忆检索是关键词匹配**：记忆多了以后可以换成向量检索。
- **体积**：中文字体约 18MB，可以按用到的字做子集化。
- **中文段落排版**：SwiftUI 的 `Text` 多行中文会两端对齐，行内出现大空隙。跟进详情的描述用了 `ParagraphText`（UILabel，关掉断行策略）；别处如果也出现这个问题，换成它即可。
