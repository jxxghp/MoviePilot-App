MoviePilot **2.2.0** 正式发布 **Apple TV（tvOS）、Android TV 与鸿蒙智慧屏（HarmonyOS NEXT TV）三大电视端独立全原生客户端**，同步更新 iOS / iPadOS、Android 与 HarmonyOS NEXT 手机/平板客户端。

### 本次更新

- 修复 Android 电视在显示表面就绪前起播导致的黑屏，改善软解设备的画面输出。三端电视均可在设置里切换自动解码和强制软解。
- Android 手机和电视在拖动进度后如持续大量丢帧，会自动减轻画面渲染负载，保留精确定位和原有音轨。
- 修复媒体库搜索和部分来源的详情跳转，补充最近搜索、电视合集与订阅入口。
- 调整浅色模式对比度、移动端悬浮控件和电视遥控器焦点，修复智慧屏订阅操作及扫码配对地址。

### 本版本核心亮点

- **三大电视端全原生客户端齐发（Apple TV / Android TV / 鸿蒙智慧屏）**：
  - **统一客厅影院设计语言**：全系采用暗夜光学液态玻璃胶囊顶栏、官方同源 BrandMark 标识、100% 全出血实时羽化海报动态背景与无边框 6 列海报墙；聚焦客厅观影体验，完整提供影院首页（继续观看 / 最近入库 / 我的收藏 / 正在追剧）、媒体库海报墙、剧集 / 单季 / 单集三层详情与「你可能喜欢」关联推荐、精简订阅（零内嵌按钮卡片，遥控点击弹出居中玻璃操作浮层，支持添加/取消订阅）与 30 天追剧日历、1:1 专辑封面音乐中心与全屏 LRC 同步歌词、全局搜索，以及成员与极简电视设置，剔除所有复杂后端管理项。
  - **Apple TV（tvOS）**：独立 `MoviePilotTV` Target，内置 AetherEngine 7.83.1 4K 播放（直连路由探测、章节打点、弹幕叠加、Info Shelf 与片尾连播）、Bonjour 局域网发现与 `MoviePilotTVTopShelf` 桌面推荐扩展。
  - **Android TV**：独立 Leanback 模块（`com.moviepilot.app.tv`，可与手机版并行安装），内置 D-Pad 焦点弹簧缩放、NSD 局域网自动发现与 MPV 4K 硬件解码/弹幕播放；同时彻底精简移除 Android 手机端内原有的 TV 专用适配代码，让手机与大屏职责清晰分离。
  - **HarmonyOS NEXT 智慧屏**：独立 `tv_entry` 模块（`deviceTypes: ["tv"]`），内置原生 `QRCode` 局域网免密配对、方向键焦点导航和全屏歌词播控，视频播放与手机共用 IJK 引擎。
- **三端手机 App 统一扫一扫免密授权三大电视端**：iOS / iPadOS、Android 与 HarmonyOS NEXT 均在「更多 → 账号安全 → 连接电视端」（或设置中心入口）提供统一原生扫码配对入口，兼容 Apple TV、Android TV 与鸿蒙智慧屏。仅接受同一局域网配对端点，并在确认卡片核对电视地址、6 位屏幕配对码与当前账号后才发起无重定向一次性令牌授权；同时保留系统相机网页配对兜底与家庭多成员切换。
- **HarmonyOS NEXT 平板与折叠屏全形态适配及沉浸光感升级**：入口包正式声明支持手机、折叠屏与平板（`deviceTypes: ["phone", "tablet"]`、`fullscreen / split / floating` 多窗），完整接入折合/展开/三折叠状态与物理折痕避让，实现外屏 4+1 底栏与内屏/平板侧栏零状态丢失无缝切换、半折叠横屏「悬停观影 / 悬停音乐」分屏播控；全面适配 HarmonyOS 7（API 26）官方 `ImmersiveMaterial`（应用级开关 + 全量半模态弹窗沉浸材质 + 沉浸软键盘）及硬件光学毛玻璃与 `hdsEffect.pointLight` 动态受光，并在「主题与外观」提供「沉浸动态光感」开关。
- **支持跨渠道 AI 助手会话延续**：移动端支持直接继续在其他渠道发起的 AI 智能助手会话，修复 Android 切回会话等待停止确认时误报新消息的问题。
- **Apple 生态目录统一重构**：将原 `ios/` 顶层目录整合为 `apple/`，统一承接 iOS、iPadOS、WidgetKit、Apple TV 与 Top Shelf 共享原生工程与核心库。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.2.0` | `MoviePilot-2.2.0-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 7.83.1。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.2.0` | `MoviePilot-2.2.0-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Apple TV（tvOS）** | `2.2.0` | `MoviePilot-2.2.0-tvos-unsigned.ipa` | tvOS 17.4+，使用 AetherEngine 7.83.1，含 Top Shelf 扩展。下载后重签安装，重签时保持 App Groups（`group.com.moviepilot.app.tv`）一致。 |
| **Android 手机/平板（推荐）** | `2.2.0` | `MoviePilot-2.2.0-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android 手机/平板（通用）** | `2.2.0` | `MoviePilot-2.2.0-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备与桌面模拟器。 |
| **Android TV（推荐）** | `2.2.0` | `MoviePilot-2.2.0-android-tv-arm64-v8a.apk` | 独立电视端（`com.moviepilot.app.tv`），适用于 64 位 ARM Android TV / 智能电视与主流电视盒子（**Android 10+**），内置 MPV 4K 硬解与遥控器焦点体验。 |
| **Android TV（通用）** | `2.2.0` | `MoviePilot-2.2.0-android-tv-universal.apk` | 独立电视端多架构通用包（`arm64-v8a` / `armeabi-v7a` / `x86_64`），兼容 32 位电视盒子与 x86 电视设备。 |
| **HarmonyOS NEXT（手机/平板）** | `2.2.0` | `MoviePilot-2.2.0-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）** 手机与平板，供开发者配置签名后安装至真机或模拟器。 |
| **HarmonyOS NEXT 智慧屏（TV）** | `2.2.0` | `MoviePilot-2.2.0-harmony-tv-unsigned.hap` | 独立鸿蒙智慧屏大屏客户端（`deviceTypes: ["tv"]`），支持自动解码、强制软解与全屏歌词，供配置签名后安装至鸿蒙智慧屏。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `53`（Android 版本代码 `2020053`，HarmonyOS 版本代码 `2020053`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
