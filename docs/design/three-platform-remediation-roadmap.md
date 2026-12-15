# 三端 App 一致性与完整性整改路线图

## 总目标与完成标准

对应本会话已建立的 Codex Goal，以[三端审计](three-platform-implementation-audit.md)的 39 组问题为不可丢失的初始清单，完成 iOS、Android、HarmonyOS 与共享契约、测试和说明的整改。审计基线为 `b003fb4df8ebed1e2425a033b22954d3dd090ec0`；实施开始日期为 2026-12-10。

总目标完成需要：每组问题有明确代码或契约处理、对应回归证据、可用设备验收与未覆盖条件说明；既有门禁通过，无未解释回归。平台确有限制时，需要真实能力检测、正确降级与明确用户结果，不能仅改文档或藏掉入口就宣称功能完成。缺设备、签名或外部服务时保留待验收状态，继续其他可执行叶子。

用户已授权已验证修改分批提交推送，交付证据见文末；本地独立提交继续作为每个可复核实现的恢复点。Release、商店发布和生产部署不包含在当前实施授权中。所有大临时产物和构建缓存遵守工作区外置盘约定；iOS 模拟器按专门例外目录与共享依赖规范执行。

## 状态与执行约定

**最高优先级是 Web 与三端的功能对齐和各端内部的布局一致性。** 先按[功能、表单与布局对照表](three-platform-parity.md)逐页补齐，首批 F01 从音乐默认订阅规则与单条订阅开始。每个功能同时核对入口、可选值、读写、结果和端内同类页面。R 编号保持可追溯，执行顺序以此处为准。

### 2026-12-15 已安装插件排序

