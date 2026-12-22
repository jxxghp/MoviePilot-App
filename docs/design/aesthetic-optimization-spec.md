# MoviePilot-App 三端美学优化执行规范

> **受众说明**：本文档专为**执行型开发代理**编写。所有审美判断已被翻译为**确定性的数值、布尔条件、禁用模式、精确文件位置与可脚本验收的规则**。执行时**严禁自行发挥“更好看的配色/装饰”**，严格按本文档逐条落地。

- **适用仓库**：`MoviePilot-App`（iOS SwiftUI / Android Jetpack Compose / HarmonyOS NEXT ArkUI）
- **证据基准**：2026-12-22 三端实测截图（`screenshots/`）与对应最新源码核对
- **相关 SSOT**：[palette.json](../../shared/design-tokens/palette.json)、[surfaces.json](../../shared/design-tokens/surfaces.json)、[layout.json](../../shared/design-tokens/layout.json)

---

## 0. 执行铁律（开工前必读）

1. **禁止引入模糊调整**：不要凭感觉改“柔和一点”“高级一点”“稍微留白”。只使用本文档给出的 Hex、透明度、尺寸、个数和显隐布尔条件。
2. **禁止新增装饰元素**：禁止主动新增渐变边框、呼吸/脉冲光点、卡通贴纸、彩色图标背景块、小红点角标。
3. **一次只改一批**：按 `Batch 1 → Batch 2 → Batch 3 → Batch 4` 顺序推进；每批改完执行该端最小构建/单测检查。
4. **不要碰业务接口与 Rust 协议**（除任务 **T11** 明确涉及 `mp-core-plugin` 布局规划外）。
5. **不要使用 `/tmp`**：遵守仓库根目录与各端 `AGENTS.md` 的外置缓存约定（Android `GRADLE_USER_HOME=/Volumes/DISK/Android/gradle-home`；iOS `-clonedSourcePackagesDirPath /Volumes/DISK/Xcode/SourcePackages`）。
6. **区分「历史截图」与「当前源码」**：修改任何文件前，先打开该文件确认当前实现；若**第 1 节**标记为已改进，**禁止回退或重复重写**。

---

## 1. 当前源码已改进 / 禁止回退清单

以下问题曾在旧版截图中出现，但核对当前源码后已修正；执行时**跳过实现，仅在最终重拍图册时复核截图**：

