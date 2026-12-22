# 三端 APP 精简审计：重复入口、过度设计与卡片内冗余

> **审计基线**：`origin/v2`（`b7eae079`，2026-12-20）
> **审计范围**：`ios/`（SwiftUI）、`android/`（Jetpack Compose）、`harmony/`（ArkTS / ArkUI）及 `shared/` 共享契约
> **设计主旨**：**简洁、好看、不重复**
> **已排除的近期完成项**：提交 `036bea78` / `ab4afdf6`（重构「更多」与「设置」分类、合并单项分组）、`411d372c`（移除三端订阅页右上角重复的默认订阅规则入口）、`b7eae079`（统一安卓与鸿蒙下拉刷新并移除大部分冗余刷新按钮与状态文案）。

---

## 核心设计契约（建议作为后续精简与评审基准）

在动手清理之前，先把三端统一的设计原则定清楚，避免修完又长回来：

1. **一个动作只留一个入口**：整张卡片点击已经承载的主动作（查看详情、进入画布、查看流量趋势、编辑配置、重新整理等），**不再**同时画成卡片内的显式按钮，也**不再**作为长按 / `…` 菜单的第一项重复出现。
2. **「长按菜单」与「`…` 按钮」二选一，不双绑**：
   - 海报、横卡、继续观看、我的订阅这类**富媒体 / 沉浸式卡片**：视觉优先，卡片上不放操作按钮，次级动作统一收进**长按菜单**。
   - 工作流、站点、插件、文件、整理历史、配置行这类**管理类列表卡片**：统一使用显式 `…`（`MoreVert` / `dot_grid_1x2`）按钮，取消绑在同一菜单上的重复长按（把长按留给拖拽排序或批量多选）。
3. **单张卡片常驻按钮 ≤ 1 个主动作**：最多保留一个高频主动作（如「运行」「暂停/继续」「更新」「复用」），其余编辑、重置、分享、删除、设置等低频/危险动作全部收进详情页或菜单。
4. **角标、图标与文字不重复表达同一语义**：同一个状态（「已播放」「有更新」「音频」「已连接」）或同一字段（集号、站点名、域名）在单张卡片上只说一遍；同一角位（如右上角）的多个角标必须互斥。
5. **同类型卡片保持一致的视觉指示**：表单/设置型轻量列表行保留右箭头（`chevron.right`），富媒体海报与玻璃内容卡去掉多余箭头；全应用尽量统一一种上下文菜单/滑动模式，不混用 `.swipeActions` 与 `.contextMenu`。
6. **一页一刷新、一页一筛选**：支持下拉刷新的列表页不再叠加手动刷新按钮（半屏 `bindSheet` 内不嵌套下拉刷新手势，避免冲突）；筛选条目 ≤ 5 时优先保留顶部横向胶囊，不在右上角菜单里再复制一份。

---

## 一、页面与导航级：三端共性重复入口

