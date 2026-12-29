import CoreImage
import CryptoKit
import Foundation
import ImageIO
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 实体品牌图标分类：下载器、媒体服务器、通知渠道、媒体数据源与存储类型。
enum NativeBrandIconKind {
  case downloader
  case mediaServer
  case notification
  case storage
  case mediaSource
}

/// 真实品牌图标组件：复用 MoviePilot 官方前端一致的品牌 Logo 资产；仅限定圆角，不叠加额外背景与边框。
@MainActor
struct NativeBrandIcon: View {
  let kind: NativeBrandIconKind
  let type: String
  var size: CGFloat = 40
  var cornerRadius: CGFloat = 11

  var body: some View {
    Group {
      if let badge = customStorageBadge {
        ZStack {
          LinearGradient(
            colors: badge.colors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
          Text(badge.monogram)
            .font(.system(size: max(10, size * 0.34), weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .minimumScaleFactor(0.6)
        }
      } else {
        Image(assetName)
          .renderingMode(.original)
          .resizable()
          .scaledToFit()
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .accessibilityHidden(true)
  }

  /// OpenList（`alist`）与 AList（`alistgo`）专用品牌徽章，便于在无独立位图资产时清晰区分。
  private var customStorageBadge: (monogram: String, colors: [Color])? {
    guard kind == .storage else { return nil }
    let key = type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch key {
    case "alist", "openlist":
      return (
        "OL",
        [
          Color(red: 0.14, green: 0.54, blue: 0.90),
          Color(red: 0.08, green: 0.72, blue: 0.76),
        ]
      )
    case "alistgo":
      return (
        "AL",
        [
          Color(red: 0.25, green: 0.44, blue: 0.92),
          Color(red: 0.48, green: 0.36, blue: 0.88),
        ]
      )
    default:
      return nil
    }
  }

  /// 将后端配置类型映射至内嵌真实品牌图标资源名。
  private var assetName: String {
    let key = type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch kind {
    case .downloader:
      switch key {
      case "qbittorrent", "qb": return "logo-qbittorrent"
      case "transmission", "tr": return "logo-transmission"
      case "rtorrent": return "logo-rtorrent"
      default: return "logo-downloader"
      }
    case .mediaServer:
      switch key {
      case "emby": return "logo-emby"
      case "jellyfin": return "logo-jellyfin"
      case "plex": return "logo-plex"
      case "trimemedia", "fnos": return "logo-trimemedia"
      case "ugreen": return "logo-ugreen"
      case "zspace": return "logo-zspace"
      case "mediavault", "vyo": return "logo-vyo"
      case "local", "moviepilot local": return "BrandMark"
      default: return "logo-mediaserver"
      }
    case .notification:
      switch key {
      case "wechat", "微信", "企业微信": return "logo-wechat"
      case "wechatclawbot", "clawbot", "微信clawbot": return "logo-clawbot"
      case "feishu", "飞书": return "logo-feishu"
      case "telegram": return "logo-telegram"
      case "qqbot", "qq": return "logo-qq"
      case "vocechat": return "logo-vocechat"
      case "synologychat": return "logo-synologychat"
      case "slack": return "logo-slack"
      case "discord": return "logo-discord"
      case "dingtalk", "钉钉": return "logo-dingtalk"
      case "webpush", "web": return "logo-chrome"
      case "apppush", "webagent": return "BrandMark"
      default: return "logo-notification"
      }
    case .storage:
      switch key {
      case "u115", "115": return "logo-u115"
      case "alipan": return "logo-alipan"
      case "rclone": return "logo-rclone"
      case "smb": return "logo-smb"
      default: return "logo-storage"
      }
    case .mediaSource:
      switch key {
      case "themoviedb", "tmdb": return "logo-tmdb"
      case "douban", "doubanmusic", "douban_music": return "logo-douban"
      case "bangumi": return "logo-bangumi"
      case "musicbrainz": return "logo-musicbrainz"
      default: return "logo-mediaserver"
      }
    }
  }
}

/// 品牌图标可视化选项描述：用于下载器、媒体服务器、媒体数据源、通知渠道与存储类型的卡片选择。
struct NativeBrandChoiceItem: Identifiable, Hashable {
  let id: String
  let title: String
  var subtitle: String? = nil
  var iconType: String? = nil

  var resolvedIconType: String { iconType ?? id }
}

/// 单选品牌 Logo 卡片网格：以品牌图标 + 名称 + 选中高光描边与勾选徽章替代纯文字下拉框。
@MainActor
struct NativeBrandOptionGrid: View {
  let kind: NativeBrandIconKind
  let items: [NativeBrandChoiceItem]
  @Binding var selection: String
  var columns: Int = 3
  var disabled: Bool = false
  var caseSensitive: Bool = false
  var accessibilityPrefix: String = ""

  @ObservedObject private var appearance = NativeAppearanceStore.shared

  var body: some View {
    let gridColumns = Array(
      repeating: GridItem(.flexible(), spacing: 10), count: max(columns, 1))
    LazyVGrid(columns: gridColumns, spacing: 10) {
      ForEach(items) { item in
        let isSelected =
          caseSensitive ? selection == item.id : selection.lowercased() == item.id.lowercased()
        Button {
          guard !disabled else { return }
          withAnimation(.easeOut(duration: 0.16)) {
            selection = item.id
          }
        } label: {
          brandTile(item: item, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityIdentifier(
          accessibilityPrefix.isEmpty ? "" : "\(accessibilityPrefix)-\(item.id)")
      }
    }
    .opacity(disabled ? 0.72 : 1.0)
  }

  /// 构建单个品牌选项；存储实例的选中判断由调用方采用大小写敏感身份。
  private func brandTile(item: NativeBrandChoiceItem, isSelected: Bool) -> some View {
    VStack(spacing: 8) {
      NativeBrandIcon(
        kind: kind, type: item.resolvedIconType, size: 36, cornerRadius: 10)
      VStack(spacing: 2) {
        Text(item.title)
          .font(.caption.weight(isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? appearance.accentColor : .primary)
          .lineLimit(1)
          .minimumScaleFactor(0.82)
        if let subtitle = item.subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.82)
        }
      }
    }
    .frame(maxWidth: .infinity, minHeight: item.subtitle == nil ? 80 : 92)
    .padding(.horizontal, 8)
    .padding(.vertical, 10)
    .background {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(isSelected ? appearance.accentColor.opacity(0.14) : NativeTheme.chipFill)
        .overlay {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(
              isSelected ? appearance.accentColor.opacity(0.75) : NativeTheme.chipBorder,
              lineWidth: isSelected ? 1.4 : 0.7
            )
        }
    }
    .overlay(alignment: .topTrailing) {
      if isSelected {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(appearance.accentColor)
          .padding(6)
      }
    }
    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
  }
}

/// 多选品牌 Logo 卡片网格：用于媒体搜索数据源等可多选的品牌配置。
@MainActor
struct NativeBrandMultiOptionGrid: View {
  let kind: NativeBrandIconKind
  let items: [NativeBrandChoiceItem]
  @Binding var selection: Set<String>
  var columns: Int = 2

  @ObservedObject private var appearance = NativeAppearanceStore.shared

  var body: some View {
    let singleColumn = max(columns, 1) == 1
    let gridColumns = Array(
      repeating: GridItem(.flexible(), spacing: 10), count: max(columns, 1))
    LazyVGrid(columns: gridColumns, spacing: 10) {
      ForEach(items) { item in
        let isSelected = selection.contains(item.id)
        Button {
          withAnimation(.easeOut(duration: 0.16)) {
            if isSelected {
              selection.remove(item.id)
            } else {
              selection.insert(item.id)
            }
          }
        } label: {
          HStack(spacing: singleColumn ? 12 : 11) {
            NativeBrandIcon(
              kind: kind, type: item.resolvedIconType, size: 36, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 2) {
              Text(item.title)
                .font(
                  (singleColumn ? Font.body : Font.subheadline).weight(
                    isSelected ? .semibold : .medium)
                )
                .foregroundStyle(.primary)
                .lineLimit(singleColumn ? 2 : 1)
                .minimumScaleFactor(singleColumn ? 1.0 : 0.85)
                .multilineTextAlignment(.leading)
              if let subtitle = item.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                  .font(singleColumn ? .caption : .caption2)
                  .foregroundStyle(.secondary)
                  .lineLimit(singleColumn ? 2 : 1)
                  .multilineTextAlignment(.leading)
              }
            }
            Spacer(minLength: singleColumn ? 8 : 4)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
              .font(.system(size: singleColumn ? 19 : 18, weight: .medium))
              .foregroundStyle(isSelected ? appearance.accentColor : Color.secondary.opacity(0.45))
          }
          .padding(.horizontal, singleColumn ? 14 : 12)
          .padding(.vertical, 12)
          .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
          .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .fill(isSelected ? appearance.accentColor.opacity(0.14) : NativeTheme.chipFill)
              .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                  .strokeBorder(
                    isSelected ? appearance.accentColor.opacity(0.75) : NativeTheme.chipBorder,
                    lineWidth: isSelected ? 1.4 : 0.7
                  )
              }
          }
          .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
      }
    }
  }
}

/// 站点真实图标视图：调用 `GET /api/v1/site/icon/{id}` 加载并缓存真实站点图标，缺失时回退官方默认站点图标；统一裁剪为圆角方形轮廓。
@MainActor
struct NativeSiteIconView: View {
  let session: NativeSession
  let siteID: Int
  var size: CGFloat = 40
  var active: Bool = true
  @State private var image: NativeImageAsset?

  private var cornerRadius: CGFloat {
    max(6, (size * 0.24).rounded())
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    Group {
      if let resolved = image ?? NativeEntityIconCache.shared.image(for: cacheKey) {
        let ratio = resolved.size.height > 0 ? resolved.size.width / resolved.size.height : 1.0
        if abs(ratio - 1.0) <= 0.22 {
          NativeImageView(asset: resolved)
        } else {
          NativeImageView(asset: resolved, contentMode: .fit)
        }
      } else {
        Image("logo-site")
          .resizable()
          .scaledToFill()
      }
    }
    .frame(width: size, height: size)
    .clipShape(shape)
    .opacity(active ? 1.0 : 0.56)
    .task(id: cacheKey) { await load() }
    .accessibilityHidden(true)
  }

  private var cacheKey: String {
    "site|\(session.scope.instanceID.uuidString)|\(session.scope.userID)|\(siteID)"
  }

  /// 按会话加载并缓存原始图片，通过缓存中心合并同一站点图标的并发请求，取消后不再更新复用组件。
  private func load() async {
    let key = cacheKey
    let scopeDir = NativeMediaArtworkCache.scopeDirectoryName(for: session)
    if let cached = NativeEntityIconCache.shared.image(for: key) {
      image = cached
      NativeNotificationIconMirror.mirrorSiteIcon(
        cached, session: session, siteID: siteID, overwrite: false)
      return
    }
    if let disk = await NativeEntityIconCache.shared.diskImage(
      for: key, scopeDir: scopeDir, limit: Int(size * 3))
    {
      guard !Task.isCancelled else { return }
      image = disk
      NativeNotificationIconMirror.mirrorSiteIcon(
        disk, session: session, siteID: siteID, overwrite: false)
      return
    }
    let pixelLimit = Int(size * 3)
    let targetSiteID = siteID
    let targetSession = session
    let decoded = await NativeEntityIconCache.shared.coalesce(key: key, scopeDir: scopeDir) {
      guard let endpoint = try? APIEndpoint(path: ["site", "icon", String(targetSiteID)]),
        let payload = try? await targetSession.request(
          endpoint, as: NativeSiteIconPayload.self
        ).value,
        let rawIcon = payload.icon?.trimmingCharacters(in: .whitespacesAndNewlines),
        !rawIcon.isEmpty
      else { return nil }
      return await NativeEntityIconLoader.loadImage(
        reference: rawIcon, session: targetSession, maximumPixelSize: pixelLimit)
    }
    if let decoded {
      guard !Task.isCancelled else { return }
      image = decoded
      NativeNotificationIconMirror.mirrorSiteIcon(
        decoded, session: session, siteID: siteID, overwrite: true)
    }
  }
}

/// 把已加载的站点图标镜像到 App Group，供通知扩展在站点通知左侧显示；扩展不持有登录凭据，只能读这份副本。
enum NativeNotificationIconMirror {
  /// 后台写入首帧 PNG；缓存命中时只补缺失文件，重新从服务端取到图标时才覆盖旧副本。
  @MainActor
  static func mirrorSiteIcon(
    _ asset: NativeImageAsset, session: NativeSession, siteID: Int, overwrite: Bool
  ) {
    let address = session.instance.address
    Task.detached(priority: .utility) {
      guard let container = NotificationIconStore.sharedContainerURL() else { return }
      let url = NotificationIconStore.siteIconURL(in: container, address: address, siteID: siteID)
      guard overwrite || !FileManager.default.fileExists(atPath: url.path),
        let png = asset.firstFrame.pngData()
      else { return }
      try? NotificationIconStore.write(png, to: url)
    }
  }
}

/// 插件真实图标视图：兼容绝对 URL、同源 `/plugin_icon/<name>` 与官方仓库回退图标；统一裁剪为圆角方形轮廓，深色下自动叠加轻柔压光罩以驯服纯白底图标眩光。
@MainActor
struct NativePluginIconView: View {
  let session: NativeSession
  let iconReference: String?
  var size: CGFloat = 44
  var cornerRadius: CGFloat = 12
  var inactive: Bool = false
  var onAccentResolved: ((PluginCardAccentRGB?) -> Void)? = nil
  @State private var image: NativeImageAsset?

  /// 生成与图标缓存、提色缓存共用的会话隔离键。
  static func cacheKey(session: NativeSession, iconReference: String?) -> String {
    "plugin|\(session.scope.instanceID.uuidString)|\(session.scope.userID)|\(iconReference ?? "")"
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    Group {
      if let resolved = image ?? NativeEntityIconCache.shared.image(for: cacheKey) {
        let ratio = resolved.size.height > 0 ? resolved.size.width / resolved.size.height : 1.0
        if abs(ratio - 1.0) <= 0.22 {
          NativeImageView(asset: resolved)
        } else {
          NativeImageView(asset: resolved, contentMode: .fit)
        }
      } else {
        Image("logo-plugin")
          .resizable()
          .scaledToFill()
      }
    }
    .frame(width: size, height: size)
    .clipShape(shape)
    .saturation(inactive ? 0.35 : 1.0)
    .opacity(inactive ? 0.72 : 1.0)
    .task(id: cacheKey) { await load() }
    .accessibilityHidden(true)
  }

  private var cacheKey: String {
    Self.cacheKey(session: session, iconReference: iconReference)
  }

  /// 按会话加载并缓存原始图片，取消后不再更新复用组件；加载完成后按需异步提取图标品牌主色。
  private func load() async {
    let key = cacheKey
    let scopeDir = NativeMediaArtworkCache.scopeDirectoryName(for: session)
    if let cached = NativeEntityIconCache.shared.image(for: key) {
      image = cached
      await resolveAccentIfNeeded(for: cached, key: key)
      return
    }
    guard let raw = iconReference?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty
    else {
      onAccentResolved?(nil)
      return
    }
    let pixelLimit = Int(size * 3)
    if let disk = await NativeEntityIconCache.shared.diskImage(
      for: key, scopeDir: scopeDir, limit: pixelLimit)
    {
      guard !Task.isCancelled else { return }
      image = disk
      await resolveAccentIfNeeded(for: disk, key: key)
      return
    }
    if raw.hasPrefix("data:") || raw.lowercased().hasPrefix("http://")
      || raw.lowercased().hasPrefix("https://")
    {
      let targetSession = session
      let loaded = await NativeEntityIconCache.shared.coalesce(key: key, scopeDir: scopeDir) {
        await NativeEntityIconLoader.loadImage(
          reference: raw, session: targetSession, maximumPixelSize: pixelLimit)
      }
      if let loaded {
        guard !Task.isCancelled else { return }
        image = loaded
        await resolveAccentIfNeeded(for: loaded, key: key)
      } else {
        guard !Task.isCancelled else { return }
        onAccentResolved?(nil)
      }
      return
    }

    // 相对插件图标：先尝试当前服务实例 `/plugin_icon/<file>`（404 负缓存跳过重复探测），再回退官方插件仓库公开图标。
    let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "./"))
    let fileName =
      cleaned.hasPrefix("plugin_icon/")
      ? String(cleaned.dropFirst("plugin_icon/".count)) : cleaned
    guard !fileName.isEmpty, !fileName.contains("..") else {
      onAccentResolved?(nil)
      return
    }

    let instanceBaseURL = session.instance.address.url
    let loaded = await NativeEntityIconCache.shared.coalesce(key: key, scopeDir: scopeDir) {
      if let instanceURL = URL(
        string: "plugin_icon/\(fileName)", relativeTo: instanceBaseURL)?.absoluteURL,
        !NativeEntityIconCache.shared.isNegativelyCached(url: instanceURL)
      {
        let attempt = await NativeEntityIconLoader.fetchEphemeralImageWithStatus(
          url: instanceURL, maximumPixelSize: pixelLimit)
        if let asset = attempt.asset {
          return asset
        }
        if attempt.statusCode == 404 {
          NativeEntityIconCache.shared.markNotFound(url: instanceURL)
        }
      }

      if let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
        let fallbackURL = URL(
          string: "https://raw.githubusercontent.com/jxxghp/MoviePilot-Plugins/main/icons/\(encoded)"
        ),
        !NativeEntityIconCache.shared.isNegativelyCached(url: fallbackURL)
      {
        let attempt = await NativeEntityIconLoader.fetchEphemeralImageWithStatus(
          url: fallbackURL, maximumPixelSize: pixelLimit)
        if let asset = attempt.asset {
          return asset
        }
        if attempt.statusCode == 404 {
          NativeEntityIconCache.shared.markNotFound(url: fallbackURL)
        }
      }
      return nil
    }
    if let loaded {
      guard !Task.isCancelled else { return }
      image = loaded
      await resolveAccentIfNeeded(for: loaded, key: key)
      return
    }

    guard !Task.isCancelled else { return }
    onAccentResolved?(nil)
  }

  /// 命中提色缓存时直接回调，否则在后台线程将首帧降采样至 32×32 提取归一化品牌色。
  private func resolveAccentIfNeeded(for asset: NativeImageAsset, key: String) async {
    guard let onAccentResolved else { return }
    if let cached = NativeEntityIconCache.shared.cachedAccentLookup(for: key) {
      onAccentResolved(cached)
      return
    }
    guard let cgImage = asset.firstFrame.cgImage else {
      NativeEntityIconCache.shared.storeAccent(nil, for: key)
      onAccentResolved(nil)
      return
    }
    let extracted = await Task.detached(priority: .utility) {
      NativePluginIconAccentExtractor.extractAccent(from: cgImage)
    }.value
    guard !Task.isCancelled else { return }
    NativeEntityIconCache.shared.storeAccent(extracted, for: key)
    onAccentResolved(extracted)
  }
}

/// 插件卡片顶部染色背景层：深色采用透光染色玻璃（轻量对角主色 + 图标局部径向光晕 + 细微顶部玻璃高光），
/// 浅色保持纯净卡面，叠加极轻品牌过渡与右侧图标径向氛围光晕。
@MainActor
struct NativePluginBannerBackground: View {
  let accent: Color
  let isInactive: Bool
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    if colorScheme == .dark {
      ZStack {
        // 轻度深色玻璃吸收层（对标 Web rgba(23,24,28) 压暗衬底），防止背景高光透出导致发灰发白
        LinearGradient(
          colors: [
            Color(red: 14.0 / 255.0, green: 15.0 / 255.0, blue: 20.0 / 255.0).opacity(0.28),
            Color(red: 14.0 / 255.0, green: 15.0 / 255.0, blue: 20.0 / 255.0).opacity(0.52),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
        // 轻量 135° 主色透光渐染，保持色相通透饱满且层次细腻
        LinearGradient(
          stops: [
            .init(color: accent.opacity(isInactive ? 0.11 : 0.28), location: 0.0),
            .init(color: accent.opacity(isInactive ? 0.05 : 0.12), location: 0.52),
            .init(color: accent.opacity(isInactive ? 0.01 : 0.03), location: 1.0),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        // 右侧图标锚定柔光光晕，营造呼吸感与光学景深
        RadialGradient(
          stops: [
            .init(color: accent.opacity(isInactive ? 0.12 : 0.30), location: 0.0),
            .init(color: accent.opacity(isInactive ? 0.04 : 0.10), location: 0.50),
            .init(color: .clear, location: 1.0),
          ],
          center: UnitPoint(x: 0.86, y: 0.50),
          startRadius: 2,
          endRadius: 140
        )
        // 顶部极轻镜面折光，勾勒玻璃通透感而不形成厚重白带
        LinearGradient(
          stops: [
            .init(color: Color.white.opacity(isInactive ? 0.02 : 0.055), location: 0.0),
            .init(color: Color.white.opacity(isInactive ? 0.004 : 0.012), location: 0.26),
            .init(color: .clear, location: 0.52),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
        // 顶边 0.5pt 内高光细线，呼应 Web glass banner ::before inset highlight
        VStack(spacing: 0) {
          LinearGradient(
            colors: [
              Color.white.opacity(isInactive ? 0.06 : 0.14),
              accent.opacity(isInactive ? 0.05 : 0.16),
              Color.white.opacity(isInactive ? 0.02 : 0.05),
            ],
            startPoint: .leading,
            endPoint: .trailing
          )
          .frame(height: 0.5)
          Spacer(minLength: 0)
        }
      }
    } else {
      ZStack {
        // 浅色下保持纯净卡面，仅铺极轻对角品牌过渡与右侧图标局部径向光晕
        LinearGradient(
          stops: [
            .init(color: accent.opacity(isInactive ? 0.03 : 0.075), location: 0.0),
            .init(color: accent.opacity(isInactive ? 0.008 : 0.018), location: 0.70),
            .init(color: .clear, location: 1.0),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        RadialGradient(
          stops: [
            .init(color: accent.opacity(isInactive ? 0.07 : 0.18), location: 0.0),
            .init(color: accent.opacity(isInactive ? 0.02 : 0.055), location: 0.56),
            .init(color: .clear, location: 1.0),
          ],
          center: UnitPoint(x: 0.86, y: 0.52),
          startRadius: 4,
          endRadius: 136
        )
        VStack(spacing: 0) {
          Color.white.opacity(isInactive ? 0.35 : 0.58)
            .frame(height: 0.5)
          Spacer(minLength: 0)
        }
      }
    }
  }
}

/// 从图标 `CGImage` 在标准 sRGB 空间降采样为 32×32 非预乘 RGBA 像素并调用 `PluginCardAccentColor` 提取归一化主色。
enum NativePluginIconAccentExtractor {
  private static let sampleDimension = 32

  nonisolated static func extractAccent(from cgImage: CGImage) -> PluginCardAccentRGB? {
    let width = sampleDimension
    let height = sampleDimension
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

    let bitmapInfo =
      CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    let drawn: Bool = pixels.withUnsafeMutableBytes { rawBuffer in
      guard let baseAddress = rawBuffer.baseAddress,
        let context = CGContext(
          data: baseAddress,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: bytesPerRow,
          space: colorSpace,
          bitmapInfo: bitmapInfo
        )
      else { return false }
      context.interpolationQuality = .medium
      context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }

    // 还原预乘 Alpha，避免半透明边缘色偏暗
    for offset in stride(from: 0, to: pixels.count, by: 4) {
      let a = Int(pixels[offset + 3])
      if a > 0 && a < 255 {
        pixels[offset] = UInt8(min(255, (Int(pixels[offset]) * 255) / a))
        pixels[offset + 1] = UInt8(min(255, (Int(pixels[offset + 1]) * 255) / a))
        pixels[offset + 2] = UInt8(min(255, (Int(pixels[offset + 2]) * 255) / a))
      }
    }

    return PluginCardAccentColor.extractDominantAccent(
      rgbaPixels: pixels,
      width: width,
      height: height,
      bytesPerRow: bytesPerRow
    )
  }
}

/// 插件作者圆形头像：按前端 `resolvePluginAuthorAvatar` 规则解析 GitHub 头像，缺失时显示柔和人物徽标。
@MainActor
struct NativePluginAuthorAvatarView: View {
  let authorURL: String?
  let authorName: String?
  var size: CGFloat = 20
  @State private var image: NativeImageAsset?

  var body: some View {
    Group {
      if let image {
        NativeImageView(asset: image)
          .clipShape(Circle())
      } else {
        Image(systemName: "person.crop.circle.fill")
          .resizable()
          .scaledToFit()
          .foregroundStyle(.secondary.opacity(0.72))
      }
    }
    .frame(width: size, height: size)
    .task(id: resolvedAvatarURL?.absoluteString ?? "") { await load() }
    .accessibilityHidden(true)
  }

  private var resolvedAvatarURL: URL? {
    Self.resolveGitHubAvatarURL(authorURL: authorURL, authorName: authorName)
  }

  /// 按会话加载并缓存作者头像，并发请求同一作者 URL 自动合并去重，取消后不再更新复用组件。
  private func load() async {
    image = nil
    guard let url = resolvedAvatarURL else { return }
    let key = "author|\(url.absoluteString)"
    if let cached = NativeEntityIconCache.shared.image(for: key) {
      image = cached
      return
    }
    let pixelLimit = Int(size * 3)
    let loaded = await NativeEntityIconCache.shared.coalesce(key: key, scopeDir: nil) {
      await NativeEntityIconLoader.fetchEphemeralImage(url: url, maximumPixelSize: pixelLimit)
    }
    if let loaded {
      guard !Task.isCancelled else { return }
      image = loaded
    }
  }

  /// 解析 GitHub 用户名并返回 `https://github.com/<owner>.png?size=64`。
  private static func resolveGitHubAvatarURL(authorURL: String?, authorName: String?) -> URL? {
    let pattern = #"^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}$"#
    if let raw = authorURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      let firstSegment = raw.split(separator: ",", maxSplits: 1).first.map(String.init) ?? raw
      if let parsed = URL(string: firstSegment.trimmingCharacters(in: .whitespacesAndNewlines)),
        let host = parsed.host?.lowercased(), host == "github.com"
      {
        let owner = parsed.pathComponents
          .filter { $0 != "/" && !$0.isEmpty }
          .first?
          .replacingOccurrences(of: ".png", with: "")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if let owner, owner.range(of: pattern, options: .regularExpression) != nil {
          return URL(string: "https://github.com/\(owner).png?size=64")
        }
      }
    }
    if let name = authorName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
      let candidate =
        name
        .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "/" || $0 == " " })
        .first
        .map(String.init)?
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if let candidate, candidate.range(of: pattern, options: .regularExpression) != nil {
        return URL(string: "https://github.com/\(candidate).png?size=64")
      }
    }
    return nil
  }
}

/// 用户真实头像组件：支持后端 `data:image/...;base64,...`、远程图片 URL 与同源相对路径，缺失时显示默认头像或首字徽标。
@MainActor
struct NativeUserAvatarView: View {
  let session: NativeSession
  let avatar: String?
  let name: String
  var isSuperuser: Bool = false
  var size: CGFloat = 40
  @State private var image: NativeImageAsset?

  var body: some View {
    ZStack {
      Circle()
        .fill(
          isSuperuser
            ? Color(red: 0.54, green: 0.38, blue: 0.80).opacity(0.65)
            : .white.opacity(0.14))
      if let resolved = image ?? NativeEntityIconCache.shared.image(for: cacheKey) {
        NativeImageView(asset: resolved)
          .frame(width: size, height: size)
          .clipShape(Circle())
      } else {
        Image("logo-avatar-default")
          .resizable()
          .scaledToFill()
          .frame(width: size, height: size)
          .clipShape(Circle())
      }
    }
    .frame(width: size, height: size)
    .overlay {
      Circle()
        .strokeBorder(
          isSuperuser
            ? Color(red: 0.84, green: 0.72, blue: 1.0).opacity(0.45)
            : .white.opacity(0.22),
          lineWidth: 1)
    }
    .task(id: cacheKey) { await load() }
    .accessibilityHidden(true)
  }

  private var cacheKey: String {
    "user|\(session.scope.instanceID.uuidString)|\(session.scope.userID)|\(avatar ?? "")"
  }

  /// 按会话加载并缓存原始图片，取消后不再更新复用组件。
  private func load() async {
    let key = cacheKey
    let scopeDir = NativeMediaArtworkCache.scopeDirectoryName(for: session)
    if let cached = NativeEntityIconCache.shared.image(for: key) {
      image = cached
      return
    }
    guard let raw = avatar?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty
    else { return }
    if let disk = await NativeEntityIconCache.shared.diskImage(
      for: key, scopeDir: scopeDir, limit: Int(size * 3))
    {
      guard !Task.isCancelled else { return }
      image = disk
      return
    }
    if let loaded = await NativeEntityIconLoader.loadImage(
      reference: raw, session: session, maximumPixelSize: Int(size * 3))
    {
      guard !Task.isCancelled else { return }
      NativeEntityIconCache.shared.store(loaded, for: key, scopeDir: scopeDir)
      image = loaded
    }
  }
}

/// 底部导航栏「我的」圆形用户头像渲染器：未选中态轻度降饱和并配细白环以融入单色底栏，选中态恢复全彩高亮与主题外环。
enum NativeUserAvatarRenderer {
  /// 取选中态的静态导航快照；系统标签图标不参与内容动画。
  @MainActor
  static func loadTabAvatar(
    session: NativeSession,
    avatar: String?,
    pointSize: CGFloat = 25
  ) async -> UIImage? {
    await loadTabAvatarPair(session: session, avatar: avatar, pointSize: pointSize)?.active
  }

  /// 使用内容首帧生成系统标签的选中与未选中快照。
  @MainActor
  static func loadTabAvatarPair(
    session: NativeSession,
    avatar: String?,
    pointSize: CGFloat = 25
  ) async -> (inactive: UIImage, active: UIImage)? {
    guard let raw = avatar?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty
    else { return nil }
    let activeKey =
      "tab-avatar-active|\(session.scope.instanceID.uuidString)|\(session.scope.generation.uuidString)|\(raw)"
    let inactiveKey =
      "tab-avatar-inactive|\(session.scope.instanceID.uuidString)|\(session.scope.generation.uuidString)|\(raw)"
    if let cachedActive = NativeEntityIconCache.shared.image(for: activeKey),
      let cachedInactive = NativeEntityIconCache.shared.image(for: inactiveKey)
    {
      return (inactive: cachedInactive.firstFrame, active: cachedActive.firstFrame)
    }
    guard
      let source = await NativeEntityIconLoader.loadImage(
        reference: raw, session: session, maximumPixelSize: Int(pointSize * 3))
    else { return nil }
    let active = renderCircularTabIcon(source.firstFrame, pointSize: pointSize, isSelected: true)
    let mutedSource = desaturatedImage(source.firstFrame, saturation: 0.62) ?? source.firstFrame
    let inactive = renderCircularTabIcon(mutedSource, pointSize: pointSize, isSelected: false)
    NativeEntityIconCache.shared.store(NativeImageAsset(image: active), for: activeKey)
    NativeEntityIconCache.shared.store(NativeImageAsset(image: inactive), for: inactiveKey)
    return (inactive: inactive, active: active)
  }

  /// 降低未选中态头像饱和度。
  private static func desaturatedImage(_ source: UIImage, saturation: CGFloat) -> UIImage? {
    guard let ciInput = CIImage(image: source),
      let filter = CIFilter(name: "CIColorControls")
    else { return nil }
    filter.setValue(ciInput, forKey: kCIInputImageKey)
    filter.setValue(saturation, forKey: kCIInputSaturationKey)
    filter.setValue(0.0, forKey: kCIInputBrightnessKey)
    guard let output = filter.outputImage else { return nil }
    let context = CIContext(options: [.useSoftwareRenderer: false])
    guard let cgImage = context.createCGImage(output, from: ciInput.extent) else { return nil }
    return UIImage(cgImage: cgImage, scale: source.scale, orientation: source.imageOrientation)
  }

  /// 按导航栏点尺寸裁剪首帧，保留现有头像外环。
  @MainActor
  private static func renderCircularTabIcon(
    _ source: UIImage, pointSize: CGFloat, isSelected: Bool
  ) -> UIImage {
    let targetSize = CGSize(width: pointSize, height: pointSize)
    let format = UIGraphicsImageRendererFormat()
    format.opaque = false
    format.scale = UIScreen.main.scale
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    let circular = renderer.image { context in
      let inset: CGFloat = isSelected ? 0.9 : 0.6
      let rect = CGRect(origin: .zero, size: targetSize)
      let path = UIBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset))
      context.cgContext.saveGState()
      path.addClip()

      let imageSize = source.size
      let scale = max(rect.width / max(imageSize.width, 1), rect.height / max(imageSize.height, 1))
      let drawWidth = imageSize.width * scale
      let drawHeight = imageSize.height * scale
      let drawRect = CGRect(
        x: (rect.width - drawWidth) / 2,
        y: (rect.height - drawHeight) / 2,
        width: drawWidth,
        height: drawHeight)
      source.draw(in: drawRect, blendMode: .normal, alpha: isSelected ? 1.0 : 0.86)
      context.cgContext.restoreGState()

      let ringColor =
        isSelected
        ? UIColor.white.withAlphaComponent(0.72)
        : UIColor.white.withAlphaComponent(0.28)
      ringColor.setStroke()
      path.lineWidth = isSelected ? 1.25 : 0.75
      path.stroke()
    }
    return circular.withRenderingMode(.alwaysOriginal)
  }
}

/// 站点图标响应载体。
private struct NativeSiteIconPayload: Decodable, Sendable {
  let icon: String?
}

/// 统一实体图标加载工具：支持 data URI Base64 解码、后端同源图片代理与无凭据公开图标源回退。
enum NativeEntityIconLoader {
  /// 按引用格式加载真实图标位图（`data:image/...`、HTTP(S) 代理/公开图源或同源相对路径）。
  @MainActor
  static func loadImage(
    reference: String,
    session: NativeSession,
    maximumPixelSize: Int
  ) async -> NativeImageAsset? {
    let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    if trimmed.lowercased().hasPrefix("data:image/") {
      return decodeDataURI(trimmed, maximumPixelSize: maximumPixelSize)
    }

    if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", url.host?.isEmpty == false
    {
      _ = await NativeGlobalImageSettingsStore.shared.ensureLoaded(using: session)
      if let response = try? await session.requestDisplayImage(
        url, maximumWidth: maximumPixelSize),
        let decoded = decodeThumbnail(response.data, maximumPixelSize: maximumPixelSize)
      {
        return decoded
      }
      if let host = url.host?.lowercased(),
        host == session.instance.address.url.host?.lowercased()
      {
        return await fetchEphemeralImage(url: url, maximumPixelSize: maximumPixelSize)
      }
      return nil
    }

    // 相对路径（如 `/assets/...` 或 `avatars/...`）尝试相对实例地址读取。
    let normalized = trimmed.hasPrefix("./") ? String(trimmed.dropFirst(2)) : trimmed
    if !normalized.contains(".."),
      let resolved = URL(string: normalized, relativeTo: session.instance.address.url)?.absoluteURL
    {
      return await fetchEphemeralImage(url: resolved, maximumPixelSize: maximumPixelSize)
    }
    return nil
  }

  /// 共享无 Cookie、无凭据隔离会话：复用连接池与 TLS 会话，避免插件市场图标批量加载触发数十次重复握手。
  private static let sharedEphemeralSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.httpMaximumConnectionsPerHost = 12
    config.timeoutIntervalForRequest = 6
    config.timeoutIntervalForResource = 12
    config.waitsForConnectivity = false
    return URLSession(configuration: config)
  }()

  /// 使用共享无 Cookie、无凭据隔离会话拉取静态图标资源。
  static func fetchEphemeralImage(url: URL, maximumPixelSize: Int) async -> NativeImageAsset? {
    await fetchEphemeralImageWithStatus(url: url, maximumPixelSize: maximumPixelSize).asset
  }

  /// 拉取静态图标资源并附带 HTTP 状态码，供上层对 404 插件图标做短时负缓存。
  static func fetchEphemeralImageWithStatus(
    url: URL, maximumPixelSize: Int
  ) async -> (asset: NativeImageAsset?, statusCode: Int?) {
    var request = URLRequest(url: url)
    request.setValue("image/*", forHTTPHeaderField: "Accept")
    guard let (data, response) = try? await sharedEphemeralSession.data(for: request),
      let http = response as? HTTPURLResponse
    else { return (nil, nil) }
    guard (200..<300).contains(http.statusCode),
      data.count > 16,
      data.count <= 2 * 1024 * 1024
    else { return (nil, http.statusCode) }
    let decoded = await Task.detached(priority: .userInitiated) {
      decodeThumbnail(data, maximumPixelSize: maximumPixelSize)
    }.value
    return (decoded, http.statusCode)
  }

  /// 解码 `data:image/...;base64,...` 图标字符串。
  private static func decodeDataURI(_ raw: String, maximumPixelSize: Int) -> NativeImageAsset? {
    guard let commaIndex = raw.firstIndex(of: ",") else { return nil }
    let header = raw[..<commaIndex].lowercased()
    guard header.contains("base64") else { return nil }
    let payload = String(raw[raw.index(after: commaIndex)...])
    guard let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
      data.count > 16,
      data.count <= 2 * 1024 * 1024
    else { return nil }
    return decodeThumbnail(data, maximumPixelSize: maximumPixelSize)
  }

  /// 使用 ImageIO 安全缩放到图标显示像素上限。
  private static func decodeThumbnail(_ data: Data, maximumPixelSize: Int) -> NativeImageAsset? {
    NativeImageAsset(data: data, limit: max(maximumPixelSize, 48))
  }
}

/// 二级实体图标缓存（L1 内存 + L2 本地磁盘），按实例与用户隔离，退出登录时同步清理。
@MainActor
final class NativeEntityIconCache {
  static let shared = NativeEntityIconCache()
  private let storage = NSCache<NSString, NativeImageAsset>()
  private var inFlight: [String: Task<NativeImageAsset?, Never>] = [:]
  private var notFoundUntil: [String: Date] = [:]
  private var accentStorage: [String: PluginCardAccentRGB?] = [:]
  private var accentOrder: [String] = []
  private let accentLimit = 256
  private static let negativeCacheTTL: TimeInterval = 120

  /// 限制实体图标首帧与原始字节的总内存成本。
  private init() {
    storage.totalCostLimit = 24 * 1024 * 1024
  }

  /// 检查指定图标 URL 是否仍在 404 短时负缓存窗口内，避免未安装插件反复请求 404。
  func isNegativelyCached(url: URL) -> Bool {
    let key = url.absoluteString
    guard let until = notFoundUntil[key] else { return false }
    if until > Date() {
      return true
    }
    notFoundUntil.removeValue(forKey: key)
    return false
  }

  /// 将返回 404 的图标 URL 记入短时负缓存（120 秒），上限 512 条以防无限增长。
  func markNotFound(url: URL) {
    if notFoundUntil.count >= 512 {
      let now = Date()
      notFoundUntil = notFoundUntil.filter { $0.value > now }
      if notFoundUntil.count >= 512 {
        notFoundUntil.removeAll(keepingCapacity: true)
      }
    }
    notFoundUntil[url.absoluteString] = Date().addingTimeInterval(Self.negativeCacheTTL)
  }

  /// 合并同一缓存键的并发图标加载请求，首个结果落地后同时回填内存与可选磁盘缓存。
  func coalesce(
    key: String,
    scopeDir: String?,
    loader: @escaping @MainActor () async -> NativeImageAsset?
  ) async -> NativeImageAsset? {
    if let cached = image(for: key) {
      return cached
    }
    if let existing = inFlight[key] {
      return await existing.value
    }
    let task = Task<NativeImageAsset?, Never> { @MainActor in
      defer { self.inFlight.removeValue(forKey: key) }
      guard let loaded = await loader() else { return nil }
      self.store(loaded, for: key, scopeDir: scopeDir)
      return loaded
    }
    inFlight[key] = task
    return await task.value
  }

  /// 同步查询图标提色缓存；外层 `nil` 表示尚未提取，内层 `nil` 表示已提取但无有效品牌色。
  func cachedAccentLookup(for key: String) -> PluginCardAccentRGB?? {
    guard let entry = accentStorage[key] else { return nil }
    return entry
  }

  /// 同步读取已缓存的非空插件图标品牌色。
  func cachedAccent(for key: String) -> PluginCardAccentRGB? {
    accentStorage[key] ?? nil
  }

  /// 写入有界 FIFO 图标提色缓存，避免滚动复用重复采样。
  func storeAccent(_ accent: PluginCardAccentRGB?, for key: String) {
    if accentStorage[key] == nil {
      if accentOrder.count >= accentLimit, let oldest = accentOrder.first {
        accentOrder.removeFirst()
        accentStorage.removeValue(forKey: oldest)
      }
      accentOrder.append(key)
    }
    accentStorage[key] = accent
  }

  /// 同步读取缓存的首帧与动画资源。
  func image(for key: String) -> NativeImageAsset? {
    storage.object(forKey: key as NSString)
  }

  /// 后台读取原始缓存字节，再按目标尺寸解码首帧。
  func diskImage(for key: String, scopeDir: String, limit: Int) async -> NativeImageAsset? {
    let decoded: NativeImageAsset? = await Task.detached(priority: .userInitiated) {
      guard let url = Self.diskFileURL(for: key, scopeDir: scopeDir),
        let data = try? Data(contentsOf: url), !data.isEmpty
      else { return nil }
      return NativeMediaArtworkCache.decodeThumbnail(data, limit: limit)
    }.value
    if let decoded {
      store(decoded, for: key, scopeDir: nil)
    }
    return decoded
  }

  /// 动画保存原始字节，系统生成的静态快照才编码为 PNG。
  func store(_ image: NativeImageAsset, for key: String, scopeDir: String? = nil) {
    let cost = image.cost
    storage.setObject(image, forKey: key as NSString, cost: max(cost, 1024))
    if let scopeDir, let bytes = image.frames?.data ?? image.firstFrame.pngData() {
      Task.detached(priority: .utility) {
        if let url = Self.diskFileURL(for: key, scopeDir: scopeDir) {
          let dir = url.deletingLastPathComponent()
          try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
          try? bytes.write(to: url, options: .atomic)
        }
      }
    }
  }

  /// 清除当前用户的磁盘缓存、在途去重任务、404 负缓存与共享内存引用。
  func clearSession(_ session: NativeSession) {
    storage.removeAllObjects()
    for task in inFlight.values { task.cancel() }
    inFlight.removeAll()
    notFoundUntil.removeAll()
    accentStorage.removeAll()
    accentOrder.removeAll()
    let scopeDir = NativeMediaArtworkCache.scopeDirectoryName(for: session)
    Task.detached(priority: .utility) {
      if let dir = Self.cacheDirectory(scopeDir: scopeDir) {
        try? FileManager.default.removeItem(at: dir)
      }
    }
  }

  /// 按实例和用户选择图标缓存目录。
  nonisolated private static func cacheDirectory(scopeDir: String) -> URL? {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent("MoviePilotIconCache", isDirectory: true)
      .appendingPathComponent(scopeDir, isDirectory: true)
  }

  /// 对缓存键散列，避免把 URL 或用户数据写入文件名。
  nonisolated private static func diskFileURL(for key: String, scopeDir: String) -> URL? {
    guard let dir = cacheDirectory(scopeDir: scopeDir) else { return nil }
    let digest = SHA256.hash(data: Data(key.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return dir.appendingPathComponent("\(hex).png")
  }
}
