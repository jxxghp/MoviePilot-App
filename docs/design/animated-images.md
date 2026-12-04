# 原生图片动画与回归

统一图片组件保留压缩动画字节，立即显示降采样首帧；进入可见区域后播放，离屏或页面退出后暂停。无法解码的后续帧保留首帧，不影响卡片其余内容。

| 平台 | GIF | APNG | animated WebP | 显示路径 |
| --- | --- | --- | --- | --- |
| iOS / iPadOS | 播放 | 播放 | 系统 ImageIO 支持时播放 | ImageIO 按需后台解码 + 原生 UIImageView |
| Android 10+ | 播放 | 平台解码器不支持动画时显示首帧 | 播放 | Coil 2.7 `ImageDecoderDecoder` + 原生 AnimatedImageDrawable |
| HarmonyOS NEXT | 播放 | ImageKit 支持动画时播放，否则首帧 | 播放 | 鉴权下载后将本地压缩源交给系统 Image 逐帧解码 |

- 网络图片继续使用各端原有同源 Cookie/Bearer、外部图片无凭据请求和后端代理策略；Android 单张 HTTP 响应上限为 16MiB，iOS / HarmonyOS 维持 8MiB。缓存保留原始动画，不转成静态 PNG。系统导航图标、锁屏封面和保存相册等静态快照继续使用首帧。
- iOS 保留首帧和当前帧，逐帧后台解码，单帧最长边上限 1280px，超过 500 帧回退首帧；缓存按原始字节和首帧像素共同计费。
- Android 所有原生页面共用 `NativeAsyncImage`，通过 Compose 可见区域和页面生命周期启动/停止 Animatable，不因暂停而重新请求图片。
- Android 为约 10–13MiB 的合法 GIF 封面预留传输空间，已声明长度和无长度分块响应均受 16MiB 预算约束；分块超限时最多多读一个字节就停止。保留 Coil 的原生解码、25% 内存缓存与 256MiB 磁盘缓存预算。媒体库封面在加载中、超限或网络/解码失败时展示服务器图标与库名，成功后隐藏占位。
- HarmonyOS 通过本地 data URI 播放，系统组件不重新请求远程地址；离屏切回缓存首帧。LRU 同时限制 240 条和 64MB，缓存淘汰后仍在显示的 PixelMap 通过引用计数延后释放；切换会话后作废旧请求。

## 自动化验证

共享素材位于 `shared/fixtures/animated-images/`，由两张纯色合成图组成，不含用户数据。GIF、APNG、WebP 的两帧时长分别为 120ms、240ms，另有静态 PNG 对照。

```sh
zsh tools/ios/test-core.sh --filter APIImageFramesTests
python3 -m unittest tools.tests.test_native_v2_fixture
# 先按仓库约定 build-for-testing，再复用构建运行真实插件页像素检查：
python3 tools/ios/test-api-smoke.py --derived-data <DerivedData> --output-dir <results> \
  --only-test testNativeAnimatedImagesKeepPlayingAfterReturn
cd android && ./gradlew :core-rust-bridge:testDebugUnitTest :app:testDebugUnitTest
```

iOS UI 用例通过 API-only 夹具的“合成演示插件”显示三种动画及静态 PNG，采样真实截图检查红/蓝两帧，并检查离开后返回仍播放、每张图只请求一次、资源鉴权没有被拒绝。核心用例另检查图片原始字节、MIME、每帧时长、逐帧降采样、损坏内容和 8MB 上限。

Android `ImageTransportTest` 在共享双帧 GIF 中添加标准注释扩展，动态生成约 4.8MiB、刚超过 8MiB 和约 13MiB 的有效动画，不提交大型二进制。用真实图片客户端和回环 HTTP 覆盖已知长度、分块传输、同源 Bearer 与资源 Cookie 续签，并保留上游误报 `image/png` 的原始 GIF 字节。`ImageResponseBodyTest` 另覆盖准确 16MiB、超限一字节和停止读取的边界。

## Android / HarmonyOS 最小手工验收

在受控测试实例的插件 JSON 数据页加入 `VImg`（`src` 指向共享素材的 HTTP 地址），分别显示三个动画和静态 PNG：

1. 确认 GIF 和 WebP 的红/蓝帧轮换，APNG 按上表检查动画或首帧；静态 PNG 应始终为红色。
2. 向下滚动让图片离屏，再滚回；切换页面再返回，确认恢复显示且网络计数不增长。切后台再回来，确认没有后台持续播放。
3. 同时显示多份相同图片，检查合并请求与缓存命中；反复快速切换图片，确认没有迟到响应串图。
4. 分别使用受保护的同源图片、外部公开图片、后端图片代理和内联 data URI；确认外部图源未收到实例 Token/Cookie。
5. 测试无动画支持、损坏的后续帧和超限响应，确认保留可解码首帧或现有占位，不使页面加载失败。
6. Android 在“发现 → 我的媒体库”分别使用约 13MiB GIF、超过 16MiB 的响应、404 和损坏图片：合法 GIF 正常播放，失败卡片显示库名与服务器图标；退出再返回检查缓存请求计数，静态封面保持正常。

编译、单测与上述设备验收须分别记录，不以 HAP/APK/IPA 构建成功代替实际播放结果。
