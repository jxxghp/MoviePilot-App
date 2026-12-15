# Web 与三端 App 功能、表单和布局对照

本表对应[整改路线图](three-platform-remediation-roadmap.md)的最高优先级工作。2026-12-14 对照 App `68ecf515`、Web `98f40193`、后端 `27bf9133e` 的源码。每次交付更新对应行的证据。表格中的缺口指本次核对的入口，待核项仍需追到实际界面和回写行为。

## 验收规则

- 以 Web 和三个原生端已实现能力的并集为目标，后端定义可写范围、权限、字段语义和副作用。逐项补齐缺失端，保留原有增强功能。系统能力受限时记录平台版本、检测、操作结果和可用替代路径。
- 每个功能分别核实普通菜单、快捷动作、深链、角色与开关。检查启用和禁用两种状态，不能从一张关闭功能的截图推断缺失。确认列表可找到目标、详情可执行、返回不丢进度、刷新后能读回。
- 每种表单覆盖新建、编辑、清空和取消。列出字段类型、单位、可选值、联动、默认和未知旧值。未读成功禁止用默认值覆盖，部分成功只重试失败项，跨用户或实例撤销过期结果。验证业务失败、离线和重复点击。默认值还要检查新建时继承和单条覆盖。
- 每个功能随同一批做端内布局核对。记录实际截图、设备、系统、角色、开关与步骤。分别记录源码、单测、CI、界面、真实服务。自动检查只能证明被执行的范围。

## 首批对照表