| 问题 | 影响 | iOS 位置 | Android 位置 | 鸿蒙位置 | 精简建议 |
| --- | :---: | --- | --- | --- | --- |
| **「存储空间」在「我的」与「更多」重复展示并重复请求** | 中~高 | `NativeDashboardPage.swift:373, 472`<br>`NativeMoreHubPage.swift:254-258, 334-383` | `DashboardAndDiagnosticsScreens.kt:623-677`<br>`WorkspaceHubScreen.kt:250-347` | `DashboardPages.ets:1302-1322`<br>`MoreHubPage.ets:184-223` | 仅在「我的」仪表盘保留存储概览，「更多」回归纯功能导航，省去一次重复的 `dashboard/storage` 请求。 |
| **「定时服务 / 后台服务」在「我的」与「更多」重复跳转** | 低~中 | `NativeMoreHubPage.swift:114-115` | `DashboardAndDiagnosticsScreens.kt:823-851`<br>`WorkspaceHubScreen.kt:186` | `DashboardPages.ets:1488-1604`<br>`MoreHubPage.ets:34` | 两边均跳定时服务诊断页，保留「我的」模块或「更多」快捷入口其中一处。 |
| **「设置」页重复展示域名、角色与静态「已连接」徽章** | 低~中 | `NativeSettingsHubPage.swift:227`（及顶部身份卡） | `SettingsAndPluginsScreens.kt:355, 380-442` | `SettingsPages.ets:8688, 8700-8739, 8940`（域名出现 3 次） | 已进入设置页即代表已连接，仅在顶栏副标题或「切换服务」行留一处显示域名和版本，移除重复身份卡与静态「已连接」。 |
| **「设备 SMB」分散在未登录流与登录后共 3 处** | 低~中 | `NativeV2RootView.swift:131-144, 408, 680`<br>`NativeFileManagerPage.swift:270, 763` | 连接页 + 登录页 + 文件管理菜单 | `AuthPages.ets:57, 105, 681, 1023`<br>`LibraryPages.ets:281, 1340-1341` | 未登录态仅在「连接页」保留 1 处入口，去掉登录页上的重复入口。 |
| **「发现」页分类浏览与榜单标题「全部」重复跳 `Explore`** | 低~中 | 视轨道而定 | `DiscoverAndExploreScreens.kt:1243-1665`（如 `tmdb_movies` 4 处；「我的媒体库」标题跳首个库） | `DiscoverPages.ets:199, 930, 968, 1039, 1206, 1252` | 榜单右上角「全部」与「分类浏览」宫格二选一，去掉指向列表首项的冗余「更多」。 |
| **音乐探索双路由/双页面实现** | 高 | `NativeMusicPage.swift:9-51` vs `NativeExplorePage.swift:79-80` | `DiscoverAndExploreScreens.kt:3527-3784`（`MusicDiscoveryScreen` 仅深链可达，`onOpenMusic` 未使用）vs `ExploreScreen("music")` | 单一 `Explore` + Sheet | iOS 与 Android 统一收口至 `Explore("music")`，删除平行壳页与死回调。 |
| **媒体服务器账号绑定：独立页与内联区双实现** | 高 | `NativeSettingsHubPage.swift:4297-4341`（`.mediaServerBindings` 全局无入口，实际内联在播放偏好） | `SystemSettingsScreens.kt:4000-4464`（仅深链可达，`onOpenMediaServerBindings` 未使用）vs `:2788-3312` 内联版 | 已收口在 `SettingsPages.ets` 内 | iOS 与 Android 只保留一份实现，删除另一份及死路由/死回调。 |
| **社区勋章页内/跨页重复入口** | 中~高 | 仪表盘默认开启 + 全屏展示 | `DashboardAndDiagnosticsScreens.kt:1339-1366` 胶囊 + `:1016-1023` 陈列墙重复打开同一浮层 | 「我的」`DashboardPages.ets:765-778, 976-1205, 1340-1352` 与「设置」`SettingsPages.ets:8340-8565, 8880-8887` 双入口且复制整段 UI | 统一收束至「我的」一处；鸿蒙抽取共享 `CommunityMedalsSheet` 消除复制粘贴。 |
| **AI 助手形象选择器多处入口** | 低~中 | `NativeV2MainShell.swift:85, 192, 312` + `NativeAgentChatPage.swift:1103, 1160` | 浮层/入口联动 | `AgentChatPage.ets:1392-1418` 在顶栏下方单独占一整行放「更换形象」胶囊 | 收敛到对话页右上角菜单或设置页单一入口，释放首屏对话空间。 |
| **重构「更多/设置」后遗留的死回调** | 中 | `NativeSettingsHubPage.swift:16-17, 48-59`（`onOpenModules`、`onOpenPlugins`） | `WorkspaceHubScreen.kt:103-116`（5 个）+ `SettingsAndPluginsScreens.kt:214-232`（5 个）+ `MediaDetailScreens.kt:156`（1 个） | `Index.ets:1642` + `SettingsPages.ets:2827`（`onOpenSites`） | 入口迁走后旧签名仍在壳层接线，建议一次性清理。 |

---

## 二、过度设计与架构冗余（三端共性）

1. **悬浮透明 WebView AI 宠物系统**（高）
   - iOS：`NativeAgentPetOverlayHost.swift`（1,476 行）+ `NativeAgentFloatingMascot.swift`（1,400 行）+ `NativeAgentPetManager.swift`（819 行），合计 **3,695 行**；主窗口之上常驻透明 `WKWebView` 与像素级触摸穿透。
   - Android：`MoviePilotAppShell.kt:2355-2516` 同时叠加 AI 桌宠（1,344 行）、联邦插件悬浮胶囊（1,634 行）、迷你音乐条、4+1 底栏共 **4 层全局浮层**。
   - 鸿蒙：同时维护宠物浮层与胶囊保活 overlay。
   - **建议**：移动端评估是否保留常驻「桌宠 + 胶囊」双悬浮层，至少改为按需挂载而非全应用常驻。

2. **移动端完整工作流节点连线画布编辑器**（中）
   - iOS：`NativeWorkflowCanvasPage.swift`（1,625 行）；Android：`WorkflowCanvasScreen`；鸿蒙：`AutomationPages.ets:110-1806`（1,700 行）。
   - **建议**：手机小屏聚焦「列表查看、启停、手动运行、执行结果/日志」，复杂节点拖拽连线留给 Web 或大屏端。

3. **3D 社区勋章子系统**（中）
   - iOS：`CommunityMedals/` 共 2,906 行（SceneKit 3D，仪表盘默认开启）。
   - Android：独立 `:core-medal3d` 模块 2,947 行（0 单元测试），且 `feature/settings/build.gradle.kts:29` 声明了未使用的无效依赖。
   - 鸿蒙：独立 `commons/medal_3d` HAR 879 行（仅 1 个组件文件），且 `entry/oh-package.json5:10` 声明了未使用的无效依赖。
   - **建议**：立即移除两处无效模块依赖；评估默认关闭或改为轻量 2D 徽章展示。

