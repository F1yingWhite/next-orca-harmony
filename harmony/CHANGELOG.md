# PodPilot (HarmonyOS) 更新日志 / Changelog

每次发布测试版或正式版前，请在对应版本号标题（如 `## [0.1.4] - YYYY-MM-DD`）下填写中英文更新说明。
发版脚本（`harmony:release` / `harmony:ship` / `agc:submit`）与应用内“关于”页会自动读取本文件。

后续发布请复制[中英文更新说明模板](./RELEASE_NOTES_TEMPLATE.md)，将新版本放在最前面。

## [0.1.30] - 2026-12-19

### 中文更新说明

- 新增“Bot”标签页二级聚合展示聊天 Session：点击 Bot 行右侧展开箭头可按需加载并折叠/展开该 Bot 下的历史与进行中对话（默认优先展示活跃对话），点击任意二级对话直达对应聊天（#33）。
- 修复待我处理动态（Feed）无法查看背景信息的问题：保留审批命令细节与 Bot 提问背景正文，支持卡片内直接阅读、长按复制与“展开背景 / 收起”切换（#36）。
- 修复选项标题及详细说明在手机端过长被截断的问题：取消动态卡片详细选项的两行硬截断，并在会话内提问卡与 Bot 事项详情页同步完整展示选项描述（#36）。

### English Release Notes

