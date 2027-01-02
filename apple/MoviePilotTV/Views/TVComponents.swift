import SwiftUI

/// MoviePilot 官方真实品牌标志（复用 `shared/assets/brand/BrandMark.png` 同源图标资产）。
struct TVBrandLogoMark: View {
  var size: CGFloat = 38

  var body: some View {
    Image("BrandMark")
      .resizable()
      .scaledToFill()
      .frame(width: size, height: size)
      .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
          .strokeBorder(
            LinearGradient(
              colors: [Color.white.opacity(0.28), Color.white.opacity(0.04)],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            ),
            lineWidth: 0.75
          )
      }
      .shadow(color: Color.black.opacity(0.42), radius: 10, y: 4)
  }
}

/// 遥控器长按卡片弹出的快捷操作项（收藏 / 标记已看 / 直接播放 / 打开详情）。
struct TVCardContextAction: Identifiable {
  let id: String
  let title: String
  let systemImage: String
  var role: ButtonRole? = nil
  let action: () -> Void
}

/// 影院级 2:3 无边框竖版海报卡片：
/// - 画面干净纯粹，绝不把大块标题压在海报画幅上；
/// - 标题与精简副标排在海报正下方，聚焦时海报按固定像素悬浮抬起并同步点亮下方文字；
/// - 仅保留克制的右上角毛玻璃评分角标与极细底边进度条，支持长按确认键呼出快捷上下文菜单。
struct TVPosterCardView: View {
  let card: TVMediaCard
  var width: CGFloat = 248
  var showSubtitle: Bool = true
  var badgeOverride: (text: String, tone: TVBadgeTone)? = nil
  var contextActions: [TVCardContextAction] = []
  var onFocusChanged: ((Bool) -> Void)? = nil
  let action: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @FocusState private var isFocused: Bool

  private var posterMetaText: String {
    var parts: [String] = []
    if let y = card.year?.trimmingCharacters(in: .whitespacesAndNewlines), !y.isEmpty {
      parts.append(y)
    }
    if let s = card.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty,
      !parts.contains(s)
    {
      parts.append(s)
    }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Button(action: action) {
        ZStack(alignment: .bottom) {
          TVRemoteImage(
            url: TVMediaAPI.imageURL(raw: card.posterURL, maxWidth: 500),
            authToken: session.activeToken,
            instanceOrigin: session.activeOrigin,
            fallbackIcon: card.isMusic ? "music.note" : "film"
          )
          .frame(width: width, height: width * 1.5)

          // 顶部角标：极克制，仅在有必要信息时呈现
          VStack {
            HStack(spacing: 6) {
              if let badgeOverride {
                Text(badgeOverride.text)
                  .font(.system(size: 16, weight: .semibold))
                  .foregroundStyle(badgeOverride.tone.foreground)
                  .lineLimit(1)
                  .fixedSize(horizontal: true, vertical: false)
                  .padding(.horizontal, 12)
                  .padding(.vertical, 5)
                  .background {
                    Capsule()
                      .fill(Color.black.opacity(0.62))
                      .background(.ultraThinMaterial, in: Capsule())
                  }
              } else if card.isPlayed || card.isFavorite {
                Image(systemName: card.isFavorite ? "heart.fill" : "checkmark")
                  .font(.system(size: 16, weight: .bold))
                  .foregroundStyle(card.isFavorite ? Color(hex: 0xF58FBD) : Color(hex: 0x8CF0B4))
                  .frame(width: 32, height: 32)
                  .background(Circle().fill(Color.black.opacity(0.60)))
              }
              Spacer(minLength: 4)
              if let score = TVFormatters.rating(card.rating) {
                HStack(spacing: 4) {
                  Image(systemName: "star.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(hex: 0xFFD98A))
                  Text(score)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.black.opacity(0.62)))
              }
            }
            .padding(11)
            Spacer()
          }

          // 若存在观看/订阅进度，只在海报最底缘显示 4pt 极细进度条
          if let pct = card.progressPercent, pct > 0 {
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Rectangle().fill(Color.black.opacity(0.45))
                Rectangle().fill(prefs.accentColor)
                  .frame(width: geo.size.width * min(1, max(0.03, pct / 100.0)))
              }
            }
            .frame(height: 4)
          }
        }
        .frame(width: width, height: width * 1.5)
      }
      .buttonStyle(
        TVArtworkFocusStyle(
          cornerRadius: 16,
          cardSize: CGSize(width: width, height: width * 1.5),
          expandPoints: 14
        )
      )
      .focused($isFocused)
      .onChange(of: isFocused) { _, focused in
        onFocusChanged?(focused)
      }
      .contextMenu {
        if !contextActions.isEmpty {
          ForEach(contextActions) { item in
            Button(role: item.role, action: item.action) {
              Label(item.title, systemImage: item.systemImage)
            }
          }
        }
      }

      // 海报正下方干净排版：使用平滑无回弹缓动下移避让放大海报并点亮文字
      VStack(alignment: .leading, spacing: 5) {
        Text(card.title)
          .font(.system(size: 20, weight: isFocused ? .bold : .semibold))
          .foregroundStyle(isFocused ? .white : Color.white.opacity(0.88))
          .lineLimit(1)
        if showSubtitle && !posterMetaText.isEmpty {
          Text(posterMetaText)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isFocused ? Color.white.opacity(0.86) : Color.white.opacity(0.68))
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 4)
      .offset(y: (isFocused && !reduceMotion) ? 10 : 0)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: isFocused)
    }
    .frame(width: width, alignment: .leading)
  }
}

