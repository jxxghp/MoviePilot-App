MoviePilot 现已全面提供 **iOS / iPadOS**、**Android** 与 **HarmonyOS NEXT** 三端全原生客户端（统一版本 **`2.1.2`**），基于 Rust 共享业务内核直连 MoviePilot V3 后端。

### 本版本核心亮点

- **三端播前多版本选择与起播透传**：iOS、Android 与 HarmonyOS 均支持在媒体服务器电影与剧集详情页播前切换版本、音轨与字幕；点击多版本分集未预先确认版本时自动弹出版本选择，并将所选 `media_source_id` 完整透传至起播接口。
- **修复 iPad 登录成功或重启应用后闪退**：修复自适应侧栏构建时的主线程栈溢出，补充 iPadOS 27 登录、横竖屏与会话恢复回归验证；同时包含发现页布局、悬浮助手窗口挂载和社区 3D 勋章纹理兼容性修复。
- **Android 插件自动刷新与登录体验优化**：插件配置保存及自定义动作执行成功后自动刷新原生详情与数据页；规范登录验证码输入并明确多因素认证错误提示。
- **三端设置与服务器更新页重构**：将「服务器更新」统一归入「服务与账号」分组，服务器更新页收敛为单张聚合卡片与统一检测按钮，主程序与站点资源均有更新时支持同时下载并在一次重启中合并安装。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS** | `2.1.2` | `MoviePilot-2.1.2-ios-unsigned.ipa` | 需要 **iOS 16+**（小组件需 iOS 17+），下载后使用个人或企业证书重签安装（重签小组件请保持一致的 App Groups）。 |
| **Android（推荐）** | `2.1.2` | `MoviePilot-2.1.2-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.1.2` | `MoviePilot-2.1.2-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.1.2` | `MoviePilot-2.1.2-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `48`（Android 版本代码 `2010248`，HarmonyOS 版本代码 `2010248`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