4. **插件渲染管线叠加 + 三端各手写 CSS 解析器**（中）
   - 三端同时维护：JSON 表单 + 手写 CSS 解析器（`PluginCSSStyleSheet.swift` / `NativePluginCssStyleSheet.kt` + `Renderer` / 鸿蒙 `PluginCssStyleSheet.ets` 1,215 行）+ 隔离 Vue WebView + 本地联邦壳 WebView + 悬浮胶囊。
   - Android（`SettingsAndPluginsScreens.kt:2604-2757`）溢出菜单内嵌手风琴二级菜单并暴露渲染视图切换；鸿蒙（`SettingsPages.ets:2201-2238`）详情页顶栏直接暴露「网页视图 / 原生视图」调试开关。
   - **建议**：向普通用户隐藏工程视图切换，收拢插件详情菜单至 5~6 个高频项；长期明确收敛插件渲染链路，评估下线手写 CSS 解析器。

5. **外观设置过度微调与预览舞台**（中）
   - iOS（`NativeAppearanceSettingsPage.swift`）：三色自定义背景拾色器 + 全局文字前景色拾色器 + 持续动态流光背景动画开关。
   - Android（`SettingsAndPluginsScreens.kt:753-1113`）：模拟顶栏/底栏/假播放器的实时预览舞台 + 圆角尺度/底栏形态微调。
   - 鸿蒙（`SettingsPages.ets:4950-5089`）：顶部静态预览卡片硬编码了早已不是一级 Tab 的「媒体库」，并暴露内部 `HarmonyDynamicLight.tierLabel()` 引擎开关。
   - **建议**：收敛为「深/浅/跟随系统 + OLED 纯黑 + 预设主题色」，移除假预览舞台与易破坏对比度的全局文字/三色背景微调。

6. **代码体量两极分化（巨型上帝文件 + 极小碎片文件/过细模块）**（高）
   - iOS：9 个文件占全项目 36.8%（42,713 / 116,043 行），如 `MediaPlaybackController.swift`（7,012）、`NativeV2MainShell.swift`（5,073）、`NativeSettingsHubPage.swift`（4,965）；`NativeMediaDetailPage` 与 `NativeMediaServerDetailPage` 合计 8,176 行且 14 个页面反向依赖详情页的静态 `resolveArtwork`。
   - Android：`MoviePilotRepository.kt`（10,350）、`NativePlayerScreen.kt`（7,660，内含 13 个并行浮层状态）；同时又拆出 17 个 Gradle 模块（`feature:automation` 仅 1 文件 0 测试、`feature:auth` 仅 2 文件）、自更新 13 个碎片文件（最小 9 行）及多个 7~20 行单 data class 文件。
   - 鸿蒙：`MoviePilotRepository.ets`（12,752）、`SettingsPages.ets`（9,227）；同时拆出 16 个 HAR 和多个 30 行级小文件，`tools/harmony/` 下有 70+ 个脚本。
   - **建议**：先将通用工具/状态结构（如 `resolveArtwork`、iOS 的 13 份 `Native*Feedback` 与 4 份 `system/setting` 解包器）下沉复用，再按业务域拆解巨型文件、合并过细模块与微小文件。

7. **共享契约小冗余**（低）
   - `shared/contracts/deeplinks.yaml:78-81` 中 `moviepilot://settings/system` 与 `moviepilot://system-settings` 均指向 `systemSettings`，如为历史兼容建议补充注释或逐步收敛。

---

## 三、各端独有（单端重点）问题

### iOS 独有
- **iPad 侧栏与顶部 Tab /「更多」大面积重复**（`NativeV2MainShell.swift:894-1036`）：侧栏「工作台」「快捷工具」重复挂了我的订阅、站点资源、下载、文件、整理历史、工作流、插件、音乐、消息中心、智能助手。建议侧栏仅留无顶部直达的高频项。
- **普通成员 `memberDashboardView` 重复卡片**（`NativeV2MainShell.swift:1224-1283`）：页内大卡片重复了「我的订阅」（底栏已有）、「消息中心」（右上角铃铛已有）、「智能助手」（悬浮入口已有）。
- **插件中心双页面并存**（`NativePluginCatalogView.swift` + `$showsPlugins`）：仅深链 `.plugins(installedOnly: true)` 可达，却迫使主壳层 15+ 处手动置 `false`，且旧页内又反向 Push 至 `NativePluginMarketPage`。可直接删旧页并统一路由。
- **遗留 `NativeSystemModulesPage` 5 个无 UI 入口的重复域**：仅 `.directories` 和 `.notifications` 有 UI 入口，其余 `.siteScope` / `.services` / `.rules` / `.scraping` / `.nettest` 仅剩深链可达。
- **主壳层过重 & 全局搜索实现割裂**：`NativeV2MainShell.swift` 内含 4 套导航壳层 + 自定义 iOS <18 悬浮底栏 + 劫持右下角搜索钮语义的 `NativeDynamicActionCenter`；全端混用 5+ 套搜索框（含 `NativeSubscriptionsPage` 的手势下拉展开搜索状态机）。
- **其余未清理冗余**：
  - 仍有「已有 `.refreshable` + 手动刷新按钮」：`NativeSubscribeFilesSheet.swift:206, 233`、`NativeDiagnosticsToolsPage.swift:195, 207, 293`、`NativeMediaServerLibraryPage.swift:274, 319`、`NativePluginDataPageView.swift:121, 149`。
  - 顶部胶囊与右上角漏斗菜单重复同一组筛选项：`NativeMessagesPage.swift:45, 78-99, 135-163`、`NativeTransferHistoryPage.swift:89, 135-149`。
  - `.onAppear` 与 `.task` 重复调用 `loadExtraSources()`：`NativeExplorePage.swift:139, 177`。
  - 死代码：`isAtRootNavigationLevel`、`browseHome`（`_ = browseHome`）、`NativeCalendarPage`/`NativeSubscribeCommunityPage` 未使用的 `isEmbedded` 分支、13 份 `private struct Native*Feedback` 与 4 份等价 `system/setting` 解包器。

