# 通行密钥认证窗口

三端继续复用 `moviepilot.passkey` v1 公开认证页及共享内核的状态、挑战、来源和一次性事务校验。
认证页不接收 MoviePilot 登录令牌，也不挂载插件桥接，不放宽 WebAuthn 或 TLS 校验。

- iOS 保留现有临时 `ASWebAuthenticationSession`。
- Android 使用 AndroidX Browser 1.9 的 Auth Tab，认证结果直接交回当前登录事务。旧浏览器使用同一 Intent 中的 Custom Tab 兼容路径及现有深链；只选择声明支持 Custom Tabs 的浏览器，不降级成普通浏览器跳转。关闭窗口后保留短暂回调宽限，避免兼容模式的关闭事件先到时误取消成功认证。
- HarmonyOS 使用系统 `bindSheet` 与独立隐私 ArkWeb，只允许当前实例内导航，并在窗口内部消费 `moviepilot://passkey/callback`。关闭、加载失败、过期及切换实例均释放等待，准备阶段的迟到响应不能重开旧窗口。

HarmonyOS 的 ArkWeb 通行密钥能力需要按系统版本与设备验证；公开宿主 SDK 没有等同 Android Auth Tab 的接口。
应用内认证失败后提供“使用系统浏览器重试”，仅在用户点击时才发起新的认证事务并打开外部浏览器。
不通过修改 `navigator.credentials`、伪造来源或跳过服务端校验模拟成功。

Android 构建使用 AGP 8.10.1、现有 Gradle 8.11.1 与编译 SDK / Build Tools 36，满足 Browser 1.9 依赖要求；最低系统版本与目标行为 SDK 保持原配置。
Android 回归使用真实 Intent/Bundle 检查应用内认证标记、回调协议、兼容标记和任务栈，并验证一次性交付、关闭与回调竞争、取消后重试、启动失败、任务取消与真实计时过期。
鸿蒙会话回归直接编译执行同一份 ArkTS 协调器，覆盖内部认证前台恢复、显式外部兼容模式、取消、失败和过期。
构建和这些边界回归不等于真实账户的通行密钥验收，实际认证还需目标设备上的凭据及匹配的实例前端资源。

参考：[Android Auth Tab](https://developer.chrome.com/docs/android/custom-tabs/guide-auth-tab)、[AGP 8.10 兼容性](https://developer.android.com/build/releases/agp-8-10-0-release-notes)、[ArkWeb Web 组件](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-basic-components-web)。
