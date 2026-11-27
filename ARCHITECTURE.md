# 天天的个人助理 · Agent 架构说明

一个跑在 iPhone 上的通用私人 Agent。用户在对话里说出想做的事，Agent 理解意图、调用工具完成，并在之后的日子里主动跟进。
当前开放的场景：**健身**（从小红书收藏里挑跟练视频 → 建训练目标 → 每天到点提醒 → 打卡 → 记录感受）。
下一步场景：找工作、租房（对话里已能识别并记下需求，能力还没开放）。

---

## 1. 一句话架构

```
用户事件 ──▶ AgentController ──▶ AgentBrain（ReAct 循环）──▶ LLMClient ──▶ 模型
                 │                     │  ▲
                 │                     ▼  │ 工具结果
                 │               ToolRegistry ──▶ AgentActions ──▶ AppStore（数据）──▶ 界面
                 │
                 └──▶ ReminderEngine（定时、主动）──▶ ReminderWriter ──▶ 模型
```

- **模型负责判断**：理解意图、选视频、决定问什么、什么时候建目标、记住什么。
- **代码负责兑现**：所有改数据、放卡片、定时提醒、打卡计数都由代码执行，模型只能通过工具间接操作。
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
│  │  └─ GoalActions.swift         目标的增删改
│  ├─ Memory/                    记忆
│  │  ├─ MemoryStore.swift         长期记忆读写检索 + 日记
│  │  └─ MemoryUpkeep.swift        后台记忆整理（每天一次）
│  ├─ Proactive/                 主动行为
│  │  ├─ ReminderEngine.swift      到点提醒、打卡、推迟、跳过（确定性逻辑）
│  │  └─ ReminderWriter.swift      让模型写提醒文案，失败用模板兜底
│  └─ Scenarios/
│     └─ Scenario.swift            场景注册表（目前：健身）
│
├─ Prompts/                    ★ 提示词（纯文本，改了重新运行即生效）
│  ├─ Core/                      所有场景通用
│  │  ├─ SOUL.md                   人设
│  │  ├─ AGENTS.md                 工作方式：App 怎么运作、记忆、说话方式、分寸
│  │  └─ SCENARIOS.md              场景路由：怎么判断用哪份手册
│  ├─ Scenarios/                 场景手册
│  │  ├─ fitness.chat.md           健身：对话流程、训练感受
│  │  └─ fitness.reminder.md       健身：到点提醒写法（语气样板、结构、里程碑）
│  ├─ Background/                后台任务
│  │  ├─ REMINDER.md               到点提醒的通用规则
│  │  └─ MEMORY_UPKEEP.md          后台记忆整理
│  └─ Tools/
│     └─ tools.json                给模型的 15 个工具定义
│
├─ State/                      数据与状态
│  ├─ AppStore.swift             唯一数据源，自动存盘
│  ├─ Models.swift               所有数据结构
│  └─ JSONValue.swift            任意 JSON 的类型安全表示
├─ Integrations/               外部系统
│  ├─ XiaohongshuLibrary.swift   小红书收藏夹（目前是模拟数据）
│  └─ Notifications.swift        iOS 系统通知
├─ UI/                         界面（Agent 的「身体」，不含业务判断）
│  ├─ Design/                    设计 token、字体、通用组件
│  └─ Screens/                   对话、目标、目标详情、挑视频
├─ Utilities/TimeUtil.swift    日期时间、连续天数、中文时间解析
└─ Resources/Fonts/            Plus Jakarta Sans、Noto Sans SC
```

每个 Swift 文件顶部都有统一格式的说明：所在层、职责、相关文件。

---

## 4. 一次对话是怎么跑的

以用户说「最近想减脂」为例：

1. **ChatView** 把文字交给 `AgentController.send()`，对话里先显示用户气泡。
2. **AgentBrain** 往对话历史里追加一条 user 消息，内容是 `<context>`（实时状态）加上用户原话。
3. 带上 system prompt（SOUL + AGENTS + 场景手册）和 15 个工具请求模型。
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
| 场景手册 | `SCENARIOS.md` + `<场景>.chat.md` | system | 不变 |
| 工具清单 | `Prompts/Tools/tools.json` | tools | 不变 |
| 实时状态 | `ContextBuilder.context()` | 每条用户消息前 | 每轮 |
| 对话历史 | `AppStore.state.apiHistory` | messages | 只追加 |

- **不变的放前面、变化的放后面**：system 和 tools 每次逐字节相同，可以命中提示词缓存，省钱也更快。
- **实时状态放进用户消息，而不是改 system**：包括当前时间、连接状态、目标与进度、USER.md、MEMORY.md、HEARTBEAT.md、今天的日记。

---

## 6. 记忆

参考 Meta Muse / nanoMuse 的「记忆即文件」设计。

| 「文件」 | 内容 | 谁写 |
|---|---|---|
| USER.md | 天天是谁（作息、身体、住处、偏好） | Agent 用 `memory_write(kind=user)` |
| MEMORY.md | 约定、经验，以及还没开放场景的需求 | Agent 用 `memory_write(kind=note)` |
| HEARTBEAT.md | Agent 的例行任务（由目标自动生成） | 代码 |
| 日记 | 每天发生了什么（建目标、提醒、打卡、跳过、感受） | 代码自动记，保留 60 天 |

- **每条记忆带出处**：天天说的 / 推断 / 天天改过，外加日期和把握程度。
- **天天说的优先**：模型不能用推断覆盖天天亲口说的（`MemoryStore.memoryUpdate` 里代码拦截）。
- **先查再答**：问到以前的事、日期、偏好，先看上下文，不够再用 `memory_search` 查日记。
- **后台整理**：`MemoryUpkeep` 每天第一次打开 App 时跑一次，只合并、删除、确认「推断」类记忆，从不动天天说的。

---

## 7. 工具（15 个）

| 类别 | 工具 | 说明 |
|---|---|---|
| 展示 | `ask_options` | 气泡里放 2–3 个选项 |
| 展示 | `ask_questions` | 一个气泡里问 1–3 个问题；全部选完后答案合成一条消息发出，也可以直接打字回答 |
| 展示 | `show_goal_card` | 显示目标卡 |
| 目标 | `create_goal` / `update_goal` / `delete_goal` | 删除需天天在弹窗里确认 |
| 目标 | `get_progress` | 连续天数、累计次数、最近 14 天 |
| 记忆 | `memory_write` / `memory_update` / `memory_forget` / `memory_search` | 见第 6 节 |
| 健身 | `show_connect_card` / `search_favorites` / `show_video_results` | 小红书收藏 |
| 健身 | `record_feeling` | 记录练后感受 |

- **展示类工具**会返回「已显示，请结束本轮」，让模型等用户操作；用户操作后 App 以「【App 事件】」开头的消息继续。
- **终结类工具**（`ToolDefs.endsTurn`：`show_connect_card`、`show_video_results`、`ask_questions`、`create_goal`）：卡片前那句话是产品定稿的文案，由工具自己说（连接卡只让模型填需求词，结果卡让模型按定稿句式填 `summary`），执行完立刻结束本轮，不再请求模型。这样文案一字不差、顺序固定，模型也没机会在卡片后面多补一句话。
- **App 直接说的固定文案**：连上小红书后的「连上啦～我去翻翻你的 N 条收藏，稍等哦！」由代码立刻发出，填补搜索收藏的几秒等待。
- **敏感操作**（删除目标）由 App 弹系统确认框，不靠模型自觉。天天点取消，工具就返回「取消了」，模型照常继续。

---

## 8. 主动行为（Agent 主动找人）

- **触发**：`ReminderEngine.tick()` 每 20 秒、以及 App 回到前台时检查；App 在后台时靠系统通知。
- **提前 5 分钟**：目标里存的是练习时间，提醒和系统通知在练习时间前 5 分钟发出（`TimeUtil.remindLead`）。
- **确定性部分由代码负责**：几点提醒、今天练哪个视频、打卡、推迟 30 分钟、今天跳过、连续天数怎么算。
- **文案交给模型**：`ReminderWriter` 用「REMINDER.md 通用规则 + `<场景>.reminder.md`」作为 system，今天的真实数据作为输入，让模型写提醒。数字只能用给的。
- **兜底**：请求失败或 25 秒没回来，就用同样结构的模板，保证提醒一定准时出现。
- **节点**：连续 3 / 7 / 14 / 21 / 30 / 50 / 100 天时多鼓励一句；第一天、断了之后回来、推迟后再提醒各有写法。

---

## 9. 加一个新场景（以找工作为例）

1. `Agent/Scenarios/Scenario.swift` 里加 `case jobSearch`，写好 `name`（找工作）和 `trigger`（什么需求算这个场景）。
2. 写 `Prompts/Scenarios/jobSearch.chat.md`（对话流程）和 `jobSearch.reminder.md`（跟进提醒怎么写）。
3. 在 `tools.json` 里加这个场景的工具（比如 `search_jobs`），在 `ToolRegistry` 里接上实现。
4. 需要新数据的话，在 `Models.swift` 加字段，并在 `AppState.init(from:)` 里加一行。
5. 把 `SCENARIOS.md` 里「还没开放的场景」中的找工作去掉。

人设、记忆、提醒机制、对话界面都不用动。

---

## 10. 运行

1. 用 Xcode 打开 `TiantianAgent.xcodeproj`，选 iPhone 模拟器，按 ⌘R。
2. 模型配置在 `TiantianAgent/App/Secrets.swift`（OpenRouter 的 Key 和模型名）。这个文件不进 git；新拉下来的代码先执行 `cp Secrets.example.swift TiantianAgent/App/Secrets.swift`，再填入自己的 Key。
3. 改提示词：直接改 `TiantianAgent/Prompts/` 下的 .md 文件，重新运行即可。

## 11. 已知限制

- **小红书**：授权和收藏夹读取是模拟的（`Integrations/XiaohongshuLibrary.swift`）。
- **Key 打包在 App 里**：只适合演示，上线前要改成自己的后端转发。
- **对话历史没有压缩**：长期使用会越来越长。
- **记忆检索是关键词匹配**：记忆多了以后可以换成向量检索。
- **体积**：中文字体约 18MB，可以按用到的字做子集化。