### Android 独有
- **「播放信息面板」过度工程化**：`PlaybackInfoPreferencesScreen.kt`（522 行可视化 16:9 缩放编排器 + 10 项参数）+ `core-media/playinfo/`（7 文件 2,280 行）合计 **2,802 行**，只用于配置 HUD。
- **「播放偏好」单页膨胀（1,221 行）**：暴露 `SurfaceView/TextureView`、标准/大缓冲、软硬解、播放内核等底层参数，且含 2 个单条目分组。
- **设置页技术术语与 3 套通知同步链路**：「清理 Vue 插件本地缓存」暴露内部名词；无 FCM 情况下叠加「前台 30s 轮询 + 常驻通知保活服务 + WorkManager 低频兜底」三套路径。
- **3 套重复的本机 HTTP 环回代理**：`LocalSmbHttpServer.kt`、`LocalStorageHttpServer.kt`、`LoopbackAuthProxy.kt` 各自启 `ServerSocket(127.0.0.1:0)` 实现 Range 服务，可合并为一套路由式本地代理。
- **明确死代码**：`PasskeyBrowser.kt`（0 引用）、`SettingsAndPluginsScreens.kt:695-723` 的 `QuickTile`、设计系统中 0 引用的 `NativePrimaryTabBar` / `NativeSecondaryTabBar` / `NativeGlassTopBar` / `ExpressiveActionPill`、`NativeWorkspaceSkeleton` 系列（且 `NativeSkeletonComponents.kt` 达 2,662 行）。

### 鸿蒙独有
- **「用户管理」「渠道授权」假独立路由穿透弹出 Sheet**：点击后通过 `AppStorage('mp_open_settings_sheet')` 落入 `Index.ets:1636` 的 `else` 兜底，挂载 9,227 行的 `HarmonySettingsHubPage` 再弹半屏 Sheet。
- **`SettingsPages.ets` 单页挂载 35 个 `bindSheet` + 弹窗套弹窗**：顶层 28 个，播放偏好 Sheet 内再嵌套 2 个；`LibraryPages.ets:3230` 把瞬态 `actionBusy` 直接绑在可拖拽关闭的 `bindSheet` 上。
- **性能与规范/安全隐患**：
  - `PosterCard`（`DiscoverPages.ets:273-437`）**每张海报实例各自挂载一个隐藏 `bindSheet`**，列表 30~60 张海报即产生同等数量的弹层绑定。
  - `HarmonyAgentPetPickerSheet`（`Index.ets:1922-1933`）用 `Stack` + `Column` 伪造半屏弹窗，违反 `AGENTS.md` 约定且 `onBackPress()` 漏处理。
  - `HarmonyBottomNavBar`（`CinematicSurfaces.ets:840`）直接用 `Image(this.userAvatar)`，绕过 `MpRemoteImage` 同源校验。
- **双轨 Passkey 死链**：`PasskeyAuthSheet.ets`、`PasskeyAuthManager.ets`、`loginWithPasskey` 及 `EntryAbility.ets:493-494` 旧回调已全部被原生 Passkey 取代但未删。
- **其它冗余与缺陷**：
  - `Index.ets:1780-1876` 重复实例化 4 份 `FloatingMiniMusicBar`（且其中 2 份 `onExpand` 取值逻辑不一致）。
  - `Index.ets:1886-1889` 浮窗宠物隐藏判断写了不存在的路由名 `'workflowCanvas'` 与 `'messages'`（实际失效）。
  - 发现页与「我的」各有一套重复的模块编排器；站点资源页 `showSitePopup` 与 `showSiteSheet` + `showFilterSheet` 重叠；半屏 `bindSheet` 内嵌套 `Refresh` 与下拉关闭手势冲突。
  - 设置页混用 3 种行组件（违背自身「全部带前置图标」注释）；`MORE_TOOL_ITEMS`、`HarmonyUnderlineTabBar`、`harmonyPermissionsLoading` 为零引用死代码；`entry/module.json5` 仅声明 `phone`，与其余 15 个 HAR 不一致。

---

## 四、卡片内重复设计与视觉冗余（核心专题）

### 4.1 三端高频卡片重复度总览

