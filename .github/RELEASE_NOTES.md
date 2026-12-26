MoviePilot **2.2.0** 正式发布 **Apple TV（tvOS）全原生客户端**，同步更新 iOS / iPadOS、Android 与 HarmonyOS NEXT 四端客户端。

### 本版本核心亮点

- **全新 Apple TV（tvOS）全原生客户端**：采用 Apple TV Liquid Glass 光学液态玻璃与无边框海报墙设计，内置官方 BrandMark 标识与实时羽化动态背景；专为 Siri Remote 遥控器打造，支持首页推荐、6 列媒体库海报墙、剧集 / 单季 / 单集三层详情页、合集影片与「你可能喜欢」关联推荐、精简订阅（添加 / 取消）与追剧日历、分屏搜索、全屏音乐播放与 LRC 同步歌词、AetherEngine 4K 播放（直连路由探测、章节打点、弹幕叠加、Info Shelf 与片尾连播），以及 Top Shelf 桌面推荐扩展。
- **三端手机 App 扫一扫免密授权 Apple TV**：iOS / iPadOS、Android 与 HarmonyOS NEXT 均在「设置 → 账号安全 → 连接 Apple TV」新增原生扫码配对入口。仅接受同一局域网配对端点并在确认卡片核对电视地址、6 位屏幕配对码与当前账号后才发起无重定向授权提交；同时保留系统相机网页配对兜底、Bonjour 局域网自动发现与家庭多成员切换。
- **支持跨渠道 AI 助手会话延续**：移动端支持直接继续在其他渠道发起的 AI 智能助手会话，修复 Android 切回会话等待停止确认时误报新消息的问题。
- **Apple 生态目录统一重构**：将原 `ios/` 顶层目录整合为 `apple/`，统一承接 iOS、iPadOS、WidgetKit、Apple TV 与 Top Shelf 共享原生工程与核心库。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.2.0` | `MoviePilot-2.2.0-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 7.83.1。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.2.0` | `MoviePilot-2.2.0-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Apple TV（tvOS）** | `2.2.0` | `MoviePilot-2.2.0-tvos-unsigned.ipa` | tvOS 17.4+，使用 AetherEngine 7.83.1，含 Top Shelf 扩展。下载后重签安装，重签时保持 App Groups（`group.com.moviepilot.app.tv`）一致。 |
| **Android（推荐）** | `2.2.0` | `MoviePilot-2.2.0-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.2.0` | `MoviePilot-2.2.0-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.2.0` | `MoviePilot-2.2.0-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `53`（Android 版本代码 `2020053`，HarmonyOS 版本代码 `2020053`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
