MoviePilot 现已全面提供 **iOS / iPadOS**、**Android** 与 **HarmonyOS NEXT** 三端全原生客户端（统一版本 **`2.0.14`**），基于 Rust 共享业务内核直连 MoviePilot V3 后端。

### 本版本核心亮点

- **原生动图播放**：三端统一图片链路支持 GIF、动态 WebP 等动画；APNG 按系统解码能力播放或显示首帧，离屏暂停并保留鉴权与缓存。
- **最新入库显示未看集数**：三端剧集海报优先显示当前媒体服务器用户的真实未看集数，明确看完时显示勾选，未知时隐藏。需同步更新包含 [MoviePilot #7649](https://github.com/jxxghp/MoviePilot/pull/7649) 的后端。
- **插件弹窗方便关闭**：iOS Vue 联邦插件弹窗始终显示顶部下拉横杠，没有关闭按钮的插件也能下拉退出。
- **通行密钥在应用内认证**：修复 Android 直接跳转外部浏览器的问题，改用系统认证标签页；鸿蒙先打开应用内认证页，系统不支持时可手动选择浏览器重试。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS** | `2.0.14` | `MoviePilot-2.0.14-ios-unsigned.ipa` | 需要 **iOS 16+**（小组件需 iOS 17+），下载后使用个人或企业证书重签安装（重签小组件请保持一致的 App Groups）。 |
| **Android（推荐）** | `2.0.14` | `MoviePilot-2.0.14-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.0.14` | `MoviePilot-2.0.14-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.0.14` | `MoviePilot-2.0.14-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。