/// 影院级 16:9 宽幅卡片（继续观看 / 单集剧照 / 系列合集）：
/// 艺术剧照无边框铺满，标题与副标排在剧照下方（不遮挡人物面部），底部极细进度条。
struct TVWideCardView: View {
  let title: String
  let subtitle: String?
  let imageURL: String?
  var badgeText: String?
  var progressPercent: Double?
  var width: CGFloat = 410
  var fallbackIcon: String = "play.tv"
  var contextActions: [TVCardContextAction] = []
  var onFocusChanged: ((Bool) -> Void)? = nil
  let action: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      Button(action: action) {
        ZStack(alignment: .bottom) {
          TVRemoteImage(
            url: TVMediaAPI.imageURL(raw: imageURL, maxWidth: 960),
            authToken: session.activeToken,
            instanceOrigin: session.activeOrigin,
            fallbackIcon: fallbackIcon
          )
          .frame(width: width, height: width * 9.0 / 16.0)

          if let badgeText, !badgeText.isEmpty {
            VStack {
              HStack {
                Spacer()
                Text(badgeText)
                  .font(.system(size: 16, weight: .semibold))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 12)
                  .padding(.vertical, 5)
                  .background {
                    Capsule()
                      .fill(Color.black.opacity(0.62))
                      .background(.ultraThinMaterial, in: Capsule())
                  }
              }
              .padding(13)
              Spacer()
            }
          }

          if let pct = progressPercent, pct > 0 {
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Rectangle().fill(Color.black.opacity(0.45))
                Rectangle().fill(Color.white.opacity(0.92))
                  .frame(width: geo.size.width * min(1, max(0.03, pct / 100.0)))
              }
            }
            .frame(height: 4)
          }
        }
        .frame(width: width, height: width * 9.0 / 16.0)
      }
      .buttonStyle(
        TVArtworkFocusStyle(
          cornerRadius: 16,
          cardSize: CGSize(width: width, height: width * 9.0 / 16.0),
          expandPoints: 14
        )
      )
      .focused($isFocused)
      .onChange(of: isFocused) { _, focused in
        onFocusChanged?(focused)
      }
      .contextMenu {
        if !contextActions.isEmpty {
          ForEach(contextActions) { item in
            Button(role: item.role, action: item.action) {
              Label(item.title, systemImage: item.systemImage)
            }
          }
        }
      }

      VStack(alignment: .leading, spacing: 5) {
        Text(title)
          .font(.system(size: 20, weight: isFocused ? .bold : .semibold))
          .foregroundStyle(isFocused ? .white : Color.white.opacity(0.88))
          .lineLimit(1)
        if let subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isFocused ? Color.white.opacity(0.86) : Color.white.opacity(0.68))
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 4)
      .offset(y: (isFocused && !reduceMotion) ? 9 : 0)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: isFocused)
    }
    .frame(width: width, alignment: .leading)
  }
}

