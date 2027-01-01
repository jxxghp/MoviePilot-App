MoviePilot **2.2.3** 新增独立的媒体库入口，优化手机、平板和电视的浏览与播放体验。

### 本次更新

- 手机和平板的连接页可自动发现同一局域网内的 MoviePilot 服务。点选地址即可填入表单，支持手动输入。
- 底部导航优先显示订阅。只有媒体库权限时，可直接从底栏进入媒体库。两项都有时，可从「更多」进入媒体库。「更多」没有可用项目时会变为「设置」。
- 「我的」根据账号权限展示媒体统计、最近入库、整理趋势和下载器。详情页根据可用操作重新排列播放、订阅、收藏和搜索按钮。
- 智能助手及其设置、订阅广场和日历分别遵循账号授权。常用工具仅供管理员使用。
- 修复本地媒体库按字母跳转后无法继续向下加载的问题。
- Android 增加播放内核选择，优化电视端播放器的遥控器焦点和分栏搜索。

请配合支持独立媒体库权限的 MoviePilot V3 后端使用。升级后，已有账号默认保留媒体库和播放权限，分库授权及播放限制继续生效。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.2.3` | `MoviePilot-2.2.3-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 7.83.1。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.2.3` | `MoviePilot-2.2.3-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Apple TV（tvOS）** | `2.2.3` | `MoviePilot-2.2.3-tvos-unsigned.ipa` | tvOS 17.4+，使用 AetherEngine 7.83.1，含 Top Shelf 扩展。下载后重签安装，重签时保持 App Groups（`group.com.moviepilot.app.tv`）一致。 |
| **Android 手机/平板（推荐）** | `2.2.3` | `MoviePilot-2.2.3-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android 手机/平板（通用）** | `2.2.3` | `MoviePilot-2.2.3-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备与桌面模拟器。 |
| **Android TV（推荐）** | `2.2.3` | `MoviePilot-2.2.3-android-tv-arm64-v8a.apk` | 独立电视端（`com.moviepilot.app.tv`），适用于 64 位 ARM Android TV / 智能电视与主流电视盒子（**Android 9+**），内置 MPV 4K 硬解与遥控器焦点体验。 |
| **Android TV（通用）** | `2.2.3` | `MoviePilot-2.2.3-android-tv-universal.apk` | 独立电视端多架构通用包（`arm64-v8a` / `armeabi-v7a` / `x86_64`），兼容 32 位电视盒子与 x86 电视设备。 |
| **HarmonyOS NEXT（手机/平板）** | `2.2.3` | `MoviePilot-2.2.3-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）** 手机与平板，供开发者配置签名后安装至真机或模拟器。 |
| **HarmonyOS NEXT 智慧屏（TV）** | `2.2.3` | `MoviePilot-2.2.3-harmony-tv-unsigned.hap` | 独立鸿蒙智慧屏大屏客户端（`deviceTypes: ["tv"]`），支持自动解码、强制软解与全屏歌词，供配置签名后安装至鸿蒙智慧屏。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `62`（Android 版本代码 `2020362`，HarmonyOS 版本代码 `2020362`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
