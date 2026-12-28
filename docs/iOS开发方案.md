# BiliNote iOS 开发方案与偏差记录

对应移植方案 v3 的 S0 至 S9。安卓基线为 BiliNote Android 1.0.2。本文记录 iPhone 实现与验收方式，交接时的开发方案原文另行保留。

| 阶段 | 已实现 | 验收边界 |
|---|---|---|
| S0 工程 | Swift 6、iPhone 竖屏、最低 iOS 26、XcodeGen、SherpaOnnxC 2.0.4 | 模拟器模型识别和免签 Release 构建可测。签名安装需真机。 |
| S1 视频与账号 | BV、av、分享短链、分 P、字幕、WBI、音视频、扫码和官方网页登录、收藏夹 | 固定向量、重试、访客公开元数据、播放地址、模拟登录状态及分页可测。实际账号登录和媒体端到端下载待验。 |
| S2 媒体 | AVFoundation 音轨提取、分段合成、容差抽帧、字幕区域去重、拼图和精确截图 | 合成样片验证时长、轨道、画面顺序、去重和取消。真实长片及低端设备性能待验。 |
| S3 转写 | SenseVoice 直接识别及 VAD 分段、三源模型管理、必剪、OpenAI 兼容与 Groq 分片 | 本地模型使用真实中文样音。云端上传协议用隔离响应测试，真实云服务和后台续传待验。 |
| S4 笔记模型 | 提示词、图文分块、多轮合并、草稿复用、标记替换、连接和视觉检测、追问 | 模拟请求校验字幕、音频转写和纯画面输入。实际笔记质量与问答需要配置可用模型。 |
| S5 管线 | 单任务队列、协作暂停与删除、阶段恢复、后台请求、进度、桌面小组件和通知 | 测试覆盖互斥、恢复、过期和写盘失败。模拟器使用前台执行，系统调度、熄屏和充电时恢复待真机验证。 |
| S6 配置 | 四步引导、服务和转写配置、模型管理、生成偏好、外观、通知与存储 | 钥匙串分离与偏好恢复已纳入测试。 |
| S7 主页面 | 生成、历史、收藏、设置、笔记详情、可折叠大纲、问答、图片预览和分享 | 覆盖截图对照、分页和生成产物。实体设备上的整套交互与辅助功能仍需回归。 |
| S8 体验 | 应用图标、深浅色、动态字体、触感、缩略图缓存 | 仍需 iOS 26 和 27 真机对比、低电量与 Instruments 检查。 |
| S9 分发 | 构建说明和上游授权声明 | 已完成真机签名与 TestFlight 内部测试；未上架 App Store。 |

## S1 与 S2 的实现取舍

- WBI 参数按原版 Java 表单规则逐字节编码，使用 CryptoKit 的 `Insecure.MD5` 保持协议互通。访客 nav 的 -101 响应可携带有效签名参数。选择分 P 后优先采用该分集时长，避免用整部时长选择清晰度。
- 二维码由 Core Image 本地生成。密码、短信和人机验证统一留在官方 HTTPS 登录页。扫码和网页各使用隔离的临时会话，凭据只合并至钥匙串。短链、字幕和媒体 CDN 不接收手动拼装的账号 Cookie。
- 音频按 mp4a 优先和码率评分选流，失败后切备用地址。视频走渐进 MP4。多段独立 MP4 使用 AVMutableComposition 重建时间轴，保证后续片段可寻址。M4A 根据当前素材的兼容格式决定直通或转码。
- 无音轨时继续提取画面，保留无声标记。只有笔记原子写入成功后才释放媒体、分段和草稿，原文及笔记引用的截图继续保留。

## S3 与 S4 的实现取舍

- 本地模型单独下载，模型、词表、VAD 分别校验。默认 VAD 分段，短样音也能直接识别。必剪和 Whisper 模式分别测试上传、分片、重试及时间偏移。
- 请求大小按完整 JSON 的 UTF-8 字节数估算，计入 Base64 和结构开销。Groq 每次最多 3 图，其余最多 10 图。无法继续合并时保留全部分段。按服务、模型与内容校验草稿，避免沿用不同配置的响应。
- 选模型依次参考名称、接口元数据和实际颜色测试图。全局配置和任务记录只存选项与地址。问答结合相关笔记和原文片段提供引用。

## S5 恢复与后台处理

- 每个任务使用 `Application Support/Pipeline/<UUID>/`，包含 task.json、details.json、speech.json、媒体、抽帧索引、草稿、note.md、images 和 chat.json。手动暂停的任务保留暂停状态。应用被中断后，已启动但未结束的任务在下次前台恢复，未点开始的任务保持待处理。
- [持续后台任务](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)按开始的一批任务提交，单条用立即运行策略，多条用排队策略。同一批串行处理，使用系统提供的进度界面。过期时取消工作并写入 PAUSED_BY_SYSTEM，优先遵循 R4.3。恢复需明确点击继续。
- 媒体和模型由独立后台 URLSession 传输。闲置补跑要求接电和网络，实际时机由系统决定。模拟器无法替代系统后台行为验收。
- 真机回归需分别在解析、下载、转写、抽帧、总结、保存阶段尝试切后台、锁屏、系统取消、强制退出和重开。核对任务不会重复执行，已完成的分块不会重复计费，失败原因及实际剩余内容可见。