- Added expandable second-level chat sessions under each bot row on the Bots tab: expand a bot inline to browse active and recent threads without drilling into Bot Details, and tap any session to jump straight into that conversation (#33).
- Fixed missing background context on pending Feed cards by preserving approval command details and Bot prompt bodies with an inline copyable background box and expand/collapse toggle (#36).
- Fixed truncated option labels and descriptions on narrow screens by allowing full multi-line wrapping in Feed detailed options, in-session question cards, and Bot item detail options (#36).

## [0.1.29] - 2026-12-19

### 中文更新说明

- 完善 Bot 群组对话（Phase 2）：支持在移动端创建和编辑群组（配置名称、增删成员及删除确认）、重命名话题（Thread），并在群聊中发送图片附件、支持附件预览与多端能力降级提示（#25 / #34）。
- 修复用户发送包含有序列表等块级 Markdown 内容时消息气泡横向溢出屏幕的问题（#32）。
- 修复 Bot 待处理事项（Pending Items）快捷回复提交后，因延迟状态同步导致卡片偶发重新弹回待处理列表的问题（#31）。
- 优化“智能体”标签页与会话退出后的状态同步，切到“智能体”页或退出会话时主动刷新已连接设备的 Agent 列表（#29）。

### English Release Notes

- Completed Bot Group Chat (Phase 2): added mobile group creation and editing (rename, member management, and delete confirmation), thread renaming, and image attachment sending with previews and capability-aware fallbacks (#25 / #34).
- Fixed horizontal bubble overflow when user messages contain ordered lists or other block-level Markdown elements (#32).
- Fixed pending Bot items rebounding back into the pending list after a quick reply when delayed polls or stale status snapshots arrive (#31).
- Refreshed connected host agents when switching to the Agent tab or exiting a chat session so running statuses stay up to date (#29).

## [0.1.28] - 2026-12-18

### 中文更新说明

- 新增 Bot 群组对话（MVP），可在“Bot”标签页进入已配置群聊，支持主群聊与多话题（Thread）切换及新建、消息列表分页加载、多 Bot 回复卡片与状态展示，以及 `@` 提及成员快捷选择（#25）。
- 修复扫码配对成功跳转设备页时 `PairConfirmScreen` 偶发空指针崩溃的问题（#28）。
- 修复 Markdown 表格与列表换行对齐、`<br>` 标签渲染以及普通消息避免预初始化 ArkWeb 导致的兼容与性能问题（#26）。
- 修复多轮对话中跨 turn 孤立消息行折叠异常与耗时统计偏高的问题（#27）。
- 使用提示：Bot 群聊依赖桌面端或中继服务器已启用 `bots.groups.v1`，首期支持浏览群聊、发送消息与管理 Thread，创建/编辑群聊与图片附件仍需在桌面端操作。

### English Release Notes

- Added Bot Group Chat (MVP). Open configured group chats from the Bots tab to switch or create threads, load earlier messages, view multi-bot reply cards and status pills, and insert `@` member mentions (#25).
- Fixed a null-dereference crash in `PairConfirmScreen` when navigating to the paired host after a successful pairing (#28).
- Fixed Markdown table and list wrapping alignment, `<br>` rendering, and lazy ArkWeb controller initialization for plain-text messages (#26).
- Fixed cross-turn orphan timeline row folding and inflated turn duration calculations (#27).
- Note for users: Bot Group Chat requires `bots.groups.v1` support on the connected desktop or relayed host. Phase 1 supports reading, sending, and thread management; creating or editing groups and sending attachments remain desktop-only.

## [0.1.27] - 2026-12-17

### 中文更新说明

- 修复通过桌面中继连接 SSH/WSL 服务器时，原生对话（Antigravity、Claude、Codex、Gemini）、文件浏览与预览、Git 源码管理及 Bot 操作未按 `executionHost` 正确路由的问题（#24，感谢 @F1yingWhite）。
- 修复在桌面中继 SSH 服务器与本地桌面工作区之间切换时，旧的 `selectedExecutionHost` 残留导致跨主机错路由的问题。

### English Release Notes

- Fixed routing for structured chats (Antigravity, Claude, Codex, Gemini), Files browsing and preview, Source Control, and Bot actions on desktop-relayed SSH/WSL servers via `executionHost` (#24, thanks @F1yingWhite).
- Fixed stale `selectedExecutionHost` state overriding workspace routing when switching between relayed SSH servers and local desktop workspaces.

## [0.1.26] - 2026-12-16

### 中文更新说明

- 改进多服务器工作区列表。同一台服务器同时通过直连和桌面中继可用时，优先显示直连工作区，直连离线后可通过中继访问。
- 改进桌面卡片的刷新和排序，优先显示待处理和运行中的任务，修复任务完成后仍显示“停止”的问题。
- 修复新标签页和终端对话入口有时需要退出再进入才能看到的问题。对话记录暂不可用时会尝试重新读取，超时后返回终端。
- 使用提示：从原生对话选择“派生 TUI”会创建独立分支，后续消息与原对话分开保存。

### English Release Notes

- Improved workspace lists across servers. When a server is available both directly and through a desktop relay, PodPilot prefers the direct connection and falls back to the relay if it goes offline.
- Improved home screen widget refresh and ordering. Tasks that need attention and running tasks appear first. Fixed the Stop button remaining visible after completion.
- Fixed new tabs and the Chat button in terminals sometimes appearing only after reopening a session. PodPilot retries unavailable transcripts and returns to the terminal on timeout.
- Choosing Fork TUI in a native chat creates a separate branch. New messages stay separate from the original chat.

## [0.1.25] - 2026-12-16

### 中文更新说明

- 新增对话连续工具调用折叠与 JSON 工具输出格式化预览，并修复推理消息发送者头部重复或缺失的问题（#21，感谢 @F1yingWhite）。
- 改进对话流式渲染与状态指示性能：共享活跃脉冲时钟、缓存行内 Markdown 解析结果，并减少流式输出过程中的内存分配（#20，感谢 @F1yingWhite）。
- 修复重命名会话后，Agent、Bot 对话列表与动态页标题未及时同步更新的问题（#23）。
- 修复小尺寸胶囊按钮文字裁切与标签页下拉刷新误触发问题，并补充 Windows 平台 DevEco 构建工具链支持（#22，感谢 @F1yingWhite）。

### English Release Notes

- Added collapsible consecutive tool runs and formatted JSON tool previews in chat, and fixed reasoning sender header rendering (#21, thanks @F1yingWhite).
- Improved chat streaming and activity indicator performance by sharing the activity pulse clock, caching inline Markdown parsing, and trimming streaming allocations (#20, thanks @F1yingWhite).
- Fixed renamed conversation titles not updating immediately in Agent, Bot chat list, and Feed views (#23).
- Fixed small capsule button label clipping and accidental tab pull-to-refresh triggers, and added Windows DevEco toolchain support (#22, thanks @F1yingWhite).

## [0.1.24] - 2026-12-16

### 中文更新说明

- 新增 4×4 桌面服务卡片：支持在更大桌面空间查看焦点条目摘要、直接点击跳转对应会话，并可在卡片右上角轻触静默刷新状态。
- 新增工作区文件多格式预览：支持在工作区直接预览图片、音频、PDF、Markdown 及代码文件，并提供保存与分享操作。
- 新增工作区「克隆 Git 仓库 / 添加设备路径」入口：支持在新建工作区时直接填写仓库地址克隆或挂载设备已有仓库。
- 新增多执行主机中继路由协议支持：兼容连接至 Orca 桌面端下的 SSH、WSL 等远端执行主机。
- 补充小艺意图端侧基线，优化中文界面「对话」按钮与会话标签统一，并新增桌面端 Whisper 语音输入长按轻提示（默认使用本机语音输入，桌面端本地模型可按需开启）。

### English Release Notes

- Added a 4×4 home screen service widget displaying focus item summaries, direct tap-to-session navigation, and silent refresh.
- Added multi-format workspace file preview supporting images, audio, PDF, Markdown, and source code files with save and share actions.
- Added Git repository clone and existing device path options inside the New Workspace sheet.
- Added multi-execution-host relay routing support for SSH/WSL and other remote execution hosts attached to Orca Desktop.
- Added on-device Intents baseline, unified Chinese "对话" session mode copy, and a gentle long-press hint for desktop Whisper dictation (on-device dictation remains the default).

## [0.1.23] - 2026-12-15

### 中文更新说明

- 新增并重做 2×2 与 2×4 桌面服务卡片：采用通透毛玻璃 Agent-first 布局，支持点击焦点条目直达对应会话，并可在 2×4 卡片右上角轻触静默刷新状态。
- 新增富状态跨设备接续、跨设备拍照入附件（API 23+ 平板端）与会话/Bot 页「碰一碰」分享研发上下文能力。
- 新增自建离线推送服务器支持（HMS Push Kit）与端内指引：可在「设置 → 通知」查看 3 步部署说明、复制环境变量模板并查看连接状态。
- 改进全应用中文界面文案统一（统一采用 `Agent`、`Bot`、`设备`、`对话` 与 `移动端` 术语），修复桌面卡片跨进程状态同步导致显示全 0 的问题。
- 使用提示：当前测试版不经过开发者服务器中转通知，默认采用端到端加密直连通知；如需应用退后台离线提醒，请按「设置 → 通知」中的指引自行部署推送网关并配置桌面端。

### English Release Notes

- Redesigned the 2×2 and 2×4 home screen service widgets with a translucent Agent-first layout, direct tap-to-session focus rows, and silent refresh on the 2×4 card.
- Added rich cross-device Continuation (drafts, quotes, and scroll state), cross-device camera/scan capture into attachments (API 23+ tablets), and Knock-to-Share context on session and Bot detail screens.
- Added self-hosted offline push support (HMS Push Kit) and in-app setup guidance under Settings → Notifications, including privacy boundary details and one-tap desktop env template copy.
- Improved Chinese UI terminology consistency across the app and fixed cross-process widget state sync so live device, Agent, and approval data stay up to date.
- Note for users: Beta builds do not route alerts through developer servers and default to direct E2EE notifications; to enable background push alerts, follow the self-hosted gateway guide in Settings → Notifications.

## [0.1.22] - 2026-12-15

### 中文更新说明

- 新增自定义 Tailscale 服务器（Headscale）与一次性登录密钥支持：可在「设置 → Tailscale」配置自建控制服务器地址或使用登录密钥直接接入。
- 新增多服务器本地状态隔离与 Headscale 自定义 MagicDNS 路由匹配，切换服务器不会相互覆盖状态，也可通过自定义 MagicDNS 域名和设备列表直连宿主。
- 改进 Tailscale 状态展示、在线设备列表、登录引导与错误提示，精简中英文界面文案，支持更清晰的服务器切换、恢复默认与退出确认。
- 使用提示：登录密钥仅用于本次登录，不会被保存或写入日志；更换控制服务器时需先确认切换并重新登录。

### English Release Notes

- Added custom Tailscale control server (Headscale) and one-shot Auth Key support in Settings → Tailscale.
- Added per-server local state isolation and custom MagicDNS routing for Headscale, keeping server state separate and matching hosts by custom MagicDNS names and peer addresses.
- Improved Tailscale status display, online device rows, sign-in guidance, error messages, and bilingual copy, with clearer confirmation dialogs for switching servers, resetting to default, and signing out.
- Note for users: Auth keys are used once to sign in and are never saved or logged. Switching control servers requires confirming the switch and signing in again.

## [0.1.21] - 2026-12-15

### 中文更新说明

- 新增空工作区会话入口。点击项目后可选择 TUI 或 Chat，无需重新选择设备和项目。
- 智能按键栏默认开启，新增 agy 旁问和 Swarm 看板快捷键。终端按键分组显示，支持自定义文本、Ctrl 和 Alt 组合键。
- 调整手机和平板小窗的筛选卡片和按键尺寸，修复「我的」和设备页下拉刷新后无法自动收起的问题。
- 修复长引用超出消息气泡边界，以及引用回复发送成功后输入框仍保留原文的问题。
- 如需关闭智能按键栏，请前往「我的 → 终端」。

### English Release Notes

- Start a TUI or Chat session directly in an empty workspace without selecting the device or project again.
- Smart keys are on by default. Added agy shortcuts for side questions and the Swarm board, grouped terminal keys, and custom text, Ctrl and Alt shortcuts.
- Adjusted filters and touch targets on phones and in narrow tablet windows. Fixed pull-to-refresh getting stuck on Me and device screens.
- Fixed long quotes overflowing message bubbles and reply text remaining in the composer after a successful send.
- To turn off smart keys, open Me → Terminal.

## [0.1.20] - 2026-12-15

### 中文更新说明

- 平板全屏和手机小窗均可从「Bot 工具」重命名主页会话。普通聊天可从「更多」进入。编辑时可保存或取消。
- 修复首次连接后 Bot 主页用 Bot 名称代替会话标题的问题，保留 Bot 本身的名称。
- 修复桌面端重命名普通聊天后，移动端需要退出再进入才能看到新标题的问题。
- 使用提示：重命名需要连接支持该功能的 Orca 桌面端。

### English Release Notes

- Rename a Home Chat from Bot Tools on tablets and phones. For regular chats, use More. Save or cancel your edits.
- Fixed Bot Home showing the bot name instead of the conversation title on first connection. Renaming the chat leaves the bot name unchanged.
- Regular chats now reflect desktop title changes without leaving and reopening the conversation.
- Requires a connected Orca desktop with chat renaming support.

## [0.1.19] - 2026-12-15

### 中文更新说明

- 新增 Chat 与 TUI 快速切换。首次切换会创建终端分支，之后可在当前页面往返，两个会话的后续消息各自保留。
- 改进长聊天记录加载、工作区搜索和终端输出显示，调整平板小窗下的输入区与快捷键布局。
- 修复工作区卡片右侧菜单点击无响应的问题。
- 修复聊天重命名入口缺失的问题。连接支持重命名的桌面端后，可从普通聊天和 Bot 主页的更多菜单修改会话名称。

### English Release Notes

- Switch between Chat and TUI. The first switch forks a terminal session. You can return to either session on the same page. Subsequent messages stay separate.
- Improved long chat loading, workspace search and terminal output. Adjusted the input and shortcut layout for narrow tablet windows.
- Fixed the unresponsive menu button on workspace cards.
- Restored chat renaming in the More menu for regular chats and Bot Home when connected to a compatible desktop.

## [0.1.18] - 2026-12-15

### 中文更新说明

- 新增引用回复（Quote-reply，#15）：支持在任意消息正文（含 Bot/用户/定时任务/计划）及展开的工具调用 Input/Output 中长按划词「引用回复」，也支持整条消息长按或回复底部快捷按钮一键引用。
- 输入框新增引用预览条：展示引用来源与 2 行内容摘要，自动聚焦输入框，支持随时取消；发送时以标准 Markdown 引用块随追问一并送往宿主/智能体，发出的用户消息气泡顶部显示「引用回复」标识。
- 优化华为应用市场与 AppTest 邀请测试应用简介，补充「Orca 桌面端配套客户端」关键词以提升搜索可见度。

### English Release Notes

- Added Quote-reply (#15): long-press and select text in any message (assistant/user/automation/plan) or expanded tool-call input/output to quote into the composer, plus whole-message context menu and quick reply-bar actions.
- Added a composer quote preview strip with source label, 2-line excerpt, auto-focus, and clear button; outgoing messages send standard Markdown blockquotes to the host/agent and display a "Replying to" header on the user bubble.
- Updated AppGallery / AppTest store metadata with Orca Desktop companion keywords for better search discoverability.

## [0.1.17] - 2026-12-14

### 中文更新说明

- 修复定时任务消息中有序与无序列表文本横向溢出不换行问题（#16），同步加固原生 Markdown 与 WebView 换行约束。
- 适配 HarmonyOS 自由多窗、分屏与悬浮窗：动态响应窗口状态与装饰栏高度，自动同步沉浸式安全区布局。
- 统一设置页架构：抽象 `OrcaSettingsPage` 与 `SettingsMenuSections`，将「智能体默认视图」独立为二级设置页。
- 优化用量统计页、会话顶栏、代码块卡片、终端快捷键栏及动态/Bot 卡片渲染体验。
- 切换至华为新版 AppTest 邀请测试：支持在邀测邮件查看完整更新说明，后续可通过 AppTest 客户端自动更新。

### English Release Notes

- Fixed ordered/unordered list text overflowing horizontally instead of wrapping in scheduled-task messages (#16) across both native Markdown and WebView renderers.
- Added HarmonyOS freeform multi-window, split-screen, and floating-window adaptation with dynamic window status and decor height tracking.
- Unified Settings pages via `OrcaSettingsPage` and `SettingsMenuSections`, extracting Default Agent View into a dedicated subpage.
- Refined Usage tab, session header/sheets, code block cards, terminal key dock, and Markdown/feed rendering.
- Switched to Huawei's new AppTest invite-testing channel with full release notes in invite emails and automatic client updates.

## [0.1.16] - 2026-12-14

### 中文更新说明

- 修复 Bot 待处理事项「Needs you」状态过期问题（#10）：接入 `runtime.clientEvents.subscribe` 实时推送，屏蔽已关闭项的过期提示，提交冲突时自动刷新并保留草稿，同步更新跨 Store 状态与流式审批卡片。
- 合并连续 Bot 输出头部（#11）：同一轮连续文本、工具调用与折叠轮次共用单一头像与名称头部，不再逐条重复显示。
- 手机端与小窗（392.6vp）全量防文字超框与截断优化：修复 Bot 历史/自动化/事项抽屉、诊断与设置页、输入栏、工具卡片与智能体列表留白等 38 处紧凑布局问题。

### English Release Notes

- Fixed stale Bot item "Needs you" prompts (#10): subscribed to real-time `runtime.clientEvents.subscribe` pushes, suppressed stale prompts on closed items, preserved user drafts on stale-prompt conflict recovery, and synchronized `FeedStore`, `BotDetailStore`, `SessionStore`, and streaming approval cards.
- Grouped consecutive bot output under a single avatar + name header (#11), keeping consecutive text, tool calls, and collapsed turn summaries visually attached without repeating the sender header.
- Eliminated text overflows, horizontal clipping, and cramped spacing across 38 HarmonyOS UI components in compact phone / small-window (392.6vp) layouts (Bot history/automation/item sheets, Diagnostics & Settings, RichComposer, tool cards, Agents/Workspaces/Usage/Tasks lists).

## [0.1.15] - 2026-12-14

### 中文更新说明

- Bot/智能体运行中支持中断与暂停（#8）：运行中输入框自动切换为停止按钮，会话菜单新增「停止当前轮次」，Bot 卡片长按新增「暂停/恢复 Bot」。
- 修复「动态」页静止时每 15 秒后台同步引发骨架屏闪屏及右侧闪现滑动栏的问题。
- 修复「我的 → 关于」等设置项偶发连震两次的问题，并增加 50ms 触感防抖。
- 统一深色模式卡片样式，重排「我的」页布局与浮动侧边栏按钮；新增 API 23–26 原生能力适配与平板默认 Agent 视图。
- 修复邀请测试分发链路（动态同步最新测试链接、自动清理旧版本）；实况窗白名单说明位于「诊断设置 → Live View Lab」。

### English Release Notes

- Added turn interrupt & bot pause controls (#8): composer Send swaps to Stop while running, session menu adds "Stop turn", and Bots card long-press adds "Pause / Resume bot".
- Fixed idle Feed tab skeleton flicker and right-edge scrollbar flash caused by 15s background syncs.
- Fixed duplicate double-haptic feedback on Me tab settings (e.g., About) and added a 50ms haptic debounce.
- Unified dark-mode card surfaces, reorganized Me tab & floating tablet sidebar toggle, and added API 23–26 native capabilities & tablet Default Agent View.
- Fixed invite-test distribution (dynamic active link sync & obsolete version cleanup); Live View whitelist instructions live in Diagnostics → Live View Lab.

## [0.1.14] - 2026-12-14

### 中文更新说明

- 新增运行中 Bot / 智能体会话的中断与暂停控制（#8）：当会话正在运行且输入框为空时，发送按钮自动切换为停止按钮，支持调用 `agentSession.cancel`（兼容 `agent-session.conversation-stop.v1` 能力检测与旧版主机 `turnId` 回退）以及终端会话 `\x1b` 中断。
- 会话顶部菜单新增运行态「停止当前回合」入口，Bot 列表卡片长按菜单新增「暂停 / 恢复 Bot」快捷操作，并补齐 11 种语言文案。

### English Release Notes

- Added turn interrupt and bot pause controls for running bot & agent sessions (#8): the composer Send button swaps to a Stop button while a turn is running with an empty draft, invoking `agentSession.cancel` (with `agent-session.conversation-stop.v1` capability gating and legacy `turnId` fallback) or `\x1b` for terminal-backed sessions.
- Added a "Stop turn" action in session header menus when a turn is active, plus a "Pause bot / Resume bot" shortcut in Bots tab card context menus across all 11 locales.

## [0.1.13] - 2026-12-14

### 中文更新说明

- 统一深色模式下的卡片视觉层级与表面色（覆盖会话交互卡片、Bot 详情、终端面板、状态视图与设置页组件），提升阅读对比度与一致性。
- 重组「我的」页信息分区与「智能体默认视图」卡片布局，并将平板侧边栏切换按钮改为悬浮控件以释放顶部空间。
- 修复 AGC 邀请测试链接静态 `taskId` 失效问题：支持动态解析当前生效测试版本的 `taskId`，并新增 `stop-old` 辅助命令清理历史测试版本。

### English Release Notes

- Unified dark-mode card surfaces and contrast across session interactive cards, bot item details, terminal panels, status views, and settings components.
- Reorganized the Me tab sections and Default Agent View card layout, and moved the tablet sidebar toggle into a floating control.
- Fixed stale AGC invite-test `taskId` resolution by dynamically resolving the active test version's `taskId` and adding the `stop-old` helper command.

## [0.1.12] - 2026-12-13

### 中文更新说明

- 适配 HarmonyOS API 26 系统通知设置回执（`openNotificationSettingsWithResult`），支持在「通知提醒」内直接查看总开关、横幅、锁屏与角标 4 项通道诊断状态。
- 引入 HarmonyOS 6 API 23–24 能力：自动启用 ArkWeb Evergreen 常青内核、接入 NetworkBoost 网络切换感知与后台低功耗模式，并在「关于」页支持华为碰一碰分享项目链接。
- 平板分屏「我的」页新增「智能体默认视图」（聊天界面 / TUI）切换卡片。
- 优化 AGC 邀测提交的包体扫描重试窗口，并更新 README 演示模式截图。

### English Release Notes

- Added HarmonyOS API 26 `openNotificationSettingsWithResult` integration in Notification Settings with 4-channel diagnostic pills (master, banner, lock screen, badge).
- Adopted HarmonyOS 6 API 23–24 capabilities: ArkWeb Evergreen engine activation, NetworkBoost handover observation & background low-power mode, and `harmonyShare` knock-share in About.
- Mounted the Default Agent View (Chat UI / TUI) selector card in tablet split-view Me tab.
- Increased AGC AppTest package scan retry window and refreshed README demo-mode screenshots.

## [0.1.11] - 2026-12-13

### 中文更新说明

- 修复新建 Bot 主对话（New Home Chat）未调用 `bots.chat.reset` 导致只创建普通对话、未切换「主对话 / Home」标记的问题（#5）。
- 修复关闭 Bot 对话、拉取工作区 Skills、加载 MCP Servers 列表及会话压缩（Compact）的 4 处 Host RPC 接口契约错配（对齐 `agentSession.close`、`skills.discover`、`mcpServers.list`、`agentSession.conversationCommand`）。

### English Release Notes

- Fixed starting a new bot Home Chat calling `bots.session.start` instead of `bots.chat.reset`, so the new session now becomes the bot's Home Chat and demotes the previous one to history (#5).
- Aligned 4 HarmonyOS client RPC calls with the Host contract: `agentSession.close` (bot chat close), `skills.discover` (workspace skills), `mcpServers.list` (MCP servers), and `agentSession.conversationCommand` with `MutationEnvelope` (session compact).

## [0.1.10] - 2026-12-13

### 中文更新说明

#### 新增功能

- Bot 待处理事项评论与 Needs-you 回复支持语音输入；优化问题预览、活动折叠、吸顶标题与步进切换。
- 结构化会话支持 `/plan <prompt>` 确认切换并发送，`/` 菜单按当前智能体动态加载指令与技能。
- 新增终端预测性本地回显与布局面板开关，对齐光标样式并减少高延迟下的输入卡顿。
- 支持发现已配对中继主机及发送方权限卡片；设置新增聊天界面 / TUI 显式默认视图。

#### 优化与修复

- 修复窄屏输入框模型胶囊过长挤出发送按钮，默认折叠已完成的 Bot/Agent 轮次（点击展开），修复多条实况窗截断。
- 优化 Relay 探测切回 LAN/Tailscale、断网重连图片上传重试、通知重复点击与 side chat 路由，以及用量 5h 优先排序。

### English Release Notes

#### New Features

- Bot item voice dictation, question previews, activity folding, sticky headers & step arrows.
- Confirmed `/plan <prompt>` switching, dynamic `/` commands & Chat UI / TUI default view setting.
- Terminal predictive local echo, relayed paired-server agents & sender permission cards.

#### Improvements & Fixes

- Fixed long model pill hiding Send button (#1), collapsed settled bot turns (#2) & Live View clipping.
- Improved Relay-to-LAN fallback, upload retries, tap routing & 5h Usage order.

## [0.1.9] - 2026-12-13

### 中文更新说明

- 实况窗升级为多会话紧凑总览卡片（参考 T3 Code 风格）：移除三段式装饰条，支持展示最多 3～4 条待确认、运行中、出错及最近完成的 Agent / Bot 会话，宽卡片附带 Agent 与设备来源信息，并对「待确认」行提供暖色高亮。
- 优化实况窗顶部主标题与胶囊：多会话自动汇总各状态计数，只要仍有运行中任务即保留实时计时；多会话非审批场景点击直达「动态」总览，待确认时直达对应会话；API < 26 降级文案同步展示前 2 条会话摘要。
- 新增 2 分钟“最近完成”留存窗口与 800ms 普通运行态合并防抖，降低多 Agent 并发刷新频次并避免触发系统限流。

### English Release Notes

- Upgraded HarmonyOS Live View to a compact multi-session overview card (inspired by T3 Code): replaced the 3-segment bar with up to 3–4 ranked rows showing status dots, session titles, wide-card agent/host metadata, and highlighted approval rows.
- Added multi-session count summaries in the primary title and status-bar capsule, preserved the live timer while any session is running, routed non-approval multi-session taps to the Feed overview, and enriched the API < 26 fallback summary line.
- Added a 2-minute recent-completed retention window alongside an 800ms coalescing debounce for non-urgent running updates to prevent rate-limit throttling.

## [0.1.8] - 2026-12-13

### 中文更新说明

- 根治 Boss 与动态页 Bot 头像不显示及回退首字母问题：上传头像解码后落盘为本地缓存 `file://` 文件并引入 `@ObservedV2` 头像注册表，同时清理列表 `Repeat` 导致的响应式更新吞没与旧缓存截断。
- 根治智能体与 Bots 列表同一设备在线/离线状态不一致与残留离线问题：统一以宿主 `connectedIds` 作为单一真相源，`connecting` 阶段不再提前污染缓存，并在 Bots/Agents/Feed 改用带状态指纹 key 的 `ForEach` 渲染。
- 将用量（Usage）标签页与空状态图标替换为鸿蒙原生 `histogram` / `histogram_fill` 符号图标，视觉更贴合用量统计场景。
- 统一修复平板模式多设备列表及任务、文件、MCP 等并排多列卡片的等高对齐与底部操作栏贴底对齐。

### English Release Notes

- Fixed missing and fallback-letter bot avatars in Bots and Feed by decoding uploaded PNGs into local cache `file://` assets backed by an `@ObservedV2` avatar registry and eliminating stale `Repeat` reuse.
- Fixed inconsistent and stale offline indicators across Agents and Bots by deriving row offline state directly from reactive `connectedIds`, avoiding premature offline mutation during `connecting`, and switching list rendering to state-keyed `ForEach`.
- Replaced Usage tab and empty-state icons with native HarmonyOS `histogram` / `histogram_fill` symbols.
- Unified equal-height card stretching and action-bar alignment across multi-column tablet layouts (Devices, Tasks, Files, MCP Servers, and Usage summary).

## [0.1.7] - 2026-12-12

### 中文更新说明

- 新增首次启动《隐私政策与用户协议》合规弹窗（含「同意并继续 / 暂不同意并退出」及中英双语全文查看），并在「设置 → 关于」新增协议查看入口。
- 诊断日志与崩溃/卡顿事件采集改为“先同意隐私政策、后初始化”且默认关闭（Opt-in），仅在手动授权并开启后于本地沙箱留存。
- 剪贴板读取全面改用 HarmonyOS 系统安全控件 `PasteButton` 临时授权，并统一客户端界面中的私有组网/内网直连表述。
- 将 `module.json5` 声明支持设备收窄为手机（Phone）与平板（Tablet），并补齐双端演示模式脱敏商店截图。

### English Release Notes

- Added a first-launch Privacy Policy & User Agreement consent dialog (with agree/exit gating and bilingual full-text viewer) plus legal document links under Settings → About.
- Gated diagnostic log and crash/jank watcher initialization behind privacy consent and switched local diagnostic collection to opt-in (disabled by default).
- Migrated all clipboard reads to HarmonyOS security `PasteButton` temporary authorization and unified private-network / direct-LAN terminology across the UI.
- Narrowed declared `deviceTypes` in `module.json5` to Phone and Tablet, and added sanitized Demo Mode store screenshots for both form factors.

## [0.1.6] - 2026-12-11

### 中文更新说明

- 全面迁移至 ArkUI V2 状态管理体系：全量应用页面与组件（116 个结构体）升级为 `@ComponentV2`、`@ObservedV2`、`@Trace`、`@Computed`、`@Monitor` 与 `AppStorageV2`（仅保留桌面卡片等系统扩展能力所需的 V1 形态），彻底移除全局 `rev` 强刷级联并清零全部 49 条 CodeLinter `@performance` 告警。
- 多形态设备适配与桌面端体验升级：建立基于 `WindowMetricsState` 的单一事实来源（SSOT）窗口断点体系，新增 `xl`（`>=1200vp`）结构稳定的三栏常驻布局；补齐 `2in1` 窗口最小尺寸限制、悬停高亮、键盘方向键/快捷键导航与常驻宽滚动条细节，并对齐顶部左侧边栏收起按钮位置。
- 实况窗与连接态显示修复：优化实况窗排版布局及深色模式对比度，并修复冷启动重连后 Bots / Agents / Workspaces 分组头与卡片残留离线状态的问题。

### English Release Notes

- Migrated the application UI to ArkUI V2 state management: upgraded 116 structs across app screens and components to `@ComponentV2`, `@ObservedV2`, `@Trace`, `@Computed`, `@Monitor`, and `AppStorageV2`, eliminating global `rev` forced-refresh cascades and clearing all 49 CodeLinter `@performance` warnings.
- Multi-form-factor adaptation and PC (`2in1`) polish: unified window/breakpoint state under a `WindowMetricsState` single source of truth, added a structurally stable `xl` (`>=1200vp`) 3-column layout, enabled `2in1` window limits, hover feedback, keyboard navigation/shortcuts, and wide persistent scrollbars, and aligned the top-left `DeviceSidebar` collapse button.
- Live View and reconnect state fixes: refined Live View layout and dark-mode contrast, and fixed stale offline headers and cards in Bots, Agents, and Workspaces after cold-start host reconnection.

## [0.1.5] - 2026-12-10

### 中文更新说明

- 根治外网 Tailscale 自动切换与连接稳定性：配对及每次连上主机时自动持久化服务端 Tailscale/VPN 地址；未同步地址时通过内置 Tailscale 在线节点列表进行端到端加密验签发现并自动回填；诊断日志新增内置 Tailscale 状态及多路径候选拨号日志。
- 全面升级「反馈与诊断」与系统分享：修复文本分享卡片缺少摘要/标签导致预览为空的问题并移除冗余 PDF 导出；新增默认开启且可随时关闭（Opt-out）的本地日志采集开关与隐私声明（仅存沙箱、约 512 KB 循环上限、导出自动脱敏、绝不自动上传）；扩展 `unhandledRejection` 与卡顿/终止系统事件订阅及 Tailscale/网络/通知/实况窗 `appLog` 埋点；新增分类与问题描述引导、`.log` 诊断包导出、一键复制摘要、应用内脱敏日志分级预览与过期导出文件自动清理。

### English Release Notes

- Fixed external-network Tailscale auto-failover and connection stability: automatically persist desktop Tailscale/VPN endpoints on pair and connect, fall back to E2EE-verified Tailnet peer discovery when an offline host lacks `vpnEndpoint`, and include embedded Tailscale status plus multipath dial traces in exported diagnostics.
- Upgraded Feedback & Diagnostics and ShareKit text preview: populated `description`/`label` on ShareKit text records and removed the redundant PDF export and text-share buttons; added a default-on opt-out diagnostic log toggle with clear local-sandbox privacy guarantees (~512 KB cap, auto-redacted, never auto-uploaded); expanded `unhandledRejection` & `hiAppEvent` jank/kill capture plus `appLog` traces across Tailscale, network, notifications, and Live View; added guided issue category/note composer, one-tap summary copy, in-app redacted log viewer with filters, and automatic stale export file cleanup.

## [0.1.4] - 2026-12-10

### 中文更新说明

- 新增「反馈与诊断」日志收集：支持 Hilog、HiAppEvent 崩溃/卡死订阅、脱敏 `.log` 导出分享与 GitHub 问题反馈；新增「关于」页本版更新说明。
- 修复远程 TSQ 机器人头像退化为字母，以及设备已连接但智能体仍显示离线的同步问题。
- 优化通知与实况窗文本，自动剥离 Markdown 并限制长度；修复 BOT / Agent 别名图标并替换缺省通讯录图标。
- 优化「我的设备」「工作区」「用量」与「关于」页，隐藏未完成管理入口并修复三点菜单；测试版彻底屏蔽演示模式，实况窗迁至诊断测试区。
- 适配手机端与折叠屏布局（字号、悬浮导航宽度、分栏阈值及卡片密度）。

### English Release Notes

- Added Feedback & Diagnostics log collection (Hilog, HiAppEvent crash/freeze watcher, redacted `.log` export, pre-filled GitHub issues) and in-app What's New release notes in About.
- Fixed bot avatars falling back to initials over remote TSQ connections and stale offline status in Agents after host connection.
- Stripped raw Markdown and bounded notification/Live View text length; expanded BOT/Agent icon alias resolution and replaced the contacts-like fallback symbol.
- Refined Devices, Workspaces, Usage, and About screens (removed unfinished Manage entry, fixed the three-dot menu, gated Demo Mode to debug builds, moved Live View lab to Diagnostics, aligned Usage meters & OpenCode/MiniMax icons).
- Improved HarmonyOS phone (`sm`) and foldable (`md`) responsiveness across typography, floating tab width, split-pane thresholds, and card density.

## [0.1.3] - 2026-12-09

### 中文更新说明

- 优化邀请测试发布链路与 HarmonyOS 鸿蒙基础连接稳定性。

### English Release Notes

- Improved invite-test publishing workflow and core HarmonyOS connectivity stability.
