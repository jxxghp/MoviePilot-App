# 三端 App 实现一致性与完整性审计

审计日期：2026-12-10。范围：iOS / iPadOS、Android、HarmonyOS NEXT。

代码基线：`v2` 分支，`b003fb4df8ebed1e2425a033b22954d3dd090ec0`，App `2.1.3`、Build `49`。开始前已执行 `git fetch --no-tags origin v2`，确认本地与远端该分支相同、工作区干净。以下判断限定于此提交，不代表所有已发布安装包均具有相同行为。

> 以下为历史基线。最新进展见[整改路线图](three-platform-remediation-roadmap.md)，新增范围见[Web 与三端对照](three-platform-parity.md)。

## 1. 结论与阅读方式

三端已经具备全原生业务主体，主要问题不再是“某端完全没有某个业务模块”，而是**相同入口背后的细节、异常处理、恢复流程和系统交付能力没有形成一致合同**。共享 Rust 内核、资源和版本同步不能自动保证页面实际消费方式一致。

优先处理的风险包括：Android 用可碰撞的 32 位地址哈希隔离凭据；iOS 设置读取失败后仍可把空草稿写回；鸿蒙普通网络请求和密码登录缺少完整会话代次保护；鸿蒙 AI 大文件静默截断；鸿蒙注销后的桌面卡片仍读取旧账号快照。随后应补齐 AI 事件和恢复闭环、权限入口、历史分页与系统能力。

本报告采用三种证据标记：

- **源码确认**：已跟踪实际入口、数据读取、状态更新和操作调用；可确认实现缺口，但尚未在设备复现。
- **算法复核**：除源码外，还以无凭据、无网络的计算复核确定性结果。
- **待运行验收**：设备、系统、后端版本或时序会影响最终表现，不能把静态结论当成已复现故障。

优先级含义：P1 为会话、凭据、数据完整性及核心流程问题；P2 为主要功能或恢复体验缺口；P3 为增强能力、规范与说明补齐。它们是建议排期，不是已经立项或修复的承诺。

证据链接指向本仓源码，`#L` 为本次基线的定位行号；对代码进行修改后应重新核对行号和结论。只审计与编写文档，未修复业务代码、未发布、未使用真实账号或凭据，未启动三端设备验收。

## 2. 功能对照总表

“已有”只说明真实实现存在，不表示所有异常路径、系统版本和设备均已验收。

| 领域 | iOS / iPadOS | Android | HarmonyOS NEXT | 主要差距 |
| --- | --- | --- | --- | --- |
| 原生主框架 | NativeV2 / SwiftUI | Compose | ArkUI | 系统风格不同属正常差异 |
| 主栏目状态 | 每 Tab 独立导航路径 | 每 Tab 独立栈 | 一级内容保留，二级共用栈 | B10 |
| 多实例 / 账号 | UUID 隔离令牌 | 地址 `hashCode()` 作为存储键；取消记忆未删除旧密码 | 完整地址存储，异步切换防护不足 | A01、A03、A04、A08 |
| 权限入口 | 按权限过滤与拦截 | Rust 权限矩阵与路由拦截 | 主会话未完整消费 permissions | A05 |
| 密码 / OTP / 原生通行密钥 | 已有 | 已有 | 已有，原生密钥有系统版本门槛 | 不能误报某端没有通行密钥 |
| 发现 / 探索 / 搜索 / 媒体详情 | 已有 | 已有 | 已有 | 本轮未确认整模块缺失 |
| 订阅管理与规则 | 已有 | 已有 | 已有 | 读取失败后保存保护不同，A02 |
| 追剧日历 | 可切换周与日期范围 | 可切换周与日期范围 | 固定未来 31 天列表 | B05 |
| 站点 / 下载 / 资源筛选 | 已有 | 已有 | 已有 | 九维筛选和批量下载并非缺失 |
| 整理历史 | 分页继续加载 | 首 50 条 | 页面只取首 50 条 | B04 |
| 工作流 | 可编辑节点和连线 | 可编辑，读取失败 / 保存保护不足 | 可编辑节点和连线 | B12；不能按静态示意图判断未实现 |
| 广场 / 社区 / AI 历史 | 多处固定第一页 | 多处固定第一页 | 部分社区入口单批 | B13 |
| 消息分类 | 本地筛选，空分类阻断后续加载 | 同类触底加载问题 | 本轮未确认相同行为 | B14 |
| 后端存储、多账号目录 | 已有 | 已有 | 已有 | 后端 SMB 与设备 SMB 应分开 |
| 设备端 SMB 管理 | 未形成 Android 同等入口 | 配置、加密凭据、浏览与本机 Range 桥 | 未形成 Android 同等入口 | B07 |
| 光盘目录 / ISO 聚合 | 以目录钻取和单文件播放为主 | 光盘探测、主片 / 菜单入口 | 本轮未验证同等闭环 | B08 |
| 播放核心 | AVPlayer / MPV / VLC | Media3 与增强播放实现 | AVPlayer 与增强播放实现 | 不应据旧 README 判为单内核 |
| 播前选择 / 分卷 / 进度 / 弹幕 | 已有 | 已有 | 已有 | 解码、后台和投屏仍需设备矩阵 |
| 自定义字幕字体 | 固定中文兜底与样式设置 | 字体导入、排序、删除 | 未确认同等管理闭环 | B09 |
| AI 基础对话 / 上传 / 录音 | 已有 | 已有 | 已有 | 事件、附件、恢复差异大，A06、B01～B03 |
| AI 文本朗读 | 未见回复 TTS 按钮 | 系统 TTS | 未确认同等功能 | 增强能力差异，B03 |
| JSON / Vue 插件 | 原生 JSON 与隔离 Vue | 原生 JSON 与隔离 Vue | 原生 JSON 与隔离 Vue | 原生设备能力需按参数检测，C01～C08 |
| 主 App 业务通知 | APNs 注册与测试 | 前台 / 后台消息轮询 | 缺同等主 App 投递链路 | D03 |
| 桌面组件 | WidgetKit 独立只读会话 | Glance / WorkManager | 服务卡片依赖主应用更新快照 | A07、D01 |
| App 更新 | 受 iOS 分发签名约束 | 检查、下载、校验、安装入口 | 版本静态展示 | D04 |
| 三语资源 | 有资源与真实语言选择 | 有生成资源，登录语言按钮空操作 | 登录语言选择可用，业务仍大量硬编码中文 | B11 |
| 常规 CI | 核心测试、编译，UI 默认关闭 | 指定模块单测、Lint、构建 | Node 逻辑 / 源码检查、构建 | E01～E03 |

## 3. P1：会话、数据与核心流程

### A01 Android 实例存储键可碰撞，凭据隔离不充分

