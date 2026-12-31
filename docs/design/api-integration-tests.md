# 原生客户端 API 对接回归

三端消费当前 V3 后端接口；`shared/contracts/v3-endpoints.yaml` 是入口索引，路由、响应和权限仍须与实际后端核对。不能通过枚举猜测旧路径或把 422/500 变成空列表来掩盖对接问题。

## 身份与安全边界

- 用户管理采用完整更新：只编辑姓名、邮箱或分类权限时，保留原始 OTP、头像、设置以及 `permissions.features`。只读元数据和密码摘要不回传；空密码不覆盖现有密码。
- 图片每次重定向都重新检查实例源和部署子路径，非受信目标不携带 Bearer、资源 Cookie、Cloudflare Cookie 或自定义鉴权头。
- Android 请求发出前捕获会话代次；旧请求的 401、失效型 403 不能注销后来登录的会话，即使重新登录签发了相同令牌。
- 离线播放终态按规范化实例地址与不可变用户 ID 隔离。切换实例或账号后，仅重试属于当前身份的记录；队列中的网络请求固定使用原身份。旧版没有归属信息的全局队列不自动迁移，避免误写另一账号的播放进度。
- 鸿蒙社区勋章佩戴是同样按实例与用户隔离的本地偏好；强制同步使用 `GET /github/community?refresh=true`。

## 真实后端合同

- 渠道成员：`GET /authorization/` 的 `data.members`；关联码：`POST /authorization/binding`，到期字段是绝对时间 `expires_at`。审批与撤销使用 `PUT /authorization/{member_id}`，撤销对应 `status=disabled`，并保留成员的 `role/scopes`。
- 日历：`GET /subscribe/calendar?start=YYYY-MM-DD&end=YYYY-MM-DD&page=1&count=200`。窗口左闭右开，最多 93 天；响应为 `items/total`，每项关联 `subscribe` 与 `episodes`，电影可能没有分集。Android 跟随可见周切换窗口，鸿蒙展示未来 31 天；两端都读取完整分页。
- 模块诊断：`GET /system/modulelist` 的 `data.modules` 与 `GET /system/moduletest/{module_id}`；合并 `GET /system/module-catalog` 的类型元数据，列表请求失败时显示错误。
- 日志：`GET /system/logging?length=-1&logfile=plugins/{id}.log` 返回有限 `text/plain` 快照，已按新到旧倒序；客户端过滤空行后取开头的最新记录。正数 `length` 返回持续 SSE，不能用等待完整响应的普通请求读取。系统日志省略 `logfile` 或传 `moviepilot.log`，同样使用 `length=-1`；日志接口要求管理员资源 Cookie。
- iOS 插件日志弹窗直接复用 `NativeDiagnosticsToolsPage` 的实时日志工具，只传入插件 `logfile` 与标题；四类日志解析、级别/关键字筛选、跟随、刷新和错误状态均由同一页面实现。共用工具栏提供显式刷新，避免在半模态弹窗内将下拉手势误识别为关闭。
- 站点和工作流入口遵循 manage 分类权限，用户管理等超级管理员入口仍要求 admin。

## 本地与 CI 验证

先使用 `tools/rust/build-android.sh` 构建与当前源码一致的宿主 Rust 库和 Android 产物，再运行 `:core-rust-bridge:testDebugUnitTest`。测试使用桌面 JNA 和本机随机端口的 MockWebServer，覆盖真实 Repository 登录、过期响应、图片传输、离线队列及接口解析。`MOVIEPILOT_RUST_HOST_LIB_DIR` 指向宿主动态库目录；`tools/android/build-android.sh` 会自动设置并执行桥接测试、App 单测、完整 Lint 和 APK 校验。

iOS 日常 CI 执行 `tools/ios/test-core.sh`，并编译模拟器 App 与 WidgetKit 扩展。完整界面回归默认关闭；需要时在 GitHub Actions → Multiplatform CI → Run workflow 中勾选 `run_ios_ui_tests`，或通过 CLI 开启：

```bash
gh workflow run ci.yml --ref v2 -f run_ios_ui_tests=true
```

`workflow_call` 复用工作流也接受 `run_ios_ui_tests: true`，未传入时保持关闭。开启后自动使用 `build-for-testing` 编译测试包，并在构建后执行完整 smoke；失败证据通过 Actions artifact 保留。

本地运行界面回归时，先通过 `xcodebuild build-for-testing` 生成签名的模拟器 App（`CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES`），再运行：

```bash
python3 tools/ios/test-api-smoke.py \
  --derived-data ~/Library/Caches/MoviePilotSimulator/<任务>/DerivedData \
  --output-dir ~/Library/Caches/MoviePilotSimulator/<任务>/results
```

所有本机 xcodebuild 命令复用 `-clonedSourcePackagesDirPath /Volumes/DISK/Xcode/SourcePackages`。smoke 脚本复用 Products，在专用模拟器上运行 Agent、桌面宠物、权限、OTP/不记住登录、保留用户字段、插件弹窗与日志、系统诊断、动图及最新入库角标等交互测试；日志覆盖正常加载、空快照、手动刷新与失败后重试。不访问真实后端、账号或媒体库。为使 XCTest 可稳定等待空闲，测试启动参数关闭动态背景。脚本只清理自己创建的服务、设备和缓存，保留汇总 JSON，并在失败时导出结果包。

