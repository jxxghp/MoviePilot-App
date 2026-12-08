# 插件仪表盘监控器集成说明

## 文件与边界

新增且仅维护：

- `android/feature/dashboard/src/main/java/com/moviepilot/feature/dashboard/PluginDashboardMonitor.kt`
- `android/feature/dashboard/src/main/java/com/moviepilot/feature/dashboard/PluginDashboardPresentation.kt`
- `android/feature/dashboard/src/test/java/com/moviepilot/feature/dashboard/PluginDashboardMonitorTest.kt`
- `android/feature/dashboard/src/test/java/com/moviepilot/feature/dashboard/PluginDashboardPresentationTest.kt`
- 本文件 `MONITOR-NOTES.md`

本说明记录仪表盘监控器的集成边界、调用约定与缓存交接；本轮已将其接入 `DashboardScreen`、Repository 会话校验和前后台/可见性生命周期。

## 精确 API

以下类型均为 dashboard 包内 `internal`，不依赖 Compose、Android 生命周期类或凭据。

```kotlin
PluginDashboardMonitor<S : Any>(
    scope: CoroutineScope,
    fetch: suspend (S, String) -> String?,
    isSessionCurrent: (S) -> Boolean,
    nowMs: () -> Long,
    requestTimeoutMs: Long = 15_000L,
    maxConcurrentRequests: Int = 4, // 仅允许 1..4
)

val state: StateFlow<PluginDashboardMonitorState<S>>
fun update(session: S?, visible: Boolean, foreground: Boolean,
           enabledCardIds: Set<String>, refreshRevision: Int = 0)
fun replaceMetadata(session: S, cardIds: Set<String>, refreshRevision: Int = 0)
fun restore(session: S, cachedCards: Map<String, PluginDashboardCardState>)
fun refreshAll()
fun retry(cardId: String)
fun close()
```

- 实际实例化用 `PluginDashboardMonitor<DashboardResourceSessionSnapshot>`。
- 注入 `repository::isDashboardResourceSessionCurrent`，不把 server/user 字符串当会话 identity；owner/generation 校验仍归 Repository。
- `String` 是 **稳定的完整卡片标识**，应使用现有 `pluginDashboardModuleId(meta)`，不可仅使用 plugin id（同一插件可有多个 key）。fetch 闭包通过此标识查询当前 meta，再调用主代理实现的、捕获 `expectedSession` 的单卡 Repository API。
- `fetch(expectedSession, cardId)` 返回非空白原始文档为成功，`null`、空白或普通异常为失败。网络/HTTP/后端业务失败必须由 Repository 映射成 `null`，不能返回错误页替换旧文档。控制器只解析 `attrs.refresh`，不重复通用文档模型/业务成功判定。
- 所有公共方法与 scope 必须在同一串行调度器执行（通常 Main）。fetch 可以自行 `withContext(IO)`；调用方不能在 IO 线程调用 update/retry/restore。
- `foreground` 仅在 **Lifecycle RESUMED** 为 true，不能用 STARTED；`visible` 是真正当前可见 Tab，不是组件仍在 composition。

状态定义：

```kotlin
PluginDashboardMonitorState<S>(session: S?, cards: Map<String, PluginDashboardCardState>)
PluginDashboardCardState(
    body: String? = null,             // 最后成功原始文档
    updatedAtMs: Long? = null,        // 最后成功完成时间；缓存未知时间不伪造
    loading: Boolean = false,        // 包括等待并发许可或旧请求释放锁
    error: Boolean = false,
    stale: Boolean = true,
    refreshIntervalMs: Long? = null,  // 来自最后成功文档
    consecutiveFailures: Int = 0,
)
```

## 生命周期、手动刷新与元数据

1. 新会话 update 会同步清空上一会话的正文/时间。null 或失效会话也同步清空，旧结果不能重建状态。
2. 可选缓存初始化顺序：先 `update(expected, visible = false, foreground = false, enabledCardIds = ids)`，再 `restore(expected, cachedCards)`，再提交已知成功全量 meta，最后按实际生命周期 update。restore 只填尚无正文的卡、不覆盖网络成功、不复用缓存 loading/error，并把水合正文标为陈旧。
3. 初次启用、恢复可见/前台、新会话和 refreshRevision 改变都立即刷启用卡。相同 update 不重启。只增删 enabledCardIds 不打断其他卡，禁用不删除旧内容。
4. 全页下拉刷新建议递增主代理的 `dashboardRefreshRevision` 并交给 update；不要同次再调用 refreshAll，以免重复重启。refreshAll 是不维护外部 revision 的独立全卡手动刷新入口。
5. 单卡错误按钮直接 `retry(moduleId)`；它跳过该卡当前等待/退避，保持其他卡请求与周期不变。隐藏/后台/禁用/已删除卡不能用 retry 越过门控。
6. **仅成功且完整的新 meta** 才调用 `replaceMetadata(expected, allIds, capturedRevision)`。网络失败什么都不提交；成功空集合才删除所有卡。必须传入发起请求时捕获的 revision，并由主代理继续拦截同 revision 下不同全页请求的过期结果。
7. replaceMetadata 删除未在完整快照里的卡、取消它的任务、禁止残留 enabled id 被再次刷新；以后 meta 重新加入该 id 才可重启。传入错误会话或旧 revision 被忽略。
8. close 永久停止，后到的生命周期/刷新/缓存回调不能重启；页面离开或退后台不必 close，update 门控即可。真正销毁拥有者才 close。