### R4.9 与 R5.3 的进度显示决策

持续后台任务使用系统进度界面。扩展保留 ActivityKit 的展示定义，主应用不额外创建实时活动，以免同一批任务出现两份进度。系统是否在特定设备上展示实时活动、采用哪种样式与取消行为均需真机核对。

小号和中号桌面组件通过 App Group 读取最近的阶段、百分比、运行标志和时间。任务阶段变化时请求刷新，进度变化按 5% 记录，持续运行时最多每分钟按进度请求一次刷新。15 分钟未更新的活动会标出此前的记录，删除对应任务时清掉快照。主应用和扩展配置相同的共享钥匙串组，各自的默认存储组独立。账户 Cookie 和模型密钥留在主应用。

## S6 至 S8 界面

- 采用系统 Tab、导航栏、表单、列表、搜索、操作菜单和半高面板。收藏夹批量操作使用系统玻璃按钮。内容区使用系统背景和语义色。
- 导图采用方案第三种选项，从 Markdown 标题生成可折叠大纲，便于直接使用系统字体缩放和辅助功能。暂缓自绘连线图和网页导图。正文使用 MarkdownUI，公式由 SwiftMath 渲染。截图通过 /local-img/N 解析，分享 Markdown 时内嵌本地图片。
- ScreenTests 在独立窗口通过临时记录生成页面截图，覆盖浅色、深色和辅助功能字号。样例笔记只用于布局验证。测试不会向用户的任务目录写入样例笔记。

## 后续修复记录（2026-12-28 独立审计后）

- **P0-2 iOS 27.3 runtime 导出兼容**：`AVAssetExportPresetAppleM4A` 在 iOS 27.3 模拟器 runtime 上导出稳定失败（`FigExport ... err=-12785`），`MediaKit.extractAudio` 回落分支与 `ASRAudio.chunks` 两个用例确定性失败（27.2 正常，29/49 → 修复后 49/49）。新增 `App/Engine/Media/MediaTranscoder.swift`：改用 AVAssetReader → AVAssetWriter 采样级异步管线（`copyCompressed` 压缩样本直通换容器；`transcodeToAAC` 解 16 kHz 单声道 PCM 再编码 AAC），`MediaKit.extractAudio/mergeVideos` 与 `ASRAudio.chunks` 全部移除 AVAssetExportSession 依赖。读写失败经 `MediaKitError.exportFailed` 携带系统错误信息。
- 转码输出统一 16 kHz 单声道 AAC（32 kbps，语音场景够用、分片更小）；仅 AAC 源音轨走无损直通，直通失败自动回落重编码。
- `ASRAudio.chunks` 改为先经 AVMutableComposition 把目标区间平移到零点再转码，保证分片时间轴连续（与旧的 ExportSession timeRange 行为一致）。
- 工程新增 git 版本控制：`v0.1-baseline` 为外部 AI 交付原样基线。
- **模拟器 UI 冒烟（P0-3 的模拟器部分）**：新增 `UITests/SimulatorSmokeTests.swift`（target `BiliNoteUITests`，已接入默认 scheme）。`testWalkthrough`：真实启动 App → 首次引导「稍后设置」→ 四 Tab 存在 → 入队 `BV1GJ411x7h7` → 未配模型点「开始」出提示且任务保留 → 删除回空态 → 历史空态 → 收藏未登录态 + 打开登录面板（真实拉到二维码）→ 设置页。`testSettingsSubpages`：逐个进入 AI 模型/生成设置/音频转写/后台与通知/存储空间/关于 子页并返回。浅色、深色两轮均通过（各 2 用例），过程截图经 XCTAttachment + xcresulttool 导出。真机冒烟（P0-3 本体）仍待人工执行。
- **真机测试（P0-3，2026-12-28）**：真机（iOS 27.3，开发者签名）。真机结果：**48 项单测 + 2 项 UI 冒烟全部通过**，ScreenTests 在真机产出 12 张外观截图，UI 冒烟登录二维码真机网络拉取成功。`testAppGroupConfiguredForApp` 跳过（见下）。
- **App Groups 自动签名限制（已解决）**：xcodebuild CLI 的 `-allowProvisioningUpdates` 能自动注册 App ID 并生成描述文件，但不会把 App Groups capability 写进 App ID（换新组名、加 SystemCapabilities 均无效）。最终通过 Xcode GUI 解决：在 Signing & Capabilities 里为两个 target 选择开发团队（需先点开 Team 下拉、用键盘上下键高亮后回车；直接点击菜单项不生效），Xcode 随即完成 App Groups 注册并重签了带 `group.com.hariteki.bilinote` 的 Xcode Managed Profile。之后撤销 GUI 在 entitlements 里追加的重复字面量（保留 `$(BILINOTE_APP_GROUP)` 单一来源），重新生成工程后 CLI 全权限构建通过（公开仓库中 `DEVELOPMENT_TEAM` 已置空，本地按需填写）。
- **真机新发现并修复**：`WidgetProgressTests.testAppGroupConfiguredForApp` 原先断言 `FileManager.isWritableFile(atPath:)`。真机沙盒会拒绝 App Group 这类跨沙盒路径的 `access()` 检查（恒为 false），模拟器无此限制所以此前未暴露。改为真实写入/回读/删除一个探针文件；同时给 `WidgetProgress.update` 写入前加 `createDirectory`（真机容器目录惰性创建时写入不会静默失败）。
- **真机全量结果（完整权限）**：49 单测 + 2 UI 冒烟 = **51 项全绿**（含 App Group 用例）。