/// 无边框 1:1 方形音乐/专辑卡片（供发现页热门音乐、片库最新音乐与音乐分库共用）。
struct TVSquareCardView: View {
  let title: String
  let subtitle: String?
  let imageURL: String?
  var size: CGFloat = 248
  var onFocusChanged: ((Bool) -> Void)? = nil
  let action: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var session: TVSessionManager
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Button(action: action) {
        TVRemoteImage(
          url: TVMediaAPI.imageURL(raw: imageURL, maxWidth: 540),
          authToken: session.activeToken,
          instanceOrigin: session.activeOrigin,
          fallbackIcon: "music.note"
        )
        .frame(width: size, height: size)
      }
      .buttonStyle(
        TVArtworkFocusStyle(
          cornerRadius: 18,
          cardSize: CGSize(width: size, height: size),
          expandPoints: 14
        )
      )
      .focused($isFocused)
      .onChange(of: isFocused) { _, focused in
        onFocusChanged?(focused)
      }

      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.system(size: 20, weight: isFocused ? .bold : .semibold))
          .foregroundStyle(isFocused ? .white : Color.white.opacity(0.88))
          .lineLimit(1)
        if let subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isFocused ? Color.white.opacity(0.84) : Color.white.opacity(0.62))
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 4)
      .offset(y: (isFocused && !reduceMotion) ? 10 : 0)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: isFocused)
    }
    .frame(width: size, alignment: .leading)
  }
}

/// 媒体库分类大图标映射（与手机端保持一致：音乐 / 电影 / 剧集 / 相册 / 图书 / 媒体库）。
enum TVLibraryVisuals {
  static func fallbackSymbol(for library: TVMediaLibrary) -> String {
    let type = (library.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let name = library.displayName.lowercased()
    if type.contains("music") || type.contains("audio") || name.contains("音乐")
      || name.contains("music") || name.contains("歌曲")
    {
      return "music.note"
    }
    if type.contains("movie") || name.contains("电影") || name.contains("movie")
      || name.contains("影片")
    {
      return "film"
    }
    if type.contains("tv") || type.contains("series") || type.contains("show")
      || name.contains("剧") || name.contains("番") || name.contains("动漫")
      || name.contains("综艺") || name.contains("纪录")
    {
      return "tv"
    }
    if type.contains("photo") || name.contains("相册") || name.contains("照片") || name.contains("图片") {
      return "photo.on.rectangle.angled"
    }
    if type.contains("book") || name.contains("书") || name.contains("漫画") || name.contains("有声") {
      return "book.closed"
    }
    if type.contains("boxset") || name.contains("合集") {
      return "square.stack.3d.up"
    }
    return "play.rectangle.on.rectangle"
  }

  static func isMusicLibrary(_ library: TVMediaLibrary) -> Bool {
    let type = (library.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let name = library.displayName.lowercased()
    return type.contains("music") || type.contains("audio") || name.contains("音乐")
      || name.contains("music")
  }
}

/// 16:9 客厅大屏媒体库封面卡片：
/// - 有分库封面图时完整呈现并叠底缘柔暗渐变；
/// - 无封面图时使用暗夜质感渐变底 + 大号柔和单色分库类型图标，清晰表达电影/剧集/音乐等类型。
struct TVLibraryTileCard: View {
  let library: TVMediaLibrary
  var width: CGFloat = 348
  var onFocusChanged: ((Bool) -> Void)? = nil
  let action: () -> Void

  @EnvironmentObject private var session: TVSessionManager
  @FocusState private var isFocused: Bool

  private var cardHeight: CGFloat { width * 9.0 / 16.0 }
  private var symbolName: String { TVLibraryVisuals.fallbackSymbol(for: library) }

  var body: some View {
    Button(action: action) {
      ZStack(alignment: .bottomLeading) {
        if let url = TVMediaAPI.imageURL(raw: library.image, maxWidth: 960) {
          TVRemoteImage(
            url: url,
            authToken: session.activeToken,
            instanceOrigin: session.activeOrigin,
            fallbackIcon: symbolName
          )
          .frame(width: width, height: cardHeight)
        } else {
          ZStack {
            LinearGradient(
              colors: [Color(hex: 0x1A2234), Color(hex: 0x0E121D)],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
            Image(systemName: symbolName)
              .font(.system(size: 56, weight: .regular))
              .foregroundStyle(Color.white.opacity(isFocused ? 0.42 : 0.26))
              .offset(y: -8)
          }
          .frame(width: width, height: cardHeight)
        }

        LinearGradient(
          colors: [.clear, Color.black.opacity(0.32), Color.black.opacity(0.78)],
          startPoint: .top,
          endPoint: .bottom
        )

        VStack {
          HStack {
            Spacer()
            if let count = library.itemCount {
              Text(TVFormatters.count(count))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.black.opacity(0.58)))
            }
          }
          .padding(14)
          Spacer()
        }

        VStack(alignment: .leading, spacing: 3) {
          Text(library.displayName)
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
          if let server = library.server, !server.isEmpty {
            Text(TVMediaAPI.displayServer(server))
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.72))
              .lineLimit(1)
          }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 15)
      }
      .frame(width: width, height: cardHeight)
    }
    .buttonStyle(
      TVArtworkFocusStyle(
        cornerRadius: 18,
        cardSize: CGSize(width: width, height: cardHeight),
        expandPoints: 14
      )
    )
    .focused($isFocused)
    .onChange(of: isFocused) { _, focused in
      onFocusChanged?(focused)
    }
  }
}