## 调度与失败保旧

- 从最后成功 JSON 的根 `attrs.refresh` 或一层 `data.attrs.refresh` 读取秒数；根 attrs 优先。支持 JSON 数字及数字字符串，必须有限且 >0；先 clamp 到 **5..86400 秒** 再向上取整至毫秒。非法、缺失、非正或不有限值不建立成功轮询。
- 不递归查找元素 attrs，不改变通用插件文档/渲染模型。`pluginDashboardRefreshIntervalMs(body)` 可独立测试。
- 成功未声明 refresh 的卡自动停止；仍可初次/返回/手动刷新。新成功去掉 refresh 也会停止先前周期。
- 调度间隔从 **本次完成** 后开始，不按固定墙钟追赶，不重叠。
- null/空白/普通异常/本次 15 秒超时只设 error/stale，保留最后成功正文、成功时间和成功文档周期；loading 结束。取消异常直接重新抛出，不计失败或触发失败重试。
- 自动失败退避：`min(86400000, max(lastIntervalMs ?: 5000, 5000) * 2^(failures-1))`。首次失败未知周期从 5 秒起，随后 10/20/...；成功清零次数并恢复该成功文档的周期（无周期则停止）。显式手动重试允许立即执行。
- 页面隐藏/退后台立即取消等待和在途任务，保留正文并设 stale/loading=false；回来立即补刷，无需等旧周期。
- `pluginDashboardStatusLabel(card, active)` 提供与 Compose 无关的中文状态文案，可选用。正文仍应始终从 card.body 渲染，不能在 error/loading 时把它清空。

## 旧结果防护与并发

- 全实例 epoch 隔离会话、全刷和前后台/可见性切换；每卡 sequence 隔离 retry、禁用、删除/重建。
- fetch 开始前（包括许可排队后）和发布前都检查 epoch、sequence、当前目标及 isSessionCurrent。
- 每卡 Mutex 跨代保留，实例级 Semaphore 限制实际 fetch 最大 4 个。旧请求即使在 NonCancellable 中继续运行，也占用原锁/许可，不能和同卡新轮重叠或突破全局并发限制。
- 不合作请求结束前，新轮可能处于 loading 等待，这是保串行与真实并发上限的必要行为；网络实现应尊重取消与超时。
- timeout 在获得卡锁和全局许可后计时，排队不被误算为网络失败。

## 缓存同步交接

监控器 **不请求 meta、fetchDashboardStats 或任何整页数据，也不直接写缓存**。主代理收集 `state`，将非空 `card.body` 合并/同步至当前 session 的缓存，失败时沿用已有正文。完整 meta 删除时，使用当前 state/meta 清理已确认删除的卡；不要把本次网络成功 map 当成全量正文替换。

缓存写入前必须同时确认 `snapshot.session` 等于当前 Repository 快照且 `repository.isDashboardResourceSessionCurrent(snapshot.session)`；null 会话快照不能写入新会话缓存。这样已排队的旧 StateFlow 快照也不能污染新会话。若要记录成功时间，使用 state.updatedAtMs；不能以失败/刷新时间覆盖。

## 测试与验证状态

新增 **41 个生产控制器 runTest 测试 + 9 个属性解析/文案单元测试**，直接调用生产 PluginDashboardMonitor，无网络、无 Android/Compose。覆盖独立 interval、完成后计时、clamp、无 refresh、生命周期暂停/恢复/取消、失败保旧和退避、超时、取消不计错、旧 session/失效 session、全刷旧结果、revision、单卡 retry、启用/禁用、成功全量 meta 删除/重加/旧 meta、最大 4 并发及取消排队、缓存水合、close。

已完成静态审阅，并已运行：`:core-plugin-host:testDebugUnitTest`、`:feature:dashboard:testDebugUnitTest`，以及 `:app:compileDebugKotlin`、`:core-plugin-host:compileDebugAndroidTestKotlin`；均构建成功。未执行 instrumentation、真机 UI、APK 安装或生产服务器操作。
