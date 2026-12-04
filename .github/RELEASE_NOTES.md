MoviePilot 现已全面提供 **iOS / iPadOS**、**Android** 与 **HarmonyOS NEXT** 三端全原生客户端（统一版本 **`@VERSION@`**），基于 Rust 共享业务内核直连 MoviePilot V3 后端。

### 本版本核心亮点

- **播放体验全面升级**：章节列表支持 16:9 缩略图，Android 采用右侧章节抽屉，iOS 修复部分设备起播卡住与音频会话激活问题，三端补齐海报缩放与发现页视觉转场。
- **多实例文件与整理流程**：文件浏览、媒体识别与整理支持实例级身份隔离，避免跨服务器误操作；管理员可在设置中查看服务器更新状态。
- **插件与通知能力增强**：插件市场增加多维筛选，Android 支持通知驱动的按需刷新，iOS 通知扩展可展示海报、站点和插件图标。
- **订阅工作台优化**：订阅编辑固定顶栏并独立滚动，搜索与筛选栏按需展开，取消操作移至表单底部独立展示；订阅文件详情支持跳转影片详情页。
- **跨端认证与系统兼容性修复**：继续保留三端原生通行密钥、中文路径/IPv6/反代子路径规范化，以及 HarmonyOS 深浅色模式和应用图标兼容修复。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS** | `@VERSION@` | `MoviePilot-@VERSION@-build@BUILD_NUMBER@-ios-unsigned.ipa` | 需要 **iOS 16+**（小组件需 iOS 17+），下载后使用个人或企业证书重签安装（重签小组件请保持一致的 App Groups）。 |
| **Android（推荐）** | `@ANDROID_VERSION@` | `MoviePilot-@ANDROID_VERSION@-build@BUILD_NUMBER@-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `@ANDROID_VERSION@` | `MoviePilot-@ANDROID_VERSION@-build@BUILD_NUMBER@-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `@HARMONY_VERSION@` | `MoviePilot-@HARMONY_VERSION@-build@BUILD_NUMBER@-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `@BUILD_NUMBER@`（Android 版本代码 `@ANDROID_VERSION_CODE@`，HarmonyOS 版本代码 `@HARMONY_VERSION_CODE@`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
