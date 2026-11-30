MoviePilot 现已全面提供 **iOS / iPadOS**、**Android** 与 **HarmonyOS NEXT** 三端全原生客户端（统一版本 **`2.0.18`**），基于 Rust 共享业务内核直连 MoviePilot V3 后端。

### 本版本核心亮点

- **修复 AgentPets 自主移动失效（#120）**：移除联邦插件壳 `plugin-shell` 对 AgentPets `/settings` 接口的 `surfaces -> { roam: "free", movement: "fixed" }` 强行改写，三端完整保留用户的「自主活动」与漫游范围配置；同时修正 iOS 舞台状态中 `reducedMotion` 字段使其仅反映系统「减少动态效果」设置。
- **「继续观看」支持自动连播下一集与选集切集（#121 / #122）**：iOS、Android、HarmonyOS NEXT 三端从发现页「继续观看」卡片进入剧集播放时，自动并发解析同季分集队列与当前集索引，播完自动连播下一集并支持播放器内选集与上下集切换（电影与单集季静默跳过，拉取失败不影响正常起播）。
- **订阅卡片支持触发订阅搜索**：对齐 Web 端 `POST /api/v1/subscribe/search/{id}` 实现，三端订阅卡片长按菜单与「更多」菜单新增「立即搜索」，提交期间防连点并区分「已安排搜索」与「已在搜索中」状态提示。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS** | `2.0.18` | `MoviePilot-2.0.18-ios-unsigned.ipa` | 需要 **iOS 16+**（小组件需 iOS 17+），下载后使用个人或企业证书重签安装（重签小组件请保持一致的 App Groups）。 |
| **Android（推荐）** | `2.0.18` | `MoviePilot-2.0.18-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.0.18` | `MoviePilot-2.0.18-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.0.18` | `MoviePilot-2.0.18-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。
