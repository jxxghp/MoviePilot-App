import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import MoviePilotCore

/// 验证通知载荷与自定义链接共用的实例、账号和内部路由边界。
struct NotificationTests {
  /// 未加载或未配置渠道都给出后台操作位置，不把通知身份缺失当成未登录。
  @Test func disabledChannelExplainsRequiredSetup() {
    for message in [
      "该通知渠道未启用或不支持此管理动作", "请先配置并启用 AppPush 私有通知渠道",
      "请先配置并启用 AppPush 通知渠道。",
    ] {
      let failure = NotificationFailure(message: message)
      #expect(
        failure.localizedDescription
          == L10n.text("请在 MoviePilot「设定 → 通知」中添加、启用并保存 AppPush 渠道；若已启用，请更新后端后重试。"))
      #expect(failure.localizedDescription.contains("AppPush"))
      #expect(!failure.localizedDescription.contains("请先登录"))
    }
  }

  /// 认证迁移、网络与中转错误不能被统一覆盖成渠道未配置。
  @Test func otherNotificationFailuresKeepTheirCause() {
    for message in ["请完成数据库升级后重新登录", "通知服务暂不可用，请检查后台版本与渠道配置。", "实例接入凭据无效"] {
      #expect(NotificationFailure(message: message).localizedDescription == message)
    }
  }

  /// 默认公开中心和反向代理子路径均生成规范入口，旧后台配置可继续使用。
  @Test func notificationCenterNormalizesPageAndBase() throws {
    #expect(NotificationCenterAddress.defaultValue.displayURL == "https://movie-pilot.org")
    #expect(
      NotificationCenterAddress.defaultValue.pageURL.absoluteString
        == "https://movie-pilot.org/push/app/")
    let base = try NotificationCenterAddress("https://CENTER.test:443/base")
    #expect(
      NotificationCenterAddress(notificationPage: "https://center.test/base/push/app/") == base)
    #expect(try NotificationCenterAddress("https://center.test/base/push/app") == base)
    #expect(NotificationCenterAddress(notificationPage: "https://center.test/other") == nil)
    #expect(base != NotificationCenterAddress.defaultValue)
  }

  /// 网页绑定只允许安全来源，不采纳携带凭据或查询参数的后台地址。
  @Test func notificationCenterRejectsUnsafeAddresses() {
    for value in [
      "http://center.test", "http://192.168.1.2", "javascript:alert(1)",
      "https://user:secret@center.test", "https://center.test/?token=secret",
      "https://center.test/#fragment",
    ] {
      #expect(throws: (any Error).self) { try NotificationCenterAddress(value) }
      #expect(NotificationCenterAddress(notificationPage: value) == nil)
    }
    #expect(
      NotificationCenterAddress(notificationPage: "http://127.0.0.1:3301/push/app/") != nil)
  }

  /// 规范地址允许冷启动后匹配，子目录、端口和账号改变均不能继承通知。
  @Test func matchesOnlyBoundAccountAndInstance() throws {
    let intent = try #require(
      NotificationIntent(
        origin: "https://mp.test/base", route: "/history", owner: String(repeating: "a", count: 32))
    )
    #expect(
      intent.matches(
        address: try ServerAddress("https://mp.test/base/"),
        owner: String(repeating: "a", count: 32)))
    #expect(!intent.matches(address: try ServerAddress("https://mp.test/"), owner: intent.owner))
    #expect(
      !intent.matches(address: try ServerAddress("https://mp.test:8443/base/"), owner: intent.owner)
    )
    #expect(!intent.matches(address: intent.address, owner: String(repeating: "b", count: 32)))
  }

  /// 跳转参数必须完整、唯一；通知文本不能升级为外站导航或脚本。
  @Test func rejectsExternalRoutesAndAmbiguousLinks() throws {
    for route in [
      "https://foreign.test", "//foreign.test", "/\\foreign", "/\nredirect", "/\u{202E}redirect",
    ] {
      #expect(
        NotificationIntent(
          origin: "https://mp.test", route: route, owner: String(repeating: "a", count: 32)) == nil)
    }
    var parts = URLComponents(string: "moviepilot-app://notification")!
    parts.queryItems = [
      URLQueryItem(name: "origin", value: "https://mp.test"),
      URLQueryItem(name: "route", value: "/?shotcut=message"),
      URLQueryItem(name: "owner", value: String(repeating: "a", count: 32)),
    ]
    let handoffURL = try #require(parts.url)
    let parsedIntent = try #require(NotificationIntent(url: handoffURL))
    #expect(parsedIntent.route == "/?shotcut=message")
    #expect(AppDeepLink(route: parsedIntent.route) == .messages)
    parts.queryItems?.append(URLQueryItem(name: "owner", value: String(repeating: "b", count: 32)))
    #expect(NotificationIntent(url: try #require(parts.url)) == nil)
  }

  /// 来源图标引用与服务端使用同一组格式规则，路径穿越和内嵌内容一律不识别。
  @Test func parsesOnlyResolvableIconReferences() throws {
    #expect(NotificationIconReference("site:12") == .site(12))
    #expect(NotificationIconReference("plugin:Paramount+_A.png") == .plugin("Paramount+_A.png"))
    #expect(
      NotificationIconReference("https://icons.test/a.png")
        == .remote(try #require(URL(string: "https://icons.test/a.png"))))
    for raw in [
      "", "site:0", "site:012", "site:abc", "site:12345678901", "plugin:", "plugin:.hidden",
      "plugin:../secret.png", "plugin:a/b.png", "data:image/png;base64,AA", "javascript:alert(1)",
      "/icon.png", "https://user:secret@icons.test/a.png", "https://icons.test/a b.png",
      "https://icons.test/\\a.png",
    ] {
      #expect(NotificationIconReference(raw) == nil)
    }
  }

  /// 载荷没有媒体或实例地址无效时不交给扩展处理；海报与图标可以同时存在。
  @Test func mediaPayloadRequiresOriginAndAtLeastOneMedia() throws {
    let base = ["origin": "https://mp.test/base", "route": "/", "owner": "owner"]
    #expect(NotificationMedia(payload: base) == nil)
    #expect(NotificationMedia(payload: ["image": "https://img.test/p.jpg"]) == nil)
    #expect(
      NotificationMedia(payload: base.merging(["image": "file:///p.jpg", "icon": "site:x"]) { $1 })
        == nil)
    let both = try #require(
      NotificationMedia(
        payload: base.merging(["image": "https://img.test/p.jpg", "icon": "site:7"]) { $1 }))
    #expect(both.image?.absoluteString == "https://img.test/p.jpg")
    #expect(both.icon == .site(7))
    #expect(both.iconCandidates.isEmpty)
    let posterOnly = try #require(
      NotificationMedia(payload: base.merging(["image": "https://img.test/p.jpg"]) { $1 }))
    #expect(posterOnly.icon == nil && posterOnly.senderIdentifier == nil)
  }

  /// 插件图标先取实例静态目录，再回退官方仓库；来源标识按实例与来源区分。
  @Test func pluginIconResolvesAgainstInstanceThenPublicRepository() throws {
    let payload = ["origin": "https://mp.test/base", "icon": "plugin:Paramount+_A.png"]
    let media = try #require(NotificationMedia(payload: payload))
    #expect(
      media.iconCandidates.map(\.absoluteString) == [
        "https://mp.test/base/plugin_icon/Paramount+_A.png",
        "https://raw.githubusercontent.com/jxxghp/MoviePilot-Plugins/main/icons/Paramount+_A.png",
      ])
    let other = try #require(
      NotificationMedia(
        payload: ["origin": "https://other.test", "icon": "plugin:Paramount+_A.png"]))
    let sender = try #require(media.senderIdentifier)
    #expect(sender.count == 64 && sender != other.senderIdentifier)
    #expect(NotificationMedia(payload: payload)?.senderIdentifier == sender)
    let remote = try #require(
      NotificationMedia(payload: ["origin": "https://mp.test", "icon": "https://icons.test/a.png"]))
    #expect(remote.iconCandidates.map(\.absoluteString) == ["https://icons.test/a.png"])
  }

  /// 共享目录按实例隔离站点图标，超限内容不落盘，清理一个实例不影响其他实例和公开图标。
  @Test func iconStoreIsolatesInstancesAndBoundsFileSize() throws {
    let container = FileManager.default.temporaryDirectory
      .appendingPathComponent("mp-notification-icons-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: container) }
    let first = try ServerAddress("https://mp.test")
    let second = try ServerAddress("https://mp.test/base")
    let firstURL = NotificationIconStore.siteIconURL(in: container, address: first, siteID: 3)
    let secondURL = NotificationIconStore.siteIconURL(in: container, address: second, siteID: 3)
    let remoteURL = NotificationIconStore.remoteIconURL(
      in: container, url: try #require(URL(string: "https://icons.test/a.png")))
    #expect(firstURL != secondURL)
    #expect(!firstURL.path.contains("mp.test") && !remoteURL.path.contains("icons.test"))
    #expect(NotificationIconStore.read(firstURL) == nil)
    try NotificationIconStore.write(Data([1, 2, 3]), to: firstURL)
    try NotificationIconStore.write(Data([4, 5]), to: secondURL)
    try NotificationIconStore.write(Data([6]), to: remoteURL)
    #expect(NotificationIconStore.read(firstURL) == Data([1, 2, 3]))
    #expect(throws: WidgetDataError.oversizedData) {
      try NotificationIconStore.write(
        Data(count: NotificationIconStore.maximumIconBytes + 1), to: firstURL)
    }
    #expect(throws: WidgetDataError.oversizedData) {
      try NotificationIconStore.write(Data(), to: firstURL)
    }
    #expect(NotificationIconStore.read(firstURL) == Data([1, 2, 3]))
    NotificationIconStore.removeSiteIcons(in: container, address: first)
    #expect(NotificationIconStore.read(firstURL) == nil)
    #expect(NotificationIconStore.read(secondURL) == Data([4, 5]))
    #expect(NotificationIconStore.read(remoteURL) == Data([6]))
  }

  /// 转码把位图缩放到目标边长并输出系统通知接受的格式，非图片与超限输入返回 nil。
  @Test func codecDownscalesAndRejectsInvalidInput() throws {
    let context = try #require(
      CGContext(
        data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
    let image = try #require(context.makeImage())
    let encoded = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    let source = encoded as Data
    for (format, signature) in [
      (NotificationImageCodec.Format.png, [UInt8]([0x89, 0x50, 0x4E, 0x47])),
      (.jpeg, [0xFF, 0xD8, 0xFF]),
    ] {
      let output = try #require(
        NotificationImageCodec.transcode(source, maximumPixelSize: 100, format: format))
      #expect(Array(output.prefix(signature.count)) == signature)
      let decoded = try #require(CGImageSourceCreateWithData(output as CFData, nil))
      let result = try #require(CGImageSourceCreateImageAtIndex(decoded, 0, nil))
      #expect(result.width == 100 && result.height == 50)
    }
    #expect(
      NotificationImageCodec.transcode(Data(count: 64), maximumPixelSize: 100, format: .png) == nil)
    #expect(NotificationImageCodec.transcode(source, maximumPixelSize: 0, format: .png) == nil)
    #expect(
      NotificationImageCodec.transcode(
        Data(count: NotificationImageCodec.maximumInputBytes + 1), maximumPixelSize: 100,
        format: .png) == nil)
  }
}