## 真机深入测试（2026-12-28，登录 B 站账号 + 配置模型后）

新增 `UITests/DeepFlowTests.swift`（前置条件不满足时自动 XCTSkip，不影响干净模拟器回归）：
- `testFavoritesLoggedIn`：真实账号收藏夹加载（多个收藏夹）→ 进入视频列表（分页加载与「已处理」标记正确）✓
- `testHistoryNotePanelsAndChat`：历史列表 → 笔记页四面板（笔记/大纲/原文/问答）→ 真实大模型问答（带「参考片段 (8)」引用，chat.json 落盘）✓
- `testGenerateNoteWithoutSubtitleLocalASR` / `testGenerateSpeechVideoLocalASR`：生成 tab 入队 → 开始 → 等「暂停」出现/消失 → 历史打开笔记 → 原文面板。真机实测：无字幕音乐短片走 `local-sensevoice`（4 段）完成全管线；被测试中断的任务（停在 SUMMARIZING 0.71）在下次启动时自动从断点续跑成功 ✓
- 辅助：`typeVideoID` 输入后读回校验 + 最多 3 次重试（真机偶发首击失焦）。
- 期间在真机完成两条真实任务（均字幕路径 → 模型生成，产物正常）。

深测观察点（记录，暂未改代码）：
- 纯音乐（无语音）视频：本地 SenseVoice 把 VAD 片段幻觉成「The.」占位文本；转写非空导致不触发「纯画面识别」兜底（本次大模型仍凭截图/简介写出了合理笔记）。建议后续过滤极短重复 token，或将低置信结果视为无语音。
- 登录态与匿名态的 AI 字幕可见性不同（匿名 player/v2 可能返回空字幕，登录后返回 ai-zh）；判断「无字幕」要以登录态为准。

## 深测后优化（2026-12-28，P1）

- **纯音乐误识别修复**：SenseVoice 输出带事件标签（`<|Speech|>` / `<|BGM|>` / `<|Applause|>` 等，C-API result.event）。探针实测：纯音乐片段判 `<|BGM|>` 且文本「The.」；正常语音判 `<|Speech|>`。`SenseVoiceASR.decode` 增加：事件标签明确不含 speech 的片段直接丢弃（语言也不记录）；全部片段被丢弃时转写为空 → 管线自动落入「纯画面识别」兜底。新增纯函数 `SenseVoiceASR.isSpeechEvent` 单测 + 管线级 `testEmptyTranscriptFallsBackToVisionOnly`（空 transcript → visionOnly prompt）。无标签/空白标签保守放行。
- **CoreML EP 实测结论：不采用**。对照实验：真机 / 61.5s 语音：cpu RTF≈0.021（1.3s） vs coreml RTF≈0.050（3.1s）；模拟器 cpu 0.028 vs coreml 0.074。CoreML EP 对该 int8 模型反而慢一倍多，因此不引入 coreml，`SenseVoiceASR` 固定走 cpu（代码中保留一行注释说明实测数据，不再有 provider 参数）。
- **真机复验修复**：重跑纯音乐短片：speech.json 转写 0 段/空 → 原文面板「暂无转写内容」空态 → note.md 标题「视频画面笔记」，正文注明无可用语音、完全依据画面整理，全文无「The.」。DeepFlowTests 相应改为：纯音乐期望空态、有口播期望片段。
- **无障碍补全**：icon-only 按钮的 Label 标题可被 VoiceOver 读到（UI 测试按 `label == '删除'` 匹配印证）；主要缺口——队列行进度条——补 `accessibilityLabel("任务进度")` + `accessibilityValue("NN%")`。其余 ProgressView 均已有文案标签。

## UI 改造 Phase A（2026-12-28，设计目标 v2.2 柔光拟态 · 视觉优先）

设计依据：《BiliNote-iOS-UI美化设计目标-柔光拟态》v2.2（+ 设计板 HTML，未随仓库发布）。

**新增基础设施（App/UI/）**
- `AuraTheme.swift`：色彩令牌（ink/ink2 #3F4B62/ink3 #5C6880/accentFill #3A5FE2→#5B44E0→#8340DD → 深色 #4B66E0→#6A52E0→#8154DE / accentText #345CD8→#9DB0FF / 语义色与语义文字色 / line）、`auraSoft/auraRaised/auraInset/auraInsetSM/auraGlow` 修饰器（内陷用 `ShapeStyle.shadow(.inner)` 双层）、`AuraBackground`、`AuraStaticUI`（`AURA_STATIC_UI=1` 或 `-AuraStaticUI`）。
- `JobVisuals.swift`：`StyleCatalog`（9 风格单一来源）、`TranscriberCatalog`、11 阶段视觉映射（tone/symbol/shortLabel）、`JobVisuals.steps` 5 步（解析→媒体→转写→生成→保存）与 `stepStates(for:)` 状态机（含跳过态/旧任务兜底）。
- `AuraComponents.swift`：Primary/Soft/Danger 按钮样式、StatusChip、StatusBadge、OptionChip、AuraSegmented（`segment-*` 标识符 + `.isSelected`）、AuraProgressRing、AuraThumb（磁盘缓存→本地回退→占位，`maxPixel` 360/720）、AuraDurationBadge、AuraStepChain、AuraStageRail、AuraVideoPreviewCard、AuraStylePreviewStrip（9 种纯 Shape 迷你版式）、AuraProviderMark、AuraEmptyArt、AuraSearchField、AuraFloatingTabBar（`tab-notes/create/favorites/settings`）、AuraConfigBanner、AuraCompletionBanner、AuraJobCard、AuraJobDetailSheet。

