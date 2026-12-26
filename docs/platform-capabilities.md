# 三端能力与设备要求

本文对应 MoviePilot-App `v2` 的原生实现。实际可用性取决于安装包、操作系统、权限、服务端版本和设备。每个交付批次的模拟器、真机及服务验证可查 [三端整改路线图](design/three-platform-remediation-roadmap.md)。

## 安装与架构

| 平台 | 应用最低版本 | 原生界面 | 版本来源 |
| --- | --- | --- | --- |
| iOS / iPadOS | 标准包为 iOS 17.4，兼容包为 iOS 16。WidgetKit 扩展为 iOS 17，Liquid Glass 导航要求 iOS 26 | SwiftUI、UIKit | `VERSION` |
| Apple TV / tvOS | tvOS 17.4（`MoviePilotTV` 与 `MoviePilotTVTopShelf`） | SwiftUI、UIKit（遥控器焦点优先） | `VERSION` |
| Android | Android 10（API 29），当前目标 API 35 | Jetpack Compose | `VERSION_ANDROID` 存在时使用该文件，否则使用 `VERSION` |
| HarmonyOS NEXT | HarmonyOS 5.0.0（API 12），当前目标 API 26。商店包声明支持手机 | ArkTS、ArkUI | `VERSION_HARMONY` 存在时使用该文件，否则使用 `VERSION` |

三端原生页面使用 MoviePilot V3 的 REST 和 SSE。Vue 插件在受控的插件容器中运行，支持的 JSON 表单和数据页使用原生控件。版本文件与共用的 `BUILD_NUMBER` 通过共享资源同步工具写入工程。插件方法及单个参数的可用性可通过设备能力报告读取。 [插件开发者接入指南](plugin-development-guide.md#capabilities)

## 文件与播放

| 能力 | iOS / iPadOS | Apple TV / tvOS | Android | HarmonyOS NEXT |
| --- | --- | --- | --- | --- |
| 内置播放 | 标准包使用 AetherEngine 7.83.1，兼容包使用 AetherEngine 6.89.1 | AetherEngine 7.83.1（含直连路由探测、章节打点、弹幕叠加、全屏音乐与 LRC 同步歌词） | MPV，系统播控使用 Media3 会话 | IJK，系统播控使用 AVSession |
| 业务范围 | 完整功能（含管理、下载、插件与 AI） | 客厅观影聚焦：媒体浏览、播放、精简订阅（添加/取消）、追剧日历、合集收藏与全屏音乐（不含复杂编辑与后台管理） | 完整功能 | 完整功能 |
| 设备端 SMB | 可保存共享、浏览和播放 | 暂未接入 | 可保存共享、浏览和播放 | 可保存共享、浏览和播放 |
| 无保护蓝光 | 两个包均可打开本地 ISO 并选择正片和章节。标准包还可打开授权的 BDMV 目录 | 依赖媒体服务器直连/中转播放 | arm64 可打开 ISO 正片和可识别的蓝光菜单。armeabi-v7a 和 x86_64 的目录盘可回退到单片段，ISO 和蓝光菜单受打包的原生库限制 | 可读取 ISO 的播放列表和章节，目录播放依赖系统文件夹授权 |
| 字幕字体 | 支持导入并排序 TTF、OTF、TTC、OTC，用于引擎输出的文本字幕 | 使用系统与内置字幕样式 | 支持导入、排序和移除字体，播放结果取决于内核 | 支持 TTF、OTF，API 23 起支持读取 TTC 首张字体，位图字幕由内核渲染 |

当 STRM 指向无保护的蓝光 ISO 时，播放线路需要支持 HTTP Range 分段读取。客户端按蓝光播放列表播放正片，章节以盘内信息为准。

设备端 SMB 由手机直接访问。后端存储则使用 MoviePilot 配置的账号和路径。盘片格式、外挂和内嵌字幕的覆盖记录可查 [整改路线图的播放验收](design/three-platform-remediation-roadmap.md#r18-光盘列表章节和架构能力)。

## 系统集成与分发

| 能力 | iOS / iPadOS | Apple TV / tvOS | Android | HarmonyOS NEXT |
| --- | --- | --- | --- | --- |
| 登录与配对 | 实例地址 + 密码 / 通行密钥 / OAuth，支持扫一扫免密授权 Apple TV | 手机扫码配对（支持三端 App 免密授权与网页兜底）、Bonjour / 局域网自动发现、手动输入与家庭多成员切换 | 实例地址 + 密码 / 通行密钥 / OAuth，支持扫一扫免密授权 Apple TV | 实例地址 + 密码 / 通行密钥 / OAuth，支持扫一扫免密授权 Apple TV |
| MoviePilot 业务通知 | 签名应用经 APNs 接收，依赖服务端启用 AppPush | 不适用 | 按允许的前后台策略同步消息 | 签名应用经 Push Kit 接收，依赖 AppPush 注册和服务端投递 |
| 桌面推荐 / 小组件 | WidgetKit 调度，主体刷新依赖 App 账号授权及一致的 App Group | `MoviePilotTVTopShelf` 扩展（App Group 共享继续观看与最近入库） | Glance / WorkManager，受系统调度约束 | 系统卡片回调与主 App 更新。主体卡片可为当前账号开启独立后台授权 |
| 客户端更新 | 在设置中检查 GitHub 发布，IPA 安装取决于签名方式 | 随 GitHub Release 同步提供未签名 tvOS IPA（含 Top Shelf 扩展），重签后安装 | 查找符合架构的 APK，在安装前核对包名、签名和校验和 | AppGallery 版打开商店商品页，GitHub 版查找对应 HAP |

扫码、分享、选择器、录音、频谱和系统播控还取决于系统权限及实际设备。开发时按能力报告选择动作。 [插件能力差异表](plugin-development-guide.md#compatibility) · [鸿蒙分发说明](HUAWEI_APPGALLERY.md)
