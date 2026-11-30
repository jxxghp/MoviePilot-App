MoviePilot 现已全面提供 **iOS / iPadOS**、**Android** 与 **HarmonyOS NEXT** 三端全原生客户端（统一版本 **`2.0.17`**），基于 Rust 共享业务内核直连 MoviePilot V3 后端。

### 本版本核心亮点

- **登录入口更清楚**：通行密钥与 Cloudflare Access 使用主登录按钮下方的小尺寸图标按钮，按可用数量自动等宽排列；连接页继续保留网关授权入口。
- **插件卡片与交互体验统一**：三端插件图标配色、深色平面卡片样式、诊断日志与网络测试进一步对齐；优化 Android / 鸿蒙底部导航栏质感与智能助手贴边缩进及点击响应。
- **Android 与鸿蒙功能对齐**：完善工作流、站点、用户管理及设置弹窗，优化导航栏和页面安全区表现。
- **iOS 网格对齐修复**：多行内容的卡片和选择项按顶部对齐，改善同排内容高度不同时的排列。
- **原生通行密钥基础能力**：三端注册、登录和账号内管理代码已接入固定 RP 协议，强化实例绑定、一次性挑战与会话切换隔离；实际启用仍需平台签名、域名关联与设备支持，未将编译和协议测试视为真机验收。

**通行密钥默认启用：** iOS 公开 unsigned IPA 保留原生通行密钥入口与域名关联声明，重签时需要支持 Associated Domains 的开发者团队、有效描述文件与匹配的 AASA；免费 Personal Team 无法完成该原生认证。Android / 鸿蒙同样保留原生能力，仅在实例已配置且平台条件满足时提供可用入口，认证失败不自动跳转浏览器。

原生通行密钥需要后端包含 [#7692](https://github.com/jxxghp/MoviePilot/pull/7692)，并按 [原生通行密钥文档](https://github.com/jxxghp/MoviePilot-App/blob/v2/docs/design/passkey-authentication.md) 配置受信任的实例入口、平台来源和域名关联。现有网页凭据继续保留；三端正式系统认证仍需独立验收。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS** | `2.0.17` | `MoviePilot-2.0.17-ios-unsigned.ipa` | 需要 **iOS 16+**（小组件需 iOS 17+），下载后使用个人或企业证书重签安装（重签小组件请保持一致的 App Groups）。 |
| **Android（推荐）** | `2.0.17` | `MoviePilot-2.0.17-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.0.17` | `MoviePilot-2.0.17-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.0.17` | `MoviePilot-2.0.17-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。