**流程与引擎小改**
- `AppTab`：`notes`（默认首页）/`create`/`favorites`/`settings`；RootView 四 Tab 改自定义悬浮胶囊（`TabView` 仍作容器；根页 `.safeAreaInset` + `.toolbar(.hidden, for: .tabBar)`；子页不显示胶囊）。
- `NoteLibrary`：`addAndStart`（入队即开始；未配置 key/model → 返回 `.waitingForConfiguration` 并保留 pending，生成页写 `problem` 触发原 alert）；`completedJob` / `clearCompleted`（完成胶囊 + 笔记 Tab 红点数据源）；原有 `add`/`start`/`pause`/`remove` 保留。
- `NoteJob`：新增 `doneStages: [NoteStage]?`（TaskEngine.update 记录实际经过的活跃阶段）→ 区分「跳过」与「完成」；旧 task.json 无字段时按已完成兜底。`NoteJob: Hashable`（按 id，供 `navigationDestination(item:)`）。
- `NoteCache.thumbnail(_:maxPixel:session:)`：行 360 沿用旧 `digest.jpg` 缓存、头图 720 用 `digest-720.jpg`；默认会话并发上限 4 + 同 URL 去重 + 独立 10s 超时无 Cookie session；`session` 参数保留给测试夹具。
- 收藏夹 `processed` 仍传 `success` 集合（三态映射留待 Phase B）；`FavoritesPage` 增 `tab` 绑定并套用 Aura 背景/空态/按钮/卡片行。

**页面**
- 笔记首页（`HistoryPage.swift` 内 `NotesPage` + `NoteCard` + `SavedNote`）：只列 success；`BILINOTE/笔记` 页头 + 选择模式 + 状态胶囊（有非 success 任务时，点击跳生成）+ 搜索胶囊 + 今天/本周/更早分组 + 96×54 封面卡（时长角标、`UP · 风格`、时间）；点按由 `openedNote` 驱动 `navigationDestination(item:)`；左滑/长按菜单删除；空态 `AuraEmptyArt`（保留「还没有记录」文案）。
- 生成页：`ScrollView + LazyVStack`；输入卡（raised）= 内陷输入（`video-input`）+ 自绘「粘贴」软按钮（**偏差**：原方案系统 PasteButton 在无剪贴板内容/暗色/超大字下外观不一致且挤压占位符，改为自绘软按钮读取 `UIPasteboard.general.string`，首次触发系统允许粘贴提示）+ 300ms 防抖 `fetchInfo` 预览卡 + 补充要求 + 选项行（摘要 `精简 · 必剪`）+ 主 CTA「开始生成」；ConfigBanner（保留「设置 AI 模型后即可开始生成」）；队列：≥2 条可启动显示「全部开始/全部继续(N)」；新 `AuraJobCard`（封面/时长、标题、状态徽记+短标签、52pt 环、StepChain、失败原因摘要、开始/暂停/选项/详情/删除）；完成胶囊（小封面 + 查看，4s 自动收）；任务详情 sheet（StageRail + 失败原因全文 + 选项摘要 + 重试/修改选项/删除）。
- 笔记详情：保留系统 inline 导航栏（透明）；工具栏 = 目录（sheet，原大纲）/ 分享 / 「···」（复制 Markdown、删除笔记）；3 段分段（笔记/原文/问答 带图标）；笔记面板 = 16:9 头图（720 缓存、播放按钮打开原片、时长角标）→ 标题/meta → 阅读卡（r24 surface + 1px 描边；公式内陷卡）→ caption（`精简风格 · 模型 · 时间`）；原文改时间轴节点（时间戳胶囊）；问答气泡 + 底部输入条（发送/停止圆钮）。删除确认后 dismiss 回列表。
- 问答/图库/设置/引导：问答套 Aura 气泡与输入条；设置保留系统 Form（套 Aura 背景/强调色/底部胶囊，卡片重排与值/状态勾留待 Phase B）；引导与登录留待 Phase B。