| 批次和功能 | 参考实现 | 三端差异及补齐方向 | 关键验收 |
| --- | --- | --- | --- |
| F01 音乐默认规则和单条编辑 | [Web 订阅页](https://github.com/jxxghp/MoviePilot-Frontend/blob/98f40193/src/pages/subscribe/index.vue#L255)和[选项](https://github.com/jxxghp/MoviePilot-Frontend/blob/98f40193/src/api/constants.ts#L149) | [#210](https://github.com/jxxghp/MoviePilot-App/pull/210) 补齐三端格式和采样率，按媒体类型显示选项。订阅页管理员入口随 #212 合入。后端 [#7879](https://github.com/jxxghp/MoviePilot/pull/7879) 区分省略周期和显式跟随系统 | 详见下表。核对订阅页管理员快捷入口、设置入口和不同订阅来源 |
| F02 影视订阅与搜索 | Web 订阅、搜索设置及 iOS 规则编辑器 | [#212](https://github.com/jxxghp/MoviePilot-App/pull/212) 统一逐小时输入和边界，[#213](https://github.com/jxxghp/MoviePilot-App/pull/213) 补剧集组和类别，区分季零及未选季。继续核查总集、起始集、关键词及识别词 | 跟随系统、1、7、8760 小时及越界，先存单条再切默认，验证两者独立 |
| F03 全局搜索和订阅策略 | Web AccountSettingSubscribe、AccountSettingSearch，鸿蒙多名称开关 | [#214](https://github.com/jxxghp/MoviePilot-App/pull/214) 对齐订阅补全策略、周期、多名称、本地检查及字幕，按变更项保存。保留部分失败重试验收 | 智能、全量、单页和洗版强制全量。修改一项只提交一项。四种站点范围互不污染 |
| F04 账号与权限 | iOS NativeUsersPage、鸿蒙 SettingsPages、Web UserAddEditDialog | [#216](https://github.com/jxxghp/MoviePilot-App/pull/216) 为 Android 新增成员编辑。三端按[用户表单](../../shared/forms/user.json)提供昵称、八个渠道、四类和十三项功能权限，保留隐藏项及插件权限 | 只改邮箱再读回，保留未改的资料、权限、二次验证状态。确认管理员和当前用户保护 |
| F05 下载器配置 | Web DownloaderInfoDialog、iOS NativeSettingsHubPage | [#217](https://github.com/jxxghp/MoviePilot-App/pull/217) 三端补齐 qBittorrent 的 API Key、分类、顺序、强制启动、首尾分块、.!qB 后缀及 Transmission 的 .part 后缀。映射按公开存储实例和类型目录选择，保留未知引用 | 已核实 sequentail、类型切换、改名、默认交接和清空。待验证真实下载器全局后缀变化 |
| F06 下载任务操作 | Android DownloadTaskSettingsDialog 和 Web 同名组件 | iOS [#218](https://github.com/jxxghp/MoviePilot-App/pull/218) 已通过高级编辑与逐项失败重试模拟器验收。鸿蒙 [#219](https://github.com/jxxghp/MoviePilot-App/pull/219) 已接入按实例和任务编辑、来源预览与确认、启停及删除确认，已做主机回归，设备仍待验收 | 按下载器与 hash 定位。单独测试上下行限速、分享率、做种时长、保存位置预览、分类、标签、Tracker、逐项失败重试 |
| F07 媒体服务器 | Web MediaServerInfoDialog、鸿蒙与 iOS 分类型表单 | [#219](https://github.com/jxxghp/MoviePilot-App/pull/219) 三端按八类服务编辑，Vyo 保留 mediavault 类型。同步选择使用库 id，浏览优先 item_id。实例周期留空继承，0 关闭。绿联保留老版 scan_type，切换扫描策略时清除旧覆盖。iOS 已验证清空播放地址与保存失败重试 | 按类型切换、保留未知字段、清空与重新读取、实际同步范围和播放路由 |
| F08 站点与站点系统配置 | Web SiteAddEditDialog、AccountSettingSite | 三端从完整详情编辑站点，支持下载器、认证、优先级、超时和三项流控。管理员按[同一清单](../../shared/forms/site.json)配置 14 项选项，手动同步与重置分开确认结果。流量查询按 90 条读取，单独刷新需要操作成功 | 已测部分失败重试、零与空值、并发修改、重复 ID、权限与实例变化。iOS 模拟器回读、截图与重置确认使用隔离服务。待验真实站点、外部同步和其他设备 |
| F09 高级系统设置与来源 | Web AccountSettingSystem、后端环境目录和模块目录 | [共享表单](../../shared/forms/system.json)含 136 个可编辑键。Web 的 138 个键中有 135 个普通键、只读数据库类型、专用 GitHub 授权、动态内置模块。另保留媒体库同步间隔。媒体来源继续使用排序页。三端菜单和两种高级设置深链均指向管理员配置 | 旧更新模式、缺项、隐藏值、并发冲突、未知模块和部分成功重试已做本地回归。GitHub 授权排除在环境变量写入之外，三端专用授权流程仍待对齐。真实服务、Android 和鸿蒙设备待验 |
| F09 附加项「我的」插件 | 插件仪表板详情和管理入口 | iOS 排除声明 Vue 的空组件和带参数组件，保留可用原生组件。Android 保留原生与可用 Vue 卡片，挂载失败时移出当前列表和编辑页，刷新后重试。鸿蒙当前未加载插件仪表板 | iOS 模拟器核对列表、编辑页、独立插件页。Android 已测过滤与保留顺序，实际挂载待设备核对 |
| F10 刮削策略、分类和重命名 | Web AccountSettingSystem、AccountSettingDirectory、AccountSettingClassification | 三端使用[共享表单](../../shared/forms/scraping.json)的 28 项刮削设置，兼容布尔值及 always。已接入影视与音乐重命名模板、来源、清理、活动分类引用和两端存储整理能力交集。后端 [#7883](https://github.com/jxxghp/MoviePilot/pull/7883) 对齐覆盖值 | 跳过、仅补缺、覆盖和歌词质量升级已测。三端已接入分类树、规则与嵌套条件、模板与历史、双模式预览、校验和影响分析。发布和回滚重查目录引用并独立回读，冲突保留草稿，关闭音乐时保护混合规则。真实服务与设备待验 |
| F11 渠道和通知模板 | Web AccountSettingNotification、NotificationTemplateEditorDialog 和三端渠道页 | 三端接入四场景编辑、记录查询、预览、确认试发和带修订号保存。全局设置保留四种范围、两种无用户回退和多时段。按连接身份和修订号隔离三个标签的草稿 | 无记录时可保存，冲突后保留草稿。拒绝损坏快照及错位回执，部分成功只重试失败项。清空不适用规则须确认。真实投递及设备验收待核对 |
| F12 播放详情与偏好 | Android [#203](https://github.com/jxxghp/MoviePilot-App/pull/203)、[#222](https://github.com/jxxghp/MoviePilot-App/pull/222) | 三端已接播放信息、开播徽章与本机预览，iOS 和鸿蒙补齐 Emby 视频直连转码。Android 在切换播放流后清除旧统计，分区与音轨判断同步生效 | 见下文播放和速率回归。真实片源、跨设备、字幕字体和蓝光联测仍待验 |
| F13 AI 历史与内容 | R08、R09，三端与 Web 真实会话 | 三端重开后台任务后自动核对进度，短时失败继续，达到上限后可手动重读。附件完成校验后可播放、预览或保存。普通助手回复支持本机朗读，鸿蒙补会话删除确认 | 见下文。设备上的系统保存与朗读能力、长附件、内嵌链接和布局仍需核对 |

## F01 音乐规则逐项核对

Web 管理员在「音乐订阅 → 我的订阅」打开默认规则。原生端支持订阅页管理员入口和「设置 → 订阅与搜索 → 音乐默认订阅规则」。分别核查[编辑器](https://github.com/jxxghp/MoviePilot-Frontend/blob/98f40193/src/components/dialog/SubscribeEditDialog.vue)、[iOS](../../ios/MoviePilot/NativeV2/Pages/NativeSubscribeEditorSheet.swift)、[Android](../../android/feature/subscribe/src/main/java/com/moviepilot/feature/subscribe/SubscribeScreens.kt)和[鸿蒙](../../harmony/features/subscribe/src/main/ets/HarmonySubscribeEditorSheet.ets)。

| 字段 | 预期与验证动作 |
| --- | --- |
| audio_quality | 全部、Hi-Res、无损及以上、有损，组合条件保留原表达式 |
| audio_format | 全部、无损格式及 DSD、FLAC、ALAC、APE、WAV、AIFF、PCM、MP3、AAC、OGG、OPUS、WMA。旧自定义值可见且未改动时保留 |
| min_bitrate、min_bit_depth、min_sample_rate | 128/192/256/320 kbps，16/24/32 bit，44.1/48/88.2/96/176.4/192 kHz。传 bps、bit、Hz，清空按 null 复读 |
| sites、filter_groups | 站点候选按音乐 RSS 范围过滤，选择和清空规则组。全局 MusicRssSites、MusicIndexerSites 与单条 sites 各自独立。交集为空不能扩大搜索 |
| downloader、save_path、search_interval | 候选目录、手填路径、清空与资源搜索关闭时的保留。跟随系统传 null，独立周期为 1–8760 整数小时。单独证明创建逻辑是否继承周期 |
| best_version、show_edit_dialog | 允许音质洗版。弹出编辑框仅用于默认规则。音乐隐藏 IMDb、全集洗版和影视画质，电视剧保留相关选项 |
| include、exclude、keyword、media_category | 默认规则与单条均支持包含、排除。关键词和自定义类别仅在单条显示。自定义识别词仅限影视单条 |

默认规则读取 system/setting/public/DefaultMusicSubscribeConfig，管理员保存 system/setting/DefaultMusicSubscribeConfig。单条按 ID 读取和更新，不能污染默认值。写入后换另一端重开，再创建一条未指定值及一条显式覆盖的订阅，对照[创建逻辑](https://github.com/jxxghp/MoviePilot/blob/3d295ae25/app/chain/subscribe/create.py#L91)与最终记录。音乐关闭时隐藏并停止相关请求，重新开启后原值仍在。

## F10 分类策略验证

- iOS 通过 6 项策略测试。iOS 26.1 模拟器使用合成服务完成 3 条流程，核对了草稿和已发布预览、两次检查后只写入一次并从版本 4 读回版本 5，以及目录重开后的电视剧分类。检查、发布、预览和目录四张截图已核对。
- Android 设置模块编译通过。两项本地 HTTP 回归覆盖引用变化、版本冲突、回滚、账号切换和重复来源查询。关闭音乐后拒绝已复核的混合规则写入。
- 鸿蒙 10 项分类回归包含在 1,137 项主机测试中。嵌套条件逐层取消、并发提交、写后漂移和隐藏音乐配置保护已测。未签名 HAP 完成编译和内容校验。
- 仍需在真实实例核对插件字段、历史影响与冲突恢复，三端设备上验证长表单、条件编辑、返回与发布回读。Android 设备按安排暂缓。

## F11 通知回归

- 整理成功、添加下载、添加订阅、订阅完成各自保留标题、普通正文和富文本的继承、显式清空与覆盖状态。保存模板不上传预览参数。试发须先成功预览同一输入，再由管理员确认，失败后不自动重发。
- 全局设置按服务端时区保留跨夜和旧版秒值。全局起止相同只匹配该分钟，单条投递规则起止相同表示全天。未配置或空列表显示全天。全局两个键分别核对基线并回读，接口没有原子版本条件，仍存在读写间隙。
- iPhone 17 模拟器 iOS 26.1 的合成管理员实测三条路径。模板先遇到其他场景并发写入，复核后无记录保存、重开、选择记录预览并确认试发。全局读取失败时禁用保存，增加和移除时段后恢复未修改状态，部分失败重试只写时段，回读保留跨夜和带秒窗口。渠道返回错误连接及过期版本时保留草稿，随后成功提交，连接名称未随投递规则保存。已核对六张截图。
- Android 和鸿蒙已验证请求、身份、修订冲突与错误响应，实际界面操作和跨端真实实例回读仍待核对。试发使用合成回执，未向真实用户发送消息。

## F12 播放和速率回归

- 播放面板可调大小、密度、不透明度、徽章、自动关闭、变化高亮和七个分区。开播徽章可调位置、配色和显示时长。无数据的字段留空，切源后丢弃旧读数。Android 仅在能匹配当前音轨时补充音轨信息，转码时不套用原文件参数。
- Emby 直连提供原画和 1080p、720p、480p 三档转码上限。再次转码须取得同一版本的新会话。iOS 复用环回代理，鸿蒙从 API 18 起使用媒体资源加载回调，低版本保留原画并提示系统要求。分片只使用同源媒体请求头。
- 跟进 Android [#224](https://github.com/jxxghp/MoviePilot-App/pull/224)，iOS 和鸿蒙的下载器卡片分开更新上传和下载。正常时不显示刷新文案，异常保留上次有效值，旧数据有标记。停用组件、关闭资源搜索、离页或切到后台时停止轮询。
- iPhone 17 模拟器合成服务覆盖偏好重开、面板、分段连播、三内核切换和横竖屏。720p 菜单实测播放 256 × 144 分片并上报转码，480p 请求失败后回到 320 × 180 原画，两次清理均收到回执。下载器单侧失败保留 1.0 KB/s，上传更新到 0 B/s，恢复为 512 B/s 后提示消失。离页、后台、返回和失败重试通过。
- 仍需实际 Emby 服务器、长片和设备验收。模拟器使用合成尺寸，不能证明实际服务器输出各档位。鸿蒙只验证主机与未签名构建，Android 设备验收暂缓。字幕字体、光盘、设备端 SMB 分别跟踪 R19、R18、R17。

## F13 助手恢复与附件

- 三端在重开后台任务时读取同一会话。可重试故障的连续次数达到四次后显示重读入口。有效的运行中快照会重置连续失败次数。原会话仍有待确认消息时保留内容，只有有效的提交回执才能覆盖。
- 托管附件使用同源资源 Cookie。32 MiB 内先核验实际字节数与可用摘要，旧记录缺少大小时仍受读取上限约束。iOS 使用系统分享，Android 和鸿蒙使用系统保存窗口。鸿蒙语音合成使用设备离线能力，设备不可用时显示反馈。
- Android 助手及真实 HTTP 回环 250 项通过，App Kotlin 编译通过。鸿蒙主机 1162 项和未签名 HAP 校验通过。Swift Testing 695 项与 XCTest 34 项通过。iOS 26.1 模拟器已核对语音和朗读互斥、旧会话提交回执及连续失败后重读。新增图片预览与系统分享使用合成文件验收。
- 容器内 3001 的真实服务返回历史版本 2。同一真实会话的旧版与 V2 读取均成功。宿主机的 3001 请求超时，尚缺本轮对真实服务的模拟器端到端验收。Android 设备按既有安排暂缓，鸿蒙签名和设备连接待核。

## 端内布局随功能验收

| 范围 | 对照页面和检查动作 |
| --- | --- |
| iOS | 新增和修改的 App 弹窗沿用同类弹窗的全局流光渐变及玻璃材质。设置表单以现有用户、订阅、目录与服务编辑器为参照，左侧标签、右侧输入。长文件、模板源码等需要多行编辑的内容可独占一行。核对取消与确认、键盘、底栏、浮动助手、大字和横屏遮挡 |
| Android | 同类表单对照 NativeGlassSheet、NativeFormSection 和订阅选择行。核对顶栏或底部主操作与同类页面的位置、错误反馈、禁用状态、键盘避让。分别测试触屏、遥控焦点和宽屏侧栏 |
| HarmonyOS | 对照原生 bindSheet、HarmonySheetHeader、HarmonyFormSectionHeader、输入行、切换行与可换行选项。确认取消、保存、侧滑、滚动、折叠与平板布局。选择项沿用本端品牌标识 |
| 各端通用 | 新增设置表单沿用本端同类分组与行样式，常规输入放在标签右侧，长文件或模板源码可独占一行。逐页核对加载、空、错误、部分成功、长文案、深浅色、读屏、触控目标和减少动效。同一动作的多个入口应给出同等反馈 |

iOS 合成实例回归已通过音乐默认规则读写、单条编辑和快捷入口、成员与关停状态、周期边界、剧集选项、全局策略及失败重试。目录用例已从加号菜单选择新增目录，跨实例保存与容量请求回归通过。iPhone 17 模拟器 iOS 27.0 上，管理员只改邮箱后重开，再修改昵称及电视剧订阅权限，接口回读保留原头像、二次验证、整数渠道及插件权限。资料和权限截图已核对，滚动后键盘消失。下载器编辑器实测保存失败后保留草稿，再次保存并重新进入，顺序下载、未完成文件后缀、SMB 路径和扩展字段正确回读。媒体服务器截图已核对，滚动至同步库时键盘收起，取消全部后只保存选中的库。编辑器仍出现尺寸警告，跟踪于 R22。Android 设备按安排暂缓，鸿蒙尚缺本轮设备画面和操作验证。跨端真实服务回读仍待验收。

## 覆盖追踪

下列为逐项走查范围，覆盖共享路由及页面内操作。每次对照新版本要同时查看 Web 新增操作、原生独有操作及后端契约。发现缺口时增补到上表并追踪到验证，不能按路由数量推算完成率。

| 入口 | 需追到结果的动作 |
| --- | --- |
| discover、explore、dashboard、music、search、resources | 推荐模块与排序、音乐开关、榜单、全局检索、筛选、分页、资源分组、下单与返回位置 |
| mediaDetail、personDetail、mediaServerDetail、playDirect、playMediaServerItem、playStorageFile | 人物跳转、选集、分卷、音轨字幕、投屏、后台播放和进度补偿 |
| subscriptions、subscribeCommunity、calendar、downloads、files、history | 默认与单条、分享与订阅历史、日历切周、下载编辑、目录筛选、整理与恢复 |
| workflows、sites、plugins、messages、agent | 画布修订与社区、站点编辑与测试、插件管理与设备桥、消息空分类、AI 断线与重开 |
| settings、shortcuts、diagnostics、users、channelAuth、appearance、playbackSettings、systemSettings、openWebPath | 普通入口与深链、权限、身份隔离、诊断、通知授权、外观与播放偏好、更新和返回栈 |
