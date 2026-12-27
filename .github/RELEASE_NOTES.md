MoviePilot **2.2.1** 更新手机、平板和电视内置播放器。已有外部媒体服务器可以继续使用。

### 本次更新

- 同一部影片有多个版本时，可按设备能力选择，也可以手动指定版本。按账号同步音轨与字幕语言偏好，切集时优先找匹配的轨道。
- 扩展遥控器播放控制、章节预览和片段跳过。播放诊断增加当前解码、音画与兼容信息，方便区分播放失败和输出设备限制。
- Android 手机和电视增加双字幕、音频延迟与帧率匹配请求。支持的 HDMI 设备可按需开启音频直通，遇到无声时可切回 PCM。
- Apple 标准版和 Apple TV 启用更多杜比视界及多声道音频处理能力。实际画面和声音取决于片源、系统、硬件及输出链路。
- 鸿蒙手机、平板和智慧屏改进选版、双字幕与偏移、跨季衔接和同源播放。

### 可选的自有媒体库

配合含本地库功能的 [MoviePilot V3 后端](https://github.com/jxxghp/MoviePilot/blob/v3/docs/local-media-library.md)，管理员可为家庭成员分配目录。支持按成员续播、同片多版本、本地 NFO 和外挂字幕。配置 FFmpeg 后可按需预览，单独开启转换后可以选择兼容版本。现有后端升级 App 后不会自动扫描目录或开启转换。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.2.1` | `MoviePilot-2.2.1-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 7.83.1。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.2.1` | `MoviePilot-2.2.1-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Apple TV（tvOS）** | `2.2.1` | `MoviePilot-2.2.1-tvos-unsigned.ipa` | tvOS 17.4+，使用 AetherEngine 7.83.1，含 Top Shelf 扩展。下载后重签安装，重签时保持 App Groups（`group.com.moviepilot.app.tv`）一致。 |
| **Android 手机/平板（推荐）** | `2.2.1` | `MoviePilot-2.2.1-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android 手机/平板（通用）** | `2.2.1` | `MoviePilot-2.2.1-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备与桌面模拟器。 |
| **Android TV（推荐）** | `2.2.1` | `MoviePilot-2.2.1-android-tv-arm64-v8a.apk` | 独立电视端（`com.moviepilot.app.tv`），适用于 64 位 ARM Android TV / 智能电视与主流电视盒子（**Android 10+**），内置 MPV 4K 硬解与遥控器焦点体验。 |
| **Android TV（通用）** | `2.2.1` | `MoviePilot-2.2.1-android-tv-universal.apk` | 独立电视端多架构通用包（`arm64-v8a` / `armeabi-v7a` / `x86_64`），兼容 32 位电视盒子与 x86 电视设备。 |
| **HarmonyOS NEXT（手机/平板）** | `2.2.1` | `MoviePilot-2.2.1-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）** 手机与平板，供开发者配置签名后安装至真机或模拟器。 |
| **HarmonyOS NEXT 智慧屏（TV）** | `2.2.1` | `MoviePilot-2.2.1-harmony-tv-unsigned.hap` | 独立鸿蒙智慧屏大屏客户端（`deviceTypes: ["tv"]`），支持自动解码、强制软解与全屏歌词，供配置签名后安装至鸿蒙智慧屏。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `54`（Android 版本代码 `2020154`，HarmonyOS 版本代码 `2020154`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