**测试**
- 新增 `Tests/AuraVisualTests.swift`（6 项）：步骤状态机（跳过/完成/失败/暂停/旧任务）、阶段视觉映射、风格目录、`addAndStart` 未配保留 pending + 重复入队、`NoteCache` 720/360 分开缓存。
- `ScreenTests`：静态模式；5 页 × 3 风格 = **15 张**（notes/note/settings/favorites/create）。
- `UITests/UITestHelpers.swift`：`tapTab`/`tabButton`/`segmentButton`；`SimulatorSmokeTests` / `DeepFlowTests` 改查 `tab-*`、`segment-*`、「开始生成」、自动开始（去掉单独「开始」步骤）、目录 sheet；保留 `video-input`、「完成」、「暂停/选项/删除/开始/重试/继续」、空态文案、`设置 AI 模型后即可开始生成`、`询问这篇笔记`、「发送」「停止回答」。
- 结果：模拟器 **57 单测全绿** + 2 UI 冒烟通过 + 4 深测正确跳过；Release arm64 免签构建通过；新代码零警告。
- 遗留（Phase B/C）：收藏视频列表封面行/三态角标/进度条/选择叠层、设置卡片分组与值/状态勾、引导 3 步图标环、登录 sheet、重新生成（force）、AX4–5 隐藏缩略图/环退数值、字号随 Dynamic Type 缩放（当前自绘文本多为固定字号）、真机回归。

## 笔记 Markdown 专项美化（2026-12-28，Aura 阅读主题）

参考 Typora 主题体系（vars+elements：正文 16–17px/1.7 行高、H1 短线 / H2 细分隔、引用 bar/card、代码卡+语言标签、表格表头底色+斑马纹）、Sylvan / Bear / iA Writer / GitHub 主题惯例，新增 `App/Views/Note/AuraMarkdownTheme.swift`（`Theme.aura`），`NoteMarkdown` 改为 `.markdownTheme(.aura)`（笔记正文与问答回答共用）。

- **正文**：不写死 `.text` 字号（继承系统 Body，随 Dynamic Type 缩放）；段落行距 `.em(0.42)`、段距 14pt、`fixedSize(vertical)`。
- **标题**：H1 极光短线（30×4 Capsule `accentFill`）+ 1.62em Bold；H2 左侧 4pt 极光竖条 + 1.3em Bold（笔记最高频标题层级）；H3 1.12em Semibold；H4 1em Semibold；H5/H6 降权到 ink2/ink3。
- **引用**：左侧 3pt `accentFill` 竖条 + `accentTint` 圆角 14 软底卡 + 1px accent 描边；文字 ink2（中文不用斜体）。
- **代码块**：圆角 14 `sunken` 卡 + 1px 描边；有语言时显示「● SWIFT」语言标签；等宽 0.82em，横向滚动不换行；行内代码 = 等宽 0.86em + accentText + sunken 底。
- **列表**：一级强调色圆点 5.5pt / 二级 4.5pt 半透明；有序列表序号 accentText Semibold + tabular；任务列表用 SF Symbol（完成 accentText）；列表底距 12pt、项距 3pt。
- **表格**：`horizontalBorders` 行分割 + 表头 `sunken` 底 + 偶数行 28% 斑马纹 + 圆角 12 外框；单元格 0.88em、表头 Semibold、垂直 8 / 水平 12 内距。
- **链接**：accentText + 单下划线；**分隔线**：居中三枚 4pt 圆点；**图片**：上下 4/16pt 边距。
- **Swift 6 并发**：MarkdownUI 的 block 构建闭包为非隔离，样式统一包进 18 个私有 `View` 包装类型（`AuraMDHeading1…`、`AuraMDBlockquote`、`AuraMDCodeBlock`、`AuraMDTable` 等），在 `body`（MainActor）里应用 SwiftUI 修饰器。
- **阅读卡间距**：`NotePage` 阅读卡内 `VStack(spacing: 18 → 8)`，与主题段落边距配合（段后 14pt + 8 ≈ 22pt 元素间距）。
- **验证**：主题预览样例（h2/h3/正文强调/链接/行内代码/引用/列表/任务/表格/代码块/分隔线）浅深两套渲染核对；`ScreenTests` 样例笔记更新为含引用/行内代码/加粗；模拟器 **57 单测 + 2 UI 冒烟全绿**（深测 4 项跳过）；Release arm64 免签构建通过，无新增警告；截图已本地归档（未随仓库发布）。

## UI 设计规范巡检（2026-12-28，Markdown 主题 + Phase A 全量审计）

**巡检口径（5 条）**：① 内距对称——卡片 / 内嵌槽 / 气泡 / 按钮上下、左右成对，光学补偿必须写明原因；② 圆角只用 `AuraRadius`（28 / 24 / 20 / 16 / 14 / 12）；③ 内距只用 `AuraSpace`（20 / 20 大卡 / 16 / 14 / 12）+ 小组件内部参数（2/4/6/8）；④ 同类容器同底色/描边/内距（Form 统一 `auraForm()`；卡片统一 16）；⑤ 热区 ≥44、封面叠加元素距边 6–8。

