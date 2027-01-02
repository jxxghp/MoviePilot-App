# MoviePilot-App（iOS · tvOS · Android · Android TV · HarmonyOS NEXT 手机与智慧屏全原生客户端）

MoviePilot 官方单仓全原生移动与大屏客户端，基于单一事实源（`shared/`）与 Rust 共享业务内核（`shared/core-rust/`），同时驱动 **iOS / iPadOS（SwiftUI + Liquid Glass）**、**Apple TV / tvOS（SwiftUI + AetherEngine）**、**Android（Jetpack Compose + Material 3 Expressive）**、**Android TV（独立 Leanback Compose + MPV）**、**HarmonyOS NEXT 手机/平板（ArkTS / ArkUI + 动态光感材质）** 与 **HarmonyOS NEXT 智慧屏（独立 `tv_entry` ArkTS + 共享 IJK 播放器）**，直接对接 MoviePilot V3 后端 REST/SSE API，拒绝跨端套壳与主流程 WebView。

👉 **[查看各端实测界面图册](screenshots/README.md)**

📦 下载地址：https://github.com/jxxghp/MoviePilot-App/releases/latest

📱 iOS / iPadOS / tvOS TestFlight：https://testflight.apple.com/join/zVmxyMuw

📱 Harmony OS AppRest: https://appgallery.huawei.com/link/invite-test-wap?taskId=461b2bdfda7037f76cb486aafe8d6bca&invitationCode=61xAmToGObM

## 插件开发文档

- **[App 插件开发者接入指南](docs/plugin-development-guide.md)**：JSON 表单与 Vue 联邦插件接入、宿主 SDK、鉴权请求、原生交互、返回键、最小化胶囊、录音、设备能力、原生播放及三端差异。
- **[插件音频与系统播控接入指南](docs/plugin-audio-and-status-bar-guide.md)**：音频源选择、后台播放、锁屏与通知播控、歌词、收藏和自定义动作。
- [内部设计与实现记录](docs/design/README.md)：运行时架构、播放器方案与 API 对接回归，供维护者追溯实现。

各端的系统要求、播放、推送及小组件可用范围见 [三端能力与设备要求](docs/platform-capabilities.md)。Android 外部播放器的设置与限制另见 [外部播放器说明](docs/android-external-playback.md)。

三端原生通行密钥的实例配置、旧凭据迁移、正式签名与域名部署要求见 [原生通行密钥说明](docs/design/passkey-authentication.md)。

连接启用 Cloudflare Access Managed OAuth 的实例时，先在登录页完成 Cloudflare 授权，再登录 MoviePilot。网关令牌通过同源 `cf-access-token` 请求头发送，保留 MoviePilot 业务认证和服务端 Cookie；不透明 OAuth 令牌不能作为 `CF_Authorization` JWT Cookie 使用。

订阅卡片显示电影上映日期或当前首个缺集的播出日期：即将上线带倒计时、今天突出显示、已过日期弱化、无日期显示待定。长按卡片可搜索、查看文件或媒体详情、编辑规则、暂停/恢复及取消订阅；下拉刷新会重新查询排期。

媒体服务器详情返回 `parts` 时，三端可在详情页选段起播，并按顺序自动连播；切换版本会读取该版本自己的分卷。播放器按同一作品累计显示进度和总时长，支持跨段拖动，续播与服务端进度仍按各段保存。旧后端未返回分卷或分卷查询不可用时，沿用单文件播放；分卷时长未知时显示当前段时间。以上能力适用于 App 内置播放器，外部播放器按其自身能力处理。

## 仓库目录结构