- Android [#215](https://github.com/jxxghp/MoviePilot-App/pull/215) 的已安装插件排序已同步到 iOS 和鸿蒙。两端在已安装列表进入原生排序页，拖动并保存后按实例与账号持久化。筛选只移动可见插件，新插件追加到末尾，更新期间暂时缺席的插件保留槽位。
- iOS 26.1 模拟器完成拖动、保存、强制刷新与重开排序页。Swift 两项槽位回归、鸿蒙主机 1156 项及未签名 HAP 构建通过。鸿蒙拖动和跨实例切换仍需设备验收。
- 助手 [#229](https://github.com/jxxghp/MoviePilot-App/pull/229) 已补真实服务复核。iOS 26.1 模拟器经临时回环转发连接容器内 3001，原生登录后打开已有会话并看到指定消息，测试只读。容器接口另验证同一会话的旧版和 V2 查询。

### 2026-12-15 播放信息、画质与下载器读数

- F11 随 [#227](https://github.com/jxxghp/MoviePilot-App/pull/227) 合入，[08858000 的四个 CI 作业](https://github.com/jxxghp/MoviePilot-App/actions/runs/49419346578) 通过，完整 iOS 界面测试按配置跳过。
- F12 对齐 Android 播放信息、直连转码和下载器读数。详见[播放和速率回归](three-platform-parity.md#f12-播放和速率回归)。
- 本地 Swift Testing 692 项、XCTest 34 项、Android 媒体及设置 199 项与应用编译、鸿蒙主机 1154 项与未签名 HAP 校验、工具 191 项、共享合同及同步检查通过。iOS 模拟器分组通过六条路径。仪表盘布局尺寸警告与测试结束时的 simctl 诊断报错保留至 R22 追踪，设备和真实服务待验。

### 2026-12-15 通知渠道和模板

- F10 分类策略已随 [#226](https://github.com/jxxghp/MoviePilot-App/pull/226) 合入，[820897d7 的四项 CI](https://github.com/jxxghp/MoviePilot-App/actions/runs/49399210730) 通过。真实服务和设备待核对。
- F11 处理四个通知场景、模板冲突和试发、全局通知范围和发送时段、渠道修订号与标签草稿隔离。详见[功能对照与验证记录](three-platform-parity.md#f11-通知回归)。
- Swift 五组 683 项、Android 桥接与设置 761 项和应用编译、鸿蒙主机 1142 项与未签名 HAP 内容校验、工具 191 项、共享合同和同步检查均通过。iOS 模拟器三条 UI 路径通过，保留 R22 尺寸警告和测试后诊断收集的 simctl 报错。鸿蒙设备及真实服务待验，Android 设备按安排暂缓。

### 2026-12-15 整理目录、重命名和刮削

- F09 与「我的」Vue 仪表板过滤已随 [#221](https://github.com/jxxghp/MoviePilot-App/pull/221) 合入。[fd3e9dd9 四项 CI](https://github.com/jxxghp/MoviePilot-App/actions/runs/49337302092) 通过。后端 [#7883](https://github.com/jxxghp/MoviePilot/pull/7883) 合入 6f1a649ba，设置契约使用 overwrite 并兼容旧值 always。
- F10 目录设置阶段覆盖 28 项刮削策略、三类重命名模板、刮削来源、挂载盘空目录清理、目录分类引用、监控与覆盖模式、两侧子目录和存储整理能力交集。仅同类型且路径唯一的旧记录可迁移，不能把失效 ID 绑定到同名新分类。写前读取最新记录，保存后核对结果。无条件修订号的目录整表接口仍有读写间隙。
- Swift 五组 672 项、Android 桥接和设置 754 项及应用编译、鸿蒙主机 1127 项及未签名 HAP、工具 191 项、共享合同与同步校验通过。iPhone 17 模拟器 iOS 26.1 合成管理员实测切换与清空分类、跨账号目录、刮削、模板和来源共四条路径。接入整理方式查询后，目录两条再次通过。已核对截图，仍有 R22 尺寸警告和执行后诊断收集的 simctl 报错。
- F10 分类策略管理的后续进展见上方 #226。真实服务端交叉读写和鸿蒙设备仍待验，Android 设备按既有安排暂缓。

### 2026-12-15 高级系统设置与仪表板

- F08 已随 [#220](https://github.com/jxxghp/MoviePilot-App/pull/220) 合入，合并提交 [fb654bab 的四个作业](https://github.com/jxxghp/MoviePilot-App/actions/runs/49293550981) 通过，完整 iOS UI 套件按配置跳过。
- F09 与 R12 的 B06 已接入三端管理员菜单、共享字段清单和动态模块。两个入口为 moviepilot://system-settings 和 moviepilot://settings/system。高级页不再覆盖有序来源。保存前比对服务端，写后回读，失败可保留草稿。专用 GitHub 授权、跨端实际回读和设备验收仍待跟进。
- iOS 26.1 的 iPhone 17 模拟器使用合成管理员，三条用例通过。经菜单只改全局图片缓存，验证模块、来源没有随写，再从深链重新读取关闭状态。「我的」和编辑列表均过滤不能渲染的 Vue 卡片，原生图表和插件管理独立页面仍可用。四张截图已核对。仍有尺寸警告和结束后诊断收集的 simctl 提示。
- 本地通过 Android 桥接、插件宿主、设置、仪表板 1014 项及 5 项路由测试，Swift Testing 五组 665 项，鸿蒙主机 1122 项和未签名 HAP 校验，Rust 模型 41 项、共享合同和同步检查。鸿蒙设备待验，Android 设备按既有安排暂缓。

### 2026-12-14 复核

- App v2 基线 68ecf515 包含三端选择中断恢复 [#206](https://github.com/jxxghp/MoviePilot-App/pull/206)、[#207](https://github.com/jxxghp/MoviePilot-App/pull/207)、[#208](https://github.com/jxxghp/MoviePilot-App/pull/208) 和 Android 播放信息面板。[四项 CI 均通过](https://github.com/jxxghp/MoviePilot-App/actions/runs/49175842538)，常规流程未运行可选的完整 iOS UI 套件。#206 合并提交的 iOS 作业曾取消。
- 后端 v3 基线 27bf9133e 包含 [#7877](https://github.com/jxxghp/MoviePilot/pull/7877) 的 90adc57e。源码已宣告 history_versions=[2]，无版本头仍兼容旧协议。Web v3 基线 98f40193 已合入 [#1018](https://github.com/jxxghp/MoviePilot-Frontend/pull/1018)，[合并检查复用](https://github.com/jxxghp/MoviePilot-Frontend/actions/runs/49173184706)成功，跳过项未单独重跑。部署与真实服务验收另记。
- C05 App 已合入 [#196](https://github.com/jxxghp/MoviePilot-App/pull/196)，Web 的 09f1f8d4 与本地 6208fb29 的四个文件内容相同。R09 重开慢任务的三端修改保留在独立分支，尚未交付。后续采用主题分支与 PR，保留工作区已有修改。
- F01–F03 的三端方案已合入 v2。音乐规则 [d2194943](https://github.com/jxxghp/MoviePilot-App/actions/runs/49190358435)、快捷入口和搜索间隔 [cfc8acab](https://github.com/jxxghp/MoviePilot-App/actions/runs/49193057487)、电视剧集选项 [4026e873](https://github.com/jxxghp/MoviePilot-App/actions/runs/49195218883)、全局策略 [4430dd65](https://github.com/jxxghp/MoviePilot-App/actions/runs/49209910996) 各自合并后的四项 CI 均通过。后端新增订阅周期继承已合入 v3 的 3d295ae25。待用真实服务复核跨端默认值和单条覆盖。
- F04 用户表单 [#216](https://github.com/jxxghp/MoviePilot-App/pull/216) 已合入 v2，[5a960f33 四项 CI](https://github.com/jxxghp/MoviePilot-App/actions/runs/49215840375) 均通过。常规 CI 跳过可选的 iOS 完整界面测试。Android 八个模块共 988 项测试，Swift 五组共 648 项，鸿蒙 1096 项主机测试和未签名 HAP 校验，工具测试 191 项。iOS 模拟器验证两次编辑保存和隐藏字段回读。新增、删除和设备验收仍需逐项核对。
- F05 下载器配置 [#217](https://github.com/jxxghp/MoviePilot-App/pull/217) 已合入，[78336698 CI](https://github.com/jxxghp/MoviePilot-App/actions/runs/49234301432) 成功。Android 桥接和设置模块 741 项、Swift 650 项、鸿蒙 1101 项和未签名 HAP 校验、工具测试 191 项通过。iPhone 17 模拟器验证失败保留草稿、重试与重新进入后回读。未连接真实下载器，设备操作及后缀同步效果待核。
- F06 [#218](https://github.com/jxxghp/MoviePilot-App/pull/218) 已合入，[cf747b5d CI](https://github.com/jxxghp/MoviePilot-App/actions/runs/49248890540) 成功。已接入 iOS 任务编辑器、同哈希跨下载器的复合身份、权限校验、逐项回执、只重试失败项及来源归类快照确认。本地 iPhone 17 模拟器 2 项 UI 回归、Swift 72 项和工具 191 项通过。鸿蒙已接入高级编辑、来源归类和删除确认。主机用例覆盖重复任务、过期回执、部分失败重试、权限变化及确认路径漂移。设备验收与剩余属性覆盖尚未完成，Android 设备验收继续按用户安排暂缓。
- F07 三端媒体服务器表单已接入八类服务、同步周期和多库选择。Android 桥接及设置 744 项通过，本地使用 NDK 27.2。Swift 五组 658 项和工具 191 项通过。鸿蒙与 F06 合计 1114 项主机测试及未签名 HAP 校验通过。iPhone 17 模拟器验证清空、失败重试、库 ID 回读及剧、季、集与播前选轨。下拉刷新后筛选和浏览均重新请求，未看集数从 8 更新到 7。真实同步与播放、鸿蒙设备待验。
- F06 鸿蒙和 F07 已合入 [#219](https://github.com/jxxghp/MoviePilot-App/pull/219)。合并提交 [9e7496bd](https://github.com/jxxghp/MoviePilot-App/actions/runs/49277919939) 的四个作业均通过，未运行可选的完整 iOS 界面测试。
- F08 三端已补站点详情编辑、管理员设置、站点搜索、列表失败重试和历史流量刷新。Android 四个模块 826 项通过，自动化页面编译通过。Swift 五组 663 项、工具 191 项、鸿蒙主机 1121 项及未签名 HAP 校验通过。iOS 27.0 的 iPhone 17 模拟器两条站点用例使用合成管理员，验证重复 ID 拒绝、失败后保留草稿、清空和回读、仅地址新增、流量刷新、手动同步与取消和确认重置。截图复核同步提示与单条趋势。运行仍有无效尺寸警告，测试结束后的诊断收集报告 simctl 不可用。真实站点和 CookieCloud、鸿蒙设备待验，Android 设备按既有安排暂缓。
- R22 已将 dashboard、library、media、subscribe 纳入 Android 常规单测任务（089c0425）。iOS 目录用例已修复并通过（a07604b7）。设置、用户管理、下载器编辑器及媒体库仍有无效尺寸警告，继续定位。

### 既有交付与证据边界

- 已推送批次现已合入产品主分支：App [#193](https://github.com/jxxghp/MoviePilot-App/pull/193) → `v2` / `1e637f21`，其头提交 `c517db1e` 的 push / PR 两轮共 8 个门禁全通过，合并 SHA 的 [CI 48962954197](https://github.com/jxxghp/MoviePilot-App/actions/runs/48962954197) 四个作业全部通过；Frontend [#1009](https://github.com/jxxghp/MoviePilot-Frontend/pull/1009) → `v3` / `7d65b9ec`，合并 CI 经同树校验复用完整 PR 检查。通知、选择器及更早整改均在该批次中；没有发版或生产部署。
- U04 / Issue #191 已由 [#192](https://github.com/jxxghp/MoviePilot-App/pull/192) 合入 `v2` / `43f69557`，并包含在上述整合结果中。Android 设备按用户选择暂缓；Harmony 返回验收仍待专用模拟器输入法基本模式授权，不能把 Node 回归和 HAP 构建写成设备交互通过。
- 已有叶子的源码 / 主机回归 / 构建证据保留在下文，真实设备、3001 服务和系统交互按各叶分别验收。R07c-1/2/3、R20、R21 及总目标均未因合并代码而标完成；R22 继续保留 iOS 布局运行警告和独立 Android library lint 的未解决项。
- 主实施叶子内按文件边界并行实现、回归或只读复核；已推送代码若出现门禁回归，同步修复并单独保留证据，其他叶子只做独立准备。
- 状态使用：待开始、实施中、本地验证通过、待设备验收、完成、阻塞。每次推进记录证据，不把生成资源同步、编译、安装与真实交互混同。
- 新发现若不是当前叶子成立所必需，登记为后续叶子；不把所有问题堆进一个不可审阅变更。
- 只有活动叶子真正无法推进时才换到其他可执行叶子；某个外部验收受阻不等于整个目标受阻。

## 阶段与叶子

阶段依赖用于约束共用合同和集成，不要求为了等待某台设备而停止无关修复。后续叶子开始时再补实现所需的设计，不提前冻结全部平台方案。

| 阶段 | 叶子 | 审计项 | 交付结果与验收边界 | 状态 |
| --- | --- | --- | --- | --- |
| 1 身份与数据 | R01 Android 实例秘密存储与记忆清理 | A01、A08 | 不同实例不能碰撞读取、覆盖或删除；旧格式安全处理；关闭记忆清掉对应密码并禁止再预填 | 本地验证通过，待设备验收 |
| 1 身份与数据 | R02 设置与工作流读取 / 保存保护 | A02、B12 | 失败保留未知而非空值；未读到完整详情不能覆盖；保存失败如实反馈 | 本地验证通过，待 Android / Harmony 设备验收 |
| 1 身份与数据 | R03 异步认证代次 | A03、A04 | 鸿蒙旧请求、两端离页登录结果不能修改新会话；密码、OTP、通行密钥边界统一 | Android 本地验证与模拟器验收通过；HarmonyOS 设备 / HUKS 验收待补 |
| 1 身份与数据 | R04 鸿蒙 RBAC 消费 | A05 | 实际用户权限在菜单、操作、路由和深链一致生效，后端仍负责最终鉴权 | 本地验证通过，待设备验收 |
| 1 身份与数据 | R05 AI 附件字节完整性 | A06 | 统一限制与完整读写；超限明确拒绝；不截断；上传与取回可闭环 | 本地验证通过，待设备验收 |
| 1 身份与数据 | R06 卡片身份与清理 | A07、D02 | 实例 / 账号绑定；注销和换账号立即清私有快照；失败与注销不同处理 | 本地验证通过，待设备验收 |
| 2 AI 与共享合同 | R07 业务与设备桥契约基础 | E03 | 可验证的事件、参数、结果及部分支持合同；夹具实际作用于平台消费逻辑 | R07a、R07b 和 R07c 多批已验证，R07d、系统交互及夹具版本标记待核 |
| 2 AI 与共享合同 | R08 鸿蒙 AI 事件与交互恢复 | B01 | choice、attachment、替换、保护、回调和历史可完整往返；依赖 R07 对应合同 | 三端、Web 与后端协商和回执均已合入，待真实服务和设备验收 |
| 2 AI 与共享合同 | R09 AI 历史任务与内容操作 | B02、B03 | 运行任务恢复、附件操作、消息顺序、链接与格式、删除反馈及朗读能力准确 | F13 已接入重开续查、手动重读、附件动作与朗读，本轮证据及设备缺口见功能对照 |
| 3 主要业务 | R10 完整分页与消息分类 | B04、B13、B14 | 历史 / 社区 / 会话可翻页，筛选搜索不受首批截断，空分类仍可查后续 | 整理历史、消息分类、助手会话目录和社区分享续页已合入。热门推荐及工作流广场待补 |
| 3 主要业务 | R11 追剧日历周窗口 | B05 | 可见范围、周切换、日期定位与时区一致 | 鸿蒙与 iOS 模拟器通过，Android 日历接口与编译通过，实体设备交互待验 |
| 3 主要业务 | R12 导航入口与独立栈 | B06、B10 | 高级设置菜单与深链落点正确，鸿蒙 Tab 二级栈独立 | B06 已做本地回归，B10 待实施 |
| 3 主要业务 | R13 运行时多语言 | B11 | 语言按钮真实有效，选择和持久化正确，业务文案实际消费翻译资源 | 待开始 |
| 3 系统能力 | R14 卡片后台拉新 | D01 | 系统回调在允许条件下拉新，有真实时间和过期状态；依赖 R06 身份边界 | 待开始 |
| 3 系统能力 | R15 鸿蒙业务通知 | D03 | 注册 / 撤销、权限、增量 / 去重、系统通知、点击深链与测试闭环；独立记录真机交付证据 | 待开始 |
| 3 系统能力 | R16 客户端更新发现 | D04 | 当前版本、新版本和合法分发入口；区分后端更新与客户端更新 | 待开始 |
| 4 播放与文件增强 | R17 设备端 SMB | B07 | 明确设备源与后端源身份 / 凭据归属；补齐可支持平台的管理、浏览与播放闭环 | 待开始 |
| 4 播放与文件增强 | R18 光盘聚合与 ABI 支持 | B08、B15 | 主片 / 菜单 / 字幕聚合正确；架构能力可检测，支持范围与真实格式回退有验证 | 待开始 |
| 4 播放与文件增强 | R19 字幕字体管理 | B09 | 可支持平台有导入、排序、删除及回退，真实缺字 / 嵌入字体验收 | 待开始 |
| 4 插件设备能力 | R20 分享、通知、选择与扫码 | C01、C02、C03、C04、C05 | 参数不静默忽略；完成 / 打开 / 取消准确；延时和相机真实可用或准确声明限制；依赖 R07 | 分享、通知、选择器和扫码已有实现，待系统交互及低版本验收 |
| 4 插件音频能力 | R21 频谱、歌词、播控与媒体保存 | C06、C07、C08 | 区分接口和可用性；时间轴、系统动作、真实 MIME 与保存目标准确；依赖 R07 | 待开始 |
| 5 持续门禁与收口 | R22 全量业务测试与最小 UI 回归 | E01、E02 | 已有测试进入门禁；最低跨端 UI 场景可执行；共享安全和合同门禁不漏跑 | Android 常规构建已列入 15 个模块的单测任务，待跨端 UI 验收 |
| 5 持续门禁与收口 | R23 能力说明与最终验收 | E04 | 清理历史架构误导，更新能力矩阵；汇总全部叶子与三端运行验证，无未处理审计项 | 路线图已复核，能力说明与最终验收待补 |

39 组项均映射一次；第 7 节的格式、后台、投屏、自签名、大屏、旧系统等运行矩阵随相关叶子持续补证，最终在 R23 核查。

**计数口径**　原 23 个包中 R01–R06 在当时范围内完成本地验证，覆盖原审计 10/39 组。其余 17 包仍需实施或补证，含部分已合入的工作。按全证据口径仍有 0/39 组完全销项。B16、U01–U04 和 F01–F13 单列，可能与原项重叠，不能相加估算整体完成率。下文按验证当时的版本留档，最新状态见上表。

### R10 整理历史验收

- 三端按服务端页码读取整理历史，标题和路径搜索、成功及失败筛选覆盖结果集。刷新和删除后从第一页核对，读取失败保留已加载记录，重试继续读取同一页。
- iOS 26.1 模拟器使用 121 条合成记录。失败筛选取得首批从第 91 条开始的结果，后续页遇到 503 后手动重试只补这一页，搜索命中第 121 条唯一源路径。Android 回环验证 3 页和业务失败，鸿蒙主机 1163 项和未签名 HAP 构建通过。Android 和鸿蒙设备上的历史交互仍待验。

### R10 订阅广场分享验收

- 三端社区分享按服务端名称与页码查找，保留同一影视条目的不同分享记录。续页失败保留搜索结果并重试原页，查询耗尽后结束分页。
- iPhone 17 的 iOS 26.1 模拟器验证搜索后续页遇到 503、重试并读到第三页，且原有复用流程通过。Android 182 项仓库回归及订阅功能编译通过。鸿蒙 1171 项主机回归和未签名 HAP 校验通过，HarmonyOS 7.0.0 Mate 90 Pro 模拟器通过订阅广场按钮中心打开页面，验证第二页 503 后保留首批、重试第二页、并读到第三页第 61 条。Android 和鸿蒙真机交互待验，热门推荐及工作流广场的目录继续单独验收。

### R10 消息中心验收

- 三端沿用消息历史接口的 `page` 和 `count`，按原始批次判断还有没有后续页。分类暂时没有匹配时可查看更早消息，续页失败保留已加载结果并重试原页。鸿蒙在原有半屏消息中心使用本端胶囊分类。
- iPhone 17 的 iOS 26.1 模拟器验证订阅分类前两页无匹配、第二页 503 后重试、重复批次不阻断第三页，以及翻完后其他分类显示真正空态。Android 180 项仓库回归及仪表盘编译通过，鸿蒙 1166 项主机回归与未签名 HAP 校验通过。Android 和鸿蒙消息中心的设备交互待验。

### R10 助手会话目录验收

- 三端历史会话弹层按既有服务端分页读取更早会话，去重按会话标识，续页失败保留已显示内容并可重试同一页。分页中删除会话后刷新游标，已有本地未确认对话继续显示。
- iOS 26.1 模拟器打开第三页的第 61 个旧会话并读取正文，也通过重开处理中会话的恢复用例。Android 助手模块 20 项主机测试，鸿蒙 1168 项主机回归与未签名 HAP 校验通过。HarmonyOS 7.0.0 模拟器通过第二页 503 续页重试，并打开第三页第 61 个会话显示正文。容器内 3001 的真实助手目录连续三页各返回 3 个不同标识。鸿蒙和 Android 的实体设备交互待验。

## R01 实施合同与验证

**落点：** Android `core-rust-bridge` 的安全存储、仓库实例身份、认证页记忆开关及对应单元回归；不同时修改 iOS / 鸿蒙或其他业务。

**安全边界：** 新存储键须以完整实例身份区分，并验证解密内容的实例绑定。旧 32 位 hash 格式本身不含可靠地址绑定，不能直接从“列表目前只有一个条目”推定秘密来源。保留已保存地址、可恢复的非敏感偏好和本机 SMB 配置；无法证明归属的旧凭据不得自动附加到网络请求，允许要求重新登录并重新选择记忆。

**验收：** 合成碰撞地址 `/Aa` 与 `/BB` 的 Token、账号密码和图片策略隔离；覆盖旧格式升级、被篡改 / 错绑记录、关闭记忆、冷启动、删除一实例不影响另一实例、忘记实例与切换的实际读取链。Cloudflare 会话存储一并使用可靠键，已有内部绑定校验继续保留。公共 / 新增类型与方法补中文注释。

**提交与回退：** 先把审计和路线图作为独立文档提交，再提交本叶子已验证的最小实现。秘密格式升级不能用回退后的旧客户端自动复用错误记录；变更说明记录重新登录影响，避免承诺无损迁移无法绑定的旧秘密。

**已实现：** 完整规范化地址的 SHA-256 实例 ID、密文内身份校验、账号密码原子载荷；Cloudflare 外层与会话内源均校验。密码记忆改为实例级，关闭与忘记实例均与写入共锁，防止迟到保存使密码复活；忘记保留显式撤销标记，避免继承旧全局开关。旧整数哈希秘密直接清除并提示重新登录，保留地址目录与本机 SMB 私有配置。损坏旧目录项仍可删除。

**2026-12-10 本地证据：** `:core-rust-bridge:testDebugUnitTest` 共 234 项，0 跳过、0 失败、0 错误；其中 `NativeSecretStoreTest` 15 项使用生产存储和真实 JVM AES-GCM，覆盖碰撞、规范化、错绑、升级、提交失败、并发撤销与忘记。`:feature:auth:compileDebugKotlin` 通过，`git diff --check` 通过。验证使用外置盘 Gradle 缓存与临时目录；本机只安装 NDK 27.2，使用本次 init script 将测试配置的 `:core-media` NDK 指向已安装版本，未修改工程 NDK 要求和用户 `local.properties`。

**模拟器补证（2026-12-11）：** 默认环境的 `emulator -list-avds` 为空不能证明外置盘无镜像。R03 找到外置 API 35 镜像，另建任务专用 `MoviePilot_R03`，未动既有 `MoviePilot_API35`。安装当轮 APK 后连接真实 3001，正常密码登录、系统 Keystore / SharedPreferences 保存、冷启动恢复、注销后原生表单预填均通过；关闭记忆后密文消失，冷启动账号 / 密码均为空且未自动提交。证据见 R03 的 `android-live-r03-summary.json`。该设备补证不覆盖旧格式升级提示、A/B 预填、忘记 A 后 B 仍可登录，也不代表物理 TEE 验收；本叶子继续保留未验收项。

## R02 当前实施合同

**落点：** 三端订阅 / 搜索、媒体来源、系统模块与工作流基本信息 / 画布。工作流保存需联动 MoviePilot 后端的原子版本条件写入，以及现有 Web 编辑器和 Agent / MCP 合同，避免客户端仅复读详情仍存在 GET → PUT 的并发覆盖窗口。

**验收：** 未读取成功不允许把未知值保存为默认空值；详情读取失败不可打开可覆盖的旧快照。独立配置分区不因部分读取失败覆盖其他分区；保存失败保留输入并显示失败，成功回执后才返回或显示成功。补失败 / 部分失败 / 重试与成功的针对性回归，分别记录编译、单测与 UI 证据。

**工作流条件写合同：** 详情包含非负整数 `definition_revision`；PUT 必须明确携带 `expected_definition_revision`。缺版本返回 428，原子条件不匹配返回 409；只更新本次提交的定义字段，运行状态、运行次数和执行上下文不从编辑器写回。成功修改递增定义版本，运行状态变化不递增。已有数据通过 Alembic 增量迁移补零版本。旧后端未提供版本时，客户端保留草稿并明确要求升级后端；不能声称旧后端仍具备并发保护。

**实现边界：** 三端只保存已成功读取且实际修改的配置，逐字段确认成功基线；部分失败保留未确认草稿。工作流编辑以完整详情与定义版本为前提，坏类型、重复身份和悬空连线不能被归一化后写回；未编辑的 null、缺省值及 JSON 扩展保留。保存期间禁止继续修改，成功后推进本地版本，409 / 428 保留草稿并说明下一步。站点目录和默认订阅规则读取失败提供错误与重试，不能把失败伪装为无配置。

**后端与 Web 本地恢复点：** MoviePilot `31b3fa1e8`，包含增量数据库迁移、原子 CAS、MCP / Skill / Schema 合同与耦合回归；MoviePilot-Frontend `9362df3`，两个编辑器都要求有效定义版本并传递条件字段。后端最终源码树 `0158e8abe8d896b4762f5c4a4e92e7148aed5397` 与正式索引检查一致。全量后端 25,140 项通过、25 项跳过；21 个变更 Python 文件 Pylint 10.00、全量 mypy 与架构、并发、异步、复杂度、启动预算等门禁通过。Web 定向 Vitest 41 项、变更文件 ESLint 与 vue-tsc 通过。均为本地证据，未推送或发布。

**iOS 本地证据：** Core XCTest 29 项与 Swift Testing 517 项通过；设置 API-only 三项、工作流基本编辑器一项、画布一项通过。基本编辑器首次用例因光标位置导致退格未清空文本，已改用系统全选替换并重跑通过；失败记录仍保留。真实 3001 设置 UI 一项通过，七项原设置均恢复并复读确认；真实工作流 UI 一项通过，随机创建的暂停手动工作流仅修改描述，复读确认版本递增、节点 / 连线、其他定义与运行状态保持，随后删除并确认。真实 API 另验证旧版本 PUT 返回 409。真实验收原始登录结果包已销毁，只保留脱敏结果。Python 工具原聚合 81 项通过，随后一次性工作流查找改为服务端支持名称筛选的 `/workflow/agent`，定向 17 项再次通过。

**Android 本地证据：** 桥接模块 239 项通过，设置 / 工作流 Kotlin 编译通过；既有门禁涉及的 7 个模块合计 631 项测试、0 跳过、0 失败，`:app:lintDebug` 通过。初次门禁因本机缺 CMake 3.22.1 失败，安装 Google 官方 SDK 包后同组门禁重跑通过。临时 init script 复用本机 NDK 27.2，未修改工程 NDK 要求或用户配置；因此不等同于项目指定 NDK 的产物验收。

**Harmony 本地证据：** 最终 148 项 Node 回归全部通过、0 跳过，执行实际仓库和页面方法；补齐重复身份 / 悬空边、合法 null 图数组与匿名边修改后的缺省 ID 保留。完整 HAP 编译退出 0，未配置签名；最终外置任务构建的无签名 HAP SHA-256 为 `5127d163fa6ccc364e36f952ee3213ee7e997d2cb826b07693455d7d811b54eb`。构建使用既有 SDK `/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk`；本次复制原构建树到外置任务目录后临时链接构建，结束已逐一确认原 17 处目录 inode 恢复且无备份遗留。

**尚未完成的验收：** R03 已找到外置 Android API 35 镜像并创建专用模拟器；R02 的 Android 设置 / 工作流 UI 仍未执行，不能继续以“无 AVD”解释。Harmony 仍无可用设备与签名配置；HAP 编译成功不能记为安装或交互通过。iOS 工作流列表导航时仍出现 `Invalid frame dimension (negative or non-finite)` 运行警告，尚未定位来源，保留在 R22 取证，不能宣称全量无警告。只读比较确认列表与共用布局源码未被 R02 修改，仍不足以证明运行时基线无此警告。当前 R02 不标“完成”。

**证据与清理：** 结果和脱敏日志集中于 `/Volumes/DISK/TmpBuild/moviepilot-remediation-r02/`，包含 `backend-r02-validation-evidence.json`、`android-gates-evidence.json`、`harmony-r02-graph-evidence.json`、`ios-settings-live/summary.json` 和 `ios-workflow-live/summary.json`。iOS 专用模拟器已删除，用户原设备状态保留，内置任务构建缓存已清理；Android 原 18 处构建目录内容完整迁至 `/Volumes/DISK/TmpBuild/MoviePilot-App-shared/android-build/` 并以原路径链接复用，未删除原缓存内容。

## R03 当前实施合同

**基线与落点：** R02 的 App 恢复点为 `75cd04df`，后端 / Web 恢复点见上。开始 R03 前重新 fetch，发现上游 Android 通知保活 `65454643`，已无冲突合并为 `e8d5c96b`，保留所有本地提交；合并后的 app / bridge / design-system 共 349 项测试、0 跳过 / 失败 / 错误，认证及设置 Kotlin 编译、app lint 均通过。证据为外置任务目录的 `android-upstream-integration-evidence.json`，不等同于设备验收。R03 只处理 Harmony Transport / Repository / HUKS / 认证页面 / 根页面，以及 Android Repository / 认证页和针对性回归；权限消费留给 R04。

**结果所有权：** 每个鉴权请求在发送时绑定不可变实例、令牌、认证代次与失效回调。只有仍属当前会话的响应可以登出、写服务 Cookie 或修改图片会话。普通无权限 403 不登出。密码、OTP、原生及兼容通行密钥共用可撤销的登录尝试；离页、换实例、重试或注销作废旧尝试。所有网络、资料补读和凭据恢复返回后先核对归属，提交和根页面导航仍核对同一实例快照，不能再读可变表单地址关联结果。

**持久化边界：** 不把“await 前后各检查一次”误当原子提交。加密和 Preferences 写入可能挂起；认证提交、撤销、活动会话和记忆凭据写入需要串行协调，并在真正提交点核对有效尝试。旧写不能在新会话或注销后重新落盘。保留现有 HUKS / Keystore 与实例隔离合同，不另建认证或秘密存储实现；新增和涉及的方法补中文注释。

**当前实施设计：** Harmony 登录验证先返回带实例与尝试证明的身份结果，再由统一提交入口把活动会话和可选记忆凭据放入同一认证队列。加密后重新确认尝试；已挂起的写入若失效，在释放队列前恢复原值，严格反馈写入或恢复失败。最后有效确认、仓库激活与根页面接受导航在同一无 `await` 段完成，成功离页属于已提交尝试的收尾。认证读取、注销及换实例清理进入同一队列。Android 使用统一尝试快照和页面 Job，凭据、Token 与会话最终写入共用会话锁，取消异常保持取消语义；同步加密期间取消仍需回滚。Transport 独立记录实例、令牌、代次及原回调，覆盖普通请求、图片、下载、Multipart 和 SSE，不能依赖页面检查阻止网络副作用。

**Harmony 实现与本地证据：** Transport 的不可变快照覆盖普通请求、二进制 / Range 图片、流式读取、文件下载、Multipart 与 GET / POST SSE；旧响应不能写 Cookie、触发退出、交付旧事件或保留旧下载文件。认证存储使用串行队列、严格写入和回滚；非敏感键列表写前日志通过 API 9 起的同步文件读写 / fsync / rename 实现，避免调用 API 14 才提供的 Preferences 同步刷新。启动发现中断日志先清理相关认证，恢复失败停止自动登录并提供明确重试清理。最终 Node 190 项通过（新增认证 20 项、Transport 22 项），HAP 编译及共享资产 / 版本检查通过；最终无签名 HAP SHA-256 `58e53b9086ea2d8011dc8728e2d6b75bdbb83b0eecef44ddbd6a34c09dfc7c66`。196 条 ArkTS 警告与 1 条跳过签名警告已保留，其中新增 15 条严格存储调用提示由事务边界处理；不能称全部警告来自基线。最低 API 12 的 HUKS、真实文件系统以及通行密钥硬件 / RP 关联仍待设备验收。17 处原构建目录已恢复；本地源码恢复点 `2090a5a7`，一次性 HAP 构建副本与独立 hvigor home 已清理，保留产物 / 日志 / 哈希证据。证据：`/Volumes/DISK/TmpBuild/moviepilot-remediation-r03/harmony-r03-acceptance-evidence.json`。

**Android 最终本地证据（2026-12-11）：** 补齐应用私有非敏感认证事务日志、严格 PREPARED / COMMITTED 恢复、偏好提交失败后的内存视图回滚，以及登录目录与活动地址的单次原子提交。模拟 SharedPreferences 分离内存 / 磁盘视图；覆盖提交失败后的 Token、服务目录和会话保留，以及新服务激活失败无部分目录项。最终八模块单测 688 项、0 跳过 / 失败 / 错误（design-system 18 项 Gradle 输入缓存复用，其余 670 项本轮执行）；`:app:lintDebug` 与 `:app:assembleDebug` 通过。Lint 记录 778 条 Warning、1 条 Hint、0 Error；包含既有 16 KB 对齐和自签名策略提示，未宣称警告均来自本次改动。最终 APK SHA-256 为 `0bc50372136701820fd6563d3e1f1c3868b6d5852411682c87ac3e799e30b1fc`，版本 `2.1.3 / 2010349`，已安装到 API 35 `MoviePilot_R03` 模拟器。验证使用外置共享 Gradle 缓存、任务临时目录和 NDK 27.2 init 覆盖；项目要求的 NDK 27.0 产物仍待验收。可复查结果：`/Volumes/DISK/TmpBuild/moviepilot-remediation-r03/android-gates-source-final.log` 与 `android-r03-final-evidence.json`。

**Android 模拟器真实服务验收：** 最终 APK 通过模拟器网关连接真实本机 3001 服务；一次性本地代理仅将真实登录响应延迟交付，不伪造响应也不记录请求 / 响应内容。最终源码对应 APK 的正常密码登录、强制结束后的冷启动会话恢复、设置页注销、登出后冷启动空表单均通过。最终迟到成功用例中后端先真实返回 HTTP 200；用户离开登录页后才释放旧响应，应用仍停在连接服务页，Token / 记忆凭据计数均为零。测试代理与网关别名通过 App 实例管理 UI 删除，保留原 `127.0.0.1:3001` 记录并恢复为活动地址；最终设备未留认证 Token 或记忆密码。证据：`/Volumes/DISK/TmpBuild/moviepilot-remediation-r03/android-r03-final-evidence.json`。该证据仅代表 Android API 35 模拟器 Keystore / Compose，不代表物理 TEE。OTP 与两种通行密钥仅有控制式回归；R01 多实例 / 旧格式 UI、R02 Android 设置 / 工作流 UI，以及 HarmonyOS 可用真机 / HUKS 验收仍未完成。

**回归：** 用可释放 Promise / latch 控制旧请求 → 新登录 → 旧 401、Cookie、迟到成功 / 失败 / OTP、离页、换实例、同实例换账号、取消、旧资料补读及加密 / 写入挂起顺序。执行实际平台生产方法；定向通过后统一跑 Harmony 全量 Node / HAP 与 Android 聚合测试、认证编译和必要 lint。构建目录、缓存和测试产物遵守外置任务目录；未具备设备与签名时保留待设备验收。

## R04 鸿蒙 RBAC 消费与本地验收

**实现合同：** 当前用户的 `/user/current` 响应是权限来源；认证和冷启动恢复均读取并交给共享 Rust 权限评估，再由 Harmony 消费层严格解析。权限状态保留 `unknown / loading / resolved / error`，读取或解析失败、缺少可验证响应时不授权。普通用户遵循共享的 discovery、search、subscribe、manage 分类默认值；管理员仅由服务端已验证的 `is_superuser` 身份授予，客户端门禁不替代后端最终鉴权。

**界面与操作：** 更多页按 search / manage / admin 状态过滤入口；底部导航、侧栏和搜索按钮根据已解析权限展示。未授权或权限未知时不挂载会主动请求数据的发现、订阅页，并显示明确反馈。统一 `pushRoute` 对普通动作与快捷入口执行分类 / 实例策略检查；深链复用同一分类，拒绝时不修改路由、文件请求或插件待打开项。管理员设置、用户管理、系统设置与诊断深链均受 admin 门禁；系统 / 用户管理深链保留受门禁的内部路由身份供后续重验，诊断分区使用白名单。权限刷新会校验整个返回栈，若父级或当前页任何一项已失权则清空受限栈，避免返回到仍可见的禁用页面。

**回归与构建证据（2026-12-11）：** Harmony 全量 Node 门禁 `201 / 201` 通过、0 跳过；其中 R04 10 项实际生产方法回归覆盖普通用户矩阵、权限 JSON 错误闭锁、管理员与全局功能开关、深链映射、拒绝时的路由 / 文件 / 插件副作用、系统 / 用户管理受门禁路由身份，以及“已允许详情页下的失权父路由”返回栈。全流程 `tools/harmony/build-harmony.sh` 同步检查、测试、Rust 构建、HAP 编译与 `verify-hap.py` 校验通过。最终 HAP：`/Volumes/DISK/TmpBuild/moviepilot-remediation-r04/artifacts/MoviePilot-2.1.3-harmony-unsigned.hap`，76,600,105 字节，SHA-256 `a797237c2a306f2dadaaad34c5a227d3a30011c3973b490538adfb9be4d1eea8`，bundle `com.moviepilot.app`，版本 `2.1.3`，含 ARM64 Rust 库、73 个勋章与 36 个标志资源。ArkTS 警告数 196，与 R03 基线逐条相同；另有 1 条因项目没有签名配置而跳过签名的提示。测试和构建完整日志、产物与验收记录保存在 `/Volumes/DISK/TmpBuild/moviepilot-remediation-r04/`。

**验收边界：** 当前主机没有可用 HarmonyOS 模拟器、`hdc` 或已配置签名；HAP 未安装，未执行 HarmonyOS 真机交互、HUKS 或真实用户权限 UI 验收。设备项继续待验收，不能以 Node 合同回归或无签名 HAP 代替。

## R05 AI 附件字节完整性与本地验收

**实现合同：** 后端 `WEB_AGENT_UPLOAD_MAX_BYTES` 与三端统一为 32 MiB，上传按块写入并对实际写入字节计算 SHA-256；超限或异常删除部分文件，API 回执同时返回实际 `size` 与 `sha256`。附件引用统一解析到受保护的 `/api/v1/message/agent/file/{id}` 资源，取回必须带当前会话凭据、有界读取、精确匹配回执大小；iOS / Android 进一步校验回执摘要，Harmony 保留摘要字段供取回层闭环。

**平台落点：** iOS 在文件元数据、录音和上传前拒绝空文件 / 超限，取回上限升至 32 MiB 并核验 SHA-256；Android 对内容提供方未知长度执行分块完整读取、短读重试和有界下载，上传 / 取回核验大小与 SHA-256；Harmony 对文件统计值与实际读取字节做同一上限检查，Multipart 传递 `session_id`，历史与助手消息保留 `ref`、下载地址、大小和摘要，附件点击使用受保护取回。

**共享与回归证据（2026-12-11）：** 后端定向安全回归 `4 passed, 42 deselected`，流式显示摘要回归 `1 passed, 111 deselected`，变更文件 Ruff 通过；Android `AgentAttachmentContractTest` 重新编译执行通过，`35 actionable tasks`；iOS SwiftPM 全量 `53 tests in 5 suites passed`；Harmony Node 门禁 `204 tests, 204 passed, 0 skipped`，并执行 `tools/harmony/build-harmony.sh` 完成同步检查、Rust 构建、HAP 编译和校验。R05 产物与日志集中在 `/Volumes/DISK/TmpBuild/moviepilot-r05/`：Android APK SHA-256 `87dae8f69b11e154b9172154bb7a1b8ef9fd9eca1449e982512bf1a29cf03cf6`，Harmony 无签名 HAP SHA-256 `5c3b18331ea3ce9868ce0f4c31e351a740b25c41098f180ec781d13c6e54867e`，对应日志为 `android/agent-test-sha.log`、`android/app-build.log`、`swift/test-final.log`、`harmony/node-tests.log` 与 `harmony/build.log`。

**设备边界：** 当前 Android API 35 专用模拟器已安装 R05 APK，真实本机服务地址可达，但本轮未完成已认证附件上传 / 取回闭环；不把先前 R03 的普通登录证据冒充 R05 附件验收。主机没有可用 HarmonyOS 设备、`hdc` 或签名配置，HAP 未安装；iOS 仅完成 SwiftPM 主机测试，尚无本轮附件真机 / 模拟器证据。15 / 18 / 24 / 33 MiB 已知摘要文件、权限撤销和跨端播放 / 分享留给设备可用后补证，R09 继续负责完整附件操作体验。因此 R05 保持“待设备验收”，不能标完成。

## R06 卡片身份与清理

**实现合同：** 三端桌面卡片快照都必须带实例 / 账号作用域、认证代次、生成时间、到期时间和刷新状态。注销、认证失效、切换实例或账号时清除主体统计、正在播放、插件运行态等私有内容，只保留用户选择的卡片布局；旧会话的异步结果不能写回新会话。网络刷新失败保留同账号且未过期的缓存并明确标记 `stale`，不能把失败伪装成空的“新鲜”数据；无归属、错作用域和已过期数据只显示明确状态。

**平台落点：** Android 新增 `NativeWidgetSessionStore`，统一 owner / scope / generation / freshness，接入主体、NowPlaying、插件卡片读写、注销 / 401 / JWT 过期 / 切换实例清理和异步提交代次校验；小组件严格刷新只在所有关键接口成功后提交。Harmony 在共享 Preferences 与旧 HUKS 快照层增加 SHA-256 作用域、30 分钟 TTL、stale / unavailable / logged_out 投影和代次校验，表单卡片消费相同状态。iOS 既有 `WidgetStore` 作用域、TTL、撤销和迟到结果丢弃合同保持对齐，并用本轮 Widget 回归复核。

**先前本地证据（2026-12-11，不能覆盖本轮新发现）：** Android `:widget:testDebugUnitTest :core-rust-bridge:testDebugUnitTest :app:assembleDebug` 通过（core-rust-bridge 269 项、widget 40 项，失败 / 错误 / 跳过均为 0）；APK SHA-256 为 `f4d863db8f6f7ad9fa6d3355030277442cae7199e48ff5c7966c163027a294a0`。Harmony 全量 Node 门禁 `213 / 213` 通过；先前无签名 HAP SHA-256 为 `44b3dcfd99db7977e384eeb447528b6b6516dae665387384296df7157227f8a5`。iOS SwiftPM Widget 回归 `63 tests in 8 suites passed`。产物与日志见 `/Volumes/DISK/TmpBuild/moviepilot-r06/` 和 `/Volumes/DISK/TmpBuild/moviepilot-r06/r06-acceptance-evidence.json`。这些结果对应之前的源码状态，不证明本轮补修已通过。

**Harmony 最终本地证据（2026-12-11）：** 插件运行态与表单均校验身份、认证代次和硬期限；后台同步不恢复旧持久 Token，旧注销清理不会删除重登录的新快照，推送前再次校验撤销标记。JWT `exp` 仅缩短有效期，不把解码当作认证证明。全量 Node **232/232** 通过，0 失败、0 跳过；无签名 HAP 构建校验通过，SHA-256 `12ad24c0834752b9278848119ba3a745cc45efa3709a9653e8bbe54e4e863e35`，保留 **220 条 ArkTS warning**。证据为 `/Volumes/DISK/TmpBuild/moviepilot-r06/harmony-review-final/evidence.json`，Node 与构建日志均在同目录。独立复跑第一次未设置 SDK 路径时出现 20 个编译器发现失败；显式指定已安装 SDK 后重新通过 231 项，失败日志保留，不能说从未失败。最后还对齐了目录列表校验和解包，防止已接受的列表信封被误投影为空，并补齐 58 处相关中文类型 / 方法注释；最终 HAP 包含这些修改。本地提交 `ffcd934d`。

**Android 最终本地证据（2026-12-11）：** 耐久 pending / 原子替换 / 文件及目录同步的独立会话读闸已接入，存储失败闭锁；认证恢复和用户信息补读沿用同令牌归属，运行态投影及乐观播控不延长硬期限。最终列表在会话切换后明确回复认证错误；注销按实际已放置 ID 显式通知三类卡片重绘；概览标题不泄露旧服务器名；普通仪表盘关键接口失败仅标 stale，不覆盖原值或续期。`core-rust-bridge` **275**、`core-plugin-host` **138**、widget API 29 / 35 共 **62**、settings **140**，合计 **615 项**，失败 / 错误 / 跳过均为 0，APK 构建成功。最终日志 `/Volumes/DISK/TmpBuild/moviepilot-r06/android-r06-review-final/final-gradle2.log`；同目录 `evidence.json` 和复制的 XML 记录具体测试范围。APK SHA-256 `9bcc118d357a02f9b22b10408ff1598c8df6b0de55ef784951488d35be04a329`。新增广播测试第一次漏导入 `assertArrayEquals` 导致编译失败，补导入后完整重跑通过，保留失败日志。Robolectric 使用实际 `handle`、Preferences 与 Receiver 分派，只在 Glance 长驻渲染边界隔离系统任务，不能当作桌面 UI 验收。本地提交 `3cb1bcab`。

iOS 独立缺陷 B16 已通过最终夹具 UI 回归 **1/1**，验证约 10 秒后台服务刷新、离页 / 后台轮询停启、失败缓存及重试；摘要为 `/Volumes/DISK/TmpBuild/moviepilot-r24/ios-retry/smoke-followup/summary.json`。真实 3001 UI **1/1** 通过，验证周期刷新、Tab 返回及前台恢复；摘要为 `/Volumes/DISK/TmpBuild/moviepilot-r24/ios-live-dashboard-final/summary.json`。测试 Runner 已改为使用专用内置模拟器缓存并结束清理，只向外置目录保留无业务内容摘要。无障碍刷新计数已隔离为 DEBUG 显式验收开关，最新测试包再次通过真实 3001 UI **1/1**，最终摘要为 `/Volumes/DISK/TmpBuild/moviepilot-r24/ios-live-dashboard-a11y-final/summary.json`；本地提交 `541243f8`。`Invalid frame dimension` 警告仍交 R22 定位。B16 与 R06 桌面卡片身份合同分别记证；实体 iPhone 验收未完成。

**设备边界：** 先前 R06 APK 已安装到 Android API 35 `emulator-5580`，并建立端口映射；用户选择暂缓 Android 设备验收，尚无本轮卡片登录 / 注销 / 换账号的 UI 验收。真实 3001 当前认证可用，不能再把早期密码拒绝记为现存阻塞。iOS B16 已有模拟器夹具及真实 3001 UI 通过，R06 桌面卡片设备流程与实体 iPhone 仍未验收。主机已安装 HarmonyOS API 26.0.1 模拟器，本轮启动到锁屏，但 `uiLayout` / `fill` 返回 `HDC not connected`；已知 SDK 目录未找到 `hdc`，项目也没有签名配置，因此 HAP 未安装、交互未验收。任务启动的模拟器已停止并复核。R06 保持“本地验证通过，待设备验收”；设备上仍须覆盖放置卡片、普通失败、注销、换实例 / 账号、进程重启与过期。未推送、发布或部署。

## R07 业务与设备桥契约基础

**初始缺口：** `shared/contracts/plugin-host-bridge-v2.json` 是协议目录，不能验证单条消息的参数和结果。Rust SSE 只分帧，事件消费仍散落于三端页面；Harmony 使用默认 `event = "message"` 优先于 `data.type`，会与后端主要使用 `data.type` 的帧不一致。现有源码字符串断言不能证明平台实际消费语义。

**实施边界：** 保留桥协议 major 2，新增可验证的消息封套、逐方法设备参数 / 结果 / 事件、Agent 会话与设置结果 Schema，以及独立预期输出的共享黄金夹具。Schema 必须覆盖注册表全部方法，不能用自由对象代替具体定义；未知参数、未知事件、取消、失败及部分支持必须有明确结果。AI 附件 32 MiB 与设备桥 Base64 15 MiB 分别定义。确需改变旧字段含义时联动 Frontend SDK 与插件壳构建链路，不直接编辑压缩产物。

**可独立验证的实施顺序：**

| 子项 | 实现与验收 | 依赖 / 完成边界 |
| --- | --- | --- |
| R07a 机器合同与夹具 | 使用标准 JSON Schema 校验器检查 Schema、正反例、方法覆盖与夹具身份；确定性同步测试资源并接入现有同步 / CI 门禁 | 合同基础可以先交付；不代表 E03 或平台消费已完成 |
| R07b Agent 消费适配 | 从真实页面 / Repository 抽取并接入生产解析与状态归约器，三端执行同一黄金动作序列；覆盖 SSE 事件选择、完整消息替换、choice / callback / 历史 / 附件与 processing 状态 | iOS / Android / Harmony 都必须运行真实适配器；不能只证明 Rust 分帧成功。完整页面交互与恢复设备验收仍属 R08 / R09 |
| R07c 设备桥适配 | 原生 handle 实际调用参数 / 结果适配器；保留兼容能力数组，新增按方法和参数的 supported / partial / unsupported / unavailable 报告；权限与平台支持分别表示 | 黄金用例运行真实适配器并注入系统边界。C01 分享结果适配本地验证通过；C02 `device.notify` 代码已保存，本地 App / Web 门禁通过，系统设备验收及本批远端交付待补；当前转入 C03 / C04 选择器参数、读取和请求归属。音频与保存目标仍待后续；具体驱动与设备验收保留在 R20 / R21。不能把单项完成扩展为 R07c 完成 |
| R07d 设置结果与汇总门禁 | 同一夹具作用于 R02 已接入的真实设置消费逻辑，覆盖未知读取、合法 null、部分保存和成功基线推进；校验三端资源没有漂移 | 子项全部有代码与相应证据后才可把 E03 标为本地实现完成；未符合项不得 skip / xfail 后计作通过 |

**事实依据：** 后端 `app/api/endpoints/agent.py` 的 `_build_web_agent_sse`、`app/schemas/agent.py` 与 `app/application/messaging/agent.py`。无名帧以 `data.type` 分派，命名保护事件、`[DONE]`、坏 JSON 和未知事件分别处理。`message_update.target_message` 是完整替换（包含空正文、身份、附件、工具与有序片段）；重复回调 `already_selected` 只能恢复反馈，不能再次续发。选择卡保留按钮行、描述和选择状态，后台处理状态要有真实恢复动作。上述合同必须以源代码生产者与实际消费测试核对，不能以本文声明代替实现。

**R07a 本地证据（2026-12-11）：** 5 份 Draft 2020-12 Schema、273 个独立正反例、12 条动作序列，覆盖兼容目录的 37 个设备方法与 12 个事件。复核补正服务端生成附件大于上传 32 MiB 限制的合法形状，以及实际 SDK / 原生宿主的挂载、动作、宠物状态字段；拒绝重复 JSON 键、非有限数字、失效 / 远端引用、方法目录漂移和关键域 / 序列丢失。最终 Python 工具 99 项通过；此前 SwiftPM 既有 Swift Testing 518 项与 XCTest 29 项通过，最终共享资源加载 1/1 通过。Swift 严格格式、Ruff、sync-all 与 diff 检查通过。全量 Python 日志仍有 HTTPError ResourceWarning 和合成缺失插件 git fatal，测试结论 OK；未将这些输出当作产品失败或零警告。证据 `/Volumes/DISK/TmpBuild/moviepilot-r07a/evidence.json` 含源文件摘要与日志。机器校验不执行平台动作序列，R07b/c/d 与设备验收仍未完成。

**R07b 的首个可独立实施边界：** 先在 iOS 完成保真消息模型、服务端身份绑定、完整目标替换与历史读取 / 编解码，形成 R07b1；Android / Harmony 对应适配及全事件序列随后实施。本步不宣称 R07b 全部完成。Core 模型直接成为 Store 的消息状态，旧正文 / 工具分支继续修改同一模型，不能增加另一套可写投影。界面行 ID 保持稳定，单独保存服务端 wire ID；`start.assistant_message_id` 绑定后，后续带服务端 ID 的事件和 `target_message.id` 均定位正确消息。缺失目标返回明确恢复信号，不改当前卡片充数。

**R07b1 验收设计：** `message_update` 的空正文和空集合真实清除旧内容，显式空 `segments` 不被兼容重建；role / createdAt、选择快照和 steering 关联沿用原目标，不被替换帧改写。历史读取与编解码保留 status、createdAt、选择及选择快照、steering ID、附件摘要与路径、有序片段；合法空历史与读取失败区分。处理中历史暂为空时保留同会话本地消息。流回执绑定运行身份，取消 / 换会话后不能改新运行。以新增六条身份 / 替换 / 历史子集黄金序列执行真实 Core 逻辑，并编译实际 Store 接线；已有六条完整 Agent 序列保留，待后续事件迁移逐条验收，不能记作 skip 后声称全部通过。完整 callback、保护通道、steering 主流 / ACK、processing 恢复及设备交互仍需后续实际实现和验收。

**历史落库边界与后续缺陷：** 后端后台流先发布 `done` 再追加历史，普通 append 实际为列表扩展，完整 `PUT /display` 又没有版本条件；因此 start 或流末自动整段回写可导致重复或覆盖新结果。R07b1 删除这两类客户端自动回写，由服务端保存成功轮次，Core snapshot 仅为纯编解码能力，不宣称已执行写入。不能以延迟或一次 `is_processing=false` 读取替代写入版本条件。只读核对还发现传统流中断前未保存本轮、传统 `message_update` 追加而不更新旧目标、追问 ACK 后未 applied 即停止 / 异常可能丢历史，以及当时 iOS 把本地 sending 时的请求固定当短 ACK 而遗漏服务端完整流回退；其中 iOS ACK / 完整流分类已由 R07b2 修复并经实际 UI 验证，后端持久化缺陷仍属 R07b 后续与 R08 / R09 恢复验收。处理中非空旧历史仍可能覆盖本地未落库轮次，当前空历史策略不代表完整恢复已完成。公共生成附件可能大于上传上限，现有下载消费的上限也须在附件消费子项独立对齐。

**R07b1 本地证据（2026-12-11）：** Core 规范模型直接接入页面；六条子集动作和八个额外回归函数执行生产适配器，SwiftPM 全量 Swift Testing **528 项**与 XCTest **29 项**通过。共五份 Schema / 273 正反例 / 18 序列通过机器校验；Python 工具最终 **111 项**通过，其中 API-only 夹具 33 项、真实服务运行器的合成边界 24 项。App / Widget / UI Runner 批量构建成功，严格 Swift 格式、SSOT 和 diff 检查通过。iOS 26.1 专用模拟器的历史目标替换与迟到 bootstrap 两项通过；原有流式 / 历史回归经夹具补齐同工具 `running → done` 生命周期后 **1/1** 通过。第一次入口因休眠按钮中心在屏幕外失败，测试改为点击实际可见热区；第一次工具回归因夹具只发 `done` 被既有消费者丢弃，已保留失败摘要，终态先到的生产归约仍交后续完整事件子项，不以改夹具声称该缺陷已修好。

**真实服务与证据范围：** 本机 3001 的已有已结束会话经原生登录、历史列表和消息恢复 **1/1** 通过；只读预检列出五条会话、读取两条详情，未发提问 / PUT / 删除，也不代表真实流式或进行中恢复通过。摘要 `/Volumes/DISK/TmpBuild/moviepilot-r07b1/live-history/summary.json` 仅含计数和布尔，原始登录活动、截图与结果包已销毁。模拟器三项通过分属 `ui-final-summary.json`（两项通过、一项早期失败）和 `ui-basic-retry-summary.json`（受影响项重跑通过），不能把前一个运行说成整组全绿。外置目录同名日志、`swift-full.log`、`python-final.log`、`evidence.json` 记录来源与摘要。仍有 `Invalid frame dimension` 与 `Publishing changes from within view updates` 运行警告，后者在发送按钮操作内复现，宠物 `updateUIView → thinking → playAction` 同步发布两属性是强候选，结果包栈无符号、尚未确认根因 / 运行基线；取证 `r22-publishing-warning-review.json` 已保留，R22 必须处理；没有零警告或实体 iPhone 验收结论。R07b/c/d 及 E03 仍保持未完成，未推送、发布或部署。

**R07b2 实施合同：** 在既有 Core 规范消息模型上完成 iOS 全事件归约，Store 只负责网络效果和发布状态，删除页面第二套 JSON 事件分派。每个请求单独登记作用域、会话、助手与用户回显身份；控制响应头决定主流或 steering ACK，不能用发起时 `isSending` 推断。ACK 必须读取到 queued / done，不建助手、不结束主流；无 ACK 头的完整流回退可与旧流交错存活。工具优先按显式助手身份及本请求 owner 定位，完成本次运行不能改历史同 ID 工具或其他流。

**R07b2 回调与保护边界：** callback 数据严格解码并校验会话 / 卡片，进行中和已发出的本地事务防止重复续发；`already_selected` 恢复完整选择反馈，续发携带 `echo_user=false` 和原来源信息。HTTP 200 的业务失败已有 APIEnvelope 拦截，新增实际 Store 回归证明其零续发，不误报为新缺陷。保护内容保存于独立不可编码的内存展示区，纯文本显示、无普通复制 / 导出入口；离页清除并拒绝迟到保护结果，普通流继续。明确区分 done、错误、取消与无终态 EOF。完整事件黄金序列经真实生产分帧 / 归约器执行；实际 UI 覆盖回调失败、重放、迟到，ACK / 主流回退及混合保护正文。后端历史原子落库、Android / Harmony 消费及实体设备验收仍属后续子项，不以本叶代替。

**R07b2 基线：** 保留 R07b1 本地提交 `8ce608f3`；获取的 `origin/v2` 为 `c9b5d8ed`，无冲突合并为 `0d4be38a`。上游 Android 订阅模块 48 项单测、生产及 instrumentation 源码编译、模块 lint 通过，设备测试未运行。16 条 lint 警告指向合并前已有源码行或未改依赖，逐项来源保留在 `/Volumes/DISK/TmpBuild/moviepilot-r07b2/upstream-android/evidence.json`，不作零警告结论。未推送、发布或部署。

**R07b2 本地验证：** 生产 Store 已统一消费 Core，独立请求登记、ACK 真实头分类、applied 稳定用户身份、迟到工具归属、同会话 callback 保留与明确取消状态已接线。十条完整事件序列经实际 APIClient / URLSession / SSE 分帧运行，六条身份历史子集继续回归；最终 SwiftPM 全量 Swift Testing **550** 项与 XCTest **29** 项通过。五份 Schema / **278** 正反例 / 22 序列机器校验通过，含 applied 必需用户回显及 continuation 的条件；Python 工具全量 **119** 项通过，Schema 条件补齐后合同专项 **18** 项再通过。严格 Swift 格式与资源同步通过。App / Widget / UI Runner 最终批量编译通过，日志明确包含新校验文件。

**R07b2 页面证据：** iPhone 17 / iOS 26.1 专用模拟器首批 **13/13** 通过（callback 失败 / 双击 / 迟到 / 传统来源保留，同会话刷新、停止、ACK、完整流回退、保护离页、历史替换和启动代次）；该批编译早于严格字段校验补修。补修后重新批量编译的 **5/5** 通过（畸形 steering 无部分修改、ACK、完整流回退、历史替换、保护通道）。两批各自零失败、零跳过；共 14 个不同用例，不能称 18 个不同用例或 14 项均在最终构建重跑。结果摘要、命令、源码及日志摘要位于 `/Volumes/DISK/TmpBuild/moviepilot-r07b2/evidence.json`；结果包迁至同一外置目录，内置任务缓存和一次性临时目录已清理，只关闭专用设备，保留其他设备与用户状态。两批仍分别有 13 / 5 条 Invalid frame dimension 与 9 / 5 条 Publishing changes 运行警告；按 R22 独立处理，没有零警告结论。本叶没有新增真实 3001 流式、callback 或保护验收，也没有实体 iPhone 证据。

**复核修正与恢复边界：** 独立复核实际复现的已知事件坏字段被默认值接受、steering 解码前结束旧助手，现以完整预检 / 嵌套预解码及提交保护修复；29 种坏帧分别作用于空 / 已有消息并验证消息不变，实际页面坏 steering 也有通过证据。静态对照后端合法 error / thinking / tool / 替换 / 附件生产端，没有已确认误拒。callback 续流失败后的显式重试仍需后续恢复子项：本地已消费效果后无重试入口，而服务端 `already_selected` 指执行领取，明确拒收可归还领取；网络中断又可能只是失去回执、后台已运行。因此不得简单自动重发或释放本地效果，也不能把重新读取历史称为已支持重试。传统 original_chat_id 的本轮 UI 只证明保留服务端返回值，真实历史来源获取仍需后续补齐。后端历史原子落库、处理中非空旧历史合并、Android / Harmony 消费及设备验收仍未完成。

**R07b3 实施边界：** 拆为可独立验证的 R07b3a 传输基础与 R07b3b 规范会话 / 实际页面消费；R07b3a 与 R07b3b1 的规范状态 / codec / 回调核心已本地验证通过。R07b3b2 已单独接入真实 Repository / 页面并完成本地主机回归及构建验证。完整后台恢复、系统内容操作与后端持久化仍由后续子项承担。无可安装设备 / 签名时继续生产代码和主机验证，HAP 编译不能计作设备 UI 验收；Android 设备验收保持用户明确暂缓。

**R07b3a 实施合同与结果：** `NativeRcpTransport` 的 POST SSE 使用实际 `NativeSseParser`，保留 event / data / id / `[DONE]`、正文空白和多行 data，处理任意 UTF-8 字节分块、跨块 CRLF、心跳与 EOF 尾帧。默认 `message` 作为传输元数据保留，不在传输层代替业务 `data.type`。每个请求传递实际大小写无关的 `X-MoviePilot-Agent-Control`，新增独立取消句柄并保留 Promise 兼容入口；会话撤销、消费者异常与网络错误统一结算，迟到帧 / Cookie 不污染新会话，资源仅释放一次。帧上限为 1,048,576 个 UTF-16 单元，累计响应上限为 8 MiB 字节，错误样本仅保留前 4096 字符。头前正文使用受累计上限约束的临时缓存，确认 SSE MIME 后再交付；这是对未承诺回调顺序的防御，不是逆序设备观察。

**R07b3a 本地验证（2026-12-11）：** 分帧 12 项、传输 18 项、会话代次 22 项专项先通过；头前正文补修新增 2 项回归后，最终 Node 全量 **264/264** 通过，0 失败、0 跳过，执行生产解析器与 Transport，仅替换系统 HTTP / UTF-8 ABI 和凭据边界。最终 HAP 编译及包结构、Rust 库、共享资产与版本校验通过；五份 Schema / 278 正反例 / 22 序列机器校验、SSOT 同步检查通过。独立复核确认 EOF 尾帧消费者切换账号时返回 0 符合代次撤销约定，认证失效回调切换账号仍保留原 HTTP 错误；超限错误流在同块 / 分块时已交付帧数量可不同，但均明确失败，不声明错误流具有相同交付前缀。

**R07b3a 平台与页面边界：** 本机 SDK 声明及两代 OpenHarmony 固定源码表明，正常传输完成先发 `dataEnd`，随后 Promise 才交付 HTTP 状态码；`headersReceive` 没有可靠数值状态。传输层按 `Content-Type: text/event-stream` 实时交付，普通 JSON / HTML 不回退为对话正文，最终非 2xx 明确失败；但非 2xx 若也声明 SSE MIME，状态码获知前可能已经交付帧，不能宣称所有 HTTP 错误都在首帧前拦截。这是公开原生实现证据，不代表当前 HarmonyOS 系统镜像的设备观察。现有页面默认 `message` 优先于 `data.type`、JSON 失败后拼原文、callback 仅看 HTTP 成功等消费问题仍在，留给 R07b3b；传输保真不代表页面的全事件、停止、回调、保护或恢复已经修好。

**R07b3a 警告与验收范围：** 最终构建仍有 **219** 条警告：218 条与 R06 的源码及消息匹配，1 条按同等逻辑人工映射，均有解释但未修复，留在相应后续整改与 R22 门禁；不能声称零警告或旧系统兼容已验收。未配置签名，HAP 仅为未签名构建产物，本叶没有安装、设备 UI 或真实本机 3001 流式验收。总证据索引位置为 `/Volumes/DISK/TmpBuild/moviepilot-r07b3a/evidence.json`，对应 `node-final.log`、`build-final.log`、`hap-verification.log`、`warning-review.json`、`review/evidence.json` 与 `http-lifecycle-review/evidence.json`；保留解析夹具初次失败及补修前后记录，不以最终通过覆盖历史失败。

**R07b3b 分阶段实施合同（核心及接线本地验证通过，设备待验收）：**

- **R07b3b1 核心：** 已形成独立可测的单一规范会话状态、codec 和回调核心，执行共享黄金动作；R07b3b2 再让实际页面直接消费生产归约器的同一份状态；界面行身份与服务端 wire 身份分离，不增加第二套可写正文 / 工具投影。历史编解码保留完整字段、合法空值与失败状态，`message_update` 的空正文 / 集合真实替换旧目标，有序 segments、工具、选择、附件、thinking 与来源不丢失。
- 实际网络帧进入同一严格解析 / 归约入口：默认 `message` 读取 `data.type`，命名事件、未知事件、坏 JSON 与已知坏字段分别处理；错误不能拼作公开正文，也不能留下半次状态修改。共享黄金动作必须执行这个生产归约器及实际页面接线，不能只验证分帧或源码字符串。
- **R07b3b2 接线：** 单独接入真实 Repository / 页面，消费已经验证的同一核心；页面使用 R07b3a 的独立请求句柄，绑定实例 / 账号 / 会话 / 运行代次；切会话、离页、停止及迟到回调不得修改新状态。真实控制响应头决定 ACK / 主流，queued / applied 的用户回显与 continuation 按稳定身份定位；done、错误、用户取消、代次撤销和无终态 EOF 各有准确结果。
- 选择回调校验真实业务回执与会话 / 卡片归属，保留按钮行、描述、选择状态及原来源；双击、重放 `already_selected` 和迟到结果不能重复续发，续流保留 `echo_user=false` 等实际字段。明确拒收与回执丢失不能一律自动重试，完整恢复另行验收。
- 命名保护事件只进入独立、不可持久化的内存展示区，以原生纯文本渲染，不进入普通复制 / 导出；离页清除并拒绝迟到保护内容，普通流继续。生产归约、选择效果、实际页面生命周期与渲染分别提供主机回归及可用设备证据；没有签名 / 设备时继续保留待验收，不能提前标完整 Agent 或 E03 完成。

**R07b3b1 本地验证（2026-12-11）：** codec **11** 项、边界 **93** 项与序列运行器 **17** 项通过；共享 **16** 条黄金序列的网络事件经真实 Transport 分帧进入规范归约器，callback 动作直接调用生产 `applyEnvelope`，没有经过 HTTP Repository 回调入口。Node 全量当前最终日志为 **385/385**，0 失败、0 跳过。同时拒绝活动请求复用已有助手行身份，补充两项回归，避免旧请求关闭新回复。三个新模块由 Index 导出进入真实 ArkTS 编译；首次 HAP 因 **27** 处 ArkTS 静态规则错误失败，批量修正后未签名 HAP 构建通过。构建 **219** 条警告与 R07b3a 的源码路径、行列及消息完全匹配，已有来源解释但未修复，不作零警告结论。总证据索引位置为 `/Volumes/DISK/TmpBuild/moviepilot-r07b3b1/evidence.json`，保留最终 `node-identity-final.log`、`build-identity-final.log`、初次失败 `build-first.log` 与 `warning-review.json`，不以通过覆盖初次失败。

**R07b3b1 当时验收边界：** 规范核心尚未接入真实 Repository / 页面，默认事件选择、坏 JSON、callback 与保护的现有页面问题不能据此标为已修。R07b3b2 接线、处理中非空旧历史与本地未落库轮次的合并、真实本机 3001 流式 / callback / 恢复及设备交互仍未验收；R07 / E03 保持未完成。未推送、发布或部署。

**R07b3b2 接线实现（本地验证通过）：** Repository 按认证代次复用一个会话 Controller，Controller 只有 `adapter.messages` 一份普通消息状态；页面观察包装只保存稳定 `uiId`、该规范对象引用与刷新序号。Repository 复用既有认证 / 同源 Transport，严格读取历史与完整 callback 信封，客户端不新增展示历史自动 PUT。每次发送独立登记请求与取消句柄，真实控制头决定 steering ACK，坏 JSON / 合同事件终止所属请求，不原文公开。切会话、新建、停止与认证变化撤销旧请求；普通离页取消订阅并清空保护内容，普通流可继续。历史读取使用独立代次，禁止借 SSE 请求伪造 busy / done；活动流或期间本地消息变化时拒绝旧历史覆盖，完整非空历史合并仍属恢复子项。回调经生产 HTTP 入口预检，业务失败不选中，只有首次领取的效果发送 `echo_user=false` 续流。页面按 segments 渲染正文 / 工具，展示完整选择布局与结果，保护通道用独立纯 Text，不进入复制 / 历史。主机回归须经过实际 Controller、Transport 和 Repository 方法；HAP 及可用设备 / 真实 3001 另计，不能相互代替。


**R07b3b2 本地验证（2026-12-11）：** 最终 Node 全量 **503/503**，0 失败 / 跳过 / 取消；其中新增 Controller **45**、Repository **43**、页面事件 / 展示键 **23**、历史上下文 **7** 项。Controller 回归走真实传输，REST 使用 service seam；Repository 回归运行生产 Repository / Transport / codec / callback，两个组合用例另接实际缓存 Controller，验证完整历史 → HTTP callback → 唯一续流以及认证撤销。页面用例保留真实事件 / 上传 / 录音生命周期方法、移除 ArkUI DSL；两项展示缓存用例执行生产内容键策略，不能视作真实 ArkUI 重绘。旧认证 / 通行密钥测试只扩展生产模块加载白名单，既有断言保留。五份 Schema / 278 正反例 / 22 序列 / 37 方法 / 12 事件及 SSOT 同步检查通过。

**R07b3b2 复核修正与构建：** 先通过红色回归确认并修复停止在途时同会话重发、切走再回同会话绕过停止，以及迟到历史恢复 processing；停止门禁按服务端会话登记，成功 / 合法 `stopped=false` 均保留最新状态。离页上传 / 录音不留 busy，删除会话不冒充选择会话且保留业务失败，真实后端 `selected_value=option.value` 与回调编码独立；共享夹具红色回归后修正高亮，唯一标签高亮，同名歧义只保留明确结果文字。只读评审从实际 ArkTS 生成代码发现内层固定键捕获旧普通 DTO，补为正文 / 工具 / 卡片 / 附件完整内容键，保留外层消息 `uiId`。首次 HAP 的两处实际 ArkTS 错误（任意类型 throw 与不支持的事件方法）已修；最终未签名 HAP 构建及包结构 / 版本 / Rust 库 / 资产校验通过。仍有 **219** 条警告，与 b3b1 的源码路径和消息数量对应，行号偏移有映射，均已有解释但未修，不作零警告结论。证据索引为 `/Volumes/DISK/TmpBuild/moviepilot-r07b3b2/evidence.json`，最终日志 `node-choice-final.log` / `build-choice-final.log`，保留旧测试加载失败、一次反馈断言不匹配、首次 HAP 失败、停止竞态红色记录及渲染补修前后生成文件。

**R07b3b2 验收边界：** 本叶没有签名、HDC 安装、ArkUI 真实显示或真实本机 3001 流式 / callback / 恢复验收。完整非空旧历史与未落库本地轮次合并、callback 效果丢失恢复仍属 R08 / R09；会话 / 指令目录失败返回空列表、生成附件超过当前 32 MiB 下载边界留后续整改。页面不自动 PUT 展示快照。HTTP 状态末尾才可知的已记录平台边界不变。R07 / E03 和总目标保持未完成，Android 设备验收按用户选择暂缓；未推送、发布或部署。

**R07b4a 当前实施合同：** 先在 Android `core-rust-bridge` 建立规范模型 / 严格 codec、单一状态归约与回调事务三模块，保留 wire `id` 与稳定 `uiId`、小数 `createdAt`、六字段完整替换、显式空集合、有序 segments、真实 steering 头、终态差异及独立保护通道。所有已知帧先完整校验再原子应用；拒绝旧归属和助手身份复用。callback 消费完整 HTTP 业务回执，单次续发保留 `echo_user=false` 与来源类型。执行现有共享 **16** 条黄金序列及边界回归，网络动作经过真实宿主 Rust SSE parser；不新增夹具副本。R07b4a 的核心本地通过不能代表 Repository / Compose 已消费，R07b4b 必须继续接入真实 HTTP、认证代次与页面、去除旧可写投影与错误自动快照写入。Android 设备暂缓不影响代码整改。



**R07b4a 本地证据（2026-12-11）：** Android 新增规范模型 / 严格 codec、单一归约器与完整 callback 事务核心。初轮聚焦 73 项、桥接全量 348 项通过；独立复核发现重复 runId / beginRun 未取消旧展示、显式外来助手 ID 的 done / error 可误关闭请求，四项回归先全部失败，补修后桥接 352/352；再发现显式空白助手 ID 被误当省略，新增 11 类已知事件原子拒绝回归先红后绿，最终桥接 **353/353**（29 套件，零失败 / 错误 / 跳过）通过，其中 codec 13、callback 20、adapter 29、共享序列 16。16 条共享序列的网络动作通过真实宿主 Rust SSE parser；codec 逐 ID 核对 26 个相关共享用例，callback 解码覆盖 7 个用例及 1 个请求用例。共享资源摘要一致，sync-all 与合同校验（5 Schema / 278 例 / 22 序列 / 37 方法 / 12 事件）通过。四个身份 / 退役红色回归及一个空白身份红色回归、最终 XML、源文件摘要与已有 overridePathCheck / ndk.dir 警告保留在 `/Volumes/DISK/TmpBuild/moviepilot-r07b4a/evidence.json`。本机测试使用外置 init script 选择 NDK 27.2，不证明规定 NDK 27.0 的 APK。

**R07b4a 当时验收边界：** 核心当时尚未接真实 Repository / Compose；逐字符调用 Rust String 接口不证明 HTTP UTF-8 字节解码、响应控制头、OkHttp 取消或设备显示。当时未构建 APK、未运行设备交互，Android 设备按用户选择暂缓。非空旧历史合并与回调丢失恢复仍待 R08 / R09。复核另发现 iOS / Harmony 请求替换及终态身份具有同类风险，callback 显式 null 清除语义也有差异，登记 R07b5 三端收口；不因 Android 核心通过就宣称其余平台已修。R07 / E03 保持未完成，未推送、发布或部署。

**R07b4b 当前实施合同：** 将同一规范核心接入实际 Repository、认证快照与 Compose 页面。HTTP 层保留系统处理进度 SSE 兼容入口，新增真实控制头、首帧前 HTTP 状态 / MIME 门禁、真实 UTF-8 解码、独立 Call 取消和 Rust parser 释放。Repository 以不含凭据的认证代次固定所有请求归属，同身份重登也撤销旧结果，资料水合保持代次。Controller 串行拥有唯一消息状态、完整 callback 事务、停止在途登记、迟到历史与保护显示资格；页面直接读取该状态，以稳定 uiId 和明确 revision 刷新，不维护另一份可写 DTO，不自动 PUT 展示快照。保护内容仅独立纯文本展示，离页清除并拒绝迟到内容。组合回归必须执行真实 Repository / HTTP / Controller，不以源码字符串断言代替；编译、相关单测、Lint / APK 与 Android 设备证据分别报告。该叶本地通过后才进入 R07b5。

**R07b4b 本地证据（2026-12-11）：** 规范核心已进入实际 Repository 与 Compose；旧有损历史 DTO、Pair 回调、HTTP 成功即停止成功和自动展示 PUT 均已移除。实际 Repository / HTTP / Controller 组合验证完整历史、来源类型、回调单次续流、认证水合与同身份重登拒绝。真实 OkHttp 字节经过 UTF-8 解码及 Rust parser，覆盖状态 / MIME、控制头、EOF、独立取消、multipart 与下载完整性。两项已知别名停止绕过、一项停止后别名迁移不清理，以及两项规范目录 / 多停止合流回归先红后修；停止登记按规范会话合并 marker 集合，每份回执只释放自己的资格。页面直接读唯一规范对象，稳定 uiId 加 revision 驱动重绘；系统选择器短暂后台可返回原会话，离页、认证撤销、切走再回同 ID 均拒绝旧结果，合法 start 别名规范化不丢附件，随机空草稿不再被当成已保存历史，目录失败与空目录区分且不会因后台卡加载。

附件跨源只去 Bearer 仍会让同主机不同端口携带资源 Cookie；实际回归已复现后补修为公开模式隔离 Bearer / Cookie / CF 及外部 `Set-Cookie`。首次用例主机名也发生变化而误绿的记录保留；修正同主机不同端口后先红后绿。新私有下载测试又暴露 OkHttp 覆盖手动 CF Cookie，现用下载请求专用 CookieJar 保留完整 Cookie 与服务端续签；其他网络入口的同类问题进入 R07b5a，不宣称已统一修复。

最终九模块 **908/908**（83 套件，零失败 / 错误 / 跳过）通过，其中桥接 **423**、Controller **35**、真实传输 **23**、Agent 页面辅助逻辑 **17**；实际 Repository 新增 12 项计入其全套 126。Agent 页面回归已加入既有 `build-android.sh` 门禁。`app:lintDebug`、`app:assembleRelease`、APK 包及 `apksigner` 校验通过，arm64 APK SHA-256 为 `2d4fc3a1fa22151f1cc4fd23ea1228be0aa63f9eecb19a03d877fe003b06d81c`，本地 Debug 证书签名，不作为正式发行包。Python 工具 **132**、共享合同 **278 例 / 22 序列 / 37 方法 / 12 事件**、SSOT 均通过。证据索引 `/Volumes/DISK/TmpBuild/moviepilot-r07b4b/evidence.json` 保留最终 XML、失败记录、日志及包摘要。16 条编译警告定位均为未修改源码；Lint 仍有 **778 Warning / 1 Hint**，均未定位至本叶修改文件，R22 继续处理；Python 资源警告及预期缺插件 stderr 仍保留，不能称零警告。

**R07b4b 验收边界：** 本机使用外置 init script 选择 NDK 27.2，未验证规定 NDK 27.0 的环境；没有远端 CI 证据。主机辅助回归与 APK 不证明 Compose 真实显示、系统文件选择器或设备录音，Android 设备验收按用户选择暂缓；本叶未做真实 3001 Agent 流式 / callback / 恢复验收。完整非空历史合并、callback 效果丢失恢复、生成附件超过 32 MiB 和实际保存 / 导出仍待 R08 / R09。R07b5a 继续处理认证 Cookie / CF，iOS / Harmony 身份及 null 差异分别由 b5b / b5c 收口。R07 / E03 及总目标未完成，未推送、发布或部署。

**R07b5 后续分解合同：** 三个叶子分别收口，R07b4b 本地门禁通过后只激活一个；不重复已完成的核心 / 接线回归，也不把未验收平台算完成。

| 叶子 | 必须交付的行为与证据 | 依赖与状态 |
| --- | --- | --- |
| R07b5a Android Cookie 归属与 CF 兼容 | 真实 REST / SSE / multipart 请求同时保留资源及 CF Cookie；按既有认证代次和实例边界固定请求 Cookie 归属，实际回归核对同身份重登、换实例、迟到 `Set-Cookie`、公开请求及 Cookie 导出。不得另建认证逻辑。先验证旧认证迟到写入风险，再按证据修复，不能直接把风险描述当已确认漏洞 | 本地门禁通过；24 项新增真实回环 HTTP 回归，九模块 941 项通过，细节见下。设备按用户选择暂缓；原生导出通过不能代替插件隔离容器端到端验收，容器接同一资格列入 R07c |
| R07b5b iOS 消费身份与 null 收口 | 重复运行身份 / beginRun 必须退役旧展示，显式外来终态不能关闭当前请求，callback 显式 null 必须清除旧字段；实际生产消费器回归和受影响模拟器路径验收 | 本地验证通过，10 个不同夹具 UI 通过证据及真实历史 UI 1/1，首批超时与警告保留；真实流式 / callback、实体设备和远端 CI 未验收 |
| R07b5c HarmonyOS 消费身份与 null 收口 | 同类请求退役、终态身份及 callback null 语义与共享合同一致；真实生产 Controller / Repository 组合回归、ArkTS 编译与 HAP 校验，设备边界单列 | 本地验证通过：592 项、ArkTS / HAP 校验通过；已有外置模拟器镜像和实例，但缺 HDC 与签名，安装 / ArkUI 及真实 3001 未验收 |
| R07b5d Android 外来终态组合消费 | `Controller.receive` 不能把 Adapter 拒绝的合法外来终态转为当前请求失败；保留恢复提示并继续消费自有后续帧，结构错误仍明确终止。经实际 Repository / SSE 组合验证，不能只测 Adapter | 本地验证通过：955 项、Lint / APK 与签名校验通过，设备继续按用户选择暂缓 |
| R07b5e iOS / Harmony 显式 ACK 兼容 | 合法 steering ACK 没有普通助手，显式 done / error 必须只关闭自身；未拥有普通助手的直接 ACK 同样兼容，pending 已有普通助手不能借头绕过外来身份门禁 | 本地验证通过：Swift / Node / 工具回归、集中构建及 iOS 模拟器 5/5；真实 3001 / 实体设备、Harmony 安装和远端 CI 未验收。当前后端默认 ACK 省略助手 ID，不声称其默认路径必现 |
| R07b5f 后台任务状态恢复 | EOF / 坏结构仅证明本地流结束，后台状态须由绑定原认证 / 会话代次的权威详情确认；并行流、停止与迟到历史不能互相覆盖 | 代码、主机与集中平台门禁通过；iOS 专用模拟器 UI 1/1。Android 设备按用户选择暂缓，实体 iOS / Harmony 设备、Harmony HDC 与真实 3001 未验收；保持待设备验收 |
| R07b5g iOS / Harmony 初始助手空终态 | pending 请求预存当前普通助手但尚未登记 owned 时，首帧合法显式空正文 done 也应准确收口该助手和运行工具；不能只关闭请求 | 代码、主机回归与本轮集中平台构建通过：Swift 979 展开 / XCTest 29、Node 645；设备验收仍待补。保持省略 ID 的空 done 不造占位，Android b5d 对照已通过 |

**R07b5a 实现与本地证据（2026-12-12）：** 实际回环 HTTP 先复现资源 Cookie 覆盖 CF、同 Token 重登及实例路径 / 端口切换后的迟到续签，再将原生 REST、两类 SSE、multipart、文件下载、Coil 图片及播放 / 容器导出统一绑定原认证 Cookie 快照。HTTP 头部与流式 trailers 只能写回原代次；公开或已撤销请求剥离实例凭据，也不能使新登录失效。保留 Cookie 的域、路径、Secure、HttpOnly 和有效期，同名多路径按更具体路径优先。既有登录尝试独占候选 Cookie，成功才移交本事务最终有效值；失败 / 取消退役，不继承旧账号 Cookie，身份确认签发的合法 Cookie 仍保留。错仓库或错实例调用只拒绝，不撤销原合法尝试；资料水合保持 Cookie 代次。

新增 **24** 项真实 HTTP 回归（入口 6、生命周期 10、Repository 8）及既有取消 / 登录票据断言通过；最终九模块 **941/941**、86 套件，零失败 / 错误 / 跳过，桥接 456 项。`app:lintDebug`、`app:assembleRelease`、APK 与签名校验通过；Lint 仍为 778 Warning / 1 Hint，修改生产文件未产生新定位。arm64 APK SHA-256 `d7bb78e0b453023d416aee81281beb5ade948a90d9ad58832bc643fa4bbde39b`，本地 Debug 证书签名。共享合同 278 例 / 22 序列 / 37 方法 / 12 事件、SSOT 通过。早期全量测试暴露登录身份响应 Cookie 被误清，已修候选移交；随后同账号值相等的 StateFlow 对象引用断言错误已纠正，保留 Agent 代次和真实收发断言。失败日志与最终 XML 均在 `/Volumes/DISK/TmpBuild/moviepilot-r07b5a/evidence.json` 索引下。

**R07b5a 验收边界：** 以上是生产代码经过合成回环服务的验证，未做真实 3001 Agent 或 Android 设备交互；本次 3001 健康探测 8 秒超时，未擅自重启服务。设备验收按用户选择暂缓；原生导出不等同插件容器端到端。仍用外置 init script 的 NDK 27.2，规定 NDK 27.0 环境未验；本叶尚未推送或有远端 CI，首批 SHA `6bc63640` 的 CI 仅覆盖此前源码。R07 / E03 和 39 组总目标保持未完成。

**R07b5b 实现与主机证据（2026-12-12）：** iOS 单一消息归约器在复用运行身份时仅退役被替换请求的 streaming、thinking 和 running 工具；`beginRun` 退役全部运行，但保留独立选择事务与保护展示生命周期。显式外来 done / error 在任何状态提交前整帧拒绝，不关闭当前请求；start 拒绝不修改会话或通道。身份字段拒绝纯空白，合法原值精确保留。回执按字段存在性合并：缺省保留旧值、合法 null 清除、空串 / 空布局实际替换；来源 ID 与选择快照原样编码，最终卡片和续发载荷全部验证成功后才原子消费事务。

生产回归先复现运行残留、外来终态、start 部分提交及 null 丢失，再修复。最终 Swift Testing **570 个方法 / 942 个展开案**，另 XCTest **29 项**，均零失败 / 错误 / 跳过；真实 URLSession API 新增 null、缺省、空值三变体，覆盖标准 envelope 解码、生产卡片更新和实际 SSE 续发原始 JSON。初版三变体因测试夹具缺少 envelope 必填 `message` 而在解包前失败，不计作产品行为的先红证据；后续修正夹具并使用真实 SSE，没有放宽网络层。Python 工具 **136**、共享合同 **278 例 / 22 序列 / 37 方法 / 12 事件**、SSOT 与修改 Swift 的严格格式校验通过。模拟器集中构建通过，首批 UI **9 过 / 1 失败 / 0 跳过**：传统回调用例在登录准备阶段连续等待动画，超过 240 秒，未进入业务断言；同一构建单独补跑该项 **1/1** 通过。10 个不同场景均有通过证据，但不能称首批 10/10。新增外来 done、外来 error 与明确 null 传统回调三项在首批均通过。证据索引 `/Volumes/DISK/TmpBuild/moviepilot-r07b5b/evidence.json` 保留首批失败、补跑及完整结果包。

**R07b5b 真实服务与验收边界：** 此前 R03 安全模式测试后端 PID 6027 健康接口无响应，已核实唯一监听、目录、日志和 Codex 父链后停止；TERM 未退出，仅对该 PID 强制结束，确认退出和端口释放后按原安全参数启动 PID 84389。安全模式日志及 live / ready 200 已留证，后端代码与用户配置未修改。恢复后真实 3001 历史 UI **1/1** 通过：目录 5 项、读取 2 份详情，取得 2 条可见消息，经真实登录和历史入口恢复，未发送提问或写历史；只保留脱敏计数，原始登录活动结果已销毁。这不证明真实 Agent 流式 / callback / 保护交互已验收。两类 SwiftUI 运行警告（Invalid frame dimension / Publishing changes from within view updates）在 R07b2 同名双击用例日志已存在；本批 10 / 8 条、补跑各 1 条，生产源码根因仍待 R22，不能宣称已清除或发生率不变。存量编译警告和模拟器诊断收集的 `simctl` 查找错误亦保留；两次测试结果均已独立读取。当前代码尚无远端 CI / 实体 iOS 验收；R07 / E03 与总目标仍未完成。

**R07b5c 实现与本地证据（2026-12-12）：** Harmony 请求替换先检查开放助手身份冲突，再仅退役所属活动正文、思考与运行工具；`beginRun` 退役全部请求但不撤销独立 callback / protected 生命周期。显式外来 done / error 在任何通道或会话提交前整帧拒绝；Controller 保留恢复提示并继续接收自有后续帧，不能把 Adapter 的拒绝变成当前流失败。结构错误、真实 error 与无终态 EOF 仍结束所属请求。callback 仅在字段缺省时回退，合法 null 清旧值，空字符串与空布局实际替换；身份拒绝纯空白而保留合法原串。

新增 **89 项**回归（身份 56、字段存在性 16、codec 5、Controller / Repository 组合 12），包含旧实现失败及修复后通过日志；真实生产 Repository → Transport → Controller 组合使用合成系统 HTTP ABI，不是实际网络。全量 Node **592/592**，0 失败、取消、跳过；合同 5 schemas / 278 cases / 22 sequences / 37 methods / 12 events 与 SSOT 通过。ArkTS Release HAP 构建通过（62 项执行、91 项复用），219 条 ArkTS 警告按文件和内容与 R07b3b2 比对无新增语义警告。无签名 HAP 为 76,713,913 字节，SHA-256 `3b445ee3a9cd22ef2a97c974d19f40906ee05f683013bce299a831c1851ed848`；身份、版本 2.1.3、字节码、Rust NAPI 与资产校验通过。证据索引为 `/Volumes/DISK/TmpBuild/moviepilot-r07b5c/evidence.json`，全部构建缓存与产物位于外置盘。

**R07b5c 验收边界：** 外置 Harmony 模拟器镜像及实例存在，当前完整 SDK 与已检查 DevEco 位置没有 HDC，工程没有签名配置；因此未安装、未做 ArkUI 真实显示或真实 3001 流式 / callback / 恢复验收。先红阶段的预期纠正日志保留，不将错误测试预期记为产品缺陷。非空旧历史合并与 callback 效果恢复仍属 R08 / R09，本叶没有远端 CI。R07 / E03 和 39 组总目标保持未完成；未推送、发布或部署。


**R07b5d 代码与单测证据（2026-12-12）：** Android 显式 done / error 在任何 channel 提交前完整校验并只读核对精确 wire / assistant role / 本请求归属，拒绝后保持原消息与通道。Controller 对 recovery 仅显示固定恢复提示并继续实际收集，不置 failed、不关闭请求、不增加内容版本；真实 error、坏结构和未完成 EOF 仍准确收口。合法 steering ACK 仅在原通道不是 main、无拥有助手、无当前普通助手时豁免普通助手身份门禁；允许直接显式 ACK 与既有 ACK 终态，不造空助手或结束并行主流。合法显式空正文 done 仍登记初始助手再收口，不丢失 close 的副作用。

新增 14 个方法（Adapter 2、Controller 6、真实回环 HTTP 6），其中 HTTP 执行 11 个场景变体，经过真实 Repository / OkHttp / Rust parser / 缓存 Controller；以分阶段 socket flush、状态确认和实际 Call 观察验证恢复前不取消、自有后段继续、历史和并行不改。旧生产定向 16 项中 13 失败；中间修复的空正文 done 遗漏另有 1/1 红测，已修，不混记为旧产品缺陷。最终九模块 XML 为 **955/955**、86 套件、零失败 / 错误 / 跳过，桥接 470 项。完整 Gradle 在 Lint 阶段中断，已核实 PID 不在且 daemon 记退出，955 项 XML 保留；仅续跑剩余 Lint / APK 后通过，未重复已通过单测。Lint 仍为 778 Warning / 1 Hint，两个修改的生产文件没有新增定位；arm64 APK 111,925,043 字节、SHA-256 `37c23caf7da5bcde6cbb250e49a153e85858cc1b98cfd175093641b7b1afabc4`，版本 / ABI / 资产及签名校验通过，签名为本地 Android Debug。完整证据索引为 `/Volumes/DISK/TmpBuild/moviepilot-r07b5d/evidence.json`；代码提交 `6947f879`，当前无远端 CI。Android 设备依用户选择暂缓，本叶没有真实 3001 Agent 流验收。

**R07b5e 当前实施边界：** b5b / b5c 前置门禁误把没有普通助手的显式 ACK 视为外来终态；仅按 b5d 已验证四条件豁免真实 ACK，其他终态继续精确归属门禁且保持拒绝原子性。回归需覆盖 start 后显式 done / error、首帧直接 ACK、已有初始普通助手的 pending 反例、历史 / 并行快照和自有后续；实际 Controller / Store / 传输与 iOS 模拟器分别取证，不复用旧 UI 结果冒充本叶通过。后台任务处理另列 b5f，后端断线保留执行，不能以 EOF 清零服务端忙碌状态。

**R07b5e 主机证据（2026-12-12）：** 两端已增加四条件 ACK 豁免及普通终态的 assistant 角色检查。iOS 新增 4 个 Core 参数化方法（8 变体）及 1 个实际 URLSession / SSE / Adapter 方法（4 变体），先在旧生产代码取得行为失败；focused 86 个展开用例通过，全量 Swift Testing 575 方法 / 954 展开用例与 XCTest 29 项通过，0 失败、错误、跳过，严格格式校验和集中模拟器构建通过。Harmony 新增 34 项，旧生产 focused 26 失败 / 8 通过，修复后 34 / 34、全量 Node 626 / 626；ArkTS 编译、无签名 HAP 的版本 / 字节码 / Rust / 73 勋章 / 36 Logo 校验通过，219 条 ArkTS 警告的语义多重集与 b5c 相同。工具 Python 最终 137 项、共享合同和 SSOT 通过。iOS 26.1 / iPhone 17 独立模拟器页面 **5/5** 通过，含 4 个显式 ACK 变体与原有省略 ID 路径，结果包已独立读取；HTTP 尾部扣住时 Store 已消费显式终态并读目录，随后主流完成且停止按钮消失。页面没有逐项比较历史快照，该证明来自 Core / API 组合。成功结果无匹配截图附件，只保留实际结果包和日志，不声称额外视觉证据。Harmony 缺 HDC / 签名，安装、ArkUI 和真实 3001 未验收。初始测试中 JSON 编码键序导致的快照断言已改为严格结构值比较，单独保留首轮日志，不把该噪音计作产品缺陷；独立审查发现并收口了夹具 `[DONE]` 可能掩盖显式终态错误的问题，新页面用例扣住 HTTP 尾部，等待 Store 消费显式终态后读取目录，再放行主流。证据目录为外置 `moviepilot-r07b5e/`；未推送、无本批远端 CI、未发版。

**上游 #189 集成验证（2026-12-12）：** 已合并 `origin/v2` 的 `46ee422f`，本地合并提交 `6cda4c46`。保留 U03 的 Repository 按规范身份稳定去重、详情生命周期身份，以及上游音乐 UI 在筛选前生成的逐次出现 key；后者防御缓存或直接 DTO 中的重复项，不能据此声称原始重复项经过 Repository 后仍全部保留。构建脚本同时保留 Agent 与新增 Discover 门禁。合并后的十模块 **967 项 / 87 套件，0 失败、错误、跳过**；Discover 新增 12 项 JVM 回归通过，4 项 Compose 用例仅完成 instrumentation Kotlin 编译，设备执行仍按用户选择暂缓。Lint 为既有 778 Warning / 1 Hint，APK 构建、版本 / ABI / 共享资产和 v2 签名校验通过；本机仍采用 Java 17、外置 NDK 27.2 覆盖与 Debug 签名，未验证规定 NDK 27.0、设备或远端 CI。此证据对应合并后的 Android 源码，不借用 b5d 的旧 APK；本批未推送、未发版。详细结果与产物摘要保存在外置 `moviepilot-upstream189/evidence.json`。

## U01 用户补充：iOS 文件管理识别结果误判（本地及模拟器验证通过）

用户提供文件管理识别结果截图：`Running.Point.S01E08.2160p.NF.WEB-DL.DV.H.265.DDP5.1.Atmos-ADWeb.mkv` 后台已有识别信息，App 却提示未识别。实际本机 3001 HTTP 与后端 `ResponseAPIRouter` 均确认 `/media/recognize_file` 返回 `{success,message,data:Context}`；iOS 使用 `.payload` 直接解码全可选 Context，静默得到空字段。Android / Harmony 的同类入口已解包，不扩大为三端同一代码故障。

本叶修正 iOS 正式信封契约，将已有 30 字段 DTO 无损放入 API 模块并由页面使用同一 endpoint；保留空识别、业务失败与传输失败各自行为。APIClient / URLSession 新增 4 项回归通过；Swift 全量 554 项及 XCTest 29 项通过，Python 全量 132 项通过。专用 iPhone 17 / iOS 26.1 对成功、空结果、业务失败分别已有通过节点，不是同一个三项全绿批次。真实 3001 从实际菜单 / 逐级目录进入，显示「男篮女主 / Running Point」、2025、S01E08 与 2160p，**1 通过、0 失败、0 跳过**；截图 UUID 导出规则补修后同一编译包再次 **1/1**，工具模块最终 34 项通过。夹具 / 真服务的测试 Runner 版本分别留证，生产二进制 SHA-256 一致。索引为 `/Volumes/DISK/TmpBuild/moviepilot-u01-file-recognition/evidence.json`，最终摘要和结果图在 `live-ui-evidence/`。

零字节同名样本只证明路径识别和结果展示，不证明原视频读取 / 播放或实体 iPhone。首轮深链导航失败、初次跳过、长按意外播放请求、夹具旧计数及动画等待中断均保留。Reduce Motion 已恢复原整数 0，专用模拟器已关闭，普通用户模拟器未操作；任务内置缓存及一次性临时目录已清理，真实凭据与原始真实 XCTest 包未留存。构建 39 条初始警告及后续 4 条增量警告均有旧来源 / 工具提示映射，R22 的运行时尺寸、长按交互与 Python 资源警告仍未修。没有推送、发布或部署。恢复 R07b4a；B16 与 Harmony 绿门禁不重复。

## 执行记录

| 日期 | 叶子 / 事件 | 证据与剩余工作 |
| --- | --- | --- |
| 2026-12-10 | 建立总目标与路线图，激活 R01 | 已重新 fetch `origin/v2`，基线仍为 `b003fb4d…`；初始未提交改动只有上一轮审计文档与索引。尚无实施项宣称完成。 |
| 2026-12-10 | R01 本地验证通过，激活 R02 | Android 存储 15 项专项回归及桥接模块全部 234 项通过，认证 Kotlin 编译通过；无 Android 设备 / AVD，Keystore 与 UI 验收待补。未推送远端。 |
| 2026-12-10 | R02 跨仓条件写与模拟器回归 | 三端设置写入以成功读取基线为前提，工作流扩展为后端原子 CAS 并联动 Web / MCP。iOS 设置真实 UI 与工作流夹具 UI 已通过，3001 工作流 API 冲突 / 清理闭环通过；基本编辑器真实 UI、最终门禁与两端设备证据仍待收口。未推送、发布或部署。 |
| 2026-12-11 | R02 本地收口 | iOS 真实设置 / 工作流 UI 与原值恢复 / 临时工作流删除通过；Android 631 项及 lint、Harmony 148 项及无签名 HAP、后端 25,140 项通过。保留两端设备验收、指定 NDK 产物验收与 R22 的 SwiftUI 警告定位。后端 / Web 已有本地恢复提交；未推送、发布或部署。 |
| 2026-12-11 | 激活 R03，刷新上游 | R02 App 已提交 `75cd04df`；上游通知保活无冲突合并为 `e8d5c96b`，合并后 349 项 Android 测试、认证 / 设置编译与 app lint 通过。A04 勘误：Android 只有原生通行密钥已有代次保护，密码登录同组整改。未推送、发布或部署。 |
| 2026-12-11 | R03 鸿蒙本地恢复点与 Android 真实登录验收 | 鸿蒙 190 项及无签名 HAP 通过，提交 `2090a5a7`；Android API 35 真实 3001 验证迟到成功不能离页后写入秘密、正常登录 / 冷启动 / 注销 / 撤销记忆。最后复核发现 Android 回滚失败后的磁盘恢复窗口，继续本叶子补修，尚未标本地完成。 |
| 2026-12-11 | R03 Android 最终本地门禁与模拟器验收 | 提交 `c858ed25`；688 项测试、lint、APK 构建通过；最终 APK `0bc50372…` 安装到 API 35 专用模拟器，对真实 3001 完成登录 / 冷启动 / 注销及迟到响应取消验收，测试别名已通过界面清理。Android 最终本地实现有证据；仍保留 NDK 27.0 产物、HarmonyOS 设备 / HUKS、OTP / 通行密钥 live、R01 多实例 / 旧格式 UI 和 R02 Android 设置 / 工作流 UI 未验收。未推送、发布或部署。 |
| 2026-12-11 | R04 鸿蒙本地验收，激活 R05 | Harmony 权限状态已接入密码 / 通行密钥 / 冷启动、菜单、Tab、路由与深链；201 项 Node 回归及无签名 HAP 构建校验通过，HAP SHA-256 `a797237c…`。无 HarmonyOS 设备与签名，保留 HUKS / UI 设备验收；下一活动叶子为 A06 AI 附件字节完整性。未推送、发布或部署。 |
| 2026-12-11 | R05 AI 附件字节完整性本地收口 | 三端统一 32 MiB 上限、完整分块读写、服务端大小与 SHA-256 回执、受保护有界取回；后端、Android、iOS、Harmony 定向回归与 HAP / APK 构建通过。Android 模拟器已安装当前 APK 但本轮未完成认证附件闭环；HarmonyOS / iOS 设备证据仍缺，R05 待设备验收。未推送、发布或部署。 |
| 2026-12-11 | R06 本地复核重开并补修 | 先前 Android 309 项 / APK、Harmony 221 项 / HAP 不覆盖后续复核发现的耐久注销和同步交错问题，正在补修。Android 设备验收已按用户选择暂缓。iOS B16 早期出现的重试 hit point 与外置 Runner 安装失败已解决，最终证据见下一条独立记录。R06 桌面卡片设备验收仍缺，保持实施中。未推送、发布或部署。 |
| 2026-12-11 | B16 iOS 后台服务独立修复 | 本地提交 `541243f8`；最终夹具 UI 1/1、真实 3001 UI 1/1、Swift 严格格式检查及 Python 夹具 28 项通过。约 10 秒刷新、返回 / 前台恢复及失败重试已有证据；实体 iPhone 未验收，布局尺寸警告留 R22。R06 Android 耐久撤销与 Harmony 注销 / 重登录交错仍在补修。未推送、发布或部署。 |
| 2026-12-11 | R06 本地收口，激活 R07a | 上游头像改动无冲突同步为 `8eff72c1`，Android `3cb1bcab` 的 615 项与 APK、Harmony `ffcd934d` 的 232 项与 HAP 均通过；补修覆盖耐久注销、迟到写入、桌面刷新广播、私有标题和失败缓存。Android 设备验收按用户选择暂缓，Harmony 模拟器缺 HDC / 签名未安装，iOS 桌面流程未验收。R06 待设备验收，下一活动子项为 E03 的机器合同基础。未推送、发布或部署。 |
| 2026-12-11 | R07a 本地收口，激活 R07b1 | 机器合同 273 例 / 12 序列、Python 工具 99 项和 Swift 资源加载通过；复核纠正公共附件大小、真实 SDK 桥字段与 JSON / 关键序列门禁。现进入 iOS 真实消息模型、身份与完整替换 / 历史保真；E03 及三端消费未标完成。未推送、发布或部署。 |
| 2026-12-11 | R07b2 本地收口，激活 R07b3 | iOS 单一 Core 事件状态、ACK / 完整流、callback 单次效果与独立保护通道接线；复核补齐已知事件校验和失败原子性。Swift 550 + XCTest 29、Python 119、合同 278 例 / 22 序列及最终批量编译通过；模拟器 13 项首批和补修后 5 项全部通过。真实流 / callback、后台恢复及两端消费仍待后续；E03 未完成，未推送、发布或部署。 |
| 2026-12-11 | R07b3a 本地验证通过，激活 R07b3b1 | HarmonyOS 生产 SSE 分帧、控制头、独立取消及代次撤销接线；复核补齐有界头前正文缓存。最终 Node 264 项、未签名 HAP 与包校验、合同 278 例 / 22 序列及同步检查通过；219 条警告已解释但未修。证据见 `/Volumes/DISK/TmpBuild/moviepilot-r07b3a/evidence.json`。下一步先做 R07b3b1 规范状态 / codec / 回调核心，再由 R07b3b2 单独接入 Repository / 页面；保护与恢复仍待相应子项；没有设备或真实 3001 验收，E03 未完成，未推送、发布或部署。 |
| 2026-12-11 | R07b3b1 本地验证通过，激活 R07b3b2 | 规范模型、归约与回调核心通过真实 Transport 帧和直接 callback 信封回归，尚未接 Repository / 页面；Node 全量 385 项及修正 ArkTS 静态规则后的未签名 HAP 通过，219 条警告与 b3a 路径 / 行列 / 消息一致。证据见 `/Volumes/DISK/TmpBuild/moviepilot-r07b3b1/evidence.json`；当前只激活 b3b2 接线，非空旧历史合并、真实 3001 流与设备交互待验收，R07 / E03 未完成。未推送、发布或部署。 |
| 2026-12-11 | R07b3b2 本地验证通过，激活 R07b4a | Harmony 规范状态已接生产 Repository / 页面；停止 / 迟到历史 / 上传离页竞态及内层展示键补修后，最终 Node 503 项、未签名 HAP 与包校验通过，219 条警告均对应旧来源但未修。实际 Repository + Controller 的 HTTP callback 唯一续流有主机证据，ArkUI / 真实 3001 仍待验收。证据见 `/Volumes/DISK/TmpBuild/moviepilot-r07b3b2/evidence.json`。下一叶子为 Android 规范核心，后续仍须接真实 Repository / Compose；R07 / E03 未完成，未推送、发布或部署。 |
| 2026-12-11 | U01 文件识别补修，恢复 R07b4a | iOS 正式信封解包、30 字段 DTO 与页面接线已修；API 4 项、Swift 554 + XCTest 29、Python 132，以及三种独立夹具场景通过。真实 3001 菜单路径 UI 1/1，截图导出补修后再次 1/1，样本清理及设置恢复通过；实体设备未验收。证据见 `/Volumes/DISK/TmpBuild/moviepilot-u01-file-recognition/evidence.json`。原 39 组及 R07 / E03 不因补充修复而标完成；未推送、发布或部署。 |
| 2026-12-11 | R07b4a 本地验证通过，激活 R07b4b | Android 规范核心初轮 73 / 全量 348，通过独立复核新增四个红色回归后补修，最终桥接 353/353（含空白身份补修），16 条序列使用真实 Rust parser；合同与同步通过。证据 `/Volumes/DISK/TmpBuild/moviepilot-r07b4a/evidence.json`。核心尚未接真实 HTTP / 页面，Android 设备继续暂缓；iOS / Harmony 同类身份及 null 差异登记 R07b5。R07 / E03 未完成，未推送、发布或部署。 |
| 2026-12-11 | R07b4b 本地验证通过，激活 R07b5a | Android 真实 HTTP / Repository / Compose 规范接线，生命周期与停止别名竞态补修后，九模块 908/908、Lint、arm64 Release APK 包 / 签名校验、Python 132 及合同 / SSOT 通过。跨端口 Cookie 与私有下载 CF 覆盖先红后修；其他入口 Cookie 归属留 b5a。证据 `/Volumes/DISK/TmpBuild/moviepilot-r07b4b/evidence.json`。APK 为本地 Debug 签名 / NDK 27.2 环境，778 Lint Warning / 1 Hint 保留，Android 设备继续暂缓；iOS / Harmony 身份与 null、三端恢复及 R07 / E03 未完成。未推送、发布或部署。 |

## U02 iOS 关闭音乐后发现页不可见

**用户反馈与合同：** 用户确认问题来自 iOS；关闭 `MUSIC_ENABLE` 只能撤销音乐内容、入口及音乐请求，电影 / 剧集发现与详情导航继续可用。需要覆盖冷启动读取关闭策略、已加载后前台恢复变更策略、重复刷新及迟到任务，不能仅检查分类入口存在。

**修复与本地证据：** 加载在等待策略前预留代次，等待后拒绝取消 / 过期任务；音乐过滤保留加载 / 错误状态。独立 Swift 调度实验旧顺序 100 轮 96 次双放弃、修正后 0 次，只证明时序可达；修前普通 UI 2/2 通过，不能称生产 UI 先红后绿。专用 iPhone 17 / iOS 26.1 最终 UI 2/2 通过，新影视 121 / 141 和请求计数证明热变更后确实刷新，进入全部网格；冷启动零音乐请求。中间版本另有音乐开启 / 部分失败重试等 4/4。Swift 554 + XCTest 29、Python 133、严格格式 / 合同 / SSOT 和最终构建通过，证据 `/Volumes/DISK/TmpBuild/moviepilot-u02-music-discovery/evidence.json`。存量编译 / 布局 / Python 警告如实保留。本轮真实 3001 登录及健康请求超时，未重启服务；实体设备未验收。U02 本地验证通过，真实服务 / 实体设备待验收，不标整体完成。未推送、发布或部署。

## U03 / Issue #188 Android 音乐榜单重复 key 闪退

**已确认根因：** 分类探索音乐网格以 `id + title` 作 Compose key，榜单重复专辑直接进入列表，日志 UUID + ARIRANG 与此处完全对应。首页音乐横栏、独立音乐探索和艺人专辑也采用同类拼接。

**修复与本地证据（2026-12-11）：** `MusicAlbumDto.listIdentity` 以来源 / 查询专辑 ID / 发行 ID 稳定标识真实记录；无 ID 响应按来源 / 标题 / 艺人 / 年份 / 类型构造长度前缀后备身份。榜单、艺人 Repo 和四处音乐 Compose 列表按该身份保序去重；发行 ID 进入详情生命周期键。首次真实 MockWebServer 回归 4 项红，修复后 Repo 重复、重命名、来源 / 发行、无 ID 同名艺人 / 年份均绿；模型身份 5 项亦绿，发现模块编译通过。九模块 **917 / 917** 单测通过、0 失败 / 跳过；`app:lintDebug` 与 `app:assembleRelease` 通过。ARM64 APK 版本 2.1.3，111,892,275 字节，SHA-256 `49af3d3cdc8ec9bfc46b31954026f712670fedbe059c6bd3505c13e401ab3a4e`，签名 / 资源 / ABI 校验通过；使用现有外置 NDK 27.2 init 覆盖，未改变 `local.properties`。证据 `/Volumes/DISK/TmpBuild/moviepilot-issue188/evidence.json`。OnePlus 12 未实际验收，Android 模拟器按用户选择暂缓；未发布 APK、未关闭 Issue、未声称远端 CI 通过。


**首批远端交付（2026-12-12）：** App 的 34 个相对 `origin/v2` 的提交已正常推送至 `codex/three-platform-remediation`。最终 SHA `6bc63640eca07fbefe69755a3086d239528acc67` 的 [Multiplatform CI #534](https://github.com/jxxghp/MoviePilot-App/actions/runs/48827060484) 中 android、ios、harmony、ssot-and-rust 四个作业全部成功；iOS API 模拟器冒烟及其失败证据步骤按配置跳过，不计入验收通过。发布后再次 fetch / ls-remote 核对分支 SHA 一致、ahead / behind 为 0 / 0。首轮 CI 暴露测试固定外置卷路径，已补跨环境临时目录规则；本地 Python 工具最终 134 项通过。Issue #188 的[中文回复](https://github.com/jxxghp/MoviePilot-App/issues/188#issuecomment-7627758120)已回读，状态为 closed / completed。尚未合并到 v2、发布安装包或部署；OnePlus 12 未实际验收，Android 设备按用户选择暂缓。此前段落“未推送”是对应本地阶段的历史状态，以上为本批最新交付状态；后端和 Web 的本地依赖提交未随本次 App 分支发布，R02 等跨仓验收边界不变。当前恢复 R07b5a，R07 / E03 及完整 39 组目标仍未完成。

**R07b5e 页面验收收口：** 本地代码提交 `afa50afd`。本次 iOS 编译 73 条警告，忽略源码行列及 AppIntents 时间 / 进程号后与 b5b 语义多重集相同；运行时各 5 条 Invalid frame dimension / Publishing changes from within view updates 属既有警告类别，源码问题仍待 R22，不能宣称修复。XCTest 诊断收集仍报告 simctl 查找错误，实际结果包独立读取为 5 通过 / 0 失败 / 0 跳过。已复制 build / UI 结果到外置证据目录，清理本次内部盘缓存、独立模拟器和夹具监听，原有模拟器保持启动；共享编译缓存保留。R07 / E03 与 39 组总目标继续未完成。

**R07b5g 代码、主机与平台构建证据（2026-12-12）：** iOS / Harmony 普通 done 在合法显式助手 ID 或既有非空正文时先登记当前助手归属，再按原条件补正文并收口。缺省、空串、纯空白正文都能结束预存助手的 streaming / thinking 与运行工具，既有正文、片段、已完成 / 失败工具、历史和并行请求保持；ACK / error / processing 未修改，省略 ID 的空终态继续不创建占位。iOS 旧生产 20 个缺陷变体失败、5 个兼容变体通过；修复后 focused 111 个展开用例通过，全量 Swift Testing 578 方法 / 979 展开与 XCTest 29 通过，无失败、错误、跳过或编译警告。API 五种变体经 URLProtocol 合成响应、实际 URLSession / SSE / APIClient 到生产 Adapter，不能称真实 socket 或 3001。Harmony focused 19 项中旧生产 10 失败 / 9 通过，修复后 19 / 19、全量 Node 645 / 645。当前公开 Controller 路径会创建新助手 UI，不能自然建立该预存归属前置；未伪造私有 Controller 状态冒充端到端。严格格式、合同、SSOT 和独立只读复核通过。后续集中门禁同时编译了 g 的源码：iOS `build-for-testing` 成功；Android 全量门禁 985 / 985；Harmony 全量 Node 704 / 704 且无增量 Release HAP 构建成功。R07b5g 没有单独设备交互验收，设备能力仍未验证。原代码与主机证据 `/Volumes/DISK/TmpBuild/moviepilot-r07b5g/evidence.json`；集中门禁分别见 `moviepilot-r07b5f/ios-stop-false-evidence.json`、`moviepilot-r07b5f/android/final-stop-reconcile/evidence.json`、`moviepilot-r07b5f/harmony/final-stop-reconcile/evidence.json`。

**R07b5f 实现与回归证据（2026-12-12）：** 对话 SSE EOF / 错误只表示流结束，不能断言后台任务完成；`stop` 返回 `stopped=false` 也表示没有可由该调用停止的活动后台任务，而不是最终会话快照。三端在断流、未完成请求或停止结果需要确认时复用单任务 quiet session-detail GET；安全详情确认后台 `is_processing=false` 后才合并最终历史并解除忙碌 / 恢复状态，仍在处理或读取失败则保留待确认状态并受控重试。恢复读取绑定当前认证、会话、读取序号 / 代次和内容版本；活跃流、callback、手动读取、stop、离页或身份变化会阻止迟到历史覆盖新消息；不重发业务 POST、不写 display、不把 ACK 当恢复完成，也不自动再次 stop。iOS 页面状态与 Store/UI 路径已有覆盖；Android 和 Harmony 的真实 Repository / 网络边界回归覆盖 false 回复、最终详情合并与旧请求门禁。

iOS 全量 host 套件 **591 个 Swift Testing 方法 / 1018 展开用例 + XCTest 29 项**通过，严格 Swift 格式和 `build-for-testing` 通过；专用 iPhone 17 / iOS 26.1 模拟器中 stop=false 最终记录同步 UI **1/1** 通过。另一次三 UI 用例组合运行 2 过 / 1 失败，失败在登录自动化等待动画 idle 的 4 分钟 XCTest 限制内、未进入 Agent 断言；同项隔离补跑 1/1 通过，另一个认证代次用例 1/1 通过，保留失败记录，不把组合运行写成全绿。Android 10 模块 **985 / 985、87 suites**通过，Lint **753 Warning / 1 Hint / 0 error**；本轮改动文件没有 Lint 定位。arm64 `2.1.3` APK 构建及版本、ABI、Rust 库 / 73 勋章 / 36 Logo 校验通过，SHA-256 `70e3d02d2aef09473f837ff4d604dec2b0a858027588750eb68800d3c4006709`，使用本机 Android Debug 证书；NDK 27.2 与工程指定 27.0 不同，指定版本环境未验。Harmony 全量 Node **704 / 704**、`sync-all --check` 通过；禁用增量缓存后 Release ArkTS 构建 **153 / 153 tasks** 成功，ArkTS 警告 219 条与构建前基线一致；未签名 HAP 校验通过，SHA-256 `6c19baf489a92e1663e42d403f265cb3e3e47b9b719a158efba3919cae2d67c4`。外置证据分别位于 `/Volumes/DISK/TmpBuild/moviepilot-r07b5f/ios-stop-false-evidence.json`、`/Volumes/DISK/TmpBuild/moviepilot-r07b5f/android/final-stop-reconcile/evidence.json` 与 `/Volumes/DISK/TmpBuild/moviepilot-r07b5f/harmony/final-stop-reconcile/evidence.json`。

本叶尚未验收实体 iOS、Android 或 HarmonyOS 设备，也未在 3001 真实服务完成运行任务到终态的交互验收。Android 设备按用户选择暂缓；Harmony 当前无可用 HDC / 签名配置；iOS stop=false UI 使用本地合成 HTTP 夹具，不代表真实服务验收。以上限制保留为待验收，不把本地门禁写成整叶完成。本批未提交、推送或取得远端 CI 结果。

**R07c-1 实施范围：** 为 `device.share` 增加结果适配器，调用真实生产请求处理逻辑并把系统 / chooser / clipboard 边界注入 host 测试。三端必须区分 iOS 实际分享完成或取消、Android chooser 已打开、Harmony 文本 / URL 已复制；不支持的 Harmony 二进制分享明确返回不支持，不静默丢弃参数后报成功。共享夹具及机器合同独立核对 outcome 与兼容布尔字段。该子项只验证请求到 native handler 的结果映射，不代替 R20 / R21 的系统 UI、设备分享目标或真机验收。

**R07c-1 实现与本地证据（2026-12-12）：** 共享 `device.share` 合同新增完成、取消、chooser 已打开、剪贴板已复制及不支持参数的黄金序列；五份 Schema、**281** 个正反例、**27** 条序列、**37** 个方法和 **12** 个事件经合同检查与三端副本同步检查通过，合同单测 **18/18** 通过。iOS 新增生产结果适配器，`UIActivityViewController` 回调只在系统报告完成时返回 `completed`，取消返回 `cancelled`，SwiftPM 定向回归 **2/2** 通过。Android 生产 handler 注入 chooser 启动边界，成功启动只返回 `opened`，Robolectric widget 全套 **64/64**、分享定向 **2/2** 通过。Harmony 生产 handler 注入剪贴板边界，文本 / URL 返回 `copied`，二进制和 `title` 等不支持参数明确拒绝；目标回归 **24/24** 通过。MoviePilot-Frontend 的插件 SDK 同步声明上述结果联合类型、旧宿主兼容行为和桥接测试，相关 Vitest **8/8**、类型检查、SDK 生成物校验及格式检查通过。

**R07c-1 验收边界：** 当前证据均为 host / 模拟测试，未证明系统分享目标实际完成、Android chooser 取消回调或 Harmony 真系统剪贴板；未在可用设备上安装验收，也未接本机真实 3001 服务。外置证据位于 `/Volumes/DISK/TmpBuild/moviepilot-r07c-share/`。因此只收口 C01 的代码和本地合同证据，R20 / R21 设备验收、C02–C08 以及 R07 / E03 总体完成状态继续保留。

**R07c-2 当前实施边界：** 三端 `device.notify` 参数校验、机制 / 持久性回执和共享通知失败事件已保存本地 App `f4aee58e`、Frontend `48b49070`；本地验证已收口，设备验收与远端交付未完成。前端 `pluginShell.spec.ts` 修正通用通知事件订阅与每例无条件卸载，聚焦 **8/8**、格式 / Lint / 类型检查通过。原四分组全量终态为 **441/445 文件、5358/5365 测试通过，6 失败 / 1 既有跳过，另有 2 次 worker RPC 超时**；失败 4 个文件与插件桥合并单 worker 复核 **5 文件 / 229 项通过**，不把原全量失败改写成全绿。证据 `/Volumes/DISK/TmpBuild/r07c2-frontend-notify-20261212/`。

Harmony 已接系统代理整数秒延迟、声明提醒权限、持久且无碰撞的插件 / 通知身份映射；成功回执等待系统接纳，小数秒明确拒绝，权限与提醒额度错误准确返回。共享合同 **5 Schema / 283 正反例 / 32 序列 / 37 方法 / 13 事件**及合同测试 **18/18**通过（App 无本地 venv、后端 venv 缺 jsonschema，复用本会话外置 `moviepilot-app-tools` 合同环境）。真实 ArkTS 服务与 handler 的主机回归首轮 **49/49**通过；独立复核随后发现旧版哈希通知 ID 兼容区间和替换提交失败丢失旧提醒，新增红测已重现并补修；另补运行时 ReminderAgent 能力检测，缺代理时明确拒绝正延迟，保留重复立即通知。最终主机回归 **59/59**通过，覆盖两代 ID 隔离、提交失败保留旧定时、无代理的参数 / 实际能力报告；定时转立即改为发布成功后才取消旧定时，发布失败保留原安排，后续取消失败如实报错且可能已有新通知，两步不冒充原子替换。共享 Schema 另补 `system/true` 与 `process/false` 对称约束及先红后绿反例，最终 **284 例 / 32 序列、19/19 合同测试**；SDK 已声明可选详细能力类型，三端均返回 notify 参数与观察范围报告。首次与第二次 ArkTS 因严格类型约束失败已修正；第三次编译成功，产物发现未跟随外置 build 软链导致收集失败，已修 `find -L`，未重编先独立校验既有 HAP；最终集中运行 **744/744**、完整脚本与 HAP 校验全部通过。系统实际到点触发、结束进程后的提醒仍未验收，不能只凭 host 断言写完成。证据 `/Volumes/DISK/TmpBuild/r07c2-harmony-notify-20261212/`。

**R07c-2 最终 App 门禁（2026-12-12）：** 参数能力报告也已接入 iOS 与 Android，保留旧能力数组，权限与系统能力不混为一谈。iOS 全量 Swift Testing **609**、XCTest **29** 全通过，实际 App / Widget `build-for-testing` 通过；完整初次构建 73 条警告、最终增量 1 条均保留，不声称全局无警告。Android widget **79**、core-plugin-host **138**，合计 **217 项**，0 失败 / 错误 / 跳过；`:app:lintDebug`、`:app:assembleDebug` 与 arm64 APK 2.1.3 校验通过，Lint 仍为 **778 Warning / 1 Hint / 0 Error**。此前独立 library lint 的 5 项错误也保留：3 项为既有网络权限 / JS interface，新增通知调用的 2 项是 library 未单独声明通知权限，实际 App 已声明且 App 聚合 Lint 通过，未将独立 library lint 标绿。Harmony 最终全量 **744/744**、完整 HAP 脚本通过，219 条具体 ArkTS 警告和未签名提示保留，新通知服务无编译警告；HAP SHA-256 `51e5d6c53d504e7bf2252c9ffdb6dda917b37c6fd78781868d7a41fe934fe9a0`。Python 工具 **160/160**、SSOT 与严格 Swift 格式通过，既有 ResourceWarning 与故意缺失插件 fixture 的 stderr 保留。最终证据及 Android XML / APK 留在 `/Volumes/DISK/TmpBuild/moviepilot-r07c-notify/final-gates/`；前端最终串行全量 **445/445 文件、5364 通过 / 1 既有条件跳过**，随后类型 / Lint / 格式 / SDK 同步全部 exit 0；逐文件 SHA-256 与冻结源码一致，见 `final-summary.json`。原四分组失败及其复核记录保留。以上均不替代通知实际到点、系统权限变化与进程结束持久性设备验收，R20 / R21、E03 和总目标未完成。

## U04 / Issue #191 搜索详情返回丢失结果（已合入，设备待验）

**问题与范围：** [Issue #191](https://github.com/jxxghp/MoviePilot-App/issues/191) 未注明平台，用户要求扩大核查。Android `AnimatedContent` 移除离场页面，搜索词、结果与筛选使用普通 `remember`，`SaveableStateProvider` 无法保存它们；Harmony 入口只渲染栈顶路由，搜索页在详情打开后被销毁。iOS 使用独立 `NavigationStack` 根页，合成接口和真实 3001 模拟器返回回归均通过，当前未发现相同生产缺口，补强 UI 断言而不修改生产逻辑。

**实施与证据：** 在最新 `origin/v2` 的 `f21f0047` 隔离分支 `codex/issue-191-search-return` 实施，保护主整改分支的通知修改。Harmony 提交 `ab4b3f6f` 把搜索页保留为覆盖栈底部实例，详情期间隐藏，退出搜索栈才卸载；不引入全局缓存或落盘。全套 Node **128/128**、SSOT、ArkTS Release HAP 构建与包完整性校验通过；已从本机现有工具压缩包恢复外置 HDC，原有 Harmony 模拟器 unsigned HAP 安装成功并读回 2.1.3，搜索返回操作仍在验收。该安装结果解除此前“缺 HDC / unsigned 包不能安装”的假定，不能直接补记其它叶的设备通过。

Android 提交 `9fe8a454` 将搜索状态归属具体路由条目，保留关键词、类型、来源筛选、结果及三类网格滚动状态；条目退出与认证代次更换清空旧数据并拒绝迟到回复。相关 **337/337** JVM 单测、完整 app Lint（0 error）和 Compose 返回用例编译通过；设备与真实 3001 依用户约定暂缓，不能把编译写成执行。iOS 提交 `de0810dc` 补第二页详情返回断言和真实 Logo 标题选择器：iPhone 17 / iOS 26.1 合成接口 **1/1**、真实 3001 **1/1**，均实际完成结果 → 详情 → 返回；合成接口还断言两页结果、滚动位置及原请求次数。工具回归 **62/62**。证据分别在外置 `issue191-harmony-20261212/` 与 `issue191-android-20261212/`。三项提交已推送，最终 `de0810dc` 与远端分支 SHA 一致、ahead/behind 0/0，草稿 PR #192；[PR CI](https://github.com/jxxghp/MoviePilot-App/actions/runs/48947556521) 与 [push CI](https://github.com/jxxghp/MoviePilot-App/actions/runs/48947457590) 各四个作业全部通过。push Android 首轮 Robolectric 依赖获取失败，同源码单作业重跑通过；iOS API smoke 按条件跳过，未计入设备证据。最终 CI 明细 `issue191-harmony-20261212/ci/final-sha-summary.json`。未合并、未发版。

**Harmony 设备与服务边界：** 原 4 GB 模拟器安装成功后发生宿主可用内存不足、系统重置；保留其数据并停止，使用任务专属外置 2 GB 新实例 `issue191_search`。后者已安装 2.1.3、正常无密码滑动解锁并打开 App 到连接服务页，随后终止；终态由官方 CLI 确认，未因单次观察超时直接重启。16:03–16:10 确认本会话安全模式后端 PID 44771 的 Mach suspend_count=1、PA_SUSP=true；用户回复恢复后 16:36 再查仍暂停、3001 健康超时。系统恢复窗口因 Mac 锁屏不可操作，未绕过系统暂停权限；最终核对专用进程归属、唯一监听和原安全参数后，仅结束本会话旧进程并原配置重启 PID 652，16:41 ready HTTP 200。Postgres / Redis / 3000 与用户配置未修改。2 GB 同实例重新正常启动，HDC 与真实 3001 可用，打开 App；首次输入触发“小艺输入法”隐私协议，未输入凭据、未代用户同意，等待基本模式授权。实例已正常停止、保留数据，官方 `isRunning=false`。证据 `issue191-harmony-20261212/service/restart/startup-evidence.json` 与 `device/resume-acceptance-pending.json`；真实搜索返回交互仍待补，不能以连接 / 安装 / 构建通过代替。

**新增待调查记录：** iOS 合成接口运行在输入 `galaxy` 后、尚未提交搜索及进入详情之前出现一次 `Invalid frame dimension (negative or non-finite)` runtime warning（`ios/smoke.log:381`）。本叶 iOS 仅修改测试，警告发生在新增返回断言之前；当前无功能断言失败，仍需另叶定位具体布局来源，不能宣称本次运行零警告。

## R07c-3 / C03、C04 选择器实施合同

**当前源与依赖：** 通知 App / SDK 已分别保存 `f4aee58e` / `48b49070`；Web 最终全量和静态门禁已通过，不将待设备验收项标完成。App 已无冲突合入最新字幕兜底 `f21f0047` 为 `884f213b`，保留所有整改提交，对应 core-media 四套 / **33 项**单测通过且 XML 已归档；不改其四个文件。通知 APK 产物早于该合并，不声称其包含字幕更新。

**实际缺口：** 除审计所列 camera / maxCount / accept 忽略，还确认三端读失败误报取消、MIME 失真、超限 `truncated=true` 违反已存在共享合同、Harmony 单次短读与异常未关闭，以及 iOS 复用池的旧 delegate / Android 共用 launcher 回调可串到新请求。SDK 可用接口证据在外置 `moviepilot-r07c-pickers/diagnosis.md`，不能用接口未调查替代实现。

**冻结语义：** `maxCount` 整数 1…20，默认多选 9 / 单选 1；按选择顺序先裁剪再读；camera 单次拍摄、any 真正允许图或视频，能力和单次限制准确。accept 精确 MIME / 类别通配 / 扩展名 OR，非法拒绝、无法可靠校验明确 unsupported，UI 不能完整预过滤时明示限制并验证实际结果，不能丢弃条件后放开。只有真实用户取消返回 cancelled；选中后失败整批 READ_FAILED，启动 PICKER_FAILED，忙 PICKER_BUSY。includeBase64=true 完整有界读取，超过 15 MiB 明确 FILE_TOO_LARGE，短读失败；false 只取可靠元数据，不全读内容。真实 MIME / 尺寸与表示一致，不以请求类型猜编码；单一请求身份跨异步 / cleanup / 重挂载保持，一次结算且迟到结果不串单。三端执行生产处理器与系统 driver 接线，保留 HTML 上传兼容；共享黄金序列、SDK、聚焦回归稳定后集中构建一次。外置详细合同 `moviepilot-r07c-pickers/implementation-contract.md`。模拟器 / 相机 / 系统过滤实际行为另留设备验收，Android 依用户约定暂缓。

**R07c-3 共享合同回归（2026-12-12）：** 已增加 maxCount 1…20、严格 MIME / 扩展名 accept 语法与非空成功约束；先记录旧 Schema 接受空成功的红色回归，再修复为绿色。独立黄金增加三端各 10 条（显式取消、仅元数据大文件、截数量后读取、精确 MIME、扩展名、零字节、超限、短读、部分失败、启动失败）；输入资源与预期独立，平台不能直接转发 fixture 伪造读取通过。共享 Schema 当前 **309 cases / 62 sequences / 37 methods / 13 events**，工具合同回归最终 **22/22**（包括 Identifier 尾换行反例），夹具已同步。iOS / Android / Harmony 已接入真实生产选择器与读取边界，最终本地门禁证据见下，设备验收未完成。红 / 绿证据在 `/Volumes/DISK/TmpBuild/moviepilot-r07c-pickers/`。

**R07c-3 生产与本地门禁（2026-12-12）：** iOS UIKit 使用同一 Core 严格选项 / 真实 MIME 有界 reader / 唯一 token 协调器；PHPicker 文件表示、相机图或视频、文档 UTType 与真实 delegate 均已接线，cleanup 返回 HOST_DISPOSED 且旧控制器不能消费新请求。聚焦 12 个方法覆盖三端独立预期中的本端 10 序列及既有失败 / 权限序列；Swift 全量 **621** 与 XCTest **29** 通过，App / Widget `build-for-testing` 通过。此次编译 35 条 warning（含 AppIntents 提取提示），没有定位到本叶两个生产 Swift 文件的 warning；不将局部重编译计数当全工程零警告。元数据模式不由 App 完整读内容，但系统提供者可能仍先下载 / 生成临时表示。

Android 真实 ActivityRegistry 每次使用独立 key，SDK / HTML 文件选择互斥，桥与相机临时输出按 owner 释放；相机 any 明确选择拍照或录像。外部 `RESULT_CANCELED` 无法确认用户原因，返回 **PICKER_INTERRUPTED**，自有拍摄方式对话框可确认取消。聚焦 **13** 个 JUnit（含 1 方法逐条运行 11 条共享黄金），十模块最终 **1032/1032**、0 错误 / 失败 / 跳过，App Lint **0 error / 778 Warning / 1 Hint**，新 picker 文件无 Lint 定位。APK 构建及版本 / arm64 / Rust / 73 勋章 / 36 Logo / v2 签名校验通过，SHA-256 `29e08fc3518f2fe34b30e519d8a19128e223149c8948b1e0febb0f289982531d`；包含已合入的字幕兜底源码。

Harmony 真实 CameraPicker、PhotoViewPicker、DocumentViewPicker 接入独立生产 service；实际 ImageInfo / AVMetadata MIME、顺序裁剪、分段读至准确 EOF、fd / decoder / PhotoAsset 释放、busy / cleanup / 旧异步回调均覆盖。复核补上无扩展媒体 URI 的 PhotoAsset 元数据、严格 ASCII requestId、同屏 OR 后缀及 AVMetadataExtractor 精确 syscap 检测。缺少后者时 video / any 前置明确 **UNSUPPORTED** 并报告参数限制，普通文档保留扩展名回退，未调用缺失 API。最终聚焦 **37/37**、Node 全量 **781/781**、HAP 构建校验通过，SHA-256 `d0f88ea62d63c393fc0bd226273395fb9eb292ae815b5e4d15c00e96fc3691ff`，76,749,679 字节，未签名；231 条具体 ArkTS warning 与签名提示保留。新增 service 的 12 条 warning 包括可抛异常传播、临时 URI 权限及系统能力提示：API12 时期官方文档明确允许所选 PhotoViewPicker URI 的临时授权读取 `getAssets` / `displayName` / `photoType`，未添加全相册权限，文档固定 commit 与例外原文留在外置 `permission-research/`；媒体能力仍有显式运行时守卫。不得将这些编译记录表述为实际相机 / 相册 / 权限设备通过。

Python 工具全量 **163/163**、共享合同和 SSOT 检查通过；既有 ResourceWarning、故意缺失插件 fixture 的 stderr 保留。原共享 185 个设备 case 和 14 个序列逐项深比较保持不变，新增 25 case / 30 平台独立序列，无原预期被改写。前端 SDK 已同步 `truncated?: false`、参数语义、能力限制和真实桥的取消 / 错误 / 零字节透传回归；聚焦 **8/8**，合入上游 `f4b599c4` 后最终全量 **453/453 文件、5793 通过 / 1 既有条件跳过**；类型、Lint、格式、SDK 同步及主站 / 插件壳两次外置目录生产构建全部 exit 0。测试的既有 TimeoutNaNWarning 和构建的大 chunk 等提示保留，未将其描述为零警告。

早期单脚本冻结包含所有仓库；补 Harmony syscap 守卫只改变 helper 与该端测试，已单独全量复验。原脚本在前端测试 exit 0 后因跨仓 hash 改变退出 9，没有执行后续静态门禁；已按原命令仅续跑未执行项并全部通过。iOS、Android 和 Web 源码各自哈希保持，不能把旧 HAP 或全局 hash 不再相等误称最终源码全绿。完整证据索引为 `/Volumes/DISK/TmpBuild/moviepilot-r07c-pickers/final-gates/final-summary.json`。C03/C04 只达到代码与本地验证状态；R20 系统设备验收、Android 用户暂缓项及总目标继续保留。

## R07c-4 / C05 扫码实施合同

**基线与交付边界：** 选择器 App `13f9ffd9` 与可移植性修复 `a22f0bcb`、SDK `51de1561` 已分别由 #193 / #1009 合入 `v2` / `v3`，未发版或部署。最终头提交两轮与合并 SHA 的三端 / 共享门禁均已通过，证据单独记录；选择器的本地证据保持，C03/C04 和 R20 设备验收仍待补。本叶只处理扫码与其必须共享的原生 UI / 相机互斥，不把后续音频或其他业务混入。

**已确认缺口：** Android 固定不支持；iOS 的配置失败、权限等待后宿主失效、相机会话中断和 cleanup 没有完整闭环；Harmony 默认系统扫码忽略 prompt、把所有异常误报取消，且回传数字格式。Android 可使用随包解码与原生相机预览，Harmony API12 已有可控 customScan / XComponent；不能以未调研或声明不支持代替可实施功能。

**冻结语义：** 只允许可选 prompt 与匹配的 transport requestId，错误类型、未知参数、无效身份均为 INVALID_REQUEST。prompt 为 1…200 Unicode 码点的非空白字符串，原样显示；缺省使用宿主提示。统一格式名称为 QR_CODE、EAN_8、EAN_13、CODE_128、CODE_39、PDF_417、AZTEC、DATA_MATRIX，实际格式能力按系统 / decoder 检测，value 原样返回，不自动打开链接、不改写前导零。只有自有取消按钮 / 返回才返回 cancelled；空值、未知格式、配置 / 运行失败返回 SCAN_FAILED，后台或相机中断返回 SCAN_INTERRUPTED，权限拒绝返回 PERMISSION_DENIED，不可用能力明确 UNSUPPORTED。

**生命周期与验收：** 权限 await 前预留唯一 UI / 相机归属，SDK 选择器与 Android / Harmony 的 HTML 选择器共用租约；iOS 当前只具备来源场景模态守卫，尚未完整接入 HTML open-panel / 原 input 参数归属，不将其标为互斥完成。cleanup 撤销所属请求并只结算一次，旧权限、画面帧和回调不能消费新请求。受控扫描会话须停止并关闭 UI 后再释放租约；Harmony 全局 customScan 锁覆盖多个 bridge。共享黄金必须驱动真实生产 handler 和独立解码 / camera adapter，不能将预期值直接当 handler 输出。三端定向回归稳定后集中构建，另外保留可用模拟器 / 设备及真实 3001 路径验收；Android 设备按用户选择暂缓，不把编译或图片解码写成摄像头实测。详细设计和官方来源留在外置 `moviepilot-r07c-scan/`。


**C05 第一批本地代码与验证（2026-12-12）：** iOS 正式 service → Core handler → 串行 AVCapture driver → UIKit 预览已接线；Android CameraX + 随包 ZXing 真实解码，静态独立图片覆盖八格式、旋转、裁剪和行 / 像素步长；Harmony customScan / API12 Surface 与 Index 顶层 host 已接线。共享合同新增 13 个正反例、27 条三端独立黄金序列，原 210 个设备例和 44 条序列逐项保持；总计 **322 cases / 89 sequences / 37 methods / 13 events**。格式、原文、明确取消、权限 / 配置 / 运行失败、关闭中的结果撤销及旧回调均有生产入口回归。权限窗口不能被应用强制关闭，cleanup 可以立即撤销回包，但租约须等原授权调用实际返回；无返回时保守持续 busy，不以注销 callback 冒充系统关闭。

当前 `a22f0bcb` 加本地 C05 的集中验证：iOS **627 Swift Testing + 29 XCTest**、App / Widget 与新 App-hosted target 编译通过；新 runner 在全新 iPhone 17 / iOS 27.0 arm64 模拟器执行真实 App-hosted **7/7**，失败、跳过和预期失败均 0，xcresult 留外置，专用设备 / 内部镜像已清理。新 target 最低 17，仅测试链接要求；产品 App 仍支持 16。新测试已接入默认 CI，远端尚未执行此未推送批次。增量编译最终 0 warning 不代表全工程无警告；本轮实际测试有 7 条 AVAudioSession 主线程运行警告，已定位到 service 每次首次 handle 的既有音量监听激活路径，需在 R21 / R22 修复，不能记作零运行时警告。

Android 十模块 **1046/1046**、扫码 / 选择器 focused **27/27**、App Lint 与 arm64 APK 通过；Lint **782 Warning / 1 Hint / 0 Error**，相较 C03 仅新增 4 条 CameraX 有新版本建议，没有新增抑制。最终 APK SHA-256 `3ddba66814c7ae115415da08d3514f6814d73f5e81303905dca14d88ee7be31d`，Rust 和两份 CameraX JNI 的 16KiB 对齐、zipalign 与 10 项许可通过；存量 libblurayjni 仍为 4KiB，保持同 C03 二进制 hash，R18 / R22 继续整改，不能称全 App 库已经支持 16KiB。补传递模块许可及统一七份许可的末尾换行后仅增量打包，正文与上游规范化内容一致，未假称重跑全量。

Harmony 最终全量行为 **810/810**；正式 HAP 构建包含 **807/807**，其后仅补两个行为测试文件，397 文件摘要证明生产源码未变。HAP SHA-256 `1a387ffea4b56a277726d399ce2b46293d07e3af3286ffa4b17f8cadc447efc0`，未签名；ArkTS **231** 条警告按路径与完整消息对比 C03，新增 **0**，三份扫码新类无定位警告。Python 工具 **166/166**、共享合同与 SSOT 通过；仓库无 Python venv，后端 venv 缺 jsonschema 的首次错误保留，实际门禁改用本任务既有外置 App tools venv，没有改后端环境。外置证据统一位于 `/Volumes/DISK/TmpBuild/moviepilot-r07c-scan/`；整合 `1e637f21` 后的源码 / 产物需另补受影响验证，不把本轮旧基态包作为整合后产物。

Frontend C05 类型与受控壳桥回归已接线：四项静态门禁（格式、Lint、类型、SDK 生成同步）均通过；完整 Vitest **453 文件、5793 通过 / 1 既有条件跳过**，正式站点与独立插件壳两次构建 exit 0。逐文件摘要确认验证期间四个变更文件保持不变，构建仅输出本任务外置目录；结果和产物清单见 `frontend-final/`。这些桥测试使用注入响应，不作为摄像头或 HTML 文件上传的设备证据。

**C05 与主分支整合证据（2026-12-12）：** App `ca86eb40` 保留 C05 恢复点与主分支 #191 搜索状态修复，未发生冲突。Android 八个上游变更文件和 45 个 C05 文件交集为零，扫码源码摘要前后保持；受影响 app / core-rust-bridge / discover 三模块共 **601/601**，失败、错误、跳过均零，新增 Compose 仪器测试 Kotlin 编译通过但未设备执行。未重复未变模块、Lint 或 APK，旧 APK 明确保留旧基态归属。Harmony 搜索保活和独立顶层 scanner 同时保留，全量 **813/813** 与官方集中 HAP 构建 / 校验通过；最终整合 HAP SHA-256 `506005463d18e147342c62f4459e4f029a1dd230755949c6aa3296e0f12dc5e7`，未签名，231 条警告新增 / 消除均零，398 文件摘要证明验证间生产源码未变。Python **166/166**、合同与 SSOT 通过。证据分别位于 `android/integration-final/`、`harmony-integration-final/` 与 `integration-shared/`；这不是相机、ArkUI 或真实 3001 插件交互验收。

**R07c-4b 首批真实 WebKit 证据（2026-12-12）：** 已实现独立的原 input 追踪器、原生 panel 协调器与 UIKit 文件来源 driver，尚未接入正式容器。同步预占在实际 WebKit 激活点拒绝第二个 chooser；只从 callback 的精确 frame 读取 nonce 对应原节点，文件 URL 交回 WebKit 构建真实 FileList，不伪造 File / change、不读入 Base64。全新 iPhone 17 / iOS 27.0 arm64 的 App-hosted 目标 **22/22** 通过，失败、跳过、预期失败均零：包括 label / showPicker / 动态节点 / open 与 closed shadow、同源 iframe、多选顺序、Unicode 名、16 MiB 加 31 字节与零字节真实内容、嵌套输入与取消释放，以及权限等待 cleanup。系统选择 UI 和权限授权边界仍使用注入，不能当作系统文件 App、相册或相机的实际操作证据。

首轮 **19/20** 保留失败：file:// 测试 iframe 被 WebKit 判跨源，后改为与正式插件一致的 mp-plugin://shell 同源夹具再通过。另查出测试 target 直接链接 Core 导致 App 静态实现和额外动态 framework 并存，旧 scan7 也有相同 13 条重复类警告；已移除多余产品依赖并重链，App / 测试包不再依赖动态 Core，新测试日志重复类计数为零。7 条既有 AVAudioSession 主线程警告仍在，Xcode 收集模拟器附加诊断时的 simctl error 72 也保留；实际 xcodebuild exit 0、xcresult 22 全通过及专用设备清理分别核对，没有把附加诊断失败写成零警告。证据在 `/Volumes/DISK/TmpBuild/moviepilot-r07c-scan/html-wk-final/`。

**R07c-4b 正式容器接线首轮（2026-12-13）：** iOS 18.4+ 正式热池已在首次文档加载前安装原 input tracker，按实际 WebView / frame 路由原生 panel；文件缓存跟随实际 WebView，归还、最小化、场景后台和进程终止撤销旧请求，新绑定不会复活旧 coordinator。UIKit `present` 返回尚未建立关联时，cleanup 也须等呈现完成再实际关闭。`build7` exit 0；全新 iPhone 17 / iOS 27.0 arm64 的 App-hosted **33/33**，失败、跳过及预期失败均零，结果和专用模拟器 / 内部镜像清理分别核对。新增证据包括真实文档 picker 呈现 / 关闭与立即关闭、正式池热复用、注入进程终止、停驻 A 失效不影响前台 B，以及默认 SDK 服务确实共享同一互斥实例。真实 WebKit 目录的相对路径 / 内容、多次选择 / 同文件重选与取消保留 FileList、不可信 frame 和脱离文档节点也通过。第三轮曾为 **31/32**：立即关闭测试错误假定 `present` 返回时系统已经挂接，修正为检查关闭 ACK 时真实 UIKit 关联均已拆除，并断言转场中不能提前 ACK；失败原件保留，不改写为通过。此轮仍有 **9** 条既有 AVAudioSession 主线程警告及附加诊断 simctl error 72；实际测试 exit 0，不称零警告。独立复核另查出来源菜单正在关闭时 cleanup 的重叠边界，已补单一 dismissal 归属，close 加入原转场并撤销待执行来源，不以第二次 dismiss 提前确认。最终 `build8` exit 0、App-hosted **37/37**，失败、跳过及预期失败均零，验证期间 iOS 文件摘要全部保持。新增真实 UIKit 菜单关闭重叠 / 正常来源衔接、来源 scene 后台通知、真实 WebKit 锚点导航保留和换文档撤销均通过；菜单来源分派和后台通知是显式注入，不声称实际点击系统 action 或实际把 App 切入后台。Pool 测试异步 teardown 等真实呈现、关闭及租约结束后才拆测试窗口，不超时假释放。最终仍有同样 9 条音频线程警告与附加诊断 error 72，专用设备和内部镜像清理已核对。证据索引 `html-wk-final/production-hook-verification.json`。

**R07c-4b SDK 生命周期补充（2026-12-13）：** 正式最小化只撤销临时 scan / picker，保留音频、Now Playing、插件身份与其他任务；服务按本桥原生身份创建和更新，空桥清理不再触发懒创建，旧脚本 context.sync 不能改写新绑定。SDK picker 的呈现、授权与物理关闭分别确认，扫码器等待串行采集停止及真实 UIKit 关闭后才回应全部 close 调用；重复旧回调不能解锁新租约。`build3` exit 0，专用 iPhone 17 / iOS 27.0 arm64 的 App-hosted **46/46**，失败、跳过和预期失败均零，9 个 iOS 变更文件在验证期间摘要全部保持。新增真实 UIKit 立即撤销 / 外部 dismissal 重叠、正式壳 park / restore 与双插件身份隔离通过；权限和 AV 硬件边界使用注入，静音循环 AVAudioPlayer 只证明播放器状态与 Now Playing 保留，不证明实体设备后台可听。首轮 **44/46** 的两项正式壳测试误用受保护的外部接收 setter 观察内部响应，改为仅测试使用的透明入口记录且原样调用正式 dispatcher 后通过；此前测试 Sendable 编译错误和失败结果均保留。最终有 **23 条**音频主线程风险 warning，及附加诊断 simctl error 72，不能称零警告；R21 / R22 仍需处理音频线程边界。专用模拟器与内置镜像均已清理，外置证据 `/Volumes/DISK/TmpBuild/moviepilot-r07c-scan/sdk-transient-final/verification.json`。

**R07c-4b iframe 归属与待决导航（2026-12-13）：** 两个同源、同 URL 的真实 iframe 中，旁支换文档保留原 chooser；owner 导航或 DOM 移除触发原 nonce/frame 复核，再经真实 UIKit 关闭归还租约。生命周期 probe/release 仅使用既有协调器，不能在撤销后重新建立绑定。异步导航策略绑定槽位代次；撤销同步且仅一次取消全部待决回调，旧 Task 不能在热复用后放行导航。正常主/子 frame hashchange 保留原窗口，实际主/子 frame POST 表单只改变 fragment 仍按换文档关闭，并独立确认新文档与原 input 消失。

旧生产基线 **46/48**，仅新增 owner 导航/移除两项失败；首修 **48/48**。补充四项后首轮 **51/52**：主 frame 用原生 `load(URLRequest)` 发 POST 虽已关闭 picker，却未证明新文档，改用真实 HTML POST 表单后，最终 `build-for-testing` exit 0、App-hosted **52/52**，失败/跳过/预期失败均零，四个 iOS 文件摘要全程保持。待决取消用例使用 WebKit 提供的真实 child frame 和正式策略事务入口，在 Task 开始前撤销；不声称挂住了真实 delegate 的在途 JS 查询。最终保留 **23 条**音频主线程风险 warning，专用模拟器与内部镜像清理已核对；外置证据 `moviepilot-r07c-scan/iframe-final/verification.json` 包含失败历史、xcresult 与验证边界。这些是无凭据包内壳和实际 UIKit 证据，不是 3001 插件上传验收。

**Android CI 取消回归（2026-12-13）：** SDK 批次 `95a47197` 的 PR iOS、Harmony、SSOT/Rust 通过，Android push/PR 均在 `AgentSseTransportTest.cancellingDuringBodyReadClosesOnlyItsOwnCall` 遇 SocketException；旧 push iOS 因后续推送取消，不能记为通过。独立配置提交 `ee3ba17c` 开启 FULL 异常和限定失败报告上传，其 Android push 通过、PR 失败，不能互相覆盖为全绿。完整栈结合真实取消屏障已证实：被取消 reader 的 socket 异常可能抢先作为 Flow 错误发出；明确失败的是 `/cancel`，当时 `/main`、`/ack` 均未取消且仍在读取。

生产 catch 在发布错误前检查当前协程活性，保留取消语义；未改 socket 取消、Rust 解析或正常错误回执。新增回归在真实正文开始后通过线程上下文获取实际 reader Job，阻住 `Call.cancel` 返回直至该 Job 结束，旧生产 **2 项/1 失败**；另用服务端真实截断确认活动流仍抛 IOException。修复后整类 **25/25**、core-rust-bridge 全套 **491/491**，零失败/错误/跳过，34 份 XML、源码冻结摘要和独立 review 已核对。均使用随机回环 HTTP 与合成身份，不是 3001 或 Android 设备验收。红绿、CI 完整栈与源码链保留在 `moviepilot-r07c-scan/android-cancel-ci/verification-summary.json`。包含该修复的 `c6951985` PR 作业四项均成功，其中 iOS App-hosted 实际 **57/57**，默认关闭的 API-only smoke 为 skipped；push 的 core 报告也确认 **491/491**，但 Android 整体因下述依赖获取失败，不能称两路全绿。

**Android Passkey 测试依赖（2026-12-13）：** `c6951985` push 中 `PasskeyBrowserTest` 七项均在 Robolectric Maven SDK 获取链失败，日志没有完整 HTTP 状态，未据此断言具体网络故障。现复用 Widget 的现有方案，由 Gradle 固定解析并 Sync API29/35 SDK，测试进程使用本模块离线目录。运行 SDK 仍为原 `@Config(29)`；API35 是 Robolectric 4.14.1 加载应用资源所需，不是更换用例系统或修改产品 compileSdk。仅准备 API29 的首次离线验证明确报缺 API35；补齐后使用 Gradle `--offline` 与独立空 Maven 仓库，原七项 **7/7**、零失败/错误/跳过，结束时该 Maven 仓库仍为空。源码、两份 SDK 长度/摘要、红绿日志与独立 review 见 `moviepilot-r07c-scan/final-c695-ci/auth-dependency-fix/verification.json`；本次未重复未变的 core 全套、Lint 或 APK，修复提交的最终远端门禁另行跟踪。

**iOS CI 冷启动预算（2026-12-13）：** `c6951985` push 原生步骤被十分钟上限终止，不能记通过。限定失败 artifact 的 `test.log` 实际记录 **57 started / 57 passed / 0 failed**，但首次 bootstatus 数据迁移耗时约六分钟，严格 xcresult 摘要启动后即遇步骤 timeout；artifact 没有完成的摘要、设备清理或测试结果留存。现将该步骤预算改为二十分钟，为冷启动、测试、摘要与清理留量，单用例上限、严格计数、零跳过要求和总作业上限均保留。日志与 artifact 摘要见 `moviepilot-r07c-scan/final-c695-ci/`，修复后仍需最终 SHA 的终态证据，不拿 PR 同源绿作业替代。

**CI 修复终态（2026-12-13）：** 包含上述取消、Passkey SDK 与冷启动预算修复的 `995a76bb`，push `49026869065`、PR `49026875980` 均终态 success，**8/8 jobs** 成功。两组 iOS 严格 xcresult 各 **57/57**、失败/跳过/预期失败均零，xcodebuild exit 0，模拟器 shutdown/delete 及结果留存均完成；Android SDK 准备、单测与 APK 校验、Harmony HAP、SSOT/Rust 均通过。PR 检出的是包含该 SHA 的测试合并提交 `fb761bb4`，push 检出精确 SHA；默认关闭的 API-only UI smoke 两组均 skipped，未记为通过。终态与摘要见 `moviepilot-r07c-scan/final-995a-ci/ci-status.json`，后续提交仍分别跟踪自身门禁。

**后续 Files 提交的独立 CI（2026-12-13）：** `fdf0f03e` 的 push `49028827926` 四项成功；PR `49028831768` 的 SSOT/Rust、Android、Harmony 成功，iOS 原生能力失败，合计 **7/8 jobs**。PR 严格摘要为 **56 通过/1 失败/0 跳过/0 预期失败**、xcodebuild 65，失败用例为 `testOwnerIframeHashPreservesPanelButPostClosesIt`；这次并非步骤超时，不能沿用前一 SHA 的全绿结论。原 CI 的两个 False 共用调用行，不能仅凭通用失败文字判定具体转场属性。原始日志、局部提取的 xcresult 文本和终态复查保留在 `moviepilot-r07c-scan/final-fdf0-ci/`。

**iframe 起点快照修复与本地回归（2026-12-13）：** 复核发现旧分类在异步 nonce 查询后读取 `location.href`，同文档 hash 已变化时会把目的 URL 当作导航起点。受控回归从真实 WebKit 消息捕获 frame，真实 `history.replaceState` 改变 DOM URL 后进入正式 policy seam；旧生产定向 **3 项中 2 通过/1 失败**，明确失败为原 chooser 进入关闭转场。它证明了该竞态，不冒充原 CI 调度已被完整还原。真实 delegate 的被动附件另确认本轮 source/target URL 为旧无 hash URL、目标为新增 hash、GET/other 且无 body。

Pool 现于同步策略入口固定真实 `frame.request.url`，异步阶段仍校验原 nonce、lease、取消及绑定代次；不再从迟到的 DOM href 分类。缺失起点不给 hash 豁免，POST、reload、带 body 及同 URL 无 fragment 的新文档仍关闭选择器。新增真实 hash 后 reload 负对照，明确观察保留完整带 hash URL、document sentinel 与原 input 消失及物理关闭；没有预设“带 fragment 的同 URL 赋值必然换文档”。独立 review、严格格式和 diff 检查通过，集中 build-for-testing exit 0；iPhone 17/iOS 27.0 arm64 完整 App-hosted **60/60**，失败/跳过/预期失败均零，三个新增用例及原 CI 用例均实际 Passed，三个源摘要全程不变。红测运行期间经授权追加 reload 测试，红测证据明确仍对应先前冻结的三个编译用例，不把新增项记作已执行。

严格摘要仍有 **23 条**既有音频线程风险 warning；appearance、WebKit/系统日志和诊断 simctl error 72 另存，实际测试 exit 0。专用设备 shutdown/delete 后已核对消失，内部独占镜像已删除，外置红/绿 xcresult、源码和二进制摘要、导航附件及警告明细保留在 `moviepilot-r07c-scan/owner-hash-race/green-run/verification.json`。本叶不是实际系统 Files 选择、相机或真实 3001 上传验收；本地 27.0 也不代替 CI 的系统版本，新最终 SHA 远端门禁另行追踪。

**d521 远端终态与测试准备修正（2026-12-13）：** push `49033300439`、PR `49033304717` 全部作业终态，合计 **6/8 成功**；两组 iOS 均 **59 通过/1 失败/0 跳过/0 预期失败**，xcodebuild 65。失败分别是 SDK picker park 用例和 pending frame policy 用例的正式 shell-ready 15 秒准备等待；日志实际记录 WebContent/Networking 启动约 14.8 秒和 29.5 秒。原 hash/POST 与三个新增导航回归在两组均通过，不能据此将整个 iOS 门禁记绿。其余 SSOT/Rust、Android 单测/Lint/APK、Harmony 各 929 项及 HAP 均通过，设备清理和失败结果已留存，详见 `moviepilot-r07c-scan/final-d521-ci/ci-status.json`。

测试侧将九处包内 shell 准备统一为有界 45 秒，仍完全等待正式 `whenShellReady`；成功和失败均附真实状态/耗时，进程终止提前结束，准备失败直接抛出，避免旧用例报错后继续执行业务。生产逻辑、实际业务 5 秒断言、单项 120 秒和严格计数不变。严格格式、diff 及一次 build-for-testing 通过；全新专用 iPhone 17/iOS 27.0 arm64 整个 App-hosted 目标一次 **60/60**、零失败/跳过/预期失败，源码与实际安装二进制摘要一致。16 份正式准备附件覆盖九处调用点，实际耗时 0.59–1.87 秒，未在本地复现 CI 的冷启动迟延；最终提交仍须独立跟踪远端门禁。23 条既有音频 runtime warning 及诊断 simctl 72 保留，专用设备/内部镜像清理并核对；证据见 `moviepilot-r07c-scan/shell-preparation/native-run/verification.json`。本叶不增加设备/真实 3001 业务验收范围，R07c 与完整目标继续未完成。

**7abad 远端终态与导航完成修正（2026-12-13）：** push `49036995947` 与 PR `49037000327` 合计 **7/8 作业成功**；PR 原生 60/60，但 push 59/60，唯一失败为主文档导航后三项合并 DOM 断言 false。16 份 shell 准备附件全部成功，不能继续归因于准备超时；原结果不能定位具体哪一项 DOM 条件失败。现通过 DEBUG 默认关闭的只读回调观察正式 delegate：普通 load 绑定真实返回 token，真实 HTML POST 在唯一目的地址的 commit 绑定 token，仅匹配的 didFinish 允许读取 DOM，匹配失败立即结束。URL/isLoading 不再单独充当完成证据，原 5/10/45/120 秒预算和生产策略保持。

一次增量编译和一次原 App-hosted 全目标 **60/60** 通过，失败/跳过/预期失败均零；两项目标实际 token 的 start→commit→finish 及三项 DOM 分别留附件，527 个既有 iOS 输入与三个安装二进制摘要前后一致。专用模拟器和内部镜像已清理；17 条编译 warning 位于未改 MainShell，23 条既有音频运行时 warning 保留。外置 `moviepilot-r07c-scan/shell-preparation-followup/report.md` 与 `native/summary.json` 可复核。本地 iOS 27.0 不代替修复后最终提交在 CI 系统上的验收，7abad 的失败仍保留。

**R07c-4b 音频来源修复（2026-12-13）：** 参照固定 WebKit 源码，`audio/*` 的有效系统类型改为 movie，精确 `audio/mpeg`/`.mp3` 的文档提示仍保留；原 accept/capture 字符串不改写。capture 只按 ASCII 规则识别 user，其余已存在值偏好后置；实际镜头不可用时回退另一镜头。存在 capture 且相机可用时优先相机，类型无交集则回退实际可用相机类型，并依据最终 movie 类型申请麦克风；目录保持优先走文档。`build-for-testing` exit 0、App-hosted **57/57**，零失败/跳过/预期失败，两个变更文件摘要保持，独立 review 无阻断。

新增证据包括真实来源菜单→PHPicker 视频/混合筛选与物理关闭、精确音频/目录的真实文档窗口，以及注入的相机/麦克风拒绝、等待中撤销和迟到授权只确认一次关闭。相册来源通过正式 `selectSource` 入口注入，不声称实际点击系统菜单；权限与可用性同样注入，未呈现假相机，不证明真实授权或录制。此音频批次未验默认无 hook 的 WK 对照、系统 Files 实际选择或真实 3001 插件上传；后续 Files 小文件证据见下，不能把固定开源源码当作所用系统二进制的实测结果。最终仍有 **23 条**音频主线程风险 warning，专用模拟器/内部镜像清理已核对，外置证据 `moviepilot-r07c-scan/audio-capture/verification.json`。

**R07c-4b 系统 Files 与真实 multipart（2026-12-13）：** 专用 iPhone 17 / iOS 27.0 arm64 通过 Safari 下载本轮唯一命名的 **100 字节**合成字幕，经正式插件市场、联邦插件热池及原 HTML input 进入系统 Files。最终 UI6 **1/1 通过**，失败/跳过/预期失败均零：先实际点击关联 label 选择，再从原 input 重选同一文件，两次真实 change 经正式 FormData / Native Bridge 上传，服务端严格解析 multipart，核对文件名、完整字节和 SHA-256；插件主动清空 input 后仍能重选。第三次实际打开并取消，确认窗口关闭、原控件重新可点且回执仍只有两份。本轮模块资源的实际发送摘要与当前源码摘要一致，排除旧缓存代替新模块；导出的系统选择器与回执截图已核对。

UI1 首次标签激活未打开窗口、UI2 的 Recents 无下载文件均为失败原件保留；测试增加真实可点等待和“浏览→我的 iPhone→下载”路径，未伪造 FileList/change，也未改用注入 delegate 代替操作。UI3/4/5/6 均各 **1/1 通过**；UI6 使用最终模块身份和标签优先路径。最终仍有 **1 条**既有布局 runtime warning 和附加诊断 simctl error 72，实际 xcodebuild exit 0；没有把它们改写为零警告。夹具自身 **5/5**、Python 工具全量 **171/171**、Ruff 及严格 Swift 格式通过，既有 ResourceWarning 与故意缺失 fixture 的 stderr 保留。测试后仅停止本次回环服务、删除专用模拟器及内部镜像；外置原始结果、截图、回执和清理记录保留在 `moviepilot-r07c-scan/system-files-acceptance/verification.json`。

这条证据使用独占 **5337 合成 API**，不是本机 3001 正式上传插件验收；没有启用、重载或改写用户后端插件配置。系统 Files 的目录/大文件、真实相机及默认 WK 对照、旧 iOS 仍待验收；现有 multipart 整文件 Base64 / Data 也未由 100 字节样本解决。系统选择器这一小文件路径已有实测，C05/R07c/R20 及总目标继续保持未完成。

**C05 尚未完成：** 当前 **R07c-4b / HTML 选择与扫码互斥补全** 仍待目录/大文件系统选择、实际 capture 对照及真服务接线验收；并行开始独立的 R08a。iOS 16–18.3 只有来源场景模态守卫，不能沿用上述 18.4+ 证据。目录 URL / FileList 已有 WebKit 回归，系统 Files 小字幕已实际上传两次，但正式插件大文件上传链仍未验收，现有桥 multipart 的整文件 Base64 / Data 也不能由 chooser URL 回归代替。3001 健康检查可用，但本轮只读预检的运行态 Vue remotes 为空，尚未具备正式上传插件入口；磁盘插件源码不是运行态挂载证据。不能用 partial 能力声明替代缺失功能。R20 仍需实际相机 / 权限 / 系统关闭及真实 3001 插件路径验收；Android 设备按用户选择暂缓，Harmony 输入法授权仍未获确认。本叶及总目标均保持未完成。

## R08 鸿蒙 AI 交互恢复（R08a/R08d 本地验证通过）

R07b 已接入事件归约、choice/attachment/message_update、保护交付、完整 callback 和 processing 轮询，不重做旧审计描述。R08 从当前生产缺口分包；任何主机回归都不代替 ArkUI 和真实 3001 验收。

| 子项 | 实施合同 | 当前证据与边界 |
| --- | --- | --- |
| R08a 目录失败保真 | sessions/commands 的 HTTP、JSON、业务拒绝和坏条目明确失败；合法空成功可清目录；初始化两类结果独立提交。失败保旧值，历史 sheet 内有准确提示和重试，离页/换身份撤销迟到结果 | 本地代码/主机回归/HAP 通过，实际 ArkUI/3001 待验；生产 Repository→系统 HTTP ABI→页面组合链已运行，不冒充真实 socket 或设备 |
| R08b 非空旧历史恢复 | 用可信轮次关联与展示版本/水位区分落库确认；同 ID 权威替换，未确认本地轮次保留，重复身份原子拒绝；兼容旧服务而不自动重发业务或 PUT 整段历史 | 三端已接入版本协商、提交回执与未确认消息保护。隔离 Web 联调和三端主机验证通过，后端已开放协商，真实服务和设备验收待完成 |
| R08c 已选后续流效果恢复 | 现代 choice 复查正式执行领取回执后显式恢复，已领取不重发；传统 callback 另补幂等/状态合同；未知结果不能清 consumed 自动重试 | 三端与 Web 已合入，真实服务和设备待验 |
| R08d 保护与设备闭环 | Ability 后台/窗口销毁撤销独立秘密及迟到交付；保留普通会话，覆盖真实 ArkUI 历史、选择与恢复 | 生命周期代码、主机回归与 HAP 通过；真实 Home/ArkUI/系统选择器/3001 链待验。主机执行生产 Ability 方法，不代替系统通知及屏幕验收 |

只读预检及源码清单位于 `moviepilot-remediation-r08/preflight/`。R08/B01 不因目录子项开始或局部回归通过而销项。

**R08a 实现与回归（2026-12-13）：** Repository 两类目录复用正式 `agentResponseEnvelope`，HTTP/JSON/业务/已知字段错误整次拒绝，不静默过滤坏行，也不将数值转字符串。正式可空会话字段、命令 category/type/pid 与未来元信息仍兼容；合法成功空数组真实返回空。页面按目录分别保存请求序号、loading/error，初始化独立提交，失败保同账号缓存，成功只清自身错误；历史和命令 bindSheet 内直接接线失败提示与真实重试，错误态不再呈现“暂无”。认证撤销/离页/显式切会话仍撤销迟到结果，不新增消息副本或业务自动重发。

目录新增 **88 项**在旧生产为 **8 通过/80 失败**，修复后 **88/88**；页面新增首批八项在旧页失败，真实 HTTP500→生产 Transport/Repository→页面保缓存→正式空信封重试组合链也已通过。独立 review 另发现同一会话 SSE start 规范化 ID 时目录被误丢：两项实际 Controller/Parser 回归先 **0/2**，改为核对账号/页面资格而不绑定临时会话 ID 后页面 **37/37**。显式切换仍由 pageEpoch/认证/Controller/请求序号拒绝，不能把兼容别名扩展为接纳旧页结果。

最终集中执行既有完整 Harmony 脚本：SSOT、主机 **915/915**（失败/取消/跳过均零）、Rust NAPI、ArkTS/HAP 与产物校验均 exit 0，五个源文件摘要全程保持。HAP **76,800,347 字节**，SHA-256 `c21a2617cfaa56e31fcc7d1be255ef9ec89c379e499095cfed79e0b921052e52`。编译保留 **231 条** ArkTS warning 记录，未定位到本叶修改行；页面录音方法的五条系统能力/权限提示位于未改动代码，不称全工程零警告。无 signingConfigs，产物仍未签名；一次性 TMPDIR 已清，共享构建缓存保留。证据见 `moviepilot-remediation-r08/final-gates/verification.json`，早期环境失败、红测与初次 202 项组合快照单独保留，未把旧快照冒充最终全量。

**R08a 设备边界：** 本轮重查发现外置 SDK 和任务 HDC 二进制均存在，既有服务在 `127.0.0.1:18710` 可列出目标，但目标 `127.0.0.1:10012` 为 Offline；不能继续笼统写“HDC 不存在”。工程签名为空，未安装本批 HAP。3001 readiness 实际 HTTP200，尚未执行真实会话目录/ArkUI sheet 错误与点击重试验收；此前任务输入法隐私选择也未代用户接受。主机测试替换系统 HTTP/Rust ABI，移除 ArkUI Builder，只证明真实生产方法及接线，不能证明屏幕展示。完整 R08/B01 和 39 组总目标继续未完成。

**R08d 生命周期实现（2026-12-13）：** 正式 EntryAbility 按实例汇总前台与 WindowStage 同时存在的资格；后台、窗口销毁和 Ability 销毁同步撤销该实例。Repository 只通知已缓存 Controller，新建 Controller 继承当前资格；Controller 默认关闭保护展示，必须同时满足前台与页面挂载。Adapter 在资格每次实际开关时换代，已展示秘密立即清空，旧请求和隐藏期新建请求不能借回前台重新取得秘密资格。普通 SSE、choice 和上传页面归属不因本接线取消，不调用 detach；旧 owner 清理也不能关闭另一有效前台 owner，重复 active 通知不撤销有效请求。

新增生命周期回归先在 `5ec8c30f` 基线 **13 项中 3 通过/10 失败**，失败落在秘密清除及隐藏请求资格的产品断言；首轮缺少正式 callback `message` 字段的夹具错误单独保留，未计作产品红测。修复并加强重复通知、原请求延续等断言后 **14/14**。回归执行完整生产 Ability/Repository/Transport/Parser/Controller/Adapter 和实际 Page publisher/选择上传方法；系统 UIAbility、窗口、HTTP、Rust 与选择器 ABI 受控，没有真实系统 Home 或 ArkUI 绘制证据。独立 review 实际读取四个生产文件和六个测试文件，未发现阻断问题。

随后集中执行既有完整 Harmony 脚本一次：SSOT、全量主机 **929/929**（失败/取消/跳过/todo 均零）、Rust NAPI、ArkTS/HAP 与产物校验均 exit 0，十个源文件摘要与预检及构建记录一致。HAP **76,801,223 字节**，SHA-256 `402199fbeeb2b8a7973426f1d01e7723015d5c3131bef40e3daf5335c146b563`。**231 条** ArkTS warning 均可映射至前一 R08a 门禁的原记录，未落在本叶修改行，未声称全工程零警告。无 signingConfigs，仍为未签名包；确认空目录、无构建进程和打开文件后，仅删除本次独占 TMPDIR，保留日志、HAP 和共享缓存。原始日志、摘要、警告明细与清理记录见 `moviepilot-remediation-r08/protected-background-final-gates/verification.json`；基线红测及最终 14 项见 `protected-background-preflight/verification.json`。

**R08d 未验收范围：** 未安装本批 HAP，也未执行真实 Home/前台切换、窗口销毁恢复、系统后台截图时序、ArkUI 历史与 choice、实际 image/file picker 或 3001 Agent 上传回执。多 owner 主机回归只证明生命周期资格汇总，不能扩大为多窗口聊天验收。设备与签名条件须在继续验收时重新核对；R08b 历史确认水位、R08c 已领取效果恢复仍未修复，R08/B01 与原 39 组均保持未关闭。


**R08b B1 数据库基础（2026-12-13）：** 后端本地提交 `1b025fd42e6723d9398a75fba6726e4145bbaebe`（tree `0bfbbcd6715e4dcfee0ecb1399df03850a369ea6`）实现按实际行/主体/epoch 绑定、数据库展示 CAS、稳定输入准入和同行展示/回执原子提交；旧重复行保留，None/空串主体分别处理。显式清空不复活选择记录；迟到写入不能复活删除实例。TTL 和单行删除保留其他重复行所需的工具去重回执；创建、同步/异步删除与孤立回执维护按实际数据库锁顺序收口。没有把进程内互斥或 accepted 当作提交/执行成功。

完整后端文件分片覆盖 **1,302 个测试文件**，最终 **25,178 passed / 25 skipped / 0 failures / 0 errors**；三项首轮失败为隔离库缺建回执行锁表及两份耦合生成文档，补齐后全量复验通过。12 个最终索引 Python 文件 Pylint、全 app Pylint、11 项类型/架构/复杂度/并发/异步/任务/服务定位/Ruff/维护检查均通过；本地 macOS coverage ratchet **83.34%** 仅作诊断，没有改写覆盖率基线。真实 PostgreSQL **18.6 / READ COMMITTED 18/18** 通过：两独立进程同 turn 唯一准入、writer 实际 CAS `[1,0,1]`、回滚、删除重建、保留与双向锁等待、生产迁移重复升级/降级。任务数据库、容器、VM 和一次性测试目录已清理，原服务未重启。外置证据：`moviepilot-remediation-r08/history-persistence/final-verification-v3.json`、`final-coverage-v3/ratchet.log`、`postgres-acceptance/acceptance-summary.md`。

**B1 边界：** 此提交只保存数据库基础，尚未推送。工作区原有两项本地提交保持不变；发布到当前远端前还需处理实际迁移祖先关系。API/stream/steering/choice/传统收集器、Web 全写者及三端恢复消费者尚未贯通；v2 能力未启用，非空旧历史问题与 R08/B01 继续待完成。真实 3001、正式 UI 与设备验收不能由上述离线数据库证据替代。

**R08b B2 基础接线（2026-12-13，待整合门禁）：** 版本仓库已装配到既有 persistence worker，返回值等待实际事务终态；准备会话的来源元数据、同行摘要及标题 CAS 已接通。独立复核真实复现并修复三项问题：并发准备覆盖首次别名、旧 ORM 与新元数据拼成混合快照、省略标题意外改名。数据库逐列条件补缺并刷新同一行；省略标题保留原值，显式空白才重生成。DB 与 worker 合计 **70 项**通过，其中新增 **12 项**用真实独立 SQLite 事务控制竞争；该段首次记录时尚无扩展 PostgreSQL 实证；随后用同版生产 Oper、Adapter、UoW 在独占 PostgreSQL **18.6 / READ COMMITTED** 完成新的 **18/18**：首次别名两种写序、准备与展示并发一致快照、五类省略标题、显式空白标题、受保护遗留写者的异常分类及真实提交前错误回滚。真实 SQL 锁等待和实际行数已保留；数据库异常分类不单独证明 HTTP `428` / `409`。三项 DB 核心源码在运行前后和清理后哈希一致；任务容器、VM、数据和缓存已清理，用户六个原容器、配置、套接字及 3001 服务 PID 均保持。证据 `moviepilot-remediation-r08/b2-summary/postgres-acceptance/summary.md`、`results.json`、`cleanup.json`；不以旧 B1 结果外推本批。

HTTP 的 prepare、同行 GET/指定回执及 PUT CAS 使用严格模型、明确协商和成功/错误确认头；受保护历史的旧无版本 PUT 精确返回 `428`，普通竞争返回 `409`。最终 HTTP/DTO **122 项**、共享黄金 DTO 子集 **73 项**零差异；真实 ASGI、worker 和独占 SQLite 受测，认证主体为合成夹具，不是 3001 登录验收。新增独立 v2 共享合同保留 v1 字节不变；最终工具全量 **189 项**通过，合同门禁覆盖 **6 个 schema / 436 个案例 / 100 个序列**。这些序列目前验证合同和预期，没有冒充三端生产归约器执行。

本阶段当时仍为 `history_versions: []`；v2 stream/callback 在副作用前明确拒绝，完整发送、Web 和三端恢复仍待接线，原非空旧历史红测未转绿。后端整合完整 suite、最终索引门禁、远端 CI 与服务/设备验收另行记录。外置证据位于 `history-contract-preflight/b2-facade/`、`b2-summary/review/`、`b2-http/` 和 `b2-ssot/root-blank-seed-final/`，不把本段基础接线计作 B01 或 39 组中的新增关闭项。


**主线交付与继续实施（2026-12-13）：** 按用户要求，App [#196](https://github.com/jxxghp/MoviePilot-App/pull/196) 已合入默认主线 `v2`，合并提交 `d9df3a5d092d36c36a3e35035ae06301d09d460a`；本地已切换 `v2` 且与远端一致，已合并的 `codex/three-platform-scan` 本地及远端分支均删除。最终分支头 `39d219a6` 的 push / PR 共 **8/8 作业成功**，两组严格原生测试各 **60/60**，失败、跳过、预期失败均零；Python 工具各 **189/189**、Rust **62 项**、Harmony 主机各 **929/929** 与 HAP 校验通过，Swift core 各 **29 XCTest + 627 Swift Testing**，Android 各十模块单测任务、Lint 和 APK 校验通过，日志未给单测总数。API-only UI smoke 按配置跳过，成功 CI 未上传 xcresult，不能据此导出三项 DOM 附件。旧 `7abad` 的失败证据仍保留。合并时主线另有 #194 的 Android 下载页更新，因此实际合并树与旧 PR 测试合并树不同；合并 SHA 的 run `49044819590` 被后续主线推送自动取消，四项作业均取消，不计作成功或代码失败。#195 的直接子提交 `a3d957ae` 完整包含该合并，新增四个 Android 播放器文件；其 [run `49044852423`](https://github.com/jxxghp/MoviePilot-App/actions/runs/49044852423) 已实际终态 **4/4 success**，iOS 原生 **60/60**、失败/跳过/预期失败均零，专用模拟器 shutdown/delete 日志及清理终态已核验。该次 artifacts 仍为空，API-only UI smoke 跳过。Android 集中脚本仍只执行原十模块任务，未执行 #194 新增的 `:feature:download:testDebugUnitTest`，不扩大该测试覆盖结论。外置证据 `moviepilot-r07c-scan/final-39d219-ci/` 和 `merge-196/`。

后端已在不改变 HEAD、索引和现有改动字节的条件下切到本地 `v3` 继续，尚未推送。B2 首轮整合全量 **25,317 passed / 8 failed / 25 skipped**（1,303 文件），Ruff 导入排序、启动采样和 coverage ratchet 也曾失败，原结果完整保留。八项失败对应两个裸 ASGI 装配夹具、技能版本生成、翻译与 schema 导出；修复后相关 **179 项、22 项、58 项**聚焦回归通过，启动模块数恢复且三次中位数低于原 3 秒预算，最终冻结树 `e2066089` 全量 **25,325 passed / 0 failed / 0 errors / 25 skipped**，25,350 项身份与首轮一致，原八项失败转绿且跳过项及原因不变。17 个索引 Python 文件 Pylint 和 **14 项**治理命令均通过；启动三入口三次采样中位数 2,755.839 / 2,440.144 / 2,406.391 ms，低于原 3 秒预算。九份原始覆盖率数据保留，行覆盖率 **83.36%**，1,261 源文件齐全且 ratchet 通过；没有写覆盖率基线。此为本地 macOS 证据，不能代替远端 CI。B2 已在 `v3` 保存本地提交 `cd15d724`，未推送；当前正在与已更新上游整合，迁移分叉及整合后复验仍待完成。外置证据 `history-contract-preflight/b2-final-v3/verification.json`、`governance/summary.json`、`anchor.json`。技能再生成的原差异仅为版本 85 回退 84，没有删除指南正文。生产历史版本能力仍关闭，R08b 实际发送和三端恢复、设备验收及 39 组总目标继续未完成；后续修改按用户要求直接在各仓主线实施。


**主线进度文档与 Android 漏测补齐（2026-12-13）：** 文档提交 `733bba6c20998430212855d76021b21b81e6f110` 已推送 `v2` 并核对远端一致；对应 [CI `49047699153`](https://github.com/jxxghp/MoviePilot-App/actions/runs/49047699153) **4/4 作业成功**，iOS 严格原生 **60/60**、失败/跳过/预期失败均零，Swift Testing **627 项 / 84 suites**；原始日志确认专用模拟器 shutdown/delete，artifacts 为零，API-only smoke 仍按配置跳过。该结果属于此精确 SHA，不能证明后续改动。现已将 `:feature:download:testDebugUnitTest` 加入 Android 集中脚本；实际单独执行新增下载模块 **21/21**、三个测试类，零失败/错误/跳过。首轮因本机 `local.properties` 指向 NDK 27.2 而工程要求 27.0 在配置阶段失败；沿用既有任务 init 覆盖、仅做 JVM 验证后通过，未改用户配置或工程 NDK 版本，不当作目标 NDK APK 或设备证据。脚本语法和 diff 检查通过；补齐后的远端执行结果仍需跟踪。外置证据 `moviepilot-r07c-scan/merge-196/ci/doc-733bba6c/terminal-verification.json`、`moviepilot-remediation-r08/android-download-ci/verification.json`。


**主线同步与最终本地整合回归（2026-12-13）：** 用户要求同步其他 AI 已推送的代码后，App `v2` 已与远端 `a5d7fb1b` 一致。CI 脚本补齐下载模块测试的 `ff390696`（run `49056305958`）及其最新包含提交 `a5d7fb1b`（run `49058312209`）均已实际终态 **4/4 success**；两次日志均有 `:feature:download:testDebugUnitTest` 的真实执行任务，未标缓存或跳过，远端日志没有 XML 总数，不能套用本地 21 项。iOS 严格原生两次均 **60/60**、失败/跳过/预期失败零，专用模拟器和一次性目录清理通过；Swift Core 分别 29 XCTest + 627 Swift Testing、30 XCTest + 634 Swift Testing。API-only smoke 仍按配置跳过，artifacts 为空。证据 `moviepilot-remediation-r08/android-download-ci/remote-ci/`。

后端先将已解决迁移分叉的树 `1beb834d` 保存为本地整合锚点 `e2a8a0d2`；干净锁定环境全量 **26,081 passed / 25 skipped / 0 failures / 0 errors**、本地覆盖率 **83.52%** 通过。随后无冲突整合上游 EXDEV、SQLite WAL/批量 lease heartbeat、媒体年份和 RSS 副标题/标签四提交，最终 tree `69f3cebb`、提交 `7feadba4a` 已推送 `v3`，本地/远端一致，已合并的 `codex/agent-history-versions` 本地分支安全删除。最终树全量 **26,103 passed / 25 skipped / 0 failures / 0 errors**（1,310 文件），25 项跳过身份与原因与前轮相同；**13/13** 治理命令通过（含 12 项 required 与全 app Pylint 0 诊断），71 个变更 Python Pylint 10.00、完整 mypy 1,275 文件、架构策略 109 项通过。dependency/runtime 等快照语义完全匹配，没有写基线；启动三入口各三次采样中位数 **2,607.546 / 2,658.121 / 2,536.875 ms**，均低于原 3 秒预算；本地覆盖率 **83.55%**、全部 1,272 源文件齐全且 ratchet 通过，没有改覆盖率基线。后端远端最终 SHA CI 另行跟踪，推送成功不等于门禁通过。

合并迁移 `c7e0a3f5b912` 保留 workflow/history 与通知原分支祖先，升级补齐缺失分支，降级在任何破坏性操作前明确拒绝并要求完整备份恢复。SQLite 聚焦 101 项与独占 PostgreSQL 18.6 / READ COMMITTED **8 条探针 + 1 fresh-head** 已通过；最新四份迁移内容摘要与该 PostgreSQL 受测来源一致，复用这项窄证据，不称重新执行或生产库验收。外置总索引 `history-contract-preflight/latest-mainline-sync/final-validation/verification.json`，迁移证据 `upstream-integration-review/merged-postgres/`。任务 PostgreSQL 载具已清理，用户六个容器、配置与 PID652 未动。真实 3001 仍监听但健康请求超时，没有重启或改写配置；正式服务与三端设备验收未因此完成。

当时 Web 历史消费者首轮 454 文件、5,825 项通过和 1 条条件跳过（指定纽约时区单跑通过），复核又发现 v2 完整消息被旧归一截断/改值、未确认会话受 120 上限淘汰等真实缺口，正在补修并重新整合最新前端上游；首轮绿色不能代替最终补修树验证。后端 v2 stream/callback 与三端消费者尚未完整贯通，生产 capability 继续 `[]`。R08b、B01 与原 39 组总目标均未新增销项。


### R08b 旧服务断线与非空历史恢复（2026-12-13）

| 范围 | 当前行为与证据 |
| --- | --- |
| 后端 `v3` | `02e987a8` 增加目标消息原子替换。随后 `f965e7e1` 在响应返回前登记传统命令，收集和保存归同一应用任务。客户端未读首帧、中途断开、读取取消均不撤销执行，业务超时返回错误并结束。全量 26,137 通过、25 跳过，覆盖率 83.56%，11 项静态检查通过。[单测与架构](https://github.com/jxxghp/MoviePilot/actions/runs/49087061178)及 [Pylint](https://github.com/jxxghp/MoviePilot/actions/runs/49087061158) 成功，两个 CI proof 作业跳过。 |
| Web `v3` | `661cf4d7` 保留未确认内容并提供重新读取和明确放弃操作。[前端 CI](https://github.com/jxxghp/MoviePilot-Frontend/actions/runs/49082225722) 成功，格式作业跳过。本地浏览器在 1440×900 与 390×844 使用模拟接口验证，恢复操作只发送 GET。 |
| HarmonyOS | 旧服务返回非空旧历史时，按消息 ID 完整替换已有行，稳定 UI 身份。相同正文不合并，缺席的本地消息单独标识。重复身份和角色冲突整次拒绝。会话切换在同账号内存中保留未确认行，明确放弃需同会话读取成功。删除或退出账号清理。未提供进程重启后的持久化恢复。 |
| Android | 旧服务历史滞后时按唯一消息 ID 替换已有行并稳定 `uiId`，相同正文绝不合并，缺席的本地行保留并标注分界；临时会话名通过 `client_session_id` 切换正式 ID 前须整份历史校验通过，重复 ID 或角色冲突原子拒绝且保持原身份。会话切换在同账号内存暂存未确认分支，历史表展示未确认对话，删除、别名归并与退出账号同步清理，明确放弃须当前可见且本次读取成功。 |
| iOS | `AgentConversationAdapter.restoreHistory` 与 `NativeAgentChatStore` 同步接入旧服务滞后历史保留：按精确 `wireID` 整行替换并保持 UI `id`，相同正文绝不合并，缺席本地行保留并展示分界、`重新读取` 与 `放弃未确认内容，仅看服务器记录` 操作；临时会话别名在整份历史校验通过后才切换，重复 ID 或角色冲突原子拒绝且保留原身份。同会话 `stopCurrentTask` 保留未确认归属，切换会话在同账号内存暂存并在历史面板呈现，删除、别名迁移与登出同步清理；显式放弃须当前可见周期未离开且读取成功。 |
| 回归 | Harmony：原两项丢消息用例由 0/2 转为 2/2，最终 SSOT、941/941 主机测试、Rust NAPI、ArkTS、未签名 HAP 构建及包校验通过，仍有 231 条 ArkTS 警告。Android：新增滞后保留/拒绝坏身份/显式放弃、别名校验后切换、切会话暂存/删除/退出清理回归，并同步 8 处旧 `single()` 断言；`:core-rust-bridge:testDebugUnitTest`（39 suites / 551 项）与 `:feature:agent:testDebugUnitTest`（3 suites / 17 项）及 `:feature:agent:compileDebugKotlin` 全部通过，失败/错误/跳过均零（使用本机 NDK 27.2 JVM 测试覆盖，不含项目 NDK 27.0 APK 或设备验收）。iOS：新增滞后保留/同正文不合并/显式放弃、别名坏历史原子拒绝、切会话暂存恢复回归；改动文件 `swift-format lint --strict` 零诊断，SwiftPM 全量 30 项 XCTest 与 637 项 Swift Testing（85 suites）全通过，`xcodebuild build-for-testing`（App + WidgetKit + 测试包）通过且改动文件零警告（不含真实 3001 或实体设备 UI 验收）。 |

证据在外置 `moviepilot-remediation-r08/` 下的 `backend-traditional-owner/current-mainline/`、`frontend-history-final/browser/`、`harmony-legacy-recovery/`、`android-legacy-recovery/` 和 `ios-legacy-recovery/`。本次 HDC 目标离线，3001 健康请求超时，未安装或验收真实 ArkUI/iOS 设备交互；Android 设备按用户选择暂缓。下一步推进后端及全端 v2 stream/callback 生产恢复接线，服务继续声明 `history_versions: []`。R08b、B01 和 39 组总目标保持开放。


### R08b Android 版本 2 历史恢复（2026-12-14）

后端 v3 已合入流式发送与选择回调，并包含 [#7864](https://github.com/jxxghp/MoviePilot/pull/7864)、[#7872](https://github.com/jxxghp/MoviePilot/pull/7872) 和 [#7870](https://github.com/jxxghp/MoviePilot/pull/7870) 的后续修正。核对至 `2ee6976b7`，生产能力仍为 `history_versions: []`。

Android 基于 [#198](https://github.com/jxxghp/MoviePilot-App/pull/198) 的 `d38deec0` 接入显式协商。提交 `e2b56862` 仅在新建会话首发前准备实例，已有会话通过 GET 查询。普通消息、补充指令、选择反馈及其续流分别绑定轮次。断线后仅查询回执，保留未知和已准入的本地消息，以提交映射恢复界面身份。旧服务继续保留离页草稿和未确认内容。版本或身份冲突保留原分支，不自动重发业务请求或 PUT 历史。

主机验证覆盖 11 组共享恢复序列、59 个接收端合同样例、回环 HTTP 和 Rust SSE 分帧。桥接层 573 项与 Agent 页面 18 项通过，零跳过。SSOT 同步与共享合同校验通过。证据索引为外置 `moviepilot-remediation-r08/android-history-v2-20261213/verification.json`。使用本地 NDK 27.2 覆盖运行 JVM 回归，项目 NDK 版本未改。远端 CI 单独核对。Android 设备验收按既有安排暂缓，尚未验证真实 3001、iOS 和鸿蒙版本 2 链路。R08b、B01 与原审计 39 组继续开放。

### R08b iOS 版本 2 历史恢复（2026-12-14）

Android [#200](https://github.com/jxxghp/MoviePilot-App/pull/200) 已合入 `f266ff93`。头提交 `fb304fcc` 的 [push](https://github.com/jxxghp/MoviePilot-App/actions/runs/49135890927) 和 [PR](https://github.com/jxxghp/MoviePilot-App/actions/runs/49136063817) 各四项作业均已通过，包含失败作业重跑。后端核对至 `645c0f9d6`，已有会话 GET 按归属打开历史保护，不创建缺失会话，生产能力仍关闭。

iOS `df369528` 接入新会话首发准备、版本确认、普通消息、补充指令、选择回调及独立续流。只有已确认的选择消息可用作续流输入。流提前中断后按轮次读取历史，保留未确认消息和界面身份，不重发业务请求或整段回写。冲突保留本地分支，等待用户重新读取或明确放弃。

本地通过 643 项 Swift Testing、34 项 XCTest，覆盖共享 11 组恢复序列和 59 个接收端样例。严格格式、共享合同、资源同步和模拟器构建通过。iOS 26.1 模拟器回环 HTTP 验证新会话首帧前断开、已有会话正文中断、旧版发送与历史、后台状态确认、双击选择共 5 项。首次双击选择用例在登录动画等待超时，原样单独复测通过。证据在外置 `moviepilot-remediation-r08/ios-history-v2-20261214/verification.json`。真实 3001 健康检查超时，尚无真实账号或设备验收。R08b、B01 和三端审计继续开放。


### R08b 鸿蒙版本协商与三端选择回执（2026-12-14）

鸿蒙按认证代次协商能力。新会话发送前显式准备，重开历史只读，按实例及版本合并展示和轮次回执。未知或仅准入的轮次继续保留，用户可以重新读取或明确放弃。旧服务继续使用兼容路径。反馈提交和续流使用不同输入身份，两次提交可以引用同一条选择记录。同一次提交中重复归属或回执顺序不符时，三端拒绝整份快照。

[前端 #1017](https://github.com/jxxghp/MoviePilot-Frontend/pull/1017) 已合入 v3，合并树与验证树一致。[推送检查](https://github.com/jxxghp/MoviePilot-Frontend/actions/runs/49154178648) 复用 PR 检查，其余作业跳过。隔离后端与 Chrome 在 390 和 1440 像素窗口各用独立会话实测选择、续流和刷新。复测记录 repeat.json 与 extra.json 中两份回执均提交，回显只显示一次，无横向溢出或控制台错误。模型与账号使用测试替身。

三端共享 12 组恢复序列、60 个接收端样例。跨版本正例在旧鸿蒙归约时触发归属冲突，修正后完整鸿蒙主机 1,043 项和未签名 HAP 构建校验通过。Android 桥接与 Agent 页面 577 + 18 项、Swift Testing 643 项和 XCTest 34 项、共享工具 191 项通过。证据在外置 moviepilot-remediation-r08/ 下的 receipt-revisions-20261214/ 和 web-history-20261214/。

[原 iOS 作业](https://github.com/jxxghp/MoviePilot-App/actions/runs/49149978790/job/151202486516) 的本地插件壳在 45 秒时仍停在初始加载进度 10%。测试仅对未绑定、未就绪且处于该状态的活动槽允许重新准备一次，保留两次诊断，业务断言不重试。iPhone 17 模拟器 iOS 27.0 完整原生能力测试 60 项通过、零跳过。本地未复现远端停滞，不能据此认定已触发换槽。远端结果另核。鸿蒙目标离线、签名配置为空，真实 ArkUI 和 3001 链路仍待验收。

### R08c 鸿蒙选择中断后的显式恢复（2026-12-14）

[App #204](https://github.com/jxxghp/MoviePilot-App/pull/204) 已合入 v2，合并提交 a1a4925b 的[四个作业](https://github.com/jxxghp/MoviePilot-App/actions/runs/49161138076)全部通过。后端 [#7875](https://github.com/jxxghp/MoviePilot/pull/7875) 和 [#7876](https://github.com/jxxghp/MoviePilot/pull/7876) 已合入 v3。选择复查保留首次选择的时间戳，兼容历史回存时补齐的空字段，真实内容冲突仍返回 409。后端 7930ec1c 的[测试](https://github.com/jxxghp/MoviePilot/actions/runs/49162651062)和 [Pylint](https://github.com/jxxghp/MoviePilot/actions/runs/49162651069) 工作流通过同树校验复用 PR 结果，后续作业跳过。

鸿蒙在选择已保存但续流中断时保留原卡片的核对入口。切换会话或停止请求后可回来核对，删除会话和退出账号清理对应记录。现代选择以新反馈轮次复查领取状态。已领取时只读历史，未领取且原续流仍未知时才可按原轮次和完整请求继续。传统命令在版本 2 下先查原轮次，旧服务仅提供查看最新记录。服务端准入和执行领取都不能替代历史提交回执。

主机测试 1,074 项全部通过，未签名 HAP 通过打包和内容校验。隔离 HTTP 联调覆盖已领取、未领取两种恢复路径，后者只执行一次并消除待确认提示。证据位于外置 moviepilot-remediation-r08/choice-recovery-20261214/ 的 bridge-2.log 和 hap-build-1.log。签名配置为空，3001 就绪检查超时，尚无真实 ArkUI、账号或服务验收。生产历史能力仍关闭，原审计 39 组保持开放。

### R11 追剧日历周窗口（2026-12-15）

鸿蒙按设备本地日期查询周日至周六，保留服务端分页。支持翻周、选择周内日期、用系统日期选择器定位，以及回到今天。空排期、请求失败和正常结果各有独立状态。换周或切换账号时，迟到的响应不能覆盖当前窗口。

鸿蒙主机测试 1173 项通过，包含夏令时、跨年、窗口边界、分页、账号切换和续页失败。未签名 HAP 通过构建与校验，并安装到 HarmonyOS 7.0.0（API 26.0.1）Mate 90 Pro 模拟器。通过测试账号正常登录，验证周内选日不重发请求、前后翻周、用日期选择器定位到 2027 年 12 月 15 日并读取该周排期，以及回到今天显示正确空态。合并社区分享改动后，1175 项主机回归和未签名 HAP 校验通过。真机待验。

Android 由选中日期推导周窗口，翻周时选中目标周周日，同周选日复用已读取的排期。周查询与刷新随页面可见周取消旧请求。订阅模块编译及日历 HTTP 分页回归通过，设备交互待验。

iOS 按服务端页码完整读取一周，续页失败可以重试，旧周或旧会话的响应不能写入当前周。iPhone 17 的 iOS 26.1 模拟器通过既有订阅与日历流程，也验证了第二页 503 后重试整周、读取第 101 条排期，以及翻到下一周时选择新周周日并读到新周的数据。