| # | 位置 | 问题 | 修复 |
|---|---|---|---|
| 1 | `AuraMarkdownTheme` 引用块 | 只有 `padding(.top, 11)`，底部内距为 0（文字贴边）；左侧竖条被 r14 圆角裁成月牙 | 上下 12 / 左 15 / 右 14 对称；竖条改 overlay `Capsule`（宽 3，上下各收 13，圆头不再被裁） |
| 2 | `AuraMarkdownTheme` H2 | 竖条固定 `minHeight 21 + top 2`：上方 2、下方悬空 6，上下不对称 | 竖条改 overlay `Capsule`（宽 4，上下各收 3），高度跟随标题行高 |
| 3 | `AuraMarkdownTheme` H1 | 上边距 10，与 H2–H6（14–24）节奏不一致 | top 10 → 24 |
| 4 | `FavoritesPage` | `.listStyle(.plain)` / `.scrollContentBackground(.hidden)` 误挂在 `Section` 上（对 List 无效），登录态仍是系统分组灰底 | 移到 `List`；收藏夹行改卡片行（内距 10 + r20 + 自定义 chevron 收进卡片 + 账号名样式化 section 头）；行点击改 `onTapGesture` + `navigationDestination(item:)`（`FavFolder: Hashable`） |
| 5 | `SettingsPage` / `SetupForm` / `OptionsEditor` | 设置首页有 Aura 画布，子页（后台与通知 / 存储空间 / 关于 / 生成设置 / 选项面板 / 引导表单）仍是系统灰底 | 新增 `auraForm()`（`scrollContentBackground(.hidden)` + `AuraBackground` + `tint(accentText)`），全部套用；OptionsEditor 错误文字改 `dangerText`、补 drag indicator |
| 6 | `AuraJobDetailSheet` | 失败卡内距 14 vs 其它卡 16；两处标题下间距 12 / 6 不一致；底部「修改选项 / 删除」不铺满且不等宽 | 统一 padding 16、标题下间距 10；按钮样式新增 `expands` 参数让两按钮等宽铺满 |
| 7 | `CreatePage` / `NoteChat` 输入 | 主输入 r14 不在圆角档位；备注框垂直内距 9；问答输入条垂直 11（与 44 发送钮差 2pt） | 主输入 r14 → `AuraRadius.control`（16）；备注 v9 → 10；问答输入 v11 → 12（高度 44） |
| 8 | `NotePage` 原文时间轴 | 节点圆点 `top 7`（中心 11.5）比时间戳胶囊中心（9.2）低 2.3pt | top 7 → 5 |
| 9 | `NotePage` 公式 / 截图块 | 公式卡 r16 与引用/代码（14）不同档；截图无圆角无描边 | 公式卡 r14（`AuraRadius.inset`）；截图 r12 裁切 + 1px line 描边 |
| 10 | 圆角 20 硬编码 | 6 处直接写 20，无 token | 新增 `AuraRadius.row = 20`，全部替换（笔记行、任务卡休息态、完成胶囊、问答气泡 ×3、收藏夹行） |
| 11 | `AuraSoftButtonStyle` | `small` 视觉高 ≈28（规范 34–44），44 热区留 8pt 不可见边，堆叠时底部显空 | 小号 padding v9 / h12、常规 v8 / h14 → 视觉高 ≈34，热区仍 44 |
| 12 | `AuraDurationBadge` | 11 semibold rounded、高 ≈17、r6、内距 5/2（规范：高 22、r8、白字 12 Medium、内距 6） | 12 Medium rounded、h6 / v4（高 22）、r8；封面内边距统一 6（头图 8） |
| 13 | `AuraConfigBanner` | 内距 14，且软按钮 5pt 不可见热区使底边视觉更宽 | padding 16 / 16 / 10（底部补偿 5pt 热区），视觉上下对称 |
| 14 | `AuraSearchField` 清除钮 / 完成胶囊关闭钮 | 热区 30×30 / 32×44 不足 44 | 视觉不变，热区扩到 44×44 |
| 15 | `FavoriteVideosPage` 底部 CTA | 系统 `.glassProminent` 与全局主按钮语言不一致、无页边距 | 改 `AuraPrimaryButtonStyle` + 左右 20 / 上 8 / 下 10 |

- 验证：Markdown 规范预览（单段引用 / 多段引用+列表、H1–H6、表格、代码有/无语言、分隔线，浅深 4 张）；`ScreenTests` 15 张重拍；模拟器 57 单测 + 2 UI 冒烟全绿（深测 4 项跳过）；Release arm64 免签通过、改动文件零警告；截图已本地归档（未随仓库发布）。

### 排版层级修订（2026-12-28，去除装饰线）

去掉 Markdown 主题里的装饰短线（H1 顶部短线 / H2 左侧竖条 / 引用块左侧竖条），改为纯「字号 × 字重 × 文字颜色」的分层方案。

| 层级 | 之前（带装饰线） | 现在（纯排版） |
|---|---|---|
| H1 | 上方 30×4 极光短线 + 1.62em Bold | **ink · Bold · 1.70em**（上 28 / 下 16） |
| H2 | 左侧 4pt 极光竖条 + 1.3em Bold | **ink · Bold · 1.34em**（上 26 / 下 10） |
| H3 | 1.12em Semibold | **ink · Semibold · 1.14em**（上 20 / 下 8） |
| H4 | 1em Semibold（ink） | **ink2 · Semibold · 1.02em**（上 18 / 下 6） |
| H5 | 0.92em Semibold（ink2） | ink2 · Semibold · 0.92em（上 16 / 下 6） |
| H6 | 0.85em Semibold（ink3） | ink3 · Semibold · 0.86em（上 16 / 下 4） |
| 引用块 | 左侧 3pt 竖条胶囊 + accentTint 卡 | **去掉竖条**；保留 accentTint 软卡 + 1px 描边，文字 **ink2 · Medium**，四边对称内距（上下 12 / 左右 14） |