| 卡片类型 | iOS | Android | 鸿蒙 | 主要问题 |
| --- | :---: | :---: | :---: | --- |
| **工作流卡片** | 高 | 高 | **极高** | 整卡点击进画布 + 底部常驻 2~**7** 个按钮 + 长按/`…` 8 项菜单全重复 |
| **下载任务卡片** | 高 | 高 | 高 | 常驻按钮（设置/暂停/删除）与点击/长按菜单几乎 100% 重复 |
| **站点管理卡片** | 中 | 高 | 高 | 整卡点击看流量 + 常驻「测试」（鸿蒙多一个「编辑」）+ 长按/`…` 菜单全重复 |
| **社区分享订阅卡** | 高 | 高 | 高 | 整卡点击弹复用确认 == 右下角「复用订阅」按钮 |
| **媒体服务器分集卡** | 高 | 高 | 高 | 封面右下角绿勾 + 底部「已播放/未播放」按钮或单选项 `Menu`；集号重复 2~3 次 |
| **整理历史卡片** | 低 | 高 | 中 | 整卡/海报/标题点击重新整理 + 「重新整理」/「播放」按钮 + 长按/`…` 菜单重复 |
| **已安装插件卡片** | 中 | 中 | 中 | 「有更新」徽章与「更新」按钮重复；市场长按与 `…` 弹同一 Sheet；菜单首项与点击重复 |
| **订阅历史卡片** | 中 | 低 | 中 | 常驻「重新订阅」按钮 + 长按重复「重新订阅」（iOS）；年份/日期可能重复（Android） |
| **我的订阅卡片** | 干净 | 轻度 | 轻度 | 卡片外观本身非常干净；但 Android/鸿蒙长按菜单里的「查看关联文件」与整卡点击完全重复 |
| **媒体海报卡片** | 低~中 | 中 | 低~中 | 长按菜单首项「查看详情」与点击重复；跨页长按能力不一致；iOS 轨道角标有同角叠加隐患 |
| **音乐曲目行** | 高 | 干净 | — | iOS 整行点击播放 + 尾部播放图标 + 单选项 `.contextMenu`「播放此曲目」 |
| **设备 SMB 行** | 中 | — | 干净 | iOS 同时挂 `.swipeActions` 和完全相同的 `.contextMenu` |
| **站点资源/种子卡** | 干净 | 中 | 干净 | Android 站点名最多重复 3 次，徽章 `FlowRow` 最多堆叠 10 枚 |
| **关联文件卡片** | — | 中 | — | Android 路径文本框本身可点击打开/复制，下方又放「复制路径」「打开链接」按钮 |
| **设置类配置行** | 中 | 中 | — | iOS/Android 菜单首项「编辑/配置」与整行点击完全重复；iOS 图标旁写中英文双份类型标识 |

### 4.2 重点卡片问题逐项拆解

#### 1. 工作流卡片（三端最严重的重复区）
- **位置**：
  - iOS：`NativeWorkflowsPage.swift:155-302`
  - Android：`WorkflowAndSitesScreens.kt:450-617`
  - 鸿蒙：`AutomationPages.ets:1572-1655, 880-900`
- **现状**：
  - **iOS**：整卡点击进画布 + 右侧 `chevron.right` + 底部常驻「运行」「启用/停用」+ `.contextMenu`（8 项，含「进入画布」「从头运行」「启用/停用」）。
  - **Android**：整卡点击进画布 + 底部常驻「运行」「画布」+ 长按与 `MoreVert` **弹出同一份 8 项菜单**（「编排画布」在一张卡上有 **3 个入口**）。
  - **鸿蒙**：整卡点击进画布 + 底部直接平铺 **7 个按钮**（「画布」「编辑」「运行」「启用/停用」「分享」「重置」「删除」圆钮）+ 长按 **8 项菜单**（几乎把 7 个按钮又抄了一遍）。
- **简洁方案**：整卡点击 = 进入画布；右上角留状态徽章；底部**只留 1 个主动作按钮（「运行」）**；其余编辑/启停/分享/重置/删除全部收进右上角 `…` 菜单（取消重复长按，iOS 去掉多余 `chevron.right`，菜单去掉「进入画布 / 从头运行」）。

#### 2. 下载任务卡片（按钮与弹窗/菜单 100% 重合）
- **位置**：
  - iOS：`NativeDownloadsPage.swift:246-461`
  - Android：`DownloadAndResourceScreens.kt:1647-1802`、`DownloadTaskCard.kt:302-359`
  - 鸿蒙：`DownloadPages.ets:1838-1848, 1916-1960`
- **现状**：
  - **iOS**：底部常驻 `slider.horizontal.3`（设置）+「暂停/继续」；`.contextMenu` 3 项（任务设置、恢复/暂停、删除），前两项 100% 重复。
  - **Android**：右下角常驻 **3 个按钮**（暂停/恢复、设置、删除）；同时 `onClick` 和 `onLongClick` **都打开同一个弹窗**，弹窗里 4 项（恢复/暂停、设置、复制名称、删除）前 3 项 100% 重复，且多处颜色/图标/文案重复表达「暂停中」。
  - **鸿蒙**：右下角常驻「设置」「恢复/暂停」；长按菜单 3 项（任务设置、恢复/暂停、删除），前两项 100% 重复。