```text
MoviePilot-App/
├── VERSION                            # iOS / Rust 版本，Android 和鸿蒙的平台版本缺省值
├── VERSION_{ANDROID,HARMONY}          # 可选的平台独立版本文件
├── shared/
│   ├── design-tokens/                 # 深浅主题色板、强调色、表面材质、响应式断点与语义图标 Token
│   ├── l10n/                          # 主界面与桌面小组件三语本地化词表（简体 / 繁体 / English）
│   ├── assets/                        # 品牌图标、36 枚服务/数据源/渠道 Logo、73 份社区 3D 勋章资产
│   ├── fixtures/                      # 三端共享插件 UI、表单、DeepLink 与 Markdown 黄金测试夹具
│   ├── contracts/                     # MoviePilot V3 API 端点、moviepilot:// 路由与动态插件 Schema
│   └── core-rust/                     # Rust 共享业务内核（UniFFI -> iOS/Android，ohos-rs NAPI -> HarmonyOS）
├── apple/                             # Apple 生态全原生 SwiftUI 客户端：iOS / iPadOS（MoviePilot）、WidgetKit 与 Apple TV（MoviePilotTV / Top Shelf）
├── android/                           # Android 10+（API 29~35）手机/平板客户端（:app + Glance 微件）与独立 Android TV 客户端（:tv）
├── harmony/                           # HarmonyOS NEXT（API 12~26）手机/平板客户端（entry + 服务卡片）与独立鸿蒙智慧屏客户端（tv_entry）
├── docs/                              # 面向插件开发者的接入文档
│   └── design/                        # 内部设计方案与实现、回归记录
├── tools/                             # SSOT 同步器、Rust 跨端交叉编译、IPA/APK/HAP 打包校验工具链
└── screenshots/                       # iOS / iPadOS / tvOS / Android / Android TV / HarmonyOS 手机、折叠屏、平板与智慧屏实测截图图册
```

## 核心特性与三端原生设计

- **地道原生视觉与交互**：
  - **iOS / iPadOS**：默认「深色 · 极简石墨」原生色板、iOS 26+ Liquid Glass 4+1 悬浮导航（发现、片库、订阅、我的 + 独立搜索）、iPad `sidebarAdaptable` 工作台与多列 Bento 栅格、SceneKit 3D 挤压社区勋章与背面三遍凹雕、AetherEngine 内置播放及画中画、WidgetKit 多尺寸小组件与 APNs 推送。
  - **Apple TV / tvOS**：面向客厅遥控器交互的独立 Target（`apple/MoviePilotTV`），复用 `MoviePilotCore / API / Session`、`GeneratedTokens`、直连路由探测与弹幕引擎；采用统一五栏主导航（片库、发现、订阅、日历、音乐，无媒体库自动回退发现）与独立片库中枢；支持 iOS / Android / 鸿蒙三端 App「设置 → 连接电视端」扫一扫免密授权与局域网发现、多成员切换、剧集→单季→单集三层详情与「你可能喜欢」、精简订阅（含热门订阅发现墙、暂停/恢复与取消确认）与追剧日历、合集收藏、分屏搜索、全屏音乐 LRC 歌词与后台迷你胶囊续播、AetherEngine 4K 播放（含多段 `parts` 连播、章节打点、Info Shelf 与片尾连播），以及 `MoviePilotTVTopShelf` 桌面推荐扩展。
  - **Android**：Material 3 Expressive 视觉与 4+1 分体式悬浮/侧栏自适应导航（发现、片库、订阅、我的 + 独立搜索）、染色顶栏与统一大胶囊分页栏（`ExpressivePillTabRow`）、Material You 动态壁纸取色与 AMOLED 纯黑模式、OpenGL ES 3D 勋章实时网格挤压与背面雕刻、`ExoPlayer + MPV` 双内核音视频播放、`MediaSessionService` 锁屏播控与自动画中画、Jetpack Glance 单色矢量桌面微件；手机端已精简移除所有电视专用适配逻辑，由独立 Android TV 客户端承接大屏体验。
  - **Android TV**：独立 Leanback 应用模块（`android/tv`，包名 `com.moviepilot.app.tv`），与 Apple TV 统一五栏主导航（片库、发现、订阅、日历、音乐）、独立片库中枢与客厅暗夜液态玻璃美学；支持三端手机 App 扫一扫免密配对与网页账密兜底、NSD 局域网自动发现、双层 D-Pad 遥控焦点记忆、剧集→单季→单集三层详情与智能续播、热门订阅发现与 30 天追剧日历、1:1 专辑封面音乐浏览与后台迷你胶囊续播、分栏实时拼音首字母搜索，以及 `ExoPlayer + MPV` 双内核 4K 硬件解码与全屏 LRC 歌词播放。
  - **HarmonyOS NEXT**：完整支持手机、折叠屏（含双折 / 三折）与平板（`deviceTypes: ["phone", "tablet"]`、`fullscreen/split/floating` 多窗）；搭载 HarmonyOS 动态光感材质（API 26 `ImmersiveMaterial` / 点光源自动分级回退）、4+1 分体式底栏（发现、片库、订阅、我的 + 独立搜索）与宽屏常驻导航轨零状态丢失动态切换、折叠屏半折叠物理折痕避让「悬停观影 / 悬停音乐」分屏播控、5 套鸿蒙色板与 AMOLED 纯黑模式、无遮挡渐进模糊沉浸顶栏、原生 `bindSheet` 自适应居中/底栏弹窗、3D 透视勋章与背面凹雕、`IJK` 音视频播放、`PiPWindow` 画中画、`AVSession` 后台播控、`FormExtensionAbility` 桌面卡片。
  - **HarmonyOS NEXT 智慧屏（TV）**：独立 `tv_entry` 模块（`product=tv`，`deviceTypes: ["tv"]`），与 Apple TV / Android TV 统一五栏主导航（片库、发现、订阅、日历、音乐）、独立片库中枢与客厅沉浸视觉语言；内置原生 `QRCode` 局域网免密扫码配对与 mDNS 自动发现、方向键双层焦点隔离控制、三层剧集分季详情与智能续播、热门订阅发现与居中操作弹窗、追剧日历、左右分栏实时搜索、音乐专辑墙与后台迷你胶囊续播，以及复用共享 `@moviepilot/media_player` `IJK` + `XComponent` 的 4K 硬件解码、弹幕与全屏 LRC 同步歌词播放器。