| 历史截图现象 | 当前源码状态 | 位置 |
| --- | --- | --- |
| Harmony 媒体详情页出现亮蓝「电影」+ 荧光绿「已入库」彩虹胶囊 | 已改为克制影院排版：纯文字 `年份 · 类型 · 数据源` + 柔和状态角标 | [MediaDetailPage.ets](../../harmony/features/media/src/main/ets/MediaDetailPage.ets#L944-L970) |
| Harmony 仪表盘显示无千分位 `31585` 与「电影库/自动追更」无效标签 | 已提供 `formatCount()` 千分位格式化与 `monthlyBadgeText()`（`本月 +N`） | [DashboardPages.ets](../../harmony/features/dashboard/src/main/ets/DashboardPages.ets#L438-L441) |
| iOS「更多」页 `资源与媒体流转` 5 张卡孤卡 | 已重构为非对称 Bento 拼图 + 扩展双卡 + 3×2 极简图标坞 | [NativeMoreHubPage.swift](../../ios/MoviePilot/NativeV2/Pages/NativeMoreHubPage.swift#L165-L230) |
| Harmony 订阅编辑页危险操作混排 | 订阅编辑弹窗底部已实现独立「取消订阅」按钮（仍需核对列表页卡片主行是否还有裸露垃圾桶） | [SubscribePages.ets](../../harmony/features/subscribe/src/main/ets/SubscribePages.ets#L1282-L1305) |

---

## 2. 全局硬规则表（所有页面通用，可直接套用）

### 2.1 状态徽标与小胶囊配色（解决对比度低于 WCAG AA）

**禁止**：在 11–13sp 的徽标/小胶囊上使用以下“高亮实心底 + 纯白字”组合（实测对比度全部低于 `4.5:1`）：

- `#317AF7` + `#FFFFFF` = `3.99:1`（不达标）
- `#9E7AF5` + `#FFFFFF` = `3.20:1`（不达标）
- `#EB6B9E` + `#FFFFFF` = `2.95:1`（不达标）
- `#34C759` + `#FFFFFF` = `2.22:1`（不达标）
- `#3DC78F` + `#FFFFFF` = `2.15:1`（不达标）
- `#F2A33D` + `#FFFFFF` = `2.08:1`（不达标）

**强制替代配方**（暗色模式，背景底色 `#12161E` ~ `#181C26`）：

| 语义 | 背景 Fill（带透明度） | 文字色 Hex | 边框（可选 `0.5`~`0.8`pt/dp） | 适用场景 |
| --- | --- | --- | --- | --- |
| 成功 / 已入库 / 免费 / 订阅中 | `#75E6A3` @ `16%` | `#8CF0B4` | `#75E6A3` @ `26%` | 免费、已入库、运行中、订阅中 |
| 信息 / 分辨率 / 常规标签 | `#75C7FF` @ `16%` | `#8FD3FF` | `#75C7FF` @ `26%` | 2160p、1080p、HDR 等 |
| 品牌 / 强调（中性底） | 当前 `accent` @ `16%` | 提亮版 `accent`（或 `#E6ECFA`） | 当前 `accent` @ `30%` | 选中/核心类型胶囊 |
| 警告 / 评分 / 字幕 | `#FFCC6B` @ `16%` | `#FFD98A` | `#FFCC6B` @ `26%` | 中字、50%、评分高亮 |
| 危险 / 错误 / 卸载 | `#FF8A94` @ `16%` | `#FFA3AB` | `#FF8A94` @ `28%` | 删除、卸载、异常 |
| 中性 / 站点名 / 编码 | `#FFFFFF` @ `10%` | `#E6EAF2` | `#FFFFFF` @ `14%` | 站点名+Logo、HEVC、BluRay、普通 |
| 实心浅胶囊（选中 Tab） | `#BAC8F5` 或 `#F0F2F7` | `#0A1220` | 无 | Android 选中态大胶囊（实测 `11.31:1`） |

> **海报角标特例**：浮在电影海报图片上的评分/状态角标，底色固定 `#000000` @ `66%`（叠加系统模糊优先），文字 `#FFFFFF` 或 `#FFD98A`。**禁止**用实心亮绿 `#34C759` 圆圈盖在海报右上角。

### 2.2 一级导航底栏与悬浮 AI 球显隐矩阵

> **平台尊重说明**：iOS 26 Liquid Glass 官方范式（如 App Store / Apple Music / Podcasts）允许在常规浏览型 push 详情页保留主悬浮底栏；不要一刀切隐藏 iOS 常规详情页底栏。同时保留机器人悬浮入口的默认贴边交互，仅在重交互/画布页隐藏并收紧贴边时机。

| 页面类型 | iOS 主 4+1 悬浮底栏 | Android / Harmony 主底栏 | 悬浮 AI 机器人球 |
| --- | --- | --- | --- |
| 一级主 Tab（发现 / 订阅 / 我的 / 更多） | **显示** | **显示** | **保持默认开启**（默认贴右边缘） |
| 常规浏览 push 页（媒体详情 / 人物 / 探索 / 媒体库 / 设置列表） | **保持显示**（须保证滚动到底有足够 `bottom` 留白不被压字） | **保持各端现状**（隐藏） | **保持默认贴边**（切换页时不重置为非贴边悬浮态） |
| 强表单/重交互/画布页（工作流节点画布 / 播放器 / 3D 勋章检视 / 消息弹层 / 插件管理） | **隐藏**（避免底部双层浮层叠压） | **隐藏** | **强制隐藏**（对齐 Harmony `Index.ets:1680-1683`） |
| AI 智能助手对话页 | **隐藏** | **隐藏** | **强制隐藏** |

### 2.3 数量上限与对称规则

- **卡片内标签上限**：站点资源卡片首部胶囊区最多展示 **4 枚**（优先级：`1. 站点名+Logo` → `2. 分辨率` → `3. 促销/免费` → `4. HDR/杜比 或 同规格数量`）。其余编码、音轨、字幕、制作组、类型信息移入详情弹窗或压缩为标题下方单行纯文本 `·` 分隔。
- **2 列网格禁止孤卡（Odd Orphan Card）**：任何 2 列卡片网格如果项目数为奇数且 `>= 3`：
  - 方案 A（首选）：**补充 1 个合理入口**凑偶数；
  - 方案 B：**最后 1 项横跨 2 列**（`span = 2`）；
  - 方案 C（适用于 ≤5 个色板预设）：改为**单行横向滑动圆点/色卡条**。
- **一级设置列表图标**：所有一级设置入口行（如 `订阅与搜索`、`下载器`、`媒体服务器`、`通知渠道`、`主题与外观`、`目录与存储`）**强制使用单色语义系统符号**（白/浅灰或主色微染）；**禁止**把某个具体服务/渠道实例的彩色品牌 Logo（如 Chrome、qBittorrent、Emby、SMB）提升到设置一级菜单行。
- **数字格式化**：
  - 整数计数（做种数、片数、集数、粉丝数）：**禁止输出 `.0`**（如 `240.0` → `240`）；
  - `>= 1000` 的整数统计：**强制加千分位逗号**（如 `31585` → `31,585`）。
- **破坏性操作**：列表卡片主行（非编辑态）**禁止常驻裸露红色删除/垃圾桶按钮**；必须收进长按菜单、左滑操作或编辑弹窗底部（附确认对话框）。

### 2.4 跨端术语统一表

| 位置 | 统一文案（简体中文） | 禁止混用的旧文案 |
| --- | --- | --- |
| 发现页底部模块编辑按钮 | `自定义发现模块` | `管理发现模块` |
| 订阅卡编辑规则按钮 | `规则` 或 `编辑`（建议三端统一为 `编辑`） | 同屏/跨端各叫各的 |
| 订阅卡无日期/等待状态 | `待定` / 简短倒计时（如 `3 天后`） | 长句 `等待高优先级资源命中` 挤爆卡片 |
| 语言切换按钮（中文环境） | `简体中文` | `简体` |
| 勋章分类 `community` | `社区` | 裸英文 `community` |
| AI 工具调用折叠标题 | `已完成 {n} 项工具调用` | `（查询了 X 个技能说明，查询了 Y 次数据，执行了 Z 次操作）` |

---

## 3. 分批可执行任务清单（按 ROI 排序）

---

### Batch 1：做减法与修底线（P1，改动小、视觉提升最大）

#### T01 · 三端 · 保持悬浮 AI 机器人默认开启，收敛贴边态与画布页隐藏

- **目标文件**：
  - iOS：[NativeAgentFloatingMascot.swift](../../ios/MoviePilot/NativeV2/NativeAgentFloatingMascot.swift#L329)（默认 `normalizedX = 0.96`）、`scheduleIdleDock()`（#L800-L812）、[NativeAgentPetOverlayHost.swift](../../ios/MoviePilot/NativeV2/NativeAgentPetOverlayHost.swift#L579)
  - Android：[AndroidAgentPetOverlayHost.kt](../../android/core-plugin-host/src/main/java/com/moviepilot/pluginhost/runtime/AndroidAgentPetOverlayHost.kt)
  - Harmony：[Index.ets](../../harmony/entry/src/main/ets/pages/Index.ets#L1680-L1684)（已对 `messages`/`workflowCanvas`/`plugins` 隐藏，可作为三端参考）
- **核实后结论**：**不要改为默认关闭**。iOS 源码已实现 `normalizedX = 0.96` 与 `scheduleIdleDock()`（闲置 `4.2s` 后自动 `isIdleDocked = true` 贴边）。旧截图里显得挡住中间按钮，是因为切页/渲染时处于**未贴边的活跃态**（以及画布/重交互页未隐藏）。
- **精确改法**：
  1. **保留三端默认开启**（不修改 `showAgentMascot` / `KEY_SHOW_AI_MASCOT` 默认值）。
  2. **iOS**：保持默认 `isIdleDocked` 贴边语义——切页/非拖拽状态下不要重置回屏幕内悬浮位置；仅在用户正在拖拽或 `thinking == true` 时展开离开边缘；**按 2.2 矩阵**在 `workflowCanvas`、`messages`、`plugins`、`player`、`agent` 页面强制隐藏。
  3. **Android / Harmony**：核对是否已实现松手自动吸边与闲置贴边（当前在 `OverlayHost` 未检索到 `idleDock` / `isDocked`）；若无，补上松手自动贴近最近左右边缘的逻辑；Android 同步在 `workflowCanvas` 等画布/播放器页隐藏。
- **禁止事项**：不要默认隐藏或删除 AI 悬浮入口，不要砍掉用户已有的贴边休眠与拖拽交互。
- **机械验收**：
  - 刚打开发现/详情/订阅等页面时，机器人稳定停靠在右边缘贴边位置，不压住页面水平 `20%~80%` 区域内的文字与按钮；
  - 打开工作流画布、AI 对话、消息弹层时，机器人自动隐藏；返回主页面后恢复贴边。

#### T02 · Harmony · 修复站点资源「学校」胶囊同色隐身

- **目标文件**：[DownloadPages.ets](../../harmony/features/download/src/main/ets/DownloadPages.ets#L1254-L1269)
- **现状问题**：站名胶囊直接 `.backgroundColor(this.accentHex)`（默认 `#317AF7`）+ 白色粗体字 + 蓝色站点 Logo，导致「学校」站图标几乎完全融进背景，`#317AF7` vs 白字对比度仅 `3.99:1`。
- **精确改法**：
  - 将该 `Row` 的背景色从 `.backgroundColor(this.accentHex)` 改为：
    - 暗色模式：`#26FFFFFF`（即 `#FFFFFF` @ `15%`）
    - 浅色模式：`#14000000`（即 `#000000` @ `8%`）
  - 添加柔和描边：`.border({ width: 0.7, color: this.isDark ? '#24FFFFFF' : '#1F000000' })`
  - 文字色改为：暗色 `#E6EAF2`、浅色 `#1C1F26`（对比度 > `10:1`）。
  - 检查同一文件中 `NativeAdaptiveBadge`（第 1272–1278 行）的其它分辨率/编码胶囊，对齐 **2.1 节** 的 `16%` 柔底规范，去掉实心高饱和底。
- **禁止事项**：不要用实心 `accentHex` 或任何品牌纯色做站名胶囊底色。
- **机械验收**：
  - 重拍 Harmony 站点资源页，蓝色 Logo 站（「学校」等）图标清晰可辨，文字清晰锐利。

#### T03 · 三端 · 状态徽标高对比规范化 & iOS 探索页恢复海报评分

- **目标文件**：
  - iOS：探索页海报网格（搜索 `checkmark.circle.fill` 与 `NativeExplore` / `NativeDiscover` 中已入库角标）；共享语义色 [palette.json](../../shared/design-tokens/palette.json#L73-L80) 消费处
  - Android：检查 `feature/subscribe`、`feature/download`、`feature/discover` 中实心亮色徽标
  - Harmony：检查 `NativeAdaptiveBadge` 实现（`harmony/commons/design_system/`），确保所有 tint 徽标为 `16%` 柔底 + 提亮字色，而非实心底白字
- **现状问题**：iOS 探索页已入库条目用实心亮绿圆 `#34C759` + 白勾覆盖了原本右上角的评分胶囊（对比度仅 `2.22:1`），且无法查看作品评分。
- **精确改法**：
  1. iOS 探索页海报角标：
     - **保留**右上角评分胶囊（底 `#000000` @ `66%`、星标 `#FFD98A`、数字 `#FFFFFF`）；
     - 将「已入库」标记移动到海报**左上角**，使用 `22×22pt` 圆形半透明深底 `#000000` @ `66%` + 柔和翡翠勾 `#75E6A3`（无白边荧光绿），或作为标题行末尾小圆点+文字。
  2. 三端所有非主 CTA 的小状态胶囊（如 `订阅中`、`免费`、`50%`、`HDR`、`中字`、`运行中`）统一改用 **2.1 节柔底配方**。
- **禁止事项**：禁止用 `#34C759`、`#F2A33D`、`#3DC78F`、`#EB6B9E` 做小尺寸白字标签底色。
- **机械验收**：
  - 在 iOS 探索页截图上，已入库作品（如《钢铁侠》《奥德赛》）右上角**仍能看到评分**，左上角已入库标记不刺眼；
  - 用 **第 4 节** 的 Python 对比度脚本校验新配色，所有正文/徽标文字对比度 `>= 4.5:1`。

#### T04 · iOS · 仅在全屏画布/重交互页隐藏主底栏，常规详情页保持显示并补足底部留白

- **目标文件**：[NativeV2MainShell.swift](../../ios/MoviePilot/NativeV2/NativeV2MainShell.swift#L4755-L4766)（`NativeLegacyHideSystemTabBarModifier` 及 iOS 26+ `TabView` / `NavigationStack` 对应修饰符）
- **修订说明**：iOS 26 Liquid Glass 官方范式（如 App Store / Apple Music）会在常规浏览型详情页保留底部悬浮胶囊底栏。因此**常规 push 详情页、探索、站点资源、设置列表无需强制隐藏底栏**。
- **精确改法**：
  1. **仅对以下重交互/双层浮层冲突页**挂载 `.toolbar(.hidden, for: .tabBar)`：
     - `workflowCanvas`（工作流节点画布：否则底部同时叠「节点属性条 + 4+1 主底栏」）；
     - 播放器、3D 勋章全屏检视、AI 对话弹层。
  2. 常规浏览型 push 页（`mediaDetail`、`personDetail`、`explore`、`settingsHub`、`appearance`、`siteResources` 等）**保持底栏显示**，仅确保页面滚动容器底部留有足够 `safeArea` / 底部内边距（滚动至最后一项时不被底栏压住文字或开关）。
- **禁止事项**：不要在常规浏览详情页或 4 个一级根 Tab 上隐藏底栏；确保边缘右滑返回手势正常可用。
- **机械验收**：
  - 打开 `工作流画布` 时底部仅显示节点属性条，无 4+1 主底栏叠加；
  - 打开 `媒体详情` / `主题与外观` / `设置` 时底栏保留且滚动到底部最后一行完全可见无遮挡。

#### T05 · Harmony · 修复设置一级菜单彩色品牌图标混用（移除 Chrome 球）

- **目标文件**：[SettingsPages.ets](../../harmony/features/settings/src/main/ets/SettingsPages.ets#L2638-L2647) 与 `#L7482-L7530` 附近全部 `HarmonySettingsRow`
- **现状问题**：设置页一级行「通知渠道」图标绑定了 `primaryNotificationType()`，导致该行渲染为一个彩色 **Google Chrome 浏览器球**；同时整组混排了 `qb`、绿色播放器、黄色 `SMB` 文件夹与蓝框 `AI` 笔标，语义混乱。
- **精确改法**：
  - 一级设置页所有 `HarmonySettingsRow` 移除 `logoKind`/`logoValue` 实例化品牌 Logo，统一改为 `SymbolGlyph` 单色系统图标（`18vp` 图标置于 `32×32vp` 圆角 `9vp` 容器内；容器底色暗色 `#1FFFFFFF`、浅色 `#0D000000`，图标色暗色 `#E6EAF2`、浅色 `#1C1F26`）：
    - `订阅与搜索` → `sys.symbol.magnifyingglass`
    - `媒体数据源` → `sys.symbol.worldclock`（或地球符号）
    - `下载器` → `sys.symbol.arrow_down_circle`
    - `媒体服务器` → `sys.symbol.play_round_rectangle`（或磁盘/屏幕符号）
    - `整理与目录` → `sys.symbol.folder`
    - `播放偏好` → `sys.symbol.play_fill`
    - `通知渠道` → `sys.symbol.bell`
    - `主题与外观` → `sys.symbol.paintbrush`
    - `社区勋章` → `sys.symbol.star_circle`
  - 若 `primaryNotificationType()` 无其它调用方，保留私有用处或清理。
  - **二级列表内部**（如已配置的下载器列表、已配置的通知渠道连接列表）**继续保留** `HarmonyEntityLogo` 品牌 Logo。
- **禁止事项**：不要把任何第三方服务 Logo 放回一级设置枢纽页。
- **机械验收**：
  - 重拍 Harmony 设置页截图，「通知渠道」旁为单色铃铛图标，不再出现 Chrome 球或彩色杂烩图标。

---

### Batch 2：去冗余与统一视觉语言（P2）

#### T06 · Android & Harmony · 删除大胶囊 Tab 正下方的冗余短横线指示条

- **目标文件**：
  - Android：[ExpressiveComponents.kt](../../android/design-system/src/main/java/com/moviepilot/designsystem/ExpressiveComponents.kt#L377-L437)（全仓 32 处调用）
  - Harmony：[CinematicSurfaces.ets](../../harmony/commons/design_system/src/main/ets/components/CinematicSurfaces.ets#L556-L573)（及同文件 `#L780-L796` 若有同类指示条）
- **现状问题**：选中的实心高亮大胶囊正下方又画了一根短横线（Android 24dp×3dp，Harmony 蓝横线），属于多余的双重强调。
- **精确改法**：
  - Android：删除 `ExpressivePillTabRow` 内 `indicatorWidth` 动画与第 `430-436` 行底部的 `Box` 横杠；将 `Column` 的 `spacedBy` 去掉（直接用外层 `Box` 即可）。
  - Harmony：删除 `CinematicSurfaces.ets` 第 `572` 行附近的短横线指示条元素（保留选中态实心胶囊填充与未选中态淡底）。
- **机械验收**：
  - Android 与 Harmony 的「订阅」「探索」「插件中心」页面，选中胶囊下方不再出现悬空短横线。

#### T07 · iOS & Android · 去除 3D 社区勋章单枚白边红点并统一文案

- **目标文件**：
  - iOS：查找 `我的 / Dashboard` 渲染 `社区勋章` 宫格的 Swift 文件（搜索 `枚新勋章` 与 `社区勋章`）
  - Android：[DashboardAndDiagnosticsScreens.kt](../../android/feature/dashboard/src/main/java/com/moviepilot/feature/dashboard/DashboardAndDiagnosticsScreens.kt#L883-L900) 及其调用的勋章宫格组件
- **现状问题**：iOS 与 Android 在 7 枚 3D 金属宝石勋章每枚右上角都打上白边大红点，标题栏再挂一个红底 `7 枚新勋章`，视觉噪点极重；且文案与 Harmony 不一致（iOS/Android `编剧 / 核心`，Harmony `核心代码贡献`）。
- **精确改法**：
  1. **删除单个勋章右上角的红点**（`Circle` 红点 overlay 全部移除）。
  2. 将标题栏红底胶囊 `7 枚新勋章` 改为暗金柔和角标：`earned/total`（例如 `7/7`，背景 `#FFCC6B` @ `16%`，文字 `#FFD98A`，字号 `11.5~12sp` Bold），对齐 HarmonyOS `26-dashboard-top.jpg` 的干净效果。
  3. 若需区分「核心 / 荣誉」层级，只用文字副标（暗灰 `#8A93A5`），不要一部分加描边胶囊、一部分不加。
  4. **统一三端勋章显示标题**：统一读取 `shared/assets/` / `shared/core-rust` 中同一套 `title` 字段，严禁某一端硬编码另一套短名。
- **机械验收**：
  - iOS 与 Android `我的` 页勋章区不再出现任何红色圆点或红底胶囊，呈现克制的 `7/7` 暗金角标。

#### T08 · Harmony · 3D 勋章详情页去英文裸露 & 降级次要按钮

- **目标文件**：[DashboardPages.ets](../../harmony/features/dashboard/src/main/ets/DashboardPages.ets#L700-L760)（关键行 `#L738`）
- **现状问题**：
  - `#L738` 直接渲染英文 `medal.category`（显示 `community`）；
  - 右上角「刷新勋章」使用实心亮蓝大胶囊，抢了底部主按钮「佩戴勋章」的焦点；
  - `解锁时间：2023-06-10` 和 `当前等级：Tier 4` 使用亮蓝文字 `#317AF7`（对比卡片底 `#161B24` = `4.32:1` 且像不可点的伪链接）。
- **精确改法**：
  1. 新增 `medalCategoryLabel(raw: string)` 映射函数：`community` → `社区`、`core` → `核心`、`honor` → `荣誉`、`beta` → `测试`、`event` → `活动`（未知原样返回）。
  2. 右上角「刷新勋章」改为透明/弱描边次级按钮（或纯刷新图标按钮 `sys.symbol.arrow_clockwise`，`36×36vp`），把唯一实心主按钮留给底部 `佩戴勋章`。
  3. `解锁时间`、`当前等级` 的值文字色由 `this.accentHex` 改为暗色 `#E6EAF2` / 浅色 `#1C1F26`。
- **机械验收**：
  - 打开任意 3D 勋章详情，不再出现裸英文 `community`，主视觉焦点集中在 3D 勋章与底部 `佩戴勋章` 按钮。

#### T09 · Android · 修正 `sapphire_ink` 主题预览播放器撞色（蓝配酒红）

- **目标文件**：[AppearanceStore.kt](../../android/design-system/src/main/java/com/moviepilot/designsystem/AppearanceStore.kt#L201-L254)（预览卡消费点在 [SettingsAndPluginsScreens.kt](../../android/feature/settings/src/main/java/com/moviepilot/feature/settings/SettingsAndPluginsScreens.kt#L832-L867)）
- **现状问题**：选中「深海蓝调」时，实时预览卡下半截「正在播放 · 交互预览」渲染为丝绒酒红/粉色，让用户误以为主题色未生效或串色。
- **精确改法**：
  - 打开 `AppearanceStore.kt` 中 `id = "sapphire_ink"` 定义块，将 `playerTint` 与 `playerAccent`、`playerOnAccent` 调整为**与深海蓝同色系**：
    - 深色模式：`playerTint = Color(0xFF17263D)`，`playerAccent = Color(0xFF9EC5FF)`，`playerOnAccent = Color(0xFF0A1628)`
    - 浅色模式：`playerTint = Color(0xFFE6EEFA)`，`playerAccent = Color(0xFF2858A8)`，`playerOnAccent = Color(0xFFFFFFFF)`
  - 检查其余 4 套色板（`berry_velvet`、`mint_aurora`、`warm_terracotta`、`expressive_violet`），确认每套色板的 `playerTint` 与其自身 `primary` 色相角差 `<= 45°`。
- **机械验收**：
  - 切换 5 套色板时，预览卡上半部导航胶囊与下半部播放器卡**始终同色系联动**。

#### T10 · Harmony · 修复 AI 助手发送按钮禁用态误导与消息区大片留白

- **目标文件**：[AgentChatPage.ets](../../harmony/features/agent/src/main/ets/AgentChatPage.ets#L1374-L1386)（以及消息列表容器）
- **现状问题**：
  - `#L1380` 背景色写死为 `this.sending && !this.hasDraft() ? '#E84855' : this.accentHex`，导致**输入框为空、`.enabled(false)` 时发送按钮依然显示全亮实心蓝色**，误导用户点击；
  - 截图 [37-agent-chat.jpg](../../screenshots/harmony/37-agent-chat.jpg) 单条对话时顶部约 1/3 区域全黑。
- **精确改法**：
  1. 发送按钮背景色改为三态：
     - 停止态（`this.sending && !this.hasDraft()`）：`#E84855`（文字 `#FFFFFF`）
     - 可发送态（`this.canSubmit()`）：`this.accentHex`（文字 `#FFFFFF`）
     - **禁用态（空草稿 / 忙碌）**：暗色 `#1FFFFFFF`、浅色 `#14000000`，图标色暗色 `#6E7789`、浅色 `#9AA1AE`
  2. 检查消息列表 `List` / `Scroll` 布局：改为从顶部自然排列（不要 `justifyContent(FlexAlign.End)` 强行贴底；或仅在短会话时保留合理的顶部留白 + `List` 随新消息 `scrollToIndex` 滚到底）。
- **机械验收**：
  - AI 助手刚打开空输入框时，发送按钮呈明显灰暗禁用态；输入任意字符后立刻点亮为主题色；消息从顶栏下方自然开始显示，不再出现 1/3 无故黑屏。

#### T11 · 三端 · 插件数据页排版统一硬规则

- **目标文件**：
  - iOS：[NativePluginDataPageView.swift](../../ios/MoviePilot/NativeV2/Pages/NativePluginDataPageView.swift#L1145)（`String(format: "%.1f", ...)` 附近及统计卡片组件）
  - Android：Vuetify JSON 数据页渲染器（`feature/settings` 或 `core-plugin-host`）
  - Harmony：Vuetify JSON 数据页渲染器（`commons/plugin_host`）
- **现状问题**：
  - iOS `站点数据统计` 4 项指标竖排 4 个巨大空框 + 左侧 4 个**无图标空灰圆占位** + `总做种数 240.0`；
  - Android `简单观影日历` 纯文字裸排无卡片层级，中间出现大片纯黑空洞；
  - Harmony `猫眼榜单订阅` 把 `第 1 / 26 页` 与 `本页 8 条` 拆成两个满宽大卡片。
- **精确改法**：
  1. **数值格式化**：`value.truncatingRemainder(dividingBy: 1) == 0`（或 JS/Kotlin 等价判断）时**输出整数**（`240.0` → `240`）；大于等于 `1000` 加千分位。
  2. **空图标占位隐藏**：当卡片 `icon` / `prependIcon` 为空字符串或加载失败时，**直接不渲染左侧圆底占位符**（`width = 0`），不要留下深灰空圆圈。
  3. **指标网格规则**：当连续 ≥ 2 个卡片均为纯「标签 + 数值」型统计卡时，在手机竖屏上自动排成 **2 列紧凑网格**（内边距 `14pt/dp`，最小高度 `76pt/dp`，不再竖堆满宽超高框）。
  4. **短分页信息合并**：文本匹配 `第 X / Y 页`、`本页 Z 条` 的纯状态短卡合并为**单行紧凑水平条**（高 `36~40pt/dp`，背景透明或弱底，文字 `12.5sp` 次要灰）。
  5. **Android 数据页卡片兜底**：`VCard` / 日历项内部多个连续文本块之间禁止产生异常空白占位（排查图片高度未设 `wrapContentHeight` 或固定大 `height`），为每个独立条目包裹 `16dp` 圆角 `surfaceContainerLow` 卡片（`padding = 14dp`，卡片间距 `10dp`）。
- **机械验收**：
  - 重拍 iOS `站点数据统计`：4 个指标呈 **2×2 紧凑网格**、无空灰圆、做种数显示 `240`（无 `.0`）；
  - 重拍 Android `简单观影日历`：无整块黑洞、条目有清晰卡片边界；
  - 重拍 Harmony `猫眼榜单订阅`：分页信息合成紧凑一行。

#### T12 · Android & Harmony · 消除 5 套主题色板孤卡 + 限制站点资源胶囊数量

- **目标文件**：
  - Android：[AppearanceStore.kt](../../android/design-system/src/main/java/com/moviepilot/designsystem/AppearanceStore.kt#L201-L418) / [SettingsAndPluginsScreens.kt](../../android/feature/settings/src/main/java/com/moviepilot/feature/settings/SettingsAndPluginsScreens.kt#L918)
  - Harmony：[AppearanceStore.ets](../../harmony/commons/design_system/src/main/ets/store/AppearanceStore.ets#L25-L86) / [SettingsPages.ets](../../harmony/features/settings/src/main/ets/SettingsPages.ets#L4070) 附近
  - Android & Harmony 站点资源卡片（`DownloadPages.ets` 与 Android 对应 `Resources` 文件）
- **现状问题**：
  - 5 套主题色板在 2 列网格中排成 `2 + 2 + 1`，最后一张孤零零悬空；
  - Android / Harmony 站点资源卡片顶部常堆叠 2 行 7–8 个彩色胶囊。
- **精确改法**：
  1. 主题色板布局改为二选一：
     - **方案 A（推荐，改动最小）**：当色板数量为奇数时，第 5 项在 2 列 `Grid` 中占满 2 列（横排色块 + 标题 + 副标题），与上方形成工整的 `2 + 2 + 1通栏`；
     - **方案 B**：补充第 6 套「极简石墨（中性冷灰）」对齐 iOS（三端均可默认推荐的百搭纯石墨主题）。
  2. 站点资源卡片首部胶囊区：严格截断至 **最多 4 枚**（按 **2.3 节** 优先级排序），其余属性拼为标题下方单行副文本（字号 `12sp`，次要灰，用 ` · ` 分隔，最多 1 行省略）。
- **机械验收**：
  - Android / Harmony 主题与外观页无缺角空位；站点资源卡片首部胶囊不超过 1 行 / 4 枚。

#### T13 · iOS & Android · 媒体详情 Hero 可读性加固

- **目标文件**：
  - iOS：媒体详情 Hero 视图（`NativeMediaDetailPage` / 搜索 `哥斯拉` 对应 `title` / `logo` 叠加处）
  - Android：[MediaDetailScreens.kt](../../android/feature/media/src/main/java/com/moviepilot/feature/media/MediaDetailScreens.kt#L1280)（返回按钮）
- **现状问题**：
  - iOS 截图 [native-v2-live-detail.jpg](../../screenshots/ios/native-v2-live-detail.jpg) 中，白色文本标题 `哥斯拉-0.0` 直接压在海报本身自带的艺术大字 Logo 上，严重重影；
  - Android 截图 [04-media-detail.jpg](../../screenshots/android/04-media-detail.jpg) 中，左上角悬浮返回按钮 `←` 压在浅色海报背景上对比度不足。
- **精确改法**：
  1. iOS Hero 标题区：
     - 增大底部暗色渐变遮罩（`0%` 处 `#000000` @ `0%` → `45%` 处 `#0B0D14` @ `55%` → `100%` 处当前页面背景色 `#101218` @ `100%`），确保标题背后亮度统一压暗；
     - 当已获取到独立透明 `logo` 图片时，只渲染 `logo` 不再渲染纯文本标题；若无 `logo` 且使用 `poster` 竖图，标题区**下移到渐变更暗的底部区**（不要骑在画面中下部 60% 位置）。
  2. Android 返回按钮：
     - 在 Hero 顶部添加高 `112dp` 的顶部保护渐变：`#000000` @ `52%` → `#000000` @ `0%`；
     - 返回按钮圆底统一为 `#0B0F18` @ `58%` + `0.8dp` 描边 `#FFFFFF` @ `22%`，箭头色固定 `#FFFFFF`（不依赖海报明暗）。
- **机械验收**：
  - 浅色花朵背景海报（如《饥饿游戏：收获日出》）左上角返回键肉眼极易辨识；《哥斯拉-0.0》等带底字海报标题不再与海报原字重影粘连。

---

### Batch 3：精致度与细节收敛（P3）

#### T14 · Harmony · 订阅卡片去常驻删除键、连接页禁用态与 Hero 去重复年份

- **目标位置**：
  - Harmony 订阅列表卡片：检查 `SubscribePages.ets` 卡片操作栏中是否仍存在常驻红色垃圾桶圆钮（截图 [12-subscribe-list.jpg](../../screenshots/harmony/12-subscribe-list.jpg) 可见）→ 若存在，**移出卡片主行**，改为仅在长按菜单与编辑弹窗底部保留「取消订阅」。
  - Harmony 连接服务页（截图 [01-connect.jpg](../../screenshots/harmony/01-connect.jpg)）：
    - 输入框为空时，「连接 →」按钮背景设为禁用灰 `#1FFFFFFF`、文字 `#6E7789`（与可点击态明显区分）；
    - 右上角语言胶囊文案 `简体` → `简体中文`。
  - Harmony 发现页 Hero（截图 [03-discover-hero.jpg](../../screenshots/harmony/03-discover-hero.jpg)）：
    - 当完整日期（如 `2026-11-18`）已包含 4 位年份时，**不要再单独拼一份 `year`**（消除 `电影 · 2026 · 2026-11-18` 重复年份）。
  - Harmony 音乐探索（截图 [10-explore-music.jpg](../../screenshots/harmony/10-explore-music.jpg)）：
    - 确认同一专辑多首曲目是否共享同一封面，尽量在音乐探索网格按专辑去重或展示专辑而非单曲列表。

#### T15 · 三端 · 微排印、滚顶模糊兜底与品牌一致性

- **发现滚动顶栏渐进模糊**（Android & Harmony）：在顶部状态栏渐进模糊层下叠加一层高 `96dp/vp` 的深色渐变兜底（`#0B0E14` @ `72%` → `0%`），避免滚动时亮色海报顶部的文字糊成一团白雾（参见 [02-discover-scrolled-emby.jpg](../../screenshots/android/02-discover-scrolled-emby.jpg)）。
- **Android 插件中心**：`插件市场 (0)` 在市场数据尚未完成首次加载前只显示 `插件市场`（不显示 misleading 的 `(0)`）；检查副标题/简介单字成行问题（中文描述允许 2 行 `Ellipsis`）。
- **Android AI 助手输入框**：placeholder `输入消息、/ 命令或添加附件...` 缩短为 `输入消息或 / 命令…`（消除截断）。
- **三端统一发现与订阅文案**：按 **2.4 节** 统一 `自定义发现模块`、`编辑`、`已完成 N 项工具调用`。
- **iOS 订阅页顶部进度卡推广**：iOS [native-v2-live-subscriptions.jpg](../../screenshots/ios/native-v2-live-subscriptions.jpg) 的「`71 部在追 / 54% 集数进度 / 已完成 475/881 集 · 待更 406 集`」表现极佳，可在完成前两批后评估同步给 Android 与 Harmony。
- **桌面图标深色变体（可选）**：当前 Android/Harmony 启动图标为浅白/浅紫底，进入 App 为暗色影院界面。可后续补充 iOS 18+ Dark Icon / Android 15+ themed icon 深色底版本，无需改动主业务代码。

---

## 4. 机械验收清单（改完必须逐项跑通）

### 4.1 对比度自动化校验（Python，直接复制运行）

```bash
python3 - <<'PY'
def lum(h):
    h = h.lstrip('#')
    r, g, b = [int(h[i:i+2], 16) / 255.0 for i in (0, 2, 4)]
    c = lambda v: v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    return 0.2126 * c(r) + 0.7152 * c(g) + 0.0722 * c(b)

def cr(a, b):
    l1, l2 = sorted([lum(a), lum(b)], reverse=True)
    return (l1 + 0.05) / (l2 + 0.05)

# 待检配色（替换为你实际修改后的色值）
checks = [
    ("Harmony 站名胶囊文字 vs 深底", "#E6EAF2", "#353A44"),
    ("Success 柔底文字 vs 等效底色", "#8CF0B4", "#233633"),
    ("Info 柔底文字 vs 等效底色", "#8FD3FF", "#233142"),
    ("Warning 柔底文字 vs 等效底色", "#FFD98A", "#37322B"),
    ("Danger 柔底文字 vs 等效底色", "#FFA3AB", "#37272F"),
    ("Harmony 勋章详情信息值 vs 卡片底", "#E6EAF2", "#161B24"),
    ("Android sapphire 预览按钮", "#0A1628", "#9EC5FF"),
]
failed = False
for name, fg, bg in checks:
    ratio = cr(fg, bg)
    ok = ratio >= 4.5
    print(f"[{'PASS' if ok else 'FAIL'}] {name}: {ratio:.2f}:1")
    failed |= not ok
raise SystemExit(1 if failed else 0)
PY
```

### 4.2 代码反模式静态扫描

```bash
# 1. 不应再把站点胶囊底色绑死实心 accentHex
grep -n 'backgroundColor(this.accentHex)' harmony/features/download/src/main/ets/DownloadPages.ets

# 2. 不应再把设置页通知渠道图标绑死首个渠道类型
grep -n 'logoValue: this.primaryNotificationType()' harmony/features/settings/src/main/ets/SettingsPages.ets

# 3. 不应再直接输出裸英文 medal.category
grep -n 'text: medal.category,' harmony/features/dashboard/src/main/ets/DashboardPages.ets
```

### 4.3 构建与 SSOT 校验

```bash
python3 tools/sync-all.py --check
python3 tools/check-contracts.py
# iOS 核心单测
zsh tools/ios/test-core.sh
# Android 编译/单测（使用外置缓存）
GRADLE_USER_HOME=/Volumes/DISK/Android/gradle-home bash tools/android/build-android.sh /Volumes/DISK/TmpBuild/mp-android
# Harmony 构建校验
bash tools/harmony/build-harmony.sh /Volumes/DISK/TmpBuild/mp-harmony
```

### 4.4 必拍回归截图对比清单

每批落地后重拍并人工/视觉核对以下画面，确认**无遮挡、无红点噪点、无撞色、无孤卡、无残余底栏**：

1. **三端**：发现首页（机器人贴右边缘不挡文字）、媒体详情（浅色背景海报返回键 + 带底字海报标题）、订阅列表（无常驻垃圾桶 / 无多余下划线）、我的（勋章无单枚红点 + `7/7` + 千分位）、站点资源（`学校` 站名清晰 + 胶囊 ≤ 4 枚）、AI 智能助手（空草稿发送按钮禁用态）、主题与外观（无孤卡 + 预览卡同色系）、插件数据页（2×2 网格、无空圆、无 `.0`、紧凑分页条）。
2. **Harmony 专项**：设置页（无 Chrome 球）、3D 勋章详情（无 `community` 英文、`刷新` 不抢焦）、连接页（空输入按钮灰态 + `简体中文`）。
3. **iOS 专项**：探索页（已入库仍可见评分）、工作流画布（隐藏 4+1 主底栏与悬浮机器人）、媒体详情与主题外观（保留底栏且滚动到底部无遮挡）。
4. **补充历史盲区**：尽量补拍 **浅色模式** 至少 4 张（发现、订阅、站点资源、设置）及 **平板/折叠屏宽屏** 1~2 张，避免浅色对比度回归。
