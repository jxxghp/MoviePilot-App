MoviePilot **2.3.0** 全面升级移动、平板、折叠屏与客厅大屏六端体验，统一同设备类型三端交互与视觉细节，补齐多语言、无障碍与高阶运维闭环。

### 本次更新

- **详情播放界面与操作区焕新**：媒体详情页与媒体库项目详情页统一升级为居中影院级海报信息排版、内嵌观看进度填充的白色主播放胶囊（支持 `HH:MM:SS` 续播时间码展示），以及下方居中的极简图标操作栏（支持一键从头播放、标记已观看、心形收藏、订阅/洗版与资源检索），低频操作统一收拢至右上角 `···` 菜单，三大电视端同步支持播放胶囊进度填充与从头播放快捷圆钮。
- **客厅大屏三端（Apple TV / Android TV / 鸿蒙智慧屏）体验闭环**：Apple 端播放内核升级至 `AetherEngine 8.1.0`，新增 SDR 超分、Anime4K 动漫线稿增强、HDR10+ 转杜比视界、Dolby Vision Profile 7 FEL 折叠、无损 7.1 FLAC、5 档网络预读、切屏门控、无缝切集、内封动态字体与系统辅助功能双模字幕、蓝光原盘智能选集及局域网扫码导日志；Apple TV 同步重构底部锚定影院 HUD、固定外扩焦点体系、双栏详情页与分段剧情阅读、原生 `.searchable` 实时搜索、28 天连续追剧日历与后台自刷新 Top Shelf；同时修复三端音乐专辑详情与全屏歌词播控路由、多段 `parts` 自动连播、演职员关联检索、热门订阅发现墙与焦点记忆。
- **移动与平板三端界面、对比度与自适应布局升级**：统一接入共享 Design Tokens 断点、圆角与语义色阶，支持系统大字号自动减列与减弱动态效果；修复浅色模式 Hero 白色台标投影、徽章与顶栏对比度、AMOLED 纯黑卡片底色及底部多浮层（底栏、迷你音乐条、AI 桌宠、插件胶囊）动态避让；拓展平板与折叠屏在插件市场、资源搜索、站点、下载与追剧日历上的多列布局。
- **订阅、媒体浏览、播放器与工作流体验增强**：卡片统一提供可见 `···` 快捷菜单入口，订阅规则编辑器与工作流画布增加未保存返回拦截、节点删除 5 秒撤销与一键居中适配；补齐分库动态筛选、音乐探索分页续载、`A-Z` 索引条标准触控热区、视频手势调节与非阻塞续播提示、文件管理多选批量底栏。
- **运维诊断、插件容器、小组件与权限体验完善**：重构 Android 与鸿蒙结构化集数识别词表编辑器（无损保留既有规则元数据），优化实时日志虚拟列表与一键复制，放开家庭成员个人渠道授权入口，向受控插件容器注入真实账号权限、语言与安全区，升级桌面小组件/服务卡片后台控制与矢量图标渲染，并补齐包含鸿蒙智慧屏在内的六端三语词条。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.3.0` | `MoviePilot-2.3.0-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 8.1.0。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.3.0` | `MoviePilot-2.3.0-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Apple TV（tvOS）** | `2.3.0` | `MoviePilot-2.3.0-tvos-unsigned.ipa` | tvOS 17.4+，使用 AetherEngine 8.1.0，含 Top Shelf 扩展。下载后重签安装，重签时保持 App Groups（`group.com.moviepilot.app.tv`）一致。 |
| **Android 手机/平板（推荐）** | `2.3.0` | `MoviePilot-2.3.0-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android 手机/平板（通用）** | `2.3.0` | `MoviePilot-2.3.0-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备与桌面模拟器。 |
| **Android TV（推荐）** | `2.3.0` | `MoviePilot-2.3.0-android-tv-arm64-v8a.apk` | 独立电视端（`com.moviepilot.app.tv`），适用于 64 位 ARM Android TV / 智能电视与主流电视盒子（**Android 10+**），内置 ExoPlayer + MPV 4K 硬解与遥控器焦点体验。 |
| **Android TV（通用）** | `2.3.0` | `MoviePilot-2.3.0-android-tv-universal.apk` | 独立电视端多架构通用包（`arm64-v8a` / `armeabi-v7a` / `x86_64`），兼容 32 位电视盒子与 x86 电视设备。 |
| **HarmonyOS NEXT（手机/平板）** | `2.3.0` | `MoviePilot-2.3.0-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）** 手机、折叠屏与平板，供开发者配置签名后安装至真机或模拟器。 |
| **HarmonyOS NEXT 智慧屏（TV）** | `2.3.0` | `MoviePilot-2.3.0-harmony-tv-unsigned.hap` | 独立鸿蒙智慧屏大屏客户端（`deviceTypes: ["tv"]`），支持自动解码、弹幕与全屏歌词，供配置签名后安装至鸿蒙智慧屏。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `71`（Android 版本代码 `2030071`，HarmonyOS 版本代码 `2030071`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