- **简洁方案**：卡片只保留进度、速度与**唯一的「暂停/继续」主按钮**；去掉卡片上常驻的「设置」「删除」按钮，把「任务设置 / 复制名称 / 删除」收进点击或 `…` 菜单（取消 Android 的 `onClick == onLongClick` 双绑定）。

#### 3. 站点管理卡片（测试/编辑按钮 + 长按 + `…` 菜单全重复）
- **位置**：
  - iOS：`NativeSitesPage.swift:201-298`
  - Android：`WorkflowAndSitesScreens.kt:1916-1984`
  - 鸿蒙：`AutomationPages.ets:2224-2240, 2813-2878`
- **现状**：
  - 整卡点击 = 查看站点流量详情；
  - iOS/Android 右侧常驻「测试」胶囊，鸿蒙直接放了「测试」+「编辑」**2 个胶囊**；
  - 长按（Android 另有 `MoreVert` 弹同一份）菜单里又全部重复了「查看流量详情」「编辑站点」「测试连通性」「删除站点」。
- **简洁方案**：整卡点击 = 看流量详情；卡片右侧最多留 1 个「测试」胶囊（或全收进菜单让数据栏更宽裕）；菜单仅保留「编辑站点」「删除站点」（去掉重复的「查看流量详情」「测试连通性」及重复长按）。

#### 4. 社区分享订阅卡片（整卡点击 == 唯一按钮）
- **位置**：
  - iOS：`NativeSubscribeCommunityPage.swift:602-704`
  - Android：`SubscribeScreens.kt:2219-2311`（与同属社区分享的「工作流分享卡」`WorkflowAndSitesScreens.kt:631-693` 整卡不可点也不一致）
  - 鸿蒙：`SubscribePages.ets:2393-2415`
- **现状**：整张卡片点击和右下角「复用订阅」主按钮**执行完全相同的打开确认弹窗动作**。
- **简洁方案**：三端对齐统一二选一——推荐整卡不可点、仅留「复用订阅」主按钮（防止列表滑动误触弹确认框，也与工作流广场分享卡一致）；若需要整卡可点，则让整卡点击查看详情/简介、按钮负责「复用订阅」。

#### 5. 媒体服务器分集卡片 & 单集卡片（状态表达重复 + 集号重复 2~3 次）
- **位置**：
  - iOS：`NativeMediaServerDetailPage.swift:1579-1647`
  - Android：`MediaDetailScreens.kt:2475-2648`、`MediaServerDetailScreen.kt:1919-2030`
  - 鸿蒙：`MediaServerDetailPage.ets:1343-1410`
- **现状**：
  - **iOS 分集卡**：剧照右下角已看时把播放图标换成绿色 `checkmark`，底部常驻文案为「已播放/未播放」的**单选项 `Menu`**（展开只有「取消/标记已播放」1 项），同时 `.contextMenu` 也完全是这 1 项。
  - **Android `SeasonDetailEpisodeCard`**：整卡可点播放 + 剧照中央大播放圆标 + 底部「播放本集」胶囊**三处都是播放**；剧照左上角 `E01` + 标题 `1. 第 1 集`，空标题时集号出现 **3 次**。
  - **Android / 鸿蒙媒体服务器分集卡**：剧照贴满 3 个角（左上 `E01`、左下时长、右下绿勾/播放）+ 底边进度条；标题又写 `1. xxx`；下方又挂文本按钮「已播放 · 取消 / 未播放 · 标记已播放」，重复表达已播放状态且抢占简介空间。
- **简洁方案**：
  - 封面角标克制保留（左上 `E01` + 底部进度条 + 右下纯播放或小圆点，不再用大绿勾替掉播放图标）；
  - 标题去掉 `1. ` 前缀；
  - 去掉底部单选项 `Menu`、重复的「播放本集」胶囊和「已播放 · 取消」文本按钮——「标记/取消已播放」收进长按菜单即可。

#### 6. 整理历史卡片（点击 / 按钮 / 菜单多重重叠）
- **位置**：
  - iOS：`NativeTransferHistoryPage.swift:312-454`（较克制，仅路径块点击展开与菜单「展开/收起」重复）
  - Android：`LibraryScreens.kt:4479-4570`
  - 鸿蒙：`LibraryPages.ets:3037-3133`
- **现状**：
  - **Android**：整卡点击 = 重新整理，卡片正文有「本地播放」实色胶囊，长按与 `MoreVert` 弹同一份 3 项菜单（本地播放、重新整理、删除记录）——**仅「删除」是不重复的**。
  - **鸿蒙**：海报和标题都能点「重新整理」，底部又放了「播放」「重新整理」「删除」3 个按钮。
- **简洁方案**：整卡点击 = 重新整理；可播时保留 1 个「播放」按钮（Android 菜单去掉「重新整理」「本地播放」并取消重复长按；鸿蒙去掉重复的「重新整理」胶囊，仅留播放与删除/菜单）。

