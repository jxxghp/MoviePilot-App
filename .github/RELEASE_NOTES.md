MoviePilot 现已全面提供 **iOS / iPadOS**、**Android** 与 **HarmonyOS NEXT** 三端全原生客户端（统一版本 **`@VERSION@`**），基于 Rust 共享业务内核直连 MoviePilot V3 后端。

### 本版本核心亮点

- **更多与设置界面重构**。三端重构「更多」与设置首页，按五组聚焦分类对齐 Web 菜单结构；精简外观设置与插件详情入口，移除订阅页右上角重复的默认订阅规则入口，并统一 Android 与鸿蒙的下拉刷新交互。
- **智能助手设置对齐 Web**。三端补齐供应商预设、字典、OAuth 授权、连接测试与 MCP 设置；改进历史会话恢复与提示卡片样式，支持撤回未发出的消息，并优化 iOS 输入栏按钮对比度与图片/文件原生选择器。
- **插件市场与插件渲染**。原生插件市场支持刷新上游仓库并统一状态机；三端统一已安装插件的来源绑定与「关于与来源绑定」面板；优化插件卡片通透渐变，补齐动态 JSON 页面原生渲染、安全 CSS 解析与响应式栅格。
- **搜索、发现与登录**。站点资源搜索支持流式实时展示结果；Android 发现页刷新补齐继续观看与最新入库，iOS 优化发现页顶部软边缘过渡；三端登录页重设计为一屏紧凑布局并统一连接页视觉。
- **iOS 字幕与弹幕修复**。字幕改为先描边后填充，弹幕改为单图层先描边后填充，消除字形内部黑线污染；统一字幕字体、文件管理与蓝光光盘导入为 UIKit 原生选择器。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS** | `@VERSION@` | `MoviePilot-@VERSION@-build@BUILD_NUMBER@-ios-unsigned.ipa` | 需要 **iOS 16+**（小组件需 iOS 17+），下载后使用个人或企业证书重签安装（重签小组件请保持一致的 App Groups）。 |
| **Android（推荐）** | `@ANDROID_VERSION@` | `MoviePilot-@ANDROID_VERSION@-build@BUILD_NUMBER@-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `@ANDROID_VERSION@` | `MoviePilot-@ANDROID_VERSION@-build@BUILD_NUMBER@-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `@HARMONY_VERSION@` | `MoviePilot-@HARMONY_VERSION@-build@BUILD_NUMBER@-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `@BUILD_NUMBER@`（Android 版本代码 `@ANDROID_VERSION_CODE@`，HarmonyOS 版本代码 `@HARMONY_VERSION_CODE@`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
