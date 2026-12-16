MoviePilot 现已全面提供 **iOS / iPadOS**、**Android** 与 **HarmonyOS NEXT** 三端全原生客户端（统一版本 **`2.1.3`**），基于 Rust 共享业务内核直连 MoviePilot V3 后端。

### 本版本核心亮点

- **三端多分卷播放**：媒体服务器详情支持选择版本、音轨与字幕，按分卷顺序自动连播并累计显示进度；所选 `media_source_id` 完整透传至起播接口。
- **iPad 与 iOS 播放体验修复**：修复 iPad 主导航构建时的栈溢出，补充系统菜单辅助功能标签及原生播放章节验收覆盖。
- **Android 仪表盘与更新体验优化**：修复插件仪表盘图片显示，实时刷新可见 CPU/内存资源，并将手动检查更新置于自动检查和代理配置之前。
- **HarmonyOS 与三端设置界面同步**：规范 Android/Harmony 设置与内联表单，补齐鸿蒙核心界面及媒体播放能力。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.1.3` | `MoviePilot-2.1.3-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 7.83.1。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.1.3` | `MoviePilot-2.1.3-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Android（推荐）** | `2.1.3` | `MoviePilot-2.1.3-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.1.3` | `MoviePilot-2.1.3-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.1.3` | `MoviePilot-2.1.3-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `49`（Android 版本代码 `2010349`，HarmonyOS 版本代码 `2010349`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