#### 7. 已安装插件卡片（角标 + 按钮 + 长按 + `…` 菜单重叠）
- **位置**：
  - iOS：`NativePluginMarketPage.swift:467-592, 1916-1940`
  - Android：`SettingsAndPluginsScreens.kt:1592-1645, 2133-2397`
  - 鸿蒙：`SettingsPages.ets:760-831, 2154-2177`
- **现状**：
  - **Android & 鸿蒙市场 Tab**：已安装插件同时绑定 `onCardLongPress` 和 `…` 按钮，**打开完全相同的弹窗**；Android 已安装 Tab 因拖拽排序禁用了 `onCardLongPress`，导致同组件跨 Tab 语义分裂。
  - **Android**：有更新时右上角显示「有更新」徽章，右下角又放带刷新图标的「更新」按钮（说两遍更新）；底部右侧最多挤 4 个元素。
  - **iOS**：右上角可点橙色「更新」胶囊 + `.contextMenu` 里重复「更新插件」，且顶层菜单多达 **10 项 + 4 项子菜单**；「查看数据」与主点击重合。
- **简洁方案**：已安装插件统一只通过 `…` 打开操作菜单（取消重复长按，把长按留给拖拽排序）；有更新时只保留高亮「更新」按钮（去掉多余的「有更新」徽章和菜单里的「更新插件」）；菜单精简为低频与危险动作。

#### 8. 其余高频卡片问题（中/低优先级）
- **订阅历史卡片**（iOS `NativeSubscriptionsPage.swift:2470-2585`）：同文件「我的订阅」已收束为无按钮卡片，历史卡却同时保留「重新订阅」胶囊 + `.contextMenu`「重新订阅」。二选一即可；Android `SubscribeScreens.kt:3831-3834` 注意 `date` 含年份前缀时勿重复拼 `year`。
- **我的订阅卡片**（Android `SubscribeScreens.kt:547, 755-768` / 鸿蒙 `SubscribePages.ets:976, 2227`）：卡片本身很干净，但长按菜单中的「查看关联文件」与直接点击卡片 100% 重复，可去掉菜单项让 Sheet 更紧凑。
- **媒体海报卡片**：
  - 三端发现/探索长按菜单第一项均为「查看详情」，与点击海报重复，可拿掉，只留「快捷添加订阅 / 搜索资源」等增量动作；
  - 跨页长按能力不一致（Android 的最新入库、本周趋势、全局搜索、热门订阅网格、人物作品均无长按；iOS 的媒体库浏览、搜索外部结果、热门订阅无长按）；
  - iOS `NativeDiscoverPage.swift:1229-1238, 1269-1278` 的 `backdropCard` 与 `poster` 同时叠了两个 `.topTrailing` overlay，存在同角叠加隐患，应改为互斥；
  - Android `MediaServerLibraryScreen.kt:783-793` 海报右下角常驻半透明 `PlayArrow`，但点击电影/剧集实际进的是详情页而非直接播放，建议移除（仅单曲等点击直播的条目保留）。
- **音乐专辑曲目行**（iOS `NativeMusicPage.swift:532-597`）：整行点击播放 + 行尾 `play.circle` + 单选项 `.contextMenu`「播放此曲目」。移除单项重复菜单（除非补充队列/下载等新操作）。
- **设备 SMB 共享行**（iOS `NativeDeviceSmbPage.swift:182-196`）：`.swipeActions` 与 `.contextMenu` 完全复制了「编辑 / 删除」，且全仓仅此处与已保存实例行混用右滑。二选一保留。
- **站点资源/种子卡片**（Android `DownloadAndResourceScreens.kt:881-972`）：`mediaTitle` 和 `resourceTeam` 为空时都回退为 `siteName`，极端情况一张卡出现 **3 次站点名**，且 `FlowRow` 最多堆叠 10 枚徽章。去掉回退并限制徽章数量。
- **关联文件卡片**（Android `SubscribeScreens.kt:3289-3330`）：路径框本身可点复制/打开链接，下方又放「复制路径」「打开链接」按钮，二选一收口。
- **设置类列表卡片（存储 / 渠道 / 下载器 / 媒体服务器 / 用户 / 目录）**：iOS/Android 长按或 `MoreVert` 菜单首项均为「编辑/配置」，与整行点击完全重复；iOS `NativeSystemModulesPage.swift:1010-1019, 1146-1156` 在 `BrandIcon` 旁重复展示了 `Telegram · telegram` / `本地 · local` 这类中英文双份类型标识。
- **媒体详情 / 季详情订阅按钮**（iOS `NativeMediaDetailPage.swift:1122-1213, 2866-2915`）：已订阅态紧邻放了圆形文件详情按钮，订阅按钮自身 `.contextMenu` 首项又重复「订阅文件详情」。
- **文件管理行**（Android `LibraryScreens.kt:1728-1753`）：左侧大图标已区分视频/音频，右侧又叠加「音频 / 播放文件」绿色徽章；iOS `NativeFileManagerPage.swift:938-1018` 长按进入多选、右侧 `ellipsis` 放菜单，与全 App 心智不一致（可在顶部「选择」进多选）。
- **3D 社区勋章页**（Android `NativeCommunityMedalsViews.kt:519-579, 689-709`）：横屏右侧常驻「佩戴/取消」「勋章详情」与顶部菜单 2/3 重复。
- **同类可跳转卡片右箭头不一致**（iOS）：追剧日历、工作流、搜索-媒体库结果带 `chevron.right`，站点、我的订阅、订阅历史、搜索-外部结果不带箭头。统一为「设置/表单轻量行保留，富媒体内容卡去掉」。