- **Rust 共享核心（`shared/core-rust/`）**：
  - `mp-core-model`：实例地址规范化与同源边界校验、`moviepilot://` 全路由深度链接解析、音视频后缀判定、Agent Markdown AST 解析、订阅进度与 3D 勋章金属色板。
  - `mp-core-api`：复用各平台原生网络栈（`URLSession` / `OkHttp` / HarmonyOS 网络栈，兼容 NAS 自签名 HTTPS 与系统代理）、V3 端点安全编码、SSE 流式帧解析与 9 维站点资源筛选/同规格分组引擎。
  - `mp-core-session`：对接各端安全存储（Keychain / Android Keystore / HUKS）、JWT 载荷解析、RBAC 权限矩阵与 401/403 令牌失效精准识别。
  - `mp-core-plugin`：动态 Vuetify JSON 表单规划器、实时 `v-if`/`v-show` 条件表达式求值、无损补丁合并、5 字段 Cron 解析与 Combobox 词表处理。
- **全量业务闭环**：发现首页与模块自定义编排、多源探索片库、全局多域搜索、影视/剧集/人物详情、音乐探索与悬浮迷你播放条、我的订阅/追剧日历/订阅广场、PT 站点多维筛选与下载器管理、多存储文件管理与手动识别整理、原生工作流管理与节点画布、站点流量管理、AI 智能助手 SSE 流式对话（含历史会话、工具调用折叠卡、附件与语音）、动态插件中心（原生 JSON 表单/数据页 + 受控隔离 Vue 容器）、系统诊断与词表中心、渠道授权与用户管理。

## 本地构建与验证指南

### 本地签名打包

在仓库根目录运行。脚本从 `origin/v2` 拉取最新代码，在外置盘的临时工作树打包，保留当前工作区。

```zsh
# 打包 iOS、tvOS 和 HarmonyOS，鸿蒙默认包含手机、平板和智慧屏
tools/build-signed-installers.sh

# 仅打包 HarmonyOS 手机、平板和智慧屏合包
tools/build-signed-installers.sh --platform harmony

# 仅打包 HarmonyOS 手机和平板
tools/build-signed-installers.sh --platform harmony --harmony-devices mobile

# 仅打包 tvOS，并指定版本和构建号
tools/build-signed-installers.sh --platform tvos --version 2.2.2 --build-number 63
```