/// 货架末尾的遥控器友好「查看全部」玻璃卡片，方便方向键向右直达完整浏览墙。
struct TVMoreActionCard: View {
  let title: String
  var subtitle: String? = nil
  var icon: String = "arrow.right.circle"
  var width: CGFloat = 210
  var height: CGFloat = 230
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 12) {
        Image(systemName: icon)
          .font(.system(size: 34, weight: .medium))
        Text(title)
          .font(.system(size: 20, weight: .bold))
          .lineLimit(1)
        if let subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.system(size: 15, weight: .medium))
            .opacity(0.70)
            .lineLimit(1)
        }
      }
      .frame(width: width, height: height)
    }
    .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 18, focusScale: 1.05))
  }
}

/// 统一分区标题条（克制留白、清晰层次；当下方内容行获焦时可轻微提亮避让）。
struct TVSectionHeader: View {
  let title: String
  var trailingText: String?
  var isLifted: Bool = false

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title)
        .font(.system(size: 26, weight: .bold))
        .foregroundStyle(isLifted ? .white : Color.white.opacity(0.92))
      Spacer()
      if let trailingText, !trailingText.isEmpty {
        Text(trailingText)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(isLifted ? Color.white.opacity(0.84) : Color.white.opacity(0.66))
          .monospacedDigit()
      }
    }
    .padding(.horizontal, 84)
  }
}

/// 简洁空态与错误提示。
struct TVEmptyStateView: View {
  let icon: String
  let title: String
  let message: String
  var actionTitle: String?
  var actionVariant: TVPillButtonStyle.Variant = .primary
  var action: (() -> Void)?

  var body: some View {
    VStack(spacing: 18) {
      Image(systemName: icon)
        .font(.system(size: 52, weight: .ultraLight))
        .foregroundStyle(Color.white.opacity(0.65))
      Text(title)
        .font(.system(size: 28, weight: .semibold))
        .foregroundStyle(.white)
      Text(message)
        .font(.system(size: 20))
        .foregroundStyle(Color.white.opacity(0.72))
        .multilineTextAlignment(.center)
        .frame(maxWidth: 660)
      if let actionTitle, let action {
        Button(actionTitle, action: action)
          .buttonStyle(TVPillButtonStyle(variant: actionVariant))
          .padding(.top, 8)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 320)
    .padding(40)
  }
}

/// 底部光学玻璃轻提示胶囊。
struct TVToastBanner: View {
  let message: String
  var isError: Bool = false

  var body: some View {
    HStack(spacing: 12) {
      Circle()
        .fill(isError ? Color(hex: 0xFF8A94) : Color(hex: 0x75E6A3))
        .frame(width: 9, height: 9)
      Text(message)
        .font(.system(size: 19, weight: .semibold))
        .foregroundStyle(.white)
    }
    .padding(.horizontal, 28)
    .padding(.vertical, 14)
    .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.14, rimOpacity: 0.28, shadowOpacity: 0.45)
  }
}
