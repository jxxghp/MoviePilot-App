# 三端能力与设备要求

本文对应 MoviePilot-App `v2` 的原生实现。实际可用性取决于安装包、操作系统、权限、服务端版本和设备。每个交付批次的模拟器、真机及服务验证可查 [三端整改路线图](design/three-platform-remediation-roadmap.md)。

## 安装与架构

| 平台 | 应用最低版本 | 原生界面 | 版本来源 |
| --- | --- | --- | --- |
| iOS / iPadOS | 标准包为 iOS 17.4，兼容包为 iOS 16。WidgetKit 扩展为 iOS 17，Liquid Glass 导航要求 iOS 26 | SwiftUI、UIKit | `VERSION` |
| Apple TV / tvOS | tvOS 17.4（`MoviePilotTV` 与 `MoviePilotTVTopShelf`） | SwiftUI、UIKit（遥控器焦点优先） | `VERSION` |
| Android（手机/平板） | Android 10（API 29），当前目标 API 35（`com.moviepilot.app`） | Jetpack Compose | `VERSION_ANDROID` 存在时使用该文件，否则使用 `VERSION` |
| Android TV | Android TV 10（API 29），当前目标 API 35（独立模块 `:tv`，`com.moviepilot.app.tv`） | Jetpack Compose（Leanback / D-Pad 焦点优先） | `VERSION_ANDROID` 存在时使用该文件，否则使用 `VERSION` |
| HarmonyOS NEXT（手机/折叠屏/平板） | HarmonyOS 5.0.0（API 12），当前目标 API 26。支持手机、折叠屏（折合/展开/三折叠/悬停观影）与平板（`deviceTypes: ["phone", "tablet"]`） | ArkTS、ArkUI | `VERSION_HARMONY` 存在时使用该文件，否则使用 `VERSION` |
| HarmonyOS NEXT 智慧屏（TV） | HarmonyOS 5.0.0（API 12），当前目标 API 26（独立模块 `tv_entry`，`deviceTypes: ["tv"]`） | ArkTS、ArkUI（智慧屏遥控焦点优先） | `VERSION_HARMONY` 存在时使用该文件，否则使用 `VERSION` |

