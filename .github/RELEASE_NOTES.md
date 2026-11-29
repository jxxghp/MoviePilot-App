MoviePilot 现已全面提供 **iOS / iPadOS**、**Android** 与 **HarmonyOS NEXT** 三端全原生客户端（统一版本 **`2.0.16`**），基于 Rust 共享业务内核直连 MoviePilot V3 后端。

### 本版本核心亮点

- **媒体库显示真实未看集数**：三端剧集与季海报按当前绑定账号显示已入库单集的真实未看数量，与最新入库一致；正数优先于已观看勾选，未知状态不推断为看完。
- **单集支持手动标记观看状态**：媒体库单集可标记或取消已播放；已播放条目的剧照右下角显示绿色勾选，操作成功后刷新相关页面。
- **继续观看直接续播**：从继续观看入口播放时默认恢复历史进度，无需再选择；起播前完成定位，修复先播放片头再跳转的问题。
- **播放器快捷切换上下集**：有多集播放队列时，中央前进／后退 10 秒按钮改为上一集／下一集，队列边界自动禁用。
- **播放器稳定性与详情体验**：修复 AVPlayer／MPV 起播自动回退、横屏退出方向恢复和加载阶段控件闪现；统一三端媒体库详情页剧情简介与加载占位样式，并修复 iOS 详情页点击闪退及 Android 资源筛选遇到负数站点计数时闪退。

配套后端请更新至包含 [#7651](https://github.com/jxxghp/MoviePilot/pull/7651)、[#7652](https://github.com/jxxghp/MoviePilot/pull/7652) 与 [#7654](https://github.com/jxxghp/MoviePilot/pull/7654) 的版本：补齐当前账号的媒体库观看状态与未看计数、修复部分 Emby 实例最近入库加载失败，并提供手动标记接口。媒体服务器不支持或未返回计数时，客户端保持未知状态，不制造数字。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS** | `2.0.16` | `MoviePilot-2.0.16-ios-unsigned.ipa` | 需要 **iOS 16+**（小组件需 iOS 17+），下载后使用个人或企业证书重签安装（重签小组件请保持一致的 App Groups）。 |
| **Android（推荐）** | `2.0.16` | `MoviePilot-2.0.16-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.0.16` | `MoviePilot-2.0.16-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.0.16` | `MoviePilot-2.0.16-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。