**结论：源码确认 + 算法复核。** [NativeSecretStore.kt:89](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/NativeSecretStore.kt#L89) 的 Token、用户名和密码分别用 `tok_${serverUrl.hashCode()}`、`usr_...`、`pwd_...` 存储；加密只保护内容，没有消除存储键碰撞。[Repository:403](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L403) 保存实例 ID 也使用此哈希，切换时直接读取 Token 并放入目标地址会话（429～435 行）。

离线计算两个不同且合法的反代实例地址 `https://nas.invalid/Aa`、`https://nas.invalid/BB`，Java 字符串哈希均为 `-29424267`。共享地址规范化[保留路径大小写](../../shared/core-rust/crates/mp-core-model/src/server_address.rs#L22)，因此不会提前消除这两个不同地址。

**影响：** 后保存的凭据可能覆盖前者；读取、忘记实例和删除 Token 可能作用于另一实例。切换实例可把碰撞读取出的 Token 用于目标实例。这里确认的是存储和使用链路，不是对真实服务进行过凭据发送测试。

**建议：** 使用稳定实例 UUID，或完整规范化地址的抗碰撞摘要，并在解密后核对实例绑定；迁移旧键时避免把无法确认归属的凭据自动复用。Cloudflare 存储同样使用哈希键，应检查其内部绑定校验，不能只改 Token 一处。

**验收：** 合成两个上述地址，分别保存不同的假账号、密码与 Token；列表、预填、切换、删除均独立。对照 [iOS TokenStore](../../ios/MoviePilot/TokenStore.swift#L46) 的 UUID 账户隔离。

### A02 设置加载失败被当作默认 / 空值，并允许覆盖保存

**结论：源码确认。** iOS「订阅与搜索」的五组选择初值为空，读取使用 `try?`，失败不保留未知状态；保存按钮只检查 loading / saving，然后逐项写回。证据：[初始草稿](../../ios/MoviePilot/NativeV2/Pages/NativeSettingsHubPage.swift#L1449)、[读取](../../ios/MoviePilot/NativeV2/Pages/NativeSettingsHubPage.swift#L1705)、[保存](../../ios/MoviePilot/NativeV2/Pages/NativeSettingsHubPage.swift#L1759)。首次进入时某个接口失败，点击保存其他选项即可将其旧值改成 `[]`；刷新模式也可能被默认 `auto` 覆盖。

iOS 媒体来源页有同类问题：`SEARCH_SOURCE` 读取失败被 `(rawSetting ?? "")` 合成空选择，仍可写回空字符串，见[来源读取与保存](../../ios/MoviePilot/NativeV2/Pages/NativeSettingsHubPage.swift#L2023)。

Android 对规则组已有更好的保护：[fetchSubscribeSearchSettings](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L4851) 保留 `ruleGroupsLoaded`，保存入口要求其成功；但站点列表仍回退空数组，`SEARCH_SOURCE` 失败回退 `themoviedb`。来源页还[忽略保存布尔结果](../../android/feature/settings/src/main/java/com/moviepilot/feature/settings/SystemSettingsScreens.kt#L793)并展示成功。因此不能写成 Android 全部解决。

**影响：** 网络或权限错误可能转化为真实配置覆盖；多项顺序保存中途失败也会留下部分生效状态。

**建议 / 验收：** 三端统一“未加载 / 已成功 / 失败 / 用户已编辑”，只保存已成功加载且实际修改的字段。逐一对设置读取注入 500、403、超时和非法结构；不得发送空值覆盖旧配置。对保存注入失败，界面必须报错并保留草稿。鸿蒙同类页面应纳入此回归，当前没有据此断言其也存在同一覆盖故障。

### A03 鸿蒙旧请求失效响应可能注销新会话

**结论：源码确认缺少防护，时序结果待夹具复现。** [NativeRcpTransport:109](../../harmony/commons/core_rust_bridge/src/main/ets/network/NativeRcpTransport.ets#L109) 只判断请求 Token 非空、URL 当前同源、状态被归类为 logout，就调用全局失效回调；[网络返回后](../../harmony/commons/core_rust_bridge/src/main/ets/network/NativeRcpTransport.ets#L227)没有复核当前 Token 或会话代次。

Repository 的 `nativePasskeySessionGeneration` 已存在，但没有绑定普通网络请求的失效回调。Android [captureAuthFailureHandler](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L310) 则捕获原会话代次，只允许该代次退出。

**触发 / 影响：** 同一实例旧请求悬挂，用户重新登录成功，旧请求随后返回 401 或失效型 403，新会话可能被误退出。

**建议 / 验收：** 为所有鉴权请求捕获实例、账号、Token 和会话代次；旧响应不能修改当前会话和 Cookie。夹具控制“旧请求 → 新登录 → 旧 401”顺序，验证新会话仍有效；普通无权限 403 也不得登出。

### A04 鸿蒙密码登录缺少离页和切实例后的结果失效保护

**结论：源码确认，实际竞态待运行验收。** [AuthPages:550](../../harmony/features/auth/src/main/ets/AuthPages.ets#L550) 离页和换地址只取消通行密钥；密码登录等待后直接保存凭据并回调成功（591～611 行）。[Repository.login](../../harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets#L2395) 等待网络后无代次检查，根页面[回调](../../harmony/entry/src/main/ets/pages/Index.ets#L1242)还使用当前 `this.serverUrl` 保存结果。

**触发 / 影响：** A 实例密码登录很慢，返回连接页切到 B，A 结果迟到，可能重新激活旧会话，或与当前地址关联保存。鸿蒙原生通行密钥已有 attempt / isActive 防护，密码流程未对齐；Android [密码登录](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L747)检查登录代次。

**2026-12-11 勘误：** 上句 Android 引用实际对应原生通行密钥流程，不能作为密码登录已有保护的证据。R03 复核确认 Android 密码登录同样缺少跨网络等待的尝试代次检查，纳入本组整改；A03 的 Android 普通已认证请求失效回调已有代次保护这一对比仍成立。39 组初始问题的编号与映射保持不变。

**建议 / 验收：** 所有登录方式共享 attempt ID 与不可变实例快照，离页、换实例和重试统一作废旧尝试。覆盖迟到成功、OTP 挑战和迟到失败，确认不自动跳转、不保存到错误实例。

### A05 鸿蒙主 App 权限入口没有完整消费共享 RBAC

**结论：源码确认入口与状态缺口，不代表已成功越权。** [hydrateSession](../../harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets#L2857)仅处理用户名、头像、超级用户和等级；共享 `evaluatePermissionsJson` 在桥接口中有声明，主业务未实际形成权限状态与调用链。[更多工具](../../harmony/features/dashboard/src/main/ets/MoreHubPage.ets#L295)全量展示，[根路由](../../harmony/entry/src/main/ets/pages/Index.ets#L539)主要拦截资源搜索等全局功能开关，没有同等用户权限矩阵。

对照 Android [checkRoutePermission](../../android/app/src/main/java/com/moviepilot/app/MoviePilotAppShell.kt#L299)与统一 pushRoute 校验，iOS [canDiscover / canSubscribe / canManage](../../ios/MoviePilot/NativeV2/NativeV2MainShell.swift#L469)。

**影响：** 普通账号看到无权使用的探索、订阅、文件、工作流、插件或诊断入口，点击后才依赖后端拒绝；深链与普通点击也缺统一前置反馈。后端鉴权仍是最终边界，本轮未测试其是否允许操作。

**建议 / 验收：** 共享权限评估结果并在菜单、按钮、路由、深链及请求层一致消费；用不同 permissions 的合成账号矩阵检查，不只测管理员。按各权限实际合同逐项放行，不能简单把所有普通用户入口隐藏。

### A06 AI 附件大小与字节完整性合同不统一

**结论：源码确认。** 鸿蒙[uploadUri:503](../../harmony/features/agent/src/main/ets/AgentChatPage.ets#L503)仅分配 `min(真实大小, 20 MiB)`，读取一次后把前缀上传，成功仍提示“已上传附件”。选择器到上传间没有大小拒绝或截断提示，超过 20 MiB 文件可能成为损坏文件。

iOS [导入](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L1660)先整文件读入，[上传上限](../../ios/Sources/MoviePilotAPI/APIClient.swift#L474)为 32 MiB，而[下载及音频附件播放](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L1717)限制 16 MiB：存在“可上传、无法在本端取回”的区间。

Android [附件选择](../../android/feature/agent/src/main/java/com/moviepilot/feature/agent/AgentChatScreen.kt#L402) `readBytes()` 整体读入，[uploadAgentAttachment](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L7118)未见前置体积上限。超大文件可能造成内存压力，是否 OOM 需运行验证。

**建议 / 验收：** 统一 API 大小与 MIME 合同，先检查元信息，超限明确拒绝；成功必须完整，不能自动截断。使用已知 SHA-256 的 15 / 18 / 24 / 33 MiB 文件核对上传和取回字节数、哈希及错误反馈；另测短读和权限撤销。插件桥的 15 MiB Base64 限制属于另一协议，不应混为 AI 附件限制。

### A07 鸿蒙注销和换实例未清理桌面卡片旧快照

**结论：源码确认清理链缺失，桌面表现待设备验收。** [handleLogout](../../harmony/entry/src/main/ets/pages/Index.ets#L775)清会话、图片与 Web 存储，[clearActiveSession](../../harmony/commons/core_rust_bridge/src/main/ets/security/NativeHuksStore.ets#L337)清 Token，但都不清主体和插件卡片快照。

[syncAll](../../harmony/entry/src/main/ets/widget/HarmonyWidgetSyncService.ets#L147)无登录时仍刷新已有卡片，[FormAbility:159](../../harmony/entry/src/main/ets/widget/MoviePilotFormAbility.ets#L159)及 284 行继续读取全局 `mp_widget_snapshot_v1` / `mp_plugin_widgets_snapshots_v1`，没有当前实例和账号核验。切实例路径同样未主动清空快照。

**影响：** 注销后桌面可能仍显示旧用户订阅、下载、整理和插件内容；新实例同步之前也可能展示上一实例数据。iOS [NativeAppModel](../../ios/MoviePilot/NativeV2/NativeAppModel.swift#L432)注销会结束并清理 Widget 会话，可作为对照。

**建议 / 验收：** 快照按实例与账号绑定；注销、忘记实例、会话失效立即清理并刷新桌面。A 用户放卡片 → 注销 → B 用户登录 → 切另一实例 → 杀主进程，任何阶段不得继续呈现 A 的私有条目；同时保留卡片布局与用户非敏感偏好。

**2026-12-11 整改进度：** 上述为初始基线。Harmony 已补独立耐久撤销、作用域 / 代次 / JWT 到期上界、主 App 与 Form 同步校验及注销 / 重登录交错保护；最终 232 项 Node 回归和无签名 HAP 校验通过，本地提交 `ffcd934d`。模拟器已启动到锁屏，但 HDC 未连接且缺签名，未安装和交互验收。详见[路线图 R06](three-platform-remediation-roadmap.md#r06-卡片身份与清理)，保持待设备验收。

### A08 Android 关闭“记住账号密码”后旧密码仍会预填

**P1，源码确认。** [开关回调](../../android/feature/auth/src/main/java/com/moviepilot/feature/auth/AuthScreens.kt#L612)只保存布尔值；[登录完成](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L560)关闭时只是跳过新的 save，没有删除已有密码；[登录页初始化](../../android/feature/auth/src/main/java/com/moviepilot/feature/auth/AuthScreens.kt#L476)又不检查开关，直接读取旧凭据预填。登出只清 Token，不解决这个开关语义问题。iOS [setRememberCredentials](../../ios/MoviePilot/NativeV2/NativeAppModel.swift#L402)关闭后立即删除本实例凭据，并处理删除失败。

**影响：** 用户已经明确取消保存，但旧密码仍加密保留，下一次登录继续出现。加密存储不能代替用户取消保留的意愿。Android 的保持登录 / 记忆开关还是全局偏好，iOS 保持登录按实例保存；后者应作为产品策略统一。

**验收：** 开启记忆并登录 → 注销 → 关闭记忆 → 再进入登录页和冷启动，均不读取或预填旧密码；其他实例的密码不受影响。删除失败应有明确结果，不能仅将开关画成关闭。

## 4. P2 / P3：业务流程和体验差异

### B01 鸿蒙 AI 事件、选择回调与历史恢复合同不完整

**P1 / P2，源码确认。** [流式处理](../../harmony/features/agent/src/main/ets/AgentChatPage.ets#L669)主要按 `includes('tool')`、顶层 `choices` 数组和 `delta/content/text/message` 拼接文字。缺少针对实际 `choice` 单对象、`attachment`、`message_update`、`interaction-protected` 等事件的完整处理；工具状态也主要由事件名推断。iOS [事件分派](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L540)与 Android [事件分派](../../android/feature/agent/src/main/java/com/moviepilot/feature/agent/AgentChatScreen.kt#L637)已有对应专门分支。

鸿蒙[按钮回调](../../harmony/features/agent/src/main/ets/AgentChatPage.ets#L315)不带 `original_message_id`，忽略调用结果后显示已提交；[仓库回调](../../harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets#L8909)只返回布尔值，未消费选择状态与续聊信息；[历史解析](../../harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets#L8870)固定 `choices: []`。

**影响：** 选择卡可能不出现、点击失败仍提示成功、点击后不继续生成、历史卡片丢失、替换消息被追加成重复正文。具体触发取决于后端发送的事件版本。

**验收：** 三端复用相同 SSE 黄金序列，覆盖文本 → 工具 → 文本、替换、附件、保护交互、单选择卡、多次选择、已经选择、回调失败、断线后重开历史。必须验证最终消息模型和 UI，而非仅验证 SSE 帧解析。

### B02 Android 重开正在处理的 AI 会话后缺少恢复更新

**P2，源码确认。** [openSession](../../android/feature/agent/src/main/java/com/moviepilot/feature/agent/AgentChatScreen.kt#L273)取消本地流，读取详情后只把 `detail.second` 赋给 `isStreaming`，未接回流或启动轮询。iOS [startProcessingPoll](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L162)每 2 秒读取处理状态和消息直到结束。

**影响：** 打开一个仍在后台处理的会话时，Android 可能保持处理中、消息不继续更新。鸿蒙也应纳入同一恢复用例，其流式页同样不能由“能首次聊天”推定恢复完整。

**验收：** 发起慢任务 → 离开聊天 → 历史中重新打开 → 后端完成，消息自动更新且发送状态解除；切会话不得把旧任务结果混入新会话。

### B03 AI 附件操作、消息顺序、Markdown 与朗读没有对齐

**P2，部分增强能力 P3，源码确认。**

| 子项 | 当前差异与影响 | 代码依据 |
| --- | --- | --- |
| 音频 / 文件附件 | iOS 同源鉴权取回后播放或系统分享；Android 非图片附件直接交给外部 URL，受保护下载可能不可用；鸿蒙用户附件主要为标签，助手消息缺对应展示和下载入口 | [iOS](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L1080)、[Android](../../android/feature/agent/src/main/java/com/moviepilot/feature/agent/AgentChatScreen.kt#L1439)、[鸿蒙](../../harmony/features/agent/src/main/ets/AgentChatPage.ets#L242) |
| 文本 / 工具顺序 | iOS 按 segments 呈现；Android 将全部工具置于全部正文之前，丢失“解释 → 工具 → 结论”顺序；鸿蒙也以独立集合呈现 | [iOS](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L1604)、[Android](../../android/feature/agent/src/main/java/com/moviepilot/feature/agent/AgentChatScreen.kt#L878) |
| Markdown | 鸿蒙自写简化块解析，剥去部分行内标记、有序列表变圆点、表格单元格最多两行；虽有 Rust AST 桥，聊天页未实际消费 | [鸿蒙解析](../../harmony/features/agent/src/main/ets/AgentChatPage.ets#L42)、[展示](../../harmony/features/agent/src/main/ets/AgentChatPage.ets#L203) |
| Markdown 链接 | Android 行内解析只保留带下划线的标签，丢弃 URL，普通 Text 无点击注解；iOS 的 AttributedString 保留链接属性 | [Android](../../android/feature/agent/src/main/java/com/moviepilot/feature/agent/AgentChatScreen.kt#L1691)、[iOS](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L2008) |
| 删除会话 | Android 直接请求删除，失败未给同等明确反馈；iOS 有二次确认。删除和清空历史的确认合同应统一 | [Android](../../android/feature/agent/src/main/java/com/moviepilot/feature/agent/AgentChatScreen.kt#L1228)、[iOS](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L1437) |
| 文本朗读 | Android 有 `tts.speak`；iOS 当前录音 / 已有音频播放不等于文本合成朗读，未提供对应回复按钮 | [Android](../../android/feature/agent/src/main/java/com/moviepilot/feature/agent/AgentChatScreen.kt#L883)、[iOS音频桥](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L2161) |

**验收：** 同一历史会话分别含受保护图片、音频、文件、长表格、代码块、链接与交错工具；三端能完整读取并执行各自声明支持的操作。图片鉴权也须覆盖，不能因缩略图出现就认为文件下载已完成。

### B04 Android / 鸿蒙整理历史仅展示首 50 条

**P2，源码确认。** Android [fetchTransferHistory](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L3506)固定 `page=1,count=50`，[页面](../../android/feature/library/src/main/java/com/moviepilot/feature/library/LibraryScreens.kt#L4213)直接替换列表；鸿蒙[页面](../../harmony/features/library/src/main/ets/LibraryPages.ets#L497)同样只取 `(1, 50)`。iOS [分页](../../ios/MoviePilot/NativeV2/Pages/NativeTransferHistoryPage.swift#L695)维护 nextPage / hasMore。

**影响 / 验收：** 较早记录无法继续浏览，客户端过滤也不能覆盖未加载的数据。用至少 120 条历史检查滚动加载、服务端搜索、刷新和删除后的分页一致性；不能只把一次 count 改大作为完整分页。

### B05 鸿蒙“追剧日历”是固定近期列表

**P2，源码确认。** [Repository](../../harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets#L4639)固定今天至 31 天后，[页面](../../harmony/features/subscribe/src/main/ets/SubscribePages.ets#L1980)展示卡片，没有上周 / 下周 / 自选范围。iOS [可见周查询](../../ios/MoviePilot/NativeV2/Pages/NativeCalendarPage.swift#L370)与 Android [weekOffset](../../android/feature/subscribe/src/main/java/com/moviepilot/feature/subscribe/SubscribeScreens.kt#L1468)可切换。

**影响 / 验收：** 鸿蒙不能查看历史播出与 31 天外排期。统一日期窗口和时区语义，补周切换与日期定位。鸿蒙现有方法会循环读取后端分页，不能误报“日历漏分页”或“没有日历”。

### B06 高级系统设置入口和深链落点不一致

**P2，源码确认。** iOS [高级页存在](../../ios/MoviePilot/NativeV2/Pages/NativeSystemSettingsPage.swift#L7)，但[正常菜单](../../ios/MoviePilot/NativeV2/Pages/NativeSettingsHubPage.swift#L351)没有入口，仍提示去 Web 管理台；[systemSettings 深链](../../ios/MoviePilot/NativeV2/NativeV2MainShell.swift#L2043)可进入。Android [同名深链](../../android/app/src/main/java/com/moviepilot/app/MoviePilotAppShell.kt#L1423)错误映射到媒体来源设置；鸿蒙[高级设置菜单](../../harmony/features/settings/src/main/ets/SettingsPages.ets#L7145)可打开系统参数，但[systemSettings 深链](../../harmony/entry/src/main/ets/pages/Index.ets#L460)只进入设置总页，没有继续打开高级设置。

**验收：** 管理员经普通菜单和 `moviepilot://system-settings` 均到同一业务域；普通账号统一拒绝。菜单和提示应反映实际能力，不能因菜单缺入口将已有页面描述为未实现。

### B07 设备端 SMB 直连未形成三端共同能力

**P2，能力差异，是否对齐需产品决策。** Android [初始化本机 SMB](../../android/feature/library/src/main/java/com/moviepilot/feature/library/LibraryScreens.kt#L353)、[直连播放](../../android/feature/library/src/main/java/com/moviepilot/feature/library/LibraryScreens.kt#L560)、[管理入口](../../android/feature/library/src/main/java/com/moviepilot/feature/library/LibraryScreens.kt#L1431)形成独立闭环。iOS [存储清单](../../ios/MoviePilot/NativeV2/Pages/NativeFileManagerPage.swift#L1086)与[目录查询](../../ios/MoviePilot/NativeV2/Pages/NativeFileManagerPage.swift#L1127)主要消费后端存储；鸿蒙也以服务端文件管理为主。

**影响：** Android 可直接添加 NAS 作为设备播放源，另两端不能获得相同 App 内 NAS 管理体验。这不等于另两端不能使用后端配置的 SMB，也不等于系统文件选择器不可访问 NAS。

**建议 / 验收：** 明确“后端存储”和“设备源”两套支持范围、凭据归属与退出语义；如要求对齐，覆盖添加、编辑、删除、失联、Range 拖动和不依赖后端账号的播放生命周期。

### B08 光盘目录、ISO 主片 / 菜单与字幕聚合能力不同

**P2，源码确认入口差异，真实格式兼容待设备验收。** Android [光盘识别](../../android/feature/library/src/main/java/com/moviepilot/feature/library/LibraryScreens.kt#L2198)与[正片 / 菜单入口](../../android/feature/library/src/main/java/com/moviepilot/feature/library/LibraryScreens.kt#L2423)处理 BDMV / ISO。iOS [文件点击](../../ios/MoviePilot/NativeV2/Pages/NativeFileManagerPage.swift#L405)主要是进入目录或按音视频扩展播放单文件，[launcher](../../ios/MoviePilot/NativeV2/NativeMediaPlaybackLauncher.swift#L289)没有同等光盘聚合路径。

**影响：** 能播放部分原盘内单个视频不代表具有主片选择、蓝光菜单、章节与外挂字幕完整闭环。鸿蒙是否应提供同等能力应单独验收，不据播放器库名称作推断。Android 不同 ABI 的光盘能力也需见第 7 节。

### B09 自定义字幕字体管理能力未对齐

**P2 / P3，能力差异。** Android [SubtitleFontsScreen](../../android/feature/settings/src/main/java/com/moviepilot/feature/settings/SubtitleFontsScreen.kt#L65)提供导入 TTF / OTF / TTC、排序、删除和开关；iOS [播放设置](../../ios/MoviePilot/NativeV2/Pages/NativeSettingsHubPage.swift#L3162)只有字号、ASS 样式等，[MPV 字体](../../ios/MoviePilot/Playback/Engines/MpvPlaybackEngine.swift#L17)使用固定中文兜底。鸿蒙未确认同等字体管理入口。

**影响 / 验收：** 字体偏好和缺字补救能力不一致。对齐用户可选字体合同与回退顺序，覆盖内嵌字体、自定义字库和损坏字体；不能描述为 iOS 没有中文或没有字幕支持。

### B10 鸿蒙切换 Tab 会清空二级导航栈

**P2，源码确认。** [Index:116](../../harmony/entry/src/main/ets/pages/Index.ets#L116)只有一个 routeStack，[switchTab](../../harmony/entry/src/main/ets/pages/Index.ets#L572)直接清空。Android [tabStacks](../../android/app/src/main/java/com/moviepilot/app/MoviePilotAppShell.kt#L403)和 iOS [多个 path](../../ios/MoviePilot/NativeV2/NativeV2MainShell.swift#L69)分别保存。

**影响 / 验收：** 宽屏侧栏中从文件目录、媒体详情或工作流切换栏目，再返回只剩一级页。一级 Tabs 内容保留已经存在，不应误报所有滚动状态丢失。验收独立栈、返回优先级、深链与注销后的状态清理。

### B11 多语言生成成功不等于运行时已接入

**P2，源码确认。** Android [登录语言按钮](../../android/feature/auth/src/main/java/com/moviepilot/feature/auth/AuthScreens.kt#L356)以及同文件 417 / 793 / 850 行均 `onClick = {}`，手机上仍可见空操作；大量业务 `Text("中文")` 未引用生成资源。鸿蒙已有[登录语言选择](../../harmony/features/auth/src/main/ets/AuthPages.ets#L85)、全局 locale 偏好与[外观快照持久化](../../harmony/commons/design_system/src/main/ets/store/AppearanceStore.ets#L312)，连接 / 登录按钮等也实际消费，但业务页仍大量硬编码中文，翻译接入不完整。iOS [语言 Menu](../../ios/MoviePilot/NativeV2/Pages/NativeSettingsHubPage.swift#L486)和 [L10n](../../ios/Sources/MoviePilotCore/AppLanguage.swift#L60)有真实实现，但本报告不把它等同于全部新增业务文案都已翻译。

[sync-l10n.py](../../tools/sync-l10n.py#L53)主要生成 Android / Harmony 资源文件，不检查页面是否使用资源；其文件说明中的“校验 iOS 词条一致性”也没有对应完整校验步骤。

**建议 / 验收：** 删除或接通空按钮，三端统一支持语言、实例偏好与系统语言回退；逐屏检查英 / 繁体、动态文字、错误提示与小组件。增加资源消费与缺词检查，SSOT 通过只证明生成物一致。

### B12 Android 工作流读取失败缺错误态，详情失败后仍可保存快照

**P1 / P2，源码确认保护缺口，旧数据覆盖为条件风险。** [仓库列表读取](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L5004)失败回退空列表，[列表页](../../android/feature/automation/src/main/java/com/moviepilot/feature/automation/WorkflowAndSitesScreens.kt#L210)将其当作正常空态。画布先用列表传入的 workflow 初始化，随后[详情拉取](../../android/feature/automation/src/main/java/com/moviepilot/feature/automation/WorkflowAndSitesScreens.kt#L802)失败仅结束 loading；[saveCanvas](../../android/feature/automation/src/main/java/com/moviepilot/feature/automation/WorkflowAndSitesScreens.kt#L833)仍可提交旧 activeWorkflow、节点和连线，没有“最新详情已成功”门禁。

iOS [列表失败状态](../../ios/MoviePilot/NativeV2/Pages/NativeWorkflowsPage.swift#L355)与[画布详情 / 保存](../../ios/MoviePilot/NativeV2/Pages/NativeWorkflowCanvasPage.swift#L785)有不同处理，失败不会直接建立同等可保存详情。

**影响 / 验收：** 断网会显示“没有工作流”；已有工作流详情读取失败时继续编辑，可能用过时或不完整快照覆盖最新配置。夹具分别使列表、详情、动作目录失败，必须可重试，不能伪装为空；未拿到可编辑完整详情时禁止整体保存。另测并发修改冲突。

### B13 多处社区和历史入口只有第一页，搜索范围也不同

**P2，源码确认共同不完整。**

| 页面 | 已确认的限制 | 代码依据 |
| --- | --- | --- |
| 订阅广场 | Android、iOS 均固定第一页；鸿蒙也为单批读取。iOS 分享名称查询已有 name 参数，Android 未提供同等检索入口 | [Android](../../android/feature/subscribe/src/main/java/com/moviepilot/feature/subscribe/SubscribeScreens.kt#L1794)、[iOS](../../ios/MoviePilot/NativeV2/Pages/NativeSubscribeCommunityPage.swift#L549)、[鸿蒙](../../harmony/features/subscribe/src/main/ets/SubscribePages.ets#L381) |
| 工作流社区 | Android 固定首批 20 条、iOS 固定首批 30 条，鸿蒙也单次查询；没有形成完整社区浏览合同 | [Android](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L5081)、[iOS](../../ios/MoviePilot/NativeV2/Pages/NativeWorkflowsPage.swift#L745)、[鸿蒙](../../harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets#L5398) |
| AI 历史会话列表 | Android 默认首 30 条、iOS 固定首 30 条，无法继续浏览更早会话 | [Android](../../android/core-rust-bridge/src/main/java/com/moviepilot/rustbridge/MoviePilotRepository.kt#L7002)、[iOS](../../ios/MoviePilot/NativeV2/Pages/NativeAgentChatPage.swift#L106) |

**验收：** 造至少三页数据，覆盖分页、服务端搜索、筛选、排序、刷新和切实例；说明哪些列表有意只展示“近期”，哪些承诺全量浏览，不能把首批结果描述为全部。搜索不得仅过滤已下载的第一页。

### B14 iOS / Android 消息空分类会阻断继续翻页

**P2，源码控制流确认，待合成数据运行验收。** Android [分类筛选与空态](../../android/feature/dashboard/src/main/java/com/moviepilot/feature/dashboard/DashboardAndDiagnosticsScreens.kt#L1464)只筛选已加载数据，而下一页触发器位于非空结果的列表项中（1499～1509 行）。iOS [同类分支](../../ios/MoviePilot/NativeV2/Pages/NativeMessagesPage.swift#L47)、[本地过滤](../../ios/MoviePilot/NativeV2/Pages/NativeMessagesPage.swift#L125)和[触底加载](../../ios/MoviePilot/NativeV2/Pages/NativeMessagesPage.swift#L271)有同样结构。

**触发 / 影响：** 第一页没有“订阅”类消息，但第二页存在。直接切该分类显示暂无，列表为空因而无法触发加载下一页；切回全部先加载更多后才可能看到。鸿蒙本轮未确认同类行为。

**建议 / 验收：** 优先服务端按类别分页，或让空分类仍可推进原始分页；使用上述数据分布测试，不只测第一页各类都有内容的情况。

### B15 Android 通用包的光盘能力与 arm64 包并不相同

**P2，源码确认架构限制，具体文件表现待运行验收。** [CMakeLists](../../android/core-media/src/main/cpp/CMakeLists.txt#L4)仅 arm64-v8a 链接真实 libbluray / libudfread；其他 ABI 构建 [stub](../../android/core-media/src/main/cpp/bluray_stub.c#L7)，nativeAvailable 固定为 0。[打包脚本](../../tools/android/build-android.sh#L111)仍提供包含 armeabi-v7a、x86_64 的通用包。

**影响 / 验收：** 通用包可安装不等于本机蓝光菜单、ISO 读取能力等同 arm64。应向 UI 提供 ABI 能力，并区分不支持架构、BD-J、文件损坏与可回退正片。分别安装三个 ABI，用相同 ISO / BDMV 验证实际路径，不要求不支持的菜单继续伪装为加载中。

## 5. 插件宿主：同名能力的参数和结果语义不同

以下均为源码确认。现有[插件开发指南的差异表](../plugin-development-guide.md#compatibility)已经披露其中不少限制，仍应纳入产品能力表和自动回归；披露不等于实现已对齐。

| ID / 优先级 | 能力 | iOS | Android | HarmonyOS NEXT | 建议合同与验收 |
| --- | --- | --- | --- | --- | --- |
| C01 / P2 | `share` 与完成结果 | 系统分享，回调 completed / cancelled | 打开 chooser 即返回 completed=true，尚不代表真正分享 | 有文本 / URL 时复制并返回 completed=true，混合请求的 Base64 不消费；仅 Base64 则 EMPTY_SHARE | 区分 opened / copied / completed / cancelled；复制成功不能代表文件已分享 |
| C02 / P2 | `notify(delaySec)` | 系统安排延时通知 | 主进程 Handler 延时，进程结束不保证执行 | 直接发布，忽略 delaySec | 明确 durable / processOnly / immediate；不能把提前通知当成功完成延时请求 |
| C03 / P2 | `pickMedia(source=camera)` | 相机拍摄 | 相机拍摄 | 使用相册，忽略 source | 实现拍摄或明确 unsupported；不得静默换来源 |
| C04 / P2 | `pickMedia(maxCount)` / `pickFile(accept)` | 消费数量限制与文件类型 | 媒体选择未消费 maxCount；文件 accept 传系统 | 媒体数量可限制；文件 accept 未消费 | 统一参数校验、实际 MIME、选择后数量裁剪和错误返回 |
| C05 / P2 | `scanCode` | 相机可用才报告能力 | 明确 UNSUPPORTED，能力列表无扫码 | 调用系统扫码 | Android 补扫码或保持准确检测；不能把普通拍照当扫码成功 |
| C06 / P2 | 音频频谱 | MTAudioProcessingTap / 电平 | Visualizer，需权限与设备支持 | 始终 spectrumActive=false | 区分有接口和实际可采集；无权限 / 暂不可用有可观测返回 |
| C07 / P2 | 歌词与自定义播控 | 按进度推进歌词，自定义动作首项映射系统书签 | 逐行歌词与多种自定义动作 | 提交 setNowPlaying 时选歌词，不自动逐行推进；不消费 customActions 数组 | 细分 timedLyrics / commandForwarding / customButtons；不要用一个宽泛能力名承诺所有行为 |
| C08 / P3 | 录音 / 保存媒体 | 支持 M4A 与 WAV；写相册 | AAC / M4A；图片媒体库 | AAC / M4A；保存选择器 | 记录真实 MIME、目标和取消结果；不能仅按调用参数推定文件格式 |

源码定位：

- iOS：[能力报告](../../ios/MoviePilot/PluginWeb/PluginNativeCapabilitiesService.swift#L360)、[分享](../../ios/MoviePilot/PluginWeb/PluginNativeCapabilitiesService.swift#L2896)、[通知 / 选择](../../ios/MoviePilot/PluginWeb/PluginNativeCapabilitiesService.swift#L2947)、[歌词 / 播控](../../ios/MoviePilot/PluginWeb/PluginNativeCapabilitiesService.swift#L1716)。
- Android：[扫码分支](../../android/core-plugin-host/src/main/java/com/moviepilot/pluginhost/runtime/AndroidPluginNativeCapabilities.kt#L274)、[分享 / 通知](../../android/core-plugin-host/src/main/java/com/moviepilot/pluginhost/runtime/AndroidPluginNativeCapabilities.kt#L460)、[媒体与文件选择](../../android/core-plugin-host/src/main/java/com/moviepilot/pluginhost/runtime/AndroidPluginNativeCapabilities.kt#L554)。
- 鸿蒙：[能力报告](../../harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNativeCapabilities.ets#L277)、[分享](../../harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNativeCapabilities.ets#L428)、[通知 / 选择器](../../harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNativeCapabilities.ets#L465)、[频谱](../../harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNativeCapabilities.ets#L1221)、[歌词](../../harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNativeCapabilities.ets#L1392)。

**共同问题：能力检测粒度不足。** `getCapabilities()` 仍使用 `device.share`、`device.pickMedia`、`native.audio.customActions` 等总项，不能告诉插件具体参数是否会被消费。SDK 的 supports 只能证明方法封装存在，也不能证明设备当前授权可用。应补参数级能力与明确的降级结果，避免插件自行写大量平台分支。

## 6. 系统交付：小组件、通知和更新

### D01 鸿蒙桌面卡片的定时回调没有联网拉新

**P2，源码确认。** [onUpdateForm](../../harmony/entry/src/main/ets/widget/MoviePilotFormAbility.ets#L373)只重读 preferences 并 updateForm；真正网络拉取在主 App 的 [HarmonyWidgetSyncService](../../harmony/entry/src/main/ets/widget/HarmonyWidgetSyncService.ets#L135)，由 [EntryAbility 启动 / 前台](../../harmony/entry/src/main/ets/entryability/EntryAbility.ets#L170)触发。Android 有 [Worker](../../android/widget/src/main/java/com/moviepilot/widget/PluginWidgetUpdateWorker.kt#L18)执行同步。

**影响 / 验收：** 长期不打开主 App，卡片可能只反复显示旧数据；配置 updateDuration 不代表已实现拉新。应按系统允许的后台机制同步，或明确显示更新时间与过期态。杀主进程后修改后端数据，等待系统更新，检验真实拉新，不只检查回调运行。

### D02 小组件身份和刷新能力需要独立验收

**P2，验收缺口。** 三端都有主体、正在播放与插件卡片，不能写作“鸿蒙没有卡片”。但 WidgetKit 的只读凭据与 App Groups、Glance 的后台 WorkManager、鸿蒙的主 App 快照是三种不同链路。除 A07 的明确缺陷外，还需统一每张卡片的实例 / 账号归属、读权限、脱敏、过期、插件卸载与恢复策略。

**验收：** 未启用、拒绝共享凭据、登出、Token 失效、换实例、切账号、卸载插件、后台刷新失败、系统重启。刷新失败应保留上次有效内容并显示过期状态；注销则应清理私有内容，两者不能混用。

**2026-12-11 整改进度：** Android `3cb1bcab` 与 Harmony `ffcd934d` 已补作用域、期限、迟到请求和清理边界；Android 另补注销时按实际卡片 ID 重绘、私有服务器标题清理，以及普通仪表盘失败保留旧桌面快照。Android 相关 615 项、Harmony 232 项及 APK / HAP 构建通过；这些不是桌面系统 UI 验收。Android 按用户选择暂缓，Harmony 缺 HDC / 签名，iOS 本轮桌面流程也未验收。后台定时联网拉新另属 D01 / R14，不因本项回归通过而标完成。证据与剩余矩阵见[路线图 R06](three-platform-remediation-roadmap.md#r06-卡片身份与清理)。

### D03 鸿蒙缺主 App 业务系统通知投递链路

**P2，源码确认实现范围差异。** iOS [系统集成设置](../../ios/MoviePilot/NativeV2/Pages/NativeSystemIntegrationSheets.swift#L9)有 APNs 注册 / 测试；Android [AndroidNotificationSyncManager](../../android/app/src/main/java/com/moviepilot/app/AndroidNotificationSyncManager.kt#L25)有前台和后台消息轮询，设置有开关、类别和测试。鸿蒙[通知渠道](../../harmony/features/settings/src/main/ets/SettingsPages.ets#L7168)管理的是服务端渠道，当前没有同等主 App 注册、消息同步、通知开关和测试闭环。

**影响：** 配置服务端渠道不能证明鸿蒙设备可收到订阅、下载、入库等通知。插件 `notificationManager.publish` 只证明插件可主动发本地通知。

**建议 / 验收：** 明确官方渠道、注册、撤销、权限、去重、点击深链及前后台策略。真实设备上用测试消息验收到达与点击落点；iOS 签名 / APNs 生产配置和 Android 后台调度均不能由源码或模拟器替代。

### D04 App 版本展示与更新发现未对齐

**P2 / P3，源码确认。** Android 有[手动 / 自动检查入口](../../android/feature/settings/src/main/java/com/moviepilot/feature/settings/AppUpdateSettingsPanel.kt#L141)及下载校验流程；鸿蒙[版本行](../../harmony/features/settings/src/main/ets/SettingsPages.ets#L7223)仅 Text / Badge，没有检查或商店跳转。“服务器更新”更新的是后端，不能算 App 更新。

**建议 / 验收：** 三端至少一致提供当前版本、是否有新版本及合法分发入口。鸿蒙可跳商店，iOS 应解释实际签名和分发方式，不要求复制 Android 安装器。检查渠道、平台版本号、失败反馈与同版本重构建策略。

## 7. 仍需专门运行验收的边界

以下不列为已复现故障，应保留为验收任务：

| 边界 | 已看到的实现 / 差异 | 需要补的证据 |
| --- | --- | --- |
| Android 通用包 ABI | B15 已确认非 arm64 的原生光盘库为空壳 | arm64-v8a / armeabi-v7a / x86_64 分别实际打开相同 ISO / BDMV，记录回退与错误 |
| 播放格式与内核回退 | 三端已有多内核、直连 / 代理、音轨字幕、分卷和进度实现 | 相同媒体集覆盖软硬解、HDR、字幕、跳播、断网、切内核、跨分卷拖动、离线进度补偿 |
| 后台 / 锁屏 / PiP | 三端已有对应生命周期与系统播控实现 | 真机来电、耳机断开、锁屏、进后台、系统回收、账号切换，不以页面按钮存在判通过 |
| 投屏 | iOS 有 AirPlay；Android / 鸿蒙有各自系统入口 | 区分系统镜像与 App 内设备发现 / 远端会话控制，不能把打开系统设置写成完整 DLNA 播放 |
| 自签名 HTTPS / 网关 | 原生网络、Cloudflare OAuth 和同源处理已经存在 | 自签名仅指定实例生效，跨源重定向无凭据，Cookie / Token / 子路径隔离，证书拒绝与失效恢复 |
| 大屏 / 遥控 / 无障碍 | 自适应侧栏、焦点和语义已有部分实现 | 手机 / 平板 / 折叠 / TV、字体放大、键盘、读屏、减少动效逐项验收；鸿蒙正式发布设备范围与 UI 自适应范围分别记录 |
| 旧系统 | 部署目标和 API 回退不等于实际跑过旧版本 | iOS 16 等旧系统、Android 最低版本、Harmony 最低 API 与原生通行密钥系统门槛各自验收 |

## 8. 工程门禁和事实源不足

### E01 Android CI 未执行所有已有业务模块测试

**P2，源码确认。** [build-android.sh:71](../../tools/android/build-android.sh#L71)显式选择 app、core-media、core-rust-bridge、auth、settings、plugin-host、widget 的测试任务。仓库内已存在 [dashboard 测试](../../android/feature/dashboard/src/test/java/com/moviepilot/feature/dashboard/DashboardModuleConfigTest.kt)、[media 测试](../../android/feature/media/src/test/java/com/moviepilot/feature/media/MediaServerPrePlayStateTest.kt)、[library 光盘测试](../../android/feature/library/src/test/java/com/moviepilot/feature/library/BlurayPlaylistParserTest.kt)，未被此显式任务表直接覆盖，也未见这里依赖其测试任务。

**建议：** 将所有已有业务单测纳入汇总门禁，避免新增测试后忘记改脚本。新增模块应自动加入或有明确检查；确认每个测试任务的实际执行结果，不能只看总 workflow 成功。

### E02 三端 UI 回归强度不一致，常规成功不能证明业务闭环

**P2，源码确认配置范围。** [iOS CI](../../.github/workflows/ci.yml#L77)仅在 `run_ios_ui_tests=true` 时准备并运行模拟器回归，默认关闭。Android 常规脚本没有 connected / instrumentation 测试任务，虽然已有 androidTest。鸿蒙 [构建脚本](../../tools/harmony/build-harmony.sh#L34)执行 Node 测试与 HAP 编译，部分测试抽取 / 转译逻辑并 mock 系统 API，部分检查源码接线，不等于 ArkUI 设备交互。

**建议：** 建立最小跨端场景集与测试层级说明；PR 必跑安全和纯逻辑，定时或发版跑真实 UI。界面顺序、权限窗、桌面刷新、后台播放、系统分享和通知必须有相应运行证据。

### E03 SSOT / 桥契约没有覆盖实际消费语义

**P2。** [plugin-host-bridge-v2.json](../../shared/contracts/plugin-host-bridge-v2.json)主要列消息种类、事件与安全原则，没有为每个参数、返回值、能力细项和降级行为定义完整 Schema。三端仍分别实现 AI 消息消费、设置失败语义和原生插件设备能力，因此同一共享帧或词条生成成功后仍会出现本报告的差异。

**建议：** 扩充机器可验证的事件 / 参数 / 返回值合同及黄金夹具，覆盖 choice、callback、processing 恢复、附件大小与截断、分享结果、定时通知和部分支持。契约测试必须调用真实平台适配器的业务逻辑，不能只断言 Rust 能解析或文件包含某个字符串。

**整改进展（2026-12-11）：** R07a 已加入标准 JSON Schema、方法 / 事件覆盖、正反例和确定性资源同步。R07b1 的 iOS 生产模型 / Store 已执行六条身份、替换和历史子集；模拟器历史目标替换、启动代次与既有流式回归，以及真实 3001 已有历史读取均有通过证据。R07b2 的 iOS 完整事件归约、回调单次效果与独立保护通道已通过本地验证；生产 API 分帧执行十条完整事件序列，13 项模拟器首批通过，严格校验补修后 5 项受影响路径再通过。真实服务流式、callback、恢复和实体设备尚不能据此计为通过。R07b3a 的 HarmonyOS 实际 POST SSE 分帧、控制头、独立取消与代次生命周期已本地验证通过；头前正文补修后最终 Node 264 项、未签名 HAP 与包校验通过。219 条构建警告已有解释但未修，本叶没有签名、设备交互或真实 3001 流式验收。HTTP 状态仅在传输结束后可知，非 2xx 若也声明 SSE MIME，获知状态前可能已交付帧；不能把 MIME 门禁当作首帧前 HTTP 成功验证。R07b3b1 的规范状态、codec 与回调核心已本地验证通过，三个新模块经 Index 导出进入真实 ArkTS 编译；16 条黄金序列的网络事件经过真实 Transport 分帧和规范归约，callback 动作直接 `applyEnvelope`，没有经过 HTTP Repository 回调入口。R07b3b2 随后已把同一核心接入生产 Repository / 页面，默认事件选择、已知坏帧拒绝、完整 callback 回执单次续发与独立保护展示有主机回归。最终 Node 503 项及未签名 HAP 校验通过；实际 Repository + Controller 组合验证 HTTP callback 和认证撤销。停止竞态与迟到历史均有红色回归及修复，实际 ArkTS 生成代码暴露的内层固定键捕获问题已用完整展示内容键补修，外层消息身份稳定。页面主机测试移除 ArkUI DSL，不证明真实屏幕刷新；没有 HarmonyOS 签名、设备交互或真实 3001 流式 / callback / 恢复验收。219 条构建警告有旧来源映射但未修。Android R07b4a 规范核心先通过桥接 353/353；R07b4b 随后已接入真实 HTTP / Repository / Compose，完整历史和 callback 回执、认证代次、独立取消、严格 MIME / 状态、唯一规范呈现与保护通道均有生产逻辑回归。最终 Android 九模块 908/908、Lint、arm64 Release APK 包与签名校验通过；其中桥接 423、Controller 35、传输 23、Agent 页面辅助 17。停止别名与多停止合流、正常选择器返回及旧页面拒绝、未创建随机历史、同主机跨端口资源 Cookie 泄漏、私有下载 CF Cookie 覆盖均已补修并验证。APK 仅本地 Debug 证书签名，NDK 为本机 27.2 覆盖，未验证规定 27.0 环境或远端 CI；778 条 Lint Warning / 1 Hint 等既有定位警告仍在。主机回归不证明 Compose 真实显示或 Android 设备行为，Android 设备按用户选择暂缓，本叶未做真实 3001 Agent 流式验收。当前唯一活动叶子 R07b5a 收口其他网络入口 Cookie / CF 及旧认证 Cookie 资格；iOS / Harmony 身份与 callback 显式 null 差异登记 b5b / b5c，尚未修复。完整非空旧历史合并、回调效果恢复、Harmony 目录失败、生成附件下载边界及实际保存 / 导出仍待后续。具体数量、失败记录与边界见[路线图 R07](three-platform-remediation-roadmap.md#r07-业务与设备桥契约基础r07b5a-已激活)，b4b 证据索引为 `/Volumes/DISK/TmpBuild/moviepilot-r07b4b/evidence.json`。三端完整业务消费、恢复、设备桥与设置消费仍未完成，R07 / E03 不标完成。

### E04 架构与能力说明存在历史残留

**P3，源码 / 文档确认。** 工作区 AGENTS 仍描述 iOS 优先、Android 延后和业务复用 WebView；[App 自身 AGENTS](../../AGENTS.md)及实际入口已是三端全原生，应明确旧文档适用范围。README 仍把统一版本写成唯一事实源，但 [sync-version.py](../../tools/sync-version.py#L41)已支持平台独立版本；iOS 播放器介绍也未充分反映 MPV。插件接入文档标注基于 `2.0.7`，本文基线为 `2.1.3`。

**建议：** 维护一份随版本更新的能力矩阵，区分“实现存在 / 默认入口可达 / 特定系统可用 / 设备验收通过 / 已发包”。历史设计保留背景，但不能作为当前缺失或已完成的唯一证据。本轮仅新增审计文档，不改写既有开发约定。

## 9. 不应归为缺陷的差异及已存在能力

- Liquid Glass、Material 3、Harmony 动态光感材质、原生确认框与返回手势属于各平台规范，不要求视觉和控件一模一样；要求相同业务动作、状态与结果可理解。
- 主业务已经全原生。iOS 实际入口由 [SceneDelegate](../../ios/MoviePilot/SceneDelegate.swift#L3)委托到 NativeV2，不应拿旧 UIKit / WebView 宿主当作当前默认流程。受控 Vue 插件使用隔离容器符合当前约定。
- 三端工作流已有节点编辑、连线和保存；站点资源已有多维筛选及同规格分组；订阅、下载、音乐、文件多实例都有真实接口调用，不能仅凭某次截图或命名认为仍是占位。
- 三端原生通行密钥、Cloudflare Access、插件本地运行时、多内核播放、分卷与进度链路已有实现；其系统 / 签名 / 服务端门槛应作为兼容边界记录。
- iOS APNs 与签名、Android 系统悬浮窗、鸿蒙服务卡片机制不同，可接受不同实现方式；不能把“操作系统不允许同等 API”直接定为漏做，但能力报告和用户说明必须准确。
- 鸿蒙正式包仅声明 phone 是已有[发布范围约定](../HUAWEI_APPGALLERY.md)，响应式宽屏实现不自动证明已发布平板版本。

## 10. 建议修复顺序与统一验收清单

| 阶段 | 范围 | 完成标准 |
| --- | --- | --- |
| 1：身份与数据 | A01～A08、B12 保存保护 | 假实例 / 假凭据夹具验证隔离；迟到结果不改新会话；失败不覆盖配置；成功上传不丢字节；登出后卡片无旧私有内容 |
| 2：AI 闭环 | B01～B03 | 三端共用事件夹具；选择回调、附件取回、进行中恢复、顺序和失败反馈完整 |
| 3：主要功能 | B04～B06、B10～B14、D01～D04 | 分页、日期范围、同一深链、独立栈、真实语言选择、后台数据与通知达到约定 |
| 4：能力增强 | B07～B09、B15、C01～C08 | 确定哪些能力要求三端对齐，哪些保留平台差异；参数级能力准确，无静默忽略或伪成功 |
| 5：持续门禁 | E01～E04 | 已有业务测试全部进入门禁；安全 / 合同必跑；发版有三端最小 UI 与真机系统集成证据 |

每项修复至少记录：对应问题 ID、变更平台与共享合同、失败夹具、正常回归、最终代码 SHA、实际运行系统 / 设备与结果。源代码、单测、CI、安装包、安装成功和真实业务验收分别记录，避免把其中一层代替其他层。

## 11. 本轮实际验证记录

| 检查 | 结果 | 证明范围 |
| --- | --- | --- |
| 远端基线 | `HEAD == origin/v2 == b003fb4d…`，开始时工作区干净 | 本报告基于最新获取的目标分支源码 |
| 实际入口与跨端调用链 | 三端并行只读核对，并交叉复核高优先级项 | 源码实现、入口、状态与调用差异 |
| `tools/sync-all.py --check` | 通过 | 当前生成资源 / 版本等无同步漂移；不证明页面消费完整 |
| `python -m unittest discover -s tools/tests` | 62 项通过 | 工具、夹具与包校验相关测试；不证明 App 三端业务运行正确 |
| Android 地址哈希复核 | 两个合成地址均 `-29424267` | 确定性存储键碰撞，不涉及真实凭据和网络 |
| 三端构建 / UI / 真机 / 通知 | 本轮未执行 | 本文不声称已完成上述运行验收 |

Python 检查复用工作区 `MoviePilot/.venv/bin/python`，App 仓没有自己的虚拟环境。本轮没有为文档反复构建三端，也没有改动 App 实现。

## 补充发现（原 39 组基线之外）

### B16 iOS「我的」页后台服务卡片返回页面后不刷新

**P2，已修复并通过模拟器夹具 / 真实服务回归，实体设备未验收。** 该问题不属于原 39 组编号，不能用 D02 的桌面小组件身份 / 清理合同代替。初始 `NativeDashboardPage` 命中 `dashboard|overview.v3` 会话缓存时恢复 `cached.schedules` 后直接返回；页面可见期间的定时任务只轮询 CPU、内存、网络和下载器，`dashboard/schedule` 只在全量加载或下拉刷新时请求。因此切换到其他 Tab 后再回到「我的」，后台服务列表会继续显示旧快照。请求失败还会被 `readDashboard` 静默转成 `nil`，无法让用户区分“暂时没有服务”和“仍在显示缓存”。

**整改合同：** 主壳将当前 Tab 与前台状态传给同会话刷新协调器；「我的」页在重新选中、从后台回前台时立即刷新已启用的后台服务，停留期间约每 10 秒刷新一次。实时指标与后台服务在离开 Tab 或进入后台后停止轮询，使用请求代次和当前会话校验丢弃迟到响应。成功响应更新列表与会话缓存；失败保留同一会话的旧列表，明确显示“更新失败，显示缓存”和单卡片重试；没有旧列表时显示明确失败空态。

**2026-12-11 验证进度：** 专用 iPhone 17 / iOS 27.0 模拟器的最终夹具回归 `testNativeDashboardRefreshesBackgroundServicesOnReturn` **1 项通过、0 失败、0 跳过**，实际覆盖停留期间列表更新、CPU / 内存继续更新、离开 Tab 及后台 11 秒无服务 / 遥测请求、失败保留缓存、显式重试与前台恢复。摘要为 `/Volumes/DISK/TmpBuild/moviepilot-r24/ios-retry/smoke-followup/summary.json`。iPhone 17 / iOS 26.1 模拟器连接本机真实 3001 的 `testLiveBackendDashboardRefreshesWhileVisible` 也 **1 项通过、0 失败、0 跳过**，覆盖周期成功刷新、Tab 返回及前台恢复；只保留无业务内容的计数摘要 `/Volumes/DISK/TmpBuild/moviepilot-r24/ios-live-dashboard-final/summary.json`，凭据和原始 XCTest 结果未保留。真实服务测试不注入失败，失败 / 暂停行为由夹具请求计数证明。

**最终小修与边界：** 刷新计数仅在 DEBUG 且显式启用 UI 验收开关时暴露；正式无障碍值使用自然服务状态。该小修未改变刷新逻辑，最新测试包构建成功并再次通过真实 3001 UI **1/1**，最终摘要为 `/Volumes/DISK/TmpBuild/moviepilot-r24/ios-live-dashboard-a11y-final/summary.json`。严格 Swift 格式检查通过，Python 夹具现有 28 项回归通过（出现一条测试 socket 资源警告）。夹具 UI 中仍有 `Invalid frame dimension` 警告，源码位置尚未建立，作为 R22 待定位项保留；不宣称无警告。实体 iPhone 未验收，不能用上述模拟器结果替代。

### U01 iOS 文件管理已取得识别信息却提示未识别

**P2，用户补充，已修复并通过模拟器夹具 / 真实服务回归，实体设备未验收。** 不改变原 39 组编号。用户提供的文件为 `Running.Point.S01E08.2160p.NF.WEB-DL.DV.H.265.DDP5.1.Atmos-ADWeb.mkv`。本机真实 3001 HTTP 与后端 `ResponseAPIRouter` 均确认该接口实际返回 `{success,message,data:Context}`；iOS 原先以 `.payload` 直接读取全可选 Context，因此错误地得到空字段。不是后台没有匹配到影片，也不是文件后缀未被识别。Android / Harmony 同类入口已经解包，未据此判为相同故障。

**修复：** [生产 API 模型](../../ios/Sources/MoviePilotAPI/FileRecognitionContext.swift)统一指定 `.envelope`，原有 30 个字段与 CodingKeys 无损迁入 API 模块；[文件管理页](../../ios/MoviePilot/NativeV2/Pages/NativeFileManagerPage.swift)直接使用该模型与 endpoint。真正空 Context 继续提示未识别；业务拒绝和协议失败显示脱敏的“识别失败”，不再把失败包装误判为合法空结果。

**本地证据：** APIClient / URLSession 新增 4 项回归，覆盖正式信封、中文路径、空 Context、业务失败及坏信封；Swift 全量 554 项及 XCTest 29 项通过。专用 iPhone 17 / iOS 26.1 的最终生产构建已有成功、空结果与业务失败三个不同场景通过，分别保留逐用例证据；不是同一个三项全绿批次。Python 工具全量 132 项通过。真实 3001 名称及独立零字节同名样本预检均返回「男篮女主」与 S01E08；实际菜单 / 逐级目录导航的真实 UI **1 项通过、0 失败、0 跳过**，预检及样本所有权清理均通过，摘要为 `/Volumes/DISK/TmpBuild/moviepilot-u01-file-recognition/live-ui-navigation/summary.json`。首轮深链导航失败保留在 `live-ui/summary.json`，不计为通过。夹具与实际菜单验收的 UI 测试编译版本分别留证，生产 `MoviePilot.debug.dylib` 的 SHA-256 一致。

**证据与边界：** 外置任务索引为 `/Volumes/DISK/TmpBuild/moviepilot-u01-file-recognition/evidence.json`。结果截图白名单补齐 XCTest 的数字 / UUID 后缀后，工具模块最终 34 项通过，同一编译包再次真实 UI **1/1**，摘要及已目视核对的结果图在 `live-ui-evidence/`。保留初轮缺 E2E 开关导致三项跳过、长按附带播放请求、复用夹具旧计数导致失败及模拟器动画等待中断记录；最终单项使用原有严格断言，不放行意外请求。Reduce Motion 已恢复原整数 0，专用模拟器已关闭，任务内置缓存及一次性临时目录已清理，保留外置证据。构建存量警告已有源码映射；布局尺寸、动画空闲等待、长按与子按钮联动及 Python 资源警告仍在 R22 留证，不宣称零警告。模拟器识别只证明请求和结果展示，不代表原视频内容读取、播放或实体 iPhone 验收。未推送或发布。

### U02 iOS 关闭音乐后发现页不显示

**P2，用户补充，已修复可达的加载竞态并通过夹具模拟器回归，真实服务 / 实体设备待验收。** 不改变原 39 组编号。发现权限与音乐开关本来独立；问题出在首次策略等待与 `.task(id: discoveryAttempt)` 的重启顺序：首次读取关闭音乐后，旧任务被取消但仍会从共享策略任务恢复，若它在新任务后写 `discoveryGeneration`，旧任务因取消放弃，新任务因代次失配放弃，均不提交影视内容。独立 MainActor / Swift 调度对照实验 100 次中旧顺序出现 96 次双放弃，修正后 0 次；该实验证明时序可达，**不是生产 SwiftUI 的先红后绿复现**。

**修复与回归：** 生产加载入口在任何等待前固定代次，策略返回后立即拒绝取消 / 过时代次；缓存命中仍可重试尚未成功的策略读取，但不覆盖加载资格。音乐过滤保留加载与失败状态。原有关闭音乐 UI 用例扩充到电影 / 剧集推荐和图片请求；新增前台策略变更用例让影视数据从 101 / 111 变为 121 / 141，再断言新海报与请求计数、全部网格导航，避免旧缓存误绿。冷启动还断言没有音乐请求；未宣称热变更的音乐请求抑制或媒体详情已验收。

**证据与边界：** 专用 iPhone 17 / iOS 26.1 最终 UI **2/2**、0 失败 / 跳过；中间版本音乐开启与部分发现失败重试等 **4/4** 另存，不能冒充最终增强用例。修复前普通 UI 两项也绿，如实保留。Swift 全量 554 项及 XCTest 29 项、Python 133 项、格式 / 合同 / SSOT 与最终生产测试构建通过。最终增量 17 条 MainShell 源码警告与修前逐条一致；UI 布局尺寸、子诊断 simctl 查找与 Python 资源警告仍留 R22。索引 `/Volumes/DISK/TmpBuild/moviepilot-u02-music-discovery/evidence.json` 及三张已目视截图留存；本轮真实 3001 登录 / 健康请求超时，未修改或重启用户服务，实体 iPhone 未验收，因此不能标整体完成。未推送或发布。

### U03 Android 音乐榜单重复 key 闪退（GitHub #188）

**P1，已修复并通过本地 HTTP / 模型 / 编译 / 构建门禁；Issue 与 OnePlus 设备验收仍待远端 CI / 实机。** 分类探索网格原先以 `id + title` 作 Compose key，日志中的专辑 UUID 加标题与崩溃源逐字对应。后端返回榜单重复项时原样进入 `LazyGrid`，同一发行的标题变化还会生成另一行，而 ID / 标题简单拼接存在歧义。首页音乐横栏、独立音乐页和艺人专辑网格亦有同类风险。

**整改：** 统一稳定身份：有服务端 ID 时以来源、实际详情查询专辑 ID、发行 ID 为准；旧响应缺 ID 时以来源、标题、艺人、年份和专辑类型做长度前缀后备身份。Repository 榜单 / 艺人响应有序去重；四处音乐列表使用同一身份并清理重复输入，详情状态键也区分发行版本。保留榜单顺序、首项元数据、来源与不同发行，不以列表索引充当稳定 key，也没有改变音乐榜单分页。

**2026-12-11 验证：** 修复前四条真实 HTTP Repo 回归失败，修后四条通过；模型稳定身份与序列化五条通过，发现模块 Kotlin 编译通过。Android 九模块 **917 项**单元测试、Lint、arm64 Release APK 构建及 APK ABI / 资源 / 签名块校验全部本地通过。APK 2.1.3 / SHA-256 和警告归属见 `/Volumes/DISK/TmpBuild/moviepilot-issue188/evidence.json`。当前仅本地提交 / 设备外验证，OnePlus 12 未验收；不把模拟器或构建等同实机，Issue 尚未关闭，远端 CI 尚未验证。