- **运行环境**需要 macOS、Python 3.11 或更新版本和 `/Volumes/DISK/TmpBuild`。Apple 打包使用 Xcode。HarmonyOS 打包使用正式版 DevEco 命令行工具与 Rust，可通过 `HARMONY_CLI_HOME` 指定 DevEco 工具目录。
- **Apple 签名**从系统钥匙串读取 Apple Distribution 证书及私钥，从 Xcode 读取主应用和扩展的描述文件。在 `~/Documents/MoviePilot-Signing/Apple/team-id` 保存 Team ID，或用 `--apple-team` 指定。
- **HarmonyOS 签名**默认从 `~/Documents/MoviePilot-Signing/HarmonyOS/` 读取 `moviepilot-client-release.{cer,p12,p7b}` 和 `.storepass`。可用 `--harmony-signing-dir` 和 `--harmony-key-alias` 指定签名目录和密钥别名。签名材料留在仓库外，私钥和口令文件仅当前用户可读写。
- **打包结果**保存在 `/Volumes/DISK/TmpBuild/MoviePilot-Packages/`，包含 iOS 和 tvOS 的 IPA、Xcode 归档、HarmonyOS 的 APP，以及源码提交和校验记录。运行 `tools/build-signed-installers.sh --help` 可查看全部参数。

### 1. SSOT 同步与 Rust 共享内核

```zsh
# 使用项目虚拟环境；共享机器合同校验另需以下依赖
python3 -m pip install -r tools/requirements.txt

# 同步版本号、Design Tokens、多语言、共享资产与测试夹具并校验零漂移
python3 tools/sync-all.py && python3 tools/sync-all.py --check
python3 tools/check-contracts.py
python3 -m unittest discover -s tools/tests

# Rust 代码格式化、Clippy 静态检查与黄金夹具单元测试
cd shared/core-rust
cargo fmt --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
```

### 2. Apple（iOS / iPadOS · SwiftUI + Xcode）

iOS 标准包使用 AetherEngine 7.83.1，支持 iOS / iPadOS 17.4 及以上。iOS / iPadOS 16 到 17.3 请安装使用 AetherEngine 6.89.1 的兼容包。两包使用相同的 App 标识，更新时保持相同的签名与 App Group。

构建客户端需要 Rust 1.90 或以上。标准包使用 Xcode 27。兼容包可使用 Xcode 26，需用 XcodeGen 2.46 或以上生成工程并复制独立的 SwiftPM 锁文件。

```zsh
# 运行 Swift 核心单元测试
zsh tools/ios/test-core.sh

# 构建并校验标准包和兼容包
bash tools/ios/build-ipa.sh "$(cat VERSION)" artifacts
MOVIEPILOT_IOS_VARIANT=legacy bash tools/ios/build-ipa.sh "$(cat VERSION)" artifacts
```

### 2.1 Apple TV（tvOS · SwiftUI + AetherEngine）

`MoviePilotTV` 要求 **tvOS 17.4** 及以上（Xcode 27），与 iOS / iPadOS 共用 `apple/project.yml`（XcodeGen）和 SwiftPM 核心包，仅覆盖观影浏览、订阅与日历、全屏音乐歌词及播放，不包含下载、PT、工作流、插件和后台管理。

```zsh
# 重新生成 Xcode 工程并运行 tvOS 单元测试（模拟器需保留临时签名以启用 Keychain / App Group）
cd apple && xcodegen generate
xcodebuild -project MoviePilot.xcodeproj -scheme MoviePilotTV \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation) (at 1080p)' \
  -clonedSourcePackagesDirPath /Volumes/DISK/Xcode/SourcePackages \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO test

# 构建并校验 Apple TV（tvOS）真机未签名 IPA
bash tools/ios/build-tvos-ipa.sh "$(cat VERSION)" artifacts
```

### 3. Android 与 Android TV（Jetpack Compose + Rust UniFFI）