### 4.3 现有设计标杆（建议三端向这些看齐）

- **iOS 站点资源/种子卡**（`NativeResourceSearchPage.swift:704-814`）：整卡点击弹下载确认窗，主动去除了多余的下载按钮。
- **iOS / Android 我的订阅卡**（`NativeSubscriptionsPage.swift:734` / `SubscribeScreens.kt:703`）：无常驻按钮，视觉高级克制（只需去掉长按里与点击重合的「查看关联文件」）。
- **三端通用竖版海报卡右上角角标逻辑**（iOS `NativeExplorePage.swift:957-972` / Android `BrandComponents.kt:1122-1161` / 鸿蒙 `DiscoverPages.ets:368-400`）：未播数 / 已看对勾 / 评分严格互斥。
- **Android 追剧日历、设置下载器/媒体服务器/目录/用户行、演职员头像卡**：整卡点击直达，无多余按钮或重复角标。
- **iOS AI 历史会话行、消息中心卡片、搜索外部媒体结果卡**：信息层级清晰，零冗余箭头与按钮。

---

## 五、分阶段整改建议

### P0（低风险、立竿见影、最提升清爽度）
1. **清理卡片内最刺眼的重复操作**（三端同步）：
   - 工作流卡：只留整卡点击进画布 + 底部唯一「运行」胶囊，其余收进 `…` 菜单；
   - 下载任务卡：只留唯一「暂停/继续」按钮，去掉常驻设置/删除按钮及弹窗重复项；
   - 站点管理卡：整卡看流量 + 可选 1 个「测试」按钮，菜单去重；
   - 社区分享订阅卡：解决整卡点击与「复用订阅」按钮同动作；
   - 媒体服务器分集卡：去掉单选项 `Menu`、双「已播放」表达、重复「播放本集」胶囊与重复集号；
   - 整理历史卡、已安装插件卡：去重「更新/重新整理/播放」与菜单重复项，取消市场长按与 `…` 双绑。
2. **修复明确死代码、死回调与性能/规范缺陷**：
   - iOS：删除 `NativePluginCatalogView` / `showsPlugins`、`.mediaServerBindings`、`isEmbedded`、`isAtRootNavigationLevel`、`browseHome`、重构遗留死回调；修复 `NativeExplorePage` 重复调用 `loadExtraSources()`；
   - Android：删除 `PasskeyBrowser.kt`、`QuickTile`、0 引用旧 TabBar/骨架屏、`feature:settings → :core-medal3d` 无效依赖、重构遗留 11 个死回调；
   - 鸿蒙：删除旧 WebView Passkey 整条链路、`MORE_TOOL_ITEMS`、`HarmonyUnderlineTabBar`、`harmonyPermissionsLoading`、`entry → medal_3d` 无效依赖；将 `PosterCard` 的 `bindSheet` 上移单实例；把 `HarmonyAgentPetPickerSheet` 改为原生 `bindSheet` 并补 `onBackPress`；修复 `HarmonyBottomNavBar` 头像同源校验与失效宠物隐藏路由判断。

### P1（统一信息架构与交互规范）
1. 移除三端「更多」页顶部重复存储卡与重复「定时服务」入口；精简设置页重复域名/「已连接」卡片。
2. 合并 iOS / Android 的音乐探索双页与媒体服务器绑定双页；统一鸿蒙社区勋章双实现与双入口。
3. 收敛 iOS iPad 侧栏与普通成员「我的」页；批量去掉各端 `.contextMenu` / `MoreVert` 中与整卡点击重复的首项（「查看详情」「编辑」「配置」「查看关联文件」）。
4. 清理 iOS 剩余「已有下拉刷新 + 手动刷新按钮」与双套筛选菜单；清理鸿蒙半屏 `bindSheet` 内嵌 `Refresh`、`actionBusy` 绑弹窗以及 4 份重复的 `FloatingMiniMusicBar`；修复 Android 资源卡站点名重复与徽章过密；统一富媒体卡片的 `chevron.right` 规则。

### P2（做减法与长期架构瘦身）
1. 收敛三端外观设置微调项与假预览舞台、插件详情「网页/原生视图」调试开关、Android 2,802 行 `playinfo` 编排器与底层播放参数、3 套本机 HTTP 环回代理。
2. 评估移动端是否继续全量维护「常驻透明 WebView 桌宠」「3D 社区勋章」「移动端工作流节点拖拽画布」。
3. 逐步拆解 5,000~12,700 行级上帝文件，合并过细的 Gradle/HAR 模块与 7~30 行碎片文件，统一三端错误反馈 Banner 与 `APIEnvelope`。