三端原生页面使用 MoviePilot V3 的 REST 和 SSE。Vue 插件在受控的插件容器中运行，支持的 JSON 表单和数据页使用原生控件。版本文件与共用的 `BUILD_NUMBER` 通过共享资源同步工具写入工程。插件方法及单个参数的可用性可通过设备能力报告读取。 [插件开发者接入指南](plugin-development-guide.md#capabilities)

## 文件与播放

| 能力 | iOS / iPadOS | Android（手机/平板） | HarmonyOS NEXT（手机/平板） | 三大电视端（Apple TV / Android TV / 鸿蒙智慧屏） |
| --- | --- | --- | --- | --- |
| 内置播放 | 标准包 AetherEngine 7.83.1，兼容包 AetherEngine 6.89.1 | ExoPlayer + MPV 双内核，系统播控使用 Media3 会话 | IJK，系统播控使用 AVSession | **Apple TV**：AetherEngine 7.83.1；**Android TV**：ExoPlayer + MPV 双内核 4K 硬件解码 + 弹幕；**鸿蒙智慧屏**：共享 `@moviepilot/media_player` IJK + XComponent 4K 硬解 + 弹幕。三端均内置全屏音乐 LRC 同步歌词、多段 `parts` 连播与后台迷你播控胶囊 |
| 业务范围 | 完整功能（含管理、下载、插件与 AI） | 完整功能（已精简移除电视端专用逻辑） | 完整功能 | 客厅观影聚焦：五栏主导航（片库、发现、订阅、日历、音乐）与独立片库中枢、三层剧集详情与「你可能喜欢」、播放、精简订阅（含热门订阅发现墙、暂停/恢复与取消确认）、30 天追剧日历、分栏实时搜索与全屏音乐（不含复杂编辑与后台管理） |
| 设备端 SMB | 可保存共享、浏览和播放 | 可保存共享、浏览和播放 | 可保存共享、浏览和播放 | 暂未接入，聚焦媒体服务器直连/中转播放 |
| 无保护蓝光 | 两个包均可打开本地 ISO 并选择正片和章节。标准包还可打开授权的 BDMV 目录 | arm64 可打开 ISO 正片和可识别的蓝光菜单。armeabi-v7a 和 x86_64 的目录盘可回退到单片段，ISO 和蓝光菜单受打包的原生库限制 | 可读取 ISO 的播放列表和章节，目录播放依赖系统文件夹授权 | 依赖媒体服务器直连/中转播放 |
| 字幕字体 | 支持导入并排序 TTF、OTF、TTC、OTC，用于引擎输出的文本字幕 | 支持导入、排序和移除字体，播放结果取决于内核 | 支持 TTF、OTF，API 23 起支持读取 TTC 首张字体，位图字幕由内核渲染 | 使用系统与播放器内置字幕样式 |

当 STRM 指向无保护的蓝光 ISO 时，播放线路需要支持 HTTP Range 分段读取。客户端按蓝光播放列表播放正片，章节以盘内信息为准。

设备端 SMB 由手机直接访问。后端存储则使用 MoviePilot 配置的账号和路径。盘片格式、外挂和内嵌字幕的覆盖记录可查 [整改路线图的播放验收](design/three-platform-remediation-roadmap.md#r18-光盘列表章节和架构能力)。

## 系统集成与分发

| 能力 | iOS / iPadOS | Android（手机/平板） | HarmonyOS NEXT（手机/平板） | 三大电视端（Apple TV / Android TV / 鸿蒙智慧屏） |
| --- | --- | --- | --- | --- |
| 登录与配对 | 实例地址 + 密码 / 通行密钥 / OAuth，支持「设置 → 连接电视端」扫一扫免密授权三大电视端 | 实例地址 + 密码 / 通行密钥 / OAuth，支持「设置 → 连接电视端」扫一扫免密授权三大电视端 | 实例地址 + 密码 / 通行密钥 / OAuth，支持「设置 → 连接电视端」扫一扫免密授权三大电视端 | 统一局域网一次性令牌协议：三端手机 App 扫一扫免密授权（附系统相机网页令牌与账号密码登录兜底）、局域网发现（Apple TV Bonjour / Android TV NSD / 鸿蒙智慧屏 mDNS）、手动输入与家庭多成员切换 |
| MoviePilot 业务通知 | 签名应用经 APNs 接收，依赖服务端启用 AppPush | 按允许的前后台策略同步消息 | 签名应用经 Push Kit 接收，依赖 AppPush 注册和服务端投递 | 不适用（保持大屏观影无打扰） |
| 桌面推荐 / 小组件 | WidgetKit 调度，主体刷新依赖 App 账号授权及一致的 App Group | Glance / WorkManager，受系统调度约束 | 系统卡片回调与主 App 更新。主体卡片可为当前账号开启独立后台授权 | Apple TV 提供 `MoviePilotTVTopShelf` 扩展；Android TV 提供 Leanback 桌面横幅入口；鸿蒙智慧屏为纯 TV 桌面应用 |
| 客户端更新 | 在设置中检查 GitHub 发布，IPA 安装取决于签名方式 | 查找符合架构的 APK，在安装前核对包名、签名和校验和 | AppGallery 版打开商店商品页，GitHub 版查找对应 HAP | 均随 GitHub Release 同步发布：`tvos-unsigned.ipa`、`android-tv-arm64-v8a.apk` / `android-tv-universal.apk`、`harmony-tv-unsigned.hap` |

扫码、分享、选择器、录音、频谱和系统播控还取决于系统权限及实际设备。开发时按能力报告选择动作。 [插件能力差异表](plugin-development-guide.md#compatibility) · [鸿蒙分发说明](HUAWEI_APPGALLERY.md)
