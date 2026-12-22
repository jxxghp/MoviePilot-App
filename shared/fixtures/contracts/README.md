# 三端共享黄金夹具

`*.json` 是单一事实源，`tools/sync-contract-fixtures.py` 按原字节同步到 SwiftPM Core 与 Android Core / PluginHost 测试资源；Harmony Node 测试直接读取此处，夹具不随正式应用打包。禁止在生成目录独立维护答案。

`cases` 保存独立编写的 Schema 正反例，`schema` 指明校验入口，`valid` 是预期是否合法。`sequences` 保存真实适配器要执行的输入顺序、合成环境和预期最终状态 / 副作用。`tools/check-contracts.py` 只校验形状、引用、唯一身份和注册覆盖，**不会执行平台适配器**；R07b / R07c / R07d 必须调用生产逻辑消费这些序列并证明独立预期。

Schema 是版本化验收目标：桥协议保持 `moviepilot.pluginHost` / major 2，新增设备能力合同 `contractVersion=1`。R07c 必须联动原生执行器与 Frontend SDK 后才可报告该版本符合。`plugin-host-bridge-v2.json` 继续作为兼容方法目录，校验器核对全部 37 个设备方法与 12 个事件，不把目录声明当作实现证据。

Agent 事件动作的 `controlHeader` 表示真实 HTTP 响应头；`context.channel` 仅描述预期场景，消费者不能据此跳过响应分类。标准 callback 成功包装必须含字符串 `message`，严格解码非法布尔类型。无替换排序、混合保护正文、两次未领取回执和 HTTP 200 业务失败提供独立预期，避免最终替换掩盖中间状态错误。`malformedEventCount` 与 `mainStreamOpen` 分别验收错误反馈和明确终态。

`bridge.response` 的成功封套没有方法名，接收端必须通过 `payload.requestId` 找到原请求，再使用该方法的结果定义校验 `data`。`ok=true`、`completed`、系统界面已打开、用户取消和复制文本是不同事实；通知 `mechanism/persistent` 说明真实调度机制。能力报告中的平台支持与暂未授权分别表达。

AI 上传附件上限为 32 MiB，服务端生成附件的公开元数据不受该上传限制；设备桥返回 Base64 的解码内容上限为 15 MiB。Schema 限制编码形式和长度，运行时仍要验证解码后的真实字节数、完整读取及摘要；无 Base64 的文件元数据不受 15 MiB 限制。`contentEncoding` 自身不证明内容完整，不能用形状校验替代实际字节验证。

Agent 黄金数据全部为合成内容；默认 SSE `event=message` 时以 `data.type` 分派。命名保护事件不得进入普通历史、复制或导出；心跳注释、坏 JSON、未知事件和 `[DONE]` 通过传输序列验收。`message_update` 包括空正文和空集合的完整替换；`already_selected=true` 只恢复首次反馈，不得再次续发。

Agent 序列的 `environment.mainRunId` 与每个动作的 `context.channel/runId/sessionId` 是测试运行边界，不是新增后端字段。`steeringAck` 的短 ACK 流结束不能关闭 `main` 流或另建助手气泡；`steering.applied` 在原助手后插入用户消息和 continuation，后续 delta 按助手身份归属。Schema 的后端响应模型正例由合成 Pydantic `model_dump(mode="json")` 生成，保留默认 null（例如文本片段 `toolIndex=null`）；这些是合法输入证据，不能充当状态归约的预期答案。

`phase=identity-history` 的六条序列独立验证身份绑定、历史目标替换、元数据编解码和处理中空历史；`kind=history` 是完整详情读取动作。iOS R07b1 执行这个明确子集，不能据此声称已有六条完整 Agent 序列通过。`uiMessageIds` 检查本地行身份，`timeline/history/roundTripMessages` 中的 `id` 检查服务端身份；省略可选 null 与后端 `exclude_none` 保存语义等价。

历史编解码验收不意味着客户端可以自动整段回写。服务端成功轮次已有保存路径，而 `done` 可能早于落库；未有并发版本保护前，iOS 不在 start 或流末发送 `PUT /display`。处理中空详情保留同会话本地数组，完整恢复、传统中断、追问 ACK 和非空旧快照仍需对应后续序列及设备验收。