- H1–H3 纯 ink 靠字号/字重分层；H4–H6 逐级降为 ink2 / ink3，形成颜色层级；强调色只保留在链接 / 行内代码 / 列表标记 / 任务勾选 / 分隔点。
- 验证：临时主题预览（单段引用、多段引用+列表、H1–H6、表格、代码、分隔线，浅/深 4 张，已删测试）；`ScreenTests` 重拍；全量测试与 Release arm64 构建通过。

## 大纲并入正文：目录按钮临时调出 + 章节跳转（2026-12-28）

不再有独立的「大纲」内容，大纲并入正文；正文右上角一个「目录」按钮临时调出章节列表，**唯一职责是点选后跳转到正文对应章节**，选完即收起。

**数据模型（`NoteDocument.swift`）**
- 正文改为块表 `blocks: [Block]`（`id` 连续，块类型 = `.markdown(String)` / `.formula` / `.screenshot`），`outline: [Heading]`（`id` = 该章节块的 `Block.id`）与 `outlineDepths`（相对最浅标题归一化，0 起、最多 2 级）。
- 原有公式 / 截图切分保留；新增 `sections(_:)` 按 ATX 标题行（`#`–`######`）把 Markdown 切成「章节块」：
  - 仅标题行开头的块进入 `outline`（列表项不再进目录，目录只服务「跳转到章节」）；
  - 围栏代码块（```³ / ~~~³，允许 ≤3 前导空格、闭合长度 ≥ 开启）内部的 `#` 不切分、不入目录；`#标签`（无空格）、`#######`、四空格缩进、空标题均不算标题；闭合 `###` 序列会去掉；
  - 同名标题各自独立锚点（按块 id，不依赖标题文本）；序言与公式/截图后的续段作为无标题块保留。
- `outlineDepths`：`##` → 0、`###` → 1、`####` → 2（封顶）；只有 `###` 时以它为顶层。

**渲染（`NotePage.swift`）**
- 阅读卡从 `VStack(spacing: 8)` 改为 `VStack(spacing: 0)` + 每块 `.padding(.top, gapBefore(block)).id(block.id)`：标题块用该级标题在主题里的上边距（28 / 26 / 20 / 18 / 16 / 16），其余块用 `NoteDocument.blockGap = 12` —— 与 MarkdownUI 内部 `BlockSequence`「前块底边距 / 后块上边距取 max」口径一致，切块后行距、段距与整段渲染逐像素相同（ScreenTests 对比确认）。
- `note` 面板改用 `ScrollViewReader` + 非懒 `VStack`（阅读卡本就全量渲染，懒加载无收益，且 `scrollTo` 需要到达卡片内部锚点）。
- 跳转时序：目录行点按 → `outlineTarget = heading.id` + `showOutline = false` → sheet `onDismiss` 触发 `applyOutlineJump()` → `jumpTarget` 变化 → `withAnimation(easeInOut 0.28 / 减弱动态时 nil)` `proxy.scrollTo(id, anchor: .top)` + `.sensoryFeedback(.selection)`。目标块顶对齐视口顶，标题自带 20–28pt 上留白，不贴分隔。
- 工具栏：**「目录」按钮只在「笔记」面板出现**；原文/问答保留分享与「···」；问答的清空钮不变。sheet 仍为系统 `.presentationDetents([.medium, .large])` + r28 + 拖拽指示（不另造浮层）。

**目录 UI（符合 v2.2 柔光拟态规范）**
- 背景 `AuraBackground`；导航栏 inline「目录」+「完成」；顶部说明「共 N 个章节 · 点按跳转到正文」（13 ink2）。
- 行 = `Button`（`AuraSoftButtonStyle` 之外的卡片行：`.auraSoft(radius: AuraRadius.control)`、内距 v10 / 前 14+14×depth / 后 12、minHeight 44、chevron 收进卡片）：**层级只用缩进 + 字号 + 字重 + 颜色**（不使用装饰线）——深度 0：15 Semibold ink；深度 1：14 Medium ink；深度 2：14 Regular ink2。按压反馈 `AuraOutlineRowStyle`（scale 0.985 + opacity 0.86，尊重减弱动态）。
- 无障碍：行 `accessibilityLabel(title)` + hint「跳转到该章节」；chevron 隐藏；空态 `AuraEmptyArt(list.bullet.indent / 暂无目录 / 笔记里出现标题后，这里就能快速跳转到对应章节。)`。

**测试与验证**
- 新增 `Tests/NoteDocumentTests.swift` 7 项：目录仅标题且锚点 id 指向标题块、代码围栏内标题忽略、非法标题形式忽略 + 闭合 `##` 去除、同名标题独立锚点、公式/截图块 id 连续且锚点正确、`outlineDepths` 归一化、`blockGap`。
- 模拟器探针（临时 UI 测试 + 夹具笔记，验证后已删除）：8 章节长笔记 → 点「目录」→ 点「第五章」→ sheet 收起 → 第五章 minY 落在视口上部（100–430）；再跳第八章（末章贴底可见）；再跳回第一章回到顶部。截图已本地归档（未随仓库发布）。
- 模拟器全量：**64 单测 + 2 UI 冒烟全绿**（深测 4 项跳过）；Release arm64 免签通过；`ScreenTests` 15 张重拍确认正文间距不变。