iPhone 和 iPad 登录与主导航需额外在约 1 MB 的真机主线程栈量级下验收。默认模拟器较大的主线程栈会掩盖 `TabView / TabSection` 展开庞大泛型导航树时的溢出。`--device-stack` 向临时目录中的模拟器 App 副本注入测试库，实际保护栈底，只保留栈顶 1 MiB 可访问空间。进程启动后写入保护凭据，脚本校验凭据后才判定通过。原始构建产物保持可复用，汇总 JSON 记录机型、系统版本与实际施加的栈保护。

```bash
python3 tools/ios/test-api-smoke.py \
  --derived-data ~/Library/Caches/MoviePilotSimulator/<任务>/DerivedData \
  --output-dir ~/Library/Caches/MoviePilotSimulator/<任务>/iphone-results \
  --device-type com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro \
  --device-stack --only-test testIPhoneLoginAndColdLaunchWithTabs

python3 tools/ios/test-api-smoke.py \
  --derived-data ~/Library/Caches/MoviePilotSimulator/<任务>/DerivedData \
  --output-dir ~/Library/Caches/MoviePilotSimulator/<任务>/ipad-results \
  --device-type com.apple.CoreSimulator.SimDeviceType.iPad-Air-5th-generation \
  --runtime-version 27.0 --device-stack \
  --only-test testIPadLoginAndColdLaunchWithSidebarTabs \
  --only-test testAdaptiveIPadAndDuoNavigationShowcase \
  --only-test testNativeBusinessHidesUnpermittedEntries
```

关闭动态背景或开启系统减弱动态效果时，渐变直接静态渲染，不保留动画时钟，避免无效帧调度与 XCTest 空闲等待超时。
本机排查失败时可重复传入 `--only-test <方法名>` 仅重跑对应 smoke；脚本未指定该参数时执行全部用例，并校验实际执行数量。CI 仅在显式打开界面回归开关时调用该脚本。

`tools/ios/native-v2-fixture.py` 必须保持真实接口命名空间、日期必填及完整用户更新语义；未知路径仍返回 404 并计数。工具单测负责验证夹具不会替客户端兜底，属于默认执行的检查。

## 搜索详情返回

[Issue #191](https://github.com/jxxghp/MoviePilot-App/issues/191) 的回归边界是实际完成“搜索 → 详情 → 返回”：仍在导航栈中的搜索页保留关键词、类型、来源筛选、已加载结果和滚动位置；返回不重复请求已完成的同条件搜索。搜索条目销毁或认证会话更换后，旧上下文及迟到回复不得进入新会话。状态只保存在当前进程内，不把搜索结果或身份凭据写入导航 Bundle。

Android 由导航条目持有 `GlobalSearchState`，覆盖详情离开 Composition 后重挂载、请求取消与条件切换、会话撤销；`GlobalSearchNavigationComposeTest` 使用真实搜索组件和导航动画验证卸载后返回，编译该测试不能代替设备执行。Harmony 将搜索组件保留在详情覆盖层下方；`tools/harmony/test-search-result-navigation.mjs` 只验证生产路由判断与构建接线，仍须在 ArkUI 设备上验证实际结果和滚动恢复。

iOS 的 `testNativeMediaSearchOnlySubmitsOnActionAndRetries` 在第二页结果进入详情后返回，断言关键词、两页结果、原滚动位置及搜索请求次数。可通过 smoke 脚本的 `--only-test testNativeMediaSearchOnlySubmitsOnActionAndRetries` 单独执行。真实服务验收还需实际打开详情再返回；搜索无结果或未进入详情时不得记录为返回验收通过。

## 插件仪表盘图片

原生 JSON 数据页与仪表盘共用图片渲染入口。`VBtn`、链接或文字包装中的 `VImg` / `img` 必须保留图片，`title` tooltip 不替代图片；无动作的图片包装不变暗。图片保留显式尺寸、比例、圆角与 contain / cover；轮播支持 item 自带 `src` 和嵌套图片，表格图片行与文字行使用相同列宽。图片仍走各端现有解码和实例鉴权管线，不执行节点脚本。

`shared/fixtures/plugin-dashboard-images.json` 使用本地合成 PNG 和虚构服务地址，供 iOS 完整登录与插件页回归、Android 完整 App 仪表盘验收和鸿蒙展示块回归复用。iOS 的 `testNativePluginDashboardImages` 检查实际像素、尺寸、轮播、表格对齐和点击前后 API 次数；`testNativeAnimatedImagesKeepPlayingAfterReturn` 另行检查动图生命周期。

Android 在**没有已保存实例的独立模拟器**运行。先启动 `tools/ios/native-v2-fixture.py --port 5371`，再配置夹具并建立指定设备的回环转发：

```bash
curl --fail -X POST http://127.0.0.1:5371/__native/config \
  -H 'Content-Type: application/json' \
  -d '{"profile":"a","mode":"plugin-images","reset":true}'
adb -s <独立模拟器序列号> reverse tcp:5371 tcp:5371
cd android
ANDROID_SERIAL=<独立模拟器序列号> ./gradlew \
  :core-plugin-host:connectedDebugAndroidTest :app:connectedDebugAndroidTest \
  -Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true
```

`NativePluginDashboardImageRenderTest` 覆盖真实 Compose / Coil 加载、表格和点击动作；`PluginDashboardAcceptanceTest` 通过正式连接与登录入口进入“我的”，校验 Logo 像素和轮播切换。截图保存在测试 App 的外部 files 目录。验收后移除该设备的 `tcp:5371` 转发并停止专用夹具。鸿蒙执行 `node --test tools/harmony/test-plugin-dashboard-images.mjs`，测试直接编译生产 ArkTS 图片规划和块提取代码；运行结果与 HAP 编译均不能代替鸿蒙设备上的实际显示验收。
