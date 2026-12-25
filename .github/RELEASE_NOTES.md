MoviePilot **2.1.6** 同步更新 iOS / iPadOS、Android 与 HarmonyOS NEXT 三端客户端。

### 本版本核心亮点

- **修复 STRM 蓝光原盘播放问题**，解决部分影片只播放片头、时长异常或无法拖动的问题。三端会按正片播放列表读取章节和跨片段进度。远程蓝光 ISO 需支持分段读取且未加密，Android 需使用 arm64 设备。
- **简化播放设置**，Android 统一使用 MPV，鸿蒙统一使用 IJK。播放视频、音乐和语音时无需选择内核，视频仍可调整软硬解码、画质、音轨和字幕。
- **新增媒体收藏**，可以在详情页收藏影片，回到发现页从「我的收藏」继续浏览。发现页优先展示已绑定媒体服务器的内容。
- **优化浏览体验**，三端底部导航栏随页面滚动收起和恢复。iOS 补齐最新入库列表的未看标记，鸿蒙改进了媒体库统计和音乐播放入口。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.1.6` | `MoviePilot-2.1.6-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 7.83.1。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.1.6` | `MoviePilot-2.1.6-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Android（推荐）** | `2.1.6` | `MoviePilot-2.1.6-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.1.6` | `MoviePilot-2.1.6-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.1.6` | `MoviePilot-2.1.6-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `52`（Android 版本代码 `2010652`，HarmonyOS 版本代码 `2010652`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
