MoviePilot **2.1.4** 同步更新 iOS / iPadOS、Android 与 HarmonyOS NEXT 三端客户端。

### 本版本核心亮点

- **媒体库浏览**。名称排序时，可在右缘点按或拖动字母，直接跳到全库中符合当前筛选的首个条目。中文片名按拼音首字母归组，排序和筛选按媒体库保存。Jellyfin 合集识别需要后端 v3.3.4 或更新版本。全库索引需要包含索引接口改动的后端。 [后端索引改动](https://github.com/jxxghp/MoviePilot/pull/7951)
- **订阅广场与搜索**。订阅广场触底自动加载下一页，Android 和鸿蒙修复多名称资源搜索提前超时。
- **智能助手与音乐**。改进历史会话恢复和图片处理，插件音频断流后从当前曲目的播放位置继续读取。
- **设置与界面**。设置首页新增独立的 GitHub 授权组件，发现、下载、文件、整理和设置首页支持随实例切换语言。移除手机端的通知模板、整理选项和分类策略维护入口。
- **iOS 播放与鸿蒙通知**。iOS 提供标准及兼容安装包，优化后台播放。鸿蒙接入业务通知，实际推送需要支持 Push Kit 的签名安装。

### 安装包说明

| 平台 | 版本 | 产物文件 | 适用设备与安装说明 |
| :--- | :--- | :--- | :--- |
| **iOS / iPadOS 标准包** | `2.1.4` | `MoviePilot-2.1.4-ios-unsigned.ipa` | iOS / iPadOS 17.4+，使用 AetherEngine 7.83.1。下载后重签安装。 |
| **iOS / iPadOS 兼容包** | `2.1.4` | `MoviePilot-2.1.4-ios-legacy-unsigned.ipa` | iOS / iPadOS 16–17.3，使用 AetherEngine 6.89.1。小组件需 iOS 17，重签时保持 App Groups 一致。 |
| **Android（推荐）** | `2.1.4` | `MoviePilot-2.1.4-android-arm64-v8a.apk` | 适用于绝大多数现代 64 位 ARM 手机与平板（**Android 10 / API 29+**），体积更小，可直接安装。 |
| **Android（通用）** | `2.1.4` | `MoviePilot-2.1.4-android-universal.apk` | 同时包含 `arm64-v8a`、`armeabi-v7a` 与 `x86_64` 架构，兼容 32 位旧设备、电视盒子与桌面模拟器。 |
| **HarmonyOS NEXT** | `2.1.4` | `MoviePilot-2.1.4-harmony-unsigned.hap` | 适用于 **HarmonyOS NEXT（API 12+）**，供开发者使用 DevEco Studio / 签名工具配置证书后安装至真机或模拟器。 |

Release 同时提供统一校验文件 `SHA256SUMS`。本次发布的内部构建号为 `50`（Android 版本代码 `2010450`，HarmonyOS 版本代码 `2010450`）。

原生通行密钥还要求最终签名与官方域名关联一致：iOS 公开 IPA 仍需正式重签，个人重签不自动继承官方 Associated Domains；Android 需支持通行密钥的凭据提供方；HarmonyOS 原生认证需 6.0 / API 20+。HarmonyOS 应用市场版审核状态独立于 GitHub 构建和发布。