## 配色清淡化（2026-12-28，全应用低饱和色板）

配色偏浓 → 联网调研成熟配色体系后重定 token（全部集中在 `App/UI/AuraTheme.swift`，组件与页面自动跟随）。

**调研结论（参考体系）**
- **Radix Colors**（12 步色阶：9 实色 / 11 低对比文字 / 12 高对比文字；indigo·violet 作强调，green·amber·red 作语义，slate 中性）——结构骨架与无障碍口径；
- **Catppuccin**（Latte/Mocha 粉彩）、**Flexoki**（纸墨低彩）、**Open Color / Tailwind**（取色原料，500–600 档偏艳）——气质参考；
- Apple HIG 系统色饱和度偏高，只留给系统控件，不用作品牌色。

**色板变更（旧 → 新）**

| Token | 旧（浅 / 深） | 新（浅 / 深） | 校验 |
|---|---|---|---|
| accentFill 渐变 | `#3A5FE2→#5B44E0→#8340DD` / `#4B66E0→#6A52E0→#8154DE`（HSL S 70–74%） | `#586FCA→#625BC8→#7C5DC6`（深浅一致；S 52/50/48%） | 白字 4.62 / 5.45 / 4.95 |
| accentText | `#345CD8` / `#9DB0FF`（S 68% / 100%） | `#5952BC` / `#ADB0E6`（S 44% / 54%） | 浅：surface 5.94 / canvas 5.69 / sunken 5.14 / 13% tint 4.93；深：7.65 / 9.11 / 5.77 |
| accentTint | accentText 13% | 同（随 accentText 变淡） | — |
| success 填充 / 文字 | `#16B364` / `#06753D`（S 78/90%） | `#30A46C` / `#236F4F`（S 55/52%）；深色 `#7DCAA6`（S 42%） | 填充对 surface 3.00；文字 surface 5.77 / tint 5.20 / sunken 4.99 |
| warn 填充 / 文字 | `#F79009` / `#9E5000`（S 94/100%） | `#D4A35C` / `#8B5F23`（S 58/60%）；深色 `#DFBB86`（S 58%） | 填充 2.17（保留 1px 文字色描边）；文字 5.30 / tint 4.93 / sunken 4.59 |
| danger 填充 / 文字 | `#F04438` / `#BE261E`（S 86/73%） | `#D37069` / `#A94942`（S 55/44%）；深色 `#E09690`（S 56%） | 填充 3.17；文字 5.36 / tint 4.82 / sunken 4.64 |
| 背景光斑 | `#7C5CFF` 10% / `#22D3EE` 6% | `#8B86E8` 9% / `#8FD2E4` 5% | — |
| 主按钮辉光 | accentText 36%（按下 18%） | 26%（按下 14%）；`AuraGlowModifier` 30/24% | 减轻彩色光晕 |
| 设置页系统色 | `.foregroundStyle(.red)` ×3 | `Aura.dangerText` | 统一走语义 token |

- 主色由「艳蓝→紫」改为「长春花蓝→靛紫→薰衣草紫」的莫兰迪渐变；语义色统一变成灰绿 / 蜂蜜 / 陶土红；深色模式沿用同一渐变与柔和文字色（`#ADB0E6` 淡紫罗兰、`#7DCAA6` / `#DFBB86` / `#E09690` 粉彩语义色）。
- 设计文档 §4.1 色彩表（CSS 变量 / rgba 光晕 / mockup 色块）已同步；`ScreenTests` 15 张（浅 / 深 / 超大字）核对无破版。

## 后台任务无法继续修复（2026-12-28）

真机复现（23 分钟无字幕视频、本地 SenseVoice）：持续后台任务能正常保活下载与转写，但进度停在 22% 的「正在提取音轨」，约 40 秒后系统触发 expirationHandler，任务变为 PAUSED_BY_SYSTEM。原因与修复：

- **提取音轨期间没有进度回报**：23 分钟音轨在真机上抽取约 65 秒，进度条长时间停在 22%，系统按「不报告进度的任务会过期」回收后台任务。`MediaTranscoder` 改为 `requestMediaDataWhenReady` + `copyNextSampleBuffer` 拉取循环并支持进度回调；`MediaKit.extractAudio` 与 `NotePipeline` 将提取进度映射到 22% → 30%，总进度与系统实时活动持续更新。
- **后台任务标识符复用**：`BGContinuedProcessingTask` 约定每个作业使用唯一标识符（通配模式 `<bundle>.<context>.*`）。`ProcessGuard.submit` 改为每次提交动态注册并提交 `com.hariteki.bilinote.continuedProcessingTask.<随机后缀>`，不再复用固定 `.batch`。
- 验证：同一视频在后台完成下载 → 音轨提取（约 66 秒，进度持续更新）→ 本地转写 → 抽帧并进入总结阶段，未被系统过期；后续失败为模型账户余额不足，与后台保活无关。新增媒体测试断言提取进度非空且到达 100%；模拟器 74 项单测全绿。