手机端（`:app`，`com.moviepilot.app`）与独立 Android TV 端（`:tv`，`com.moviepilot.app.tv`）共用 Rust 业务内核、设计 Token 与 MPV 播放器，互不耦合。手机端「设置 → 通知与个性化」中可开启默认关闭的「锁屏后台保活」。登录且通知同步开启时，服务以常驻通知尽力维持后台 30 秒轮询；关闭保活或退出登录后停止。Android 15+ 的 dataSync 后台运行受每 24 小时累计 6 小时配额限制，且不能绕过 Doze、强停或厂商后台限制；未开启或服务停止时由 WorkManager 低频兜底。

```zsh
# 一键交叉编译 Rust 内核、运行全模块单测并同时构建校验手机端与 Android TV 端 Release APK
bash tools/android/build-android.sh artifacts

# 如需同时产出 arm64-v8a 单架构包与多架构通用包（arm64-v8a + armeabi-v7a + x86_64）
BUILD_UNIVERSAL=1 bash tools/android/build-android.sh artifacts
```

### 4. HarmonyOS NEXT 手机与智慧屏（ArkTS / ArkUI + ohos-rs NAPI）

需安装 **DevEco Studio** 或 **HarmonyOS Command Line Tools**（含 `hvigorw` / `ohpm` / OpenHarmony Native NDK），以及 Meson 和 Ninja。打包时按固定版本与校验值构建光盘解码依赖，并同时产出手机端（`entry`，`product=default`）与独立鸿蒙智慧屏端（`tv_entry`，`product=tv`、`deviceTypes: ["tv"]`）两份 HAP。

```zsh
# 一键编译 Rust NAPI .so、同时打包并校验手机端与智慧屏端 Release HAP
bash tools/harmony/build-harmony.sh artifacts

# 安装已签名包至鸿蒙手机/智慧屏设备或模拟器运行
hdc install artifacts/entry-default-signed.hap
hdc shell aa start -a EntryAbility -b com.moviepilot.app
```

## GitHub Actions CI 与全端联合发布

- **持续集成（[`.github/workflows/ci.yml`](.github/workflows/ci.yml)）**：推送分支或更新 PR 时自动并行校验 SSOT 零漂移、Rust Clippy 与单测、iOS 核心测试与模拟器编译、Android 手机/TV 单测与 APK、以及 HarmonyOS NEXT 手机/智慧屏 HAP。推送 `codex/` 临时分支由 PR 的合并结果检查覆盖。合入时可复用已通过的 PR 检查，前提是核对它覆盖实际合入的文件树。
- **iOS 界面回归开关**：默认关闭。需要完整交互测试时，在 Actions → Multiplatform CI → Run workflow 中勾选 `run_ios_ui_tests`；关闭时仍执行 iOS 核心测试以及 App、小组件编译检查。复用该工作流时也可传入同名布尔参数。
- **全端打包发布（[`.github/workflows/release.yml`](.github/workflows/release.yml)）**：仅在推送 `vMAJOR.MINOR.PATCH` 标签或手动触发 `workflow_dispatch` 时运行，自动并行产出并合并校验以下九份全端安装包与统一 `SHA256SUMS`：
  - `MoviePilot-{version}-ios-unsigned.ipa`（iOS / iPadOS 标准包）
  - `MoviePilot-{version}-ios-legacy-unsigned.ipa`（iOS / iPadOS 兼容包）
  - `MoviePilot-{version}-tvos-unsigned.ipa`（Apple TV / tvOS 独立包）
  - `MoviePilot-{version}-android-arm64-v8a.apk`（Android 手机/平板 64 位包）
  - `MoviePilot-{version}-android-universal.apk`（Android 手机/平板通用包）
  - `MoviePilot-{version}-android-tv-arm64-v8a.apk`（Android TV 独立 64 位包）
  - `MoviePilot-{version}-android-tv-universal.apk`（Android TV 独立通用包）
  - `MoviePilot-{version}-harmony-unsigned.hap`（HarmonyOS NEXT 手机/平板包）
  - `MoviePilot-{version}-harmony-tv-unsigned.hap`（HarmonyOS NEXT 智慧屏独立包）

开发规范详见 [AGENTS.md](AGENTS.md)。

## 许可证

MoviePilot-App 采用 [GNU General Public License v3.0（GPL-3.0-only）](LICENSE)。

特别说明：iOS UI 设计风格参考了 [Rex iOS App](https://rexnow.tv)。
