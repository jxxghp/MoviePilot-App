MoviePilot **2.2.2** 更新手机、平板与电视的媒体库浏览和连接体验。

### 本次更新

- 发现页与媒体库可从右上角切换媒体来源，支持在已配置的存储实例中为本地媒体库分配目录。电视端可从发现详情直接打开当前成员已入库的作品。
- 手机端简化登录页。电视端记住手动登录凭据，方便下次连接。
- 修复 Android 媒体库详情、切集手势和电视配对超时问题。Android TV 通用包支持 Android 9。
- 修复 iPhone 登录后或重新打开应用时，进入发现页可能闪退的问题。
- 更新 Apple TV 应用图标与顶部货架图片，修复鸿蒙部分分库在来源切换菜单中不显示的问题。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.2.2` | `MoviePilot-2.2.2-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 7.83.1。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.2.2` | `MoviePilot-2.2.2-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Apple TV（tvOS）** | `2.2.2` | `MoviePilot-2.2.2-tvos-unsigned.ipa` | tvOS 17.4+，使用 AetherEngine 7.83.1，含 Top Shelf 扩展。下载后重签安装，重签时保持 App Groups（`group.com.moviepilot.app.tv`）一致。 |
| **Android 手机/平板（推荐）** | `2.2.2` | `MoviePilot-2.2.2-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android 手机/平板（通用）** | `2.2.2` | `MoviePilot-2.2.2-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备与桌面模拟器。 |
| **Android TV（推荐）** | `2.2.2` | `MoviePilot-2.2.2-android-tv-arm64-v8a.apk` | 独立电视端（`com.moviepilot.app.tv`），适用于 64 位 ARM Android TV / 智能电视与主流电视盒子（**Android 9+**），内置 MPV 4K 硬解与遥控器焦点体验。 |
| **Android TV（通用）** | `2.2.2` | `MoviePilot-2.2.2-android-tv-universal.apk` | 独立电视端多架构通用包（`arm64-v8a` / `armeabi-v7a` / `x86_64`），兼容 32 位电视盒子与 x86 电视设备。 |
| **HarmonyOS NEXT（手机/平板）** | `2.2.2` | `MoviePilot-2.2.2-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）** 手机与平板，供开发者配置签名后安装至真机或模拟器。 |
| **HarmonyOS NEXT 智慧屏（TV）** | `2.2.2` | `MoviePilot-2.2.2-harmony-tv-unsigned.hap` | 独立鸿蒙智慧屏大屏客户端（`deviceTypes: ["tv"]`），支持自动解码、强制软解与全屏歌词，供配置签名后安装至鸿蒙智慧屏。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `61`（Android 版本代码 `2020261`，HarmonyOS 版本代码 `2020261`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
