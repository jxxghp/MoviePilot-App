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

/// 影院级 2:3 无边框竖版海报卡片：
/// - 画面干净纯粹，绝不把大块标题压在海报画幅上；
/// - 标题与精简副标排在海报正下方，聚焦时海报悬浮抬起并同步点亮下方文字；
/// - 仅保留克制的右上角毛玻璃评分角标与极细底边进度条。
struct TVPosterCardView: View {
  let card: TVMediaCard
  var width: CGFloat = 248
  var showSubtitle: Bool = true
  var badgeOverride: (text: String, tone: TVBadgeTone)? = nil
  var onFocusChanged: ((Bool) -> Void)? = nil
  let action: () -> Void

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
              Spacer()
              if let score = TVFormatters.rating(card.rating) {
                HStack(spacing: 4) {
                  Image(systemName: "star.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color(hex: 0xFFD98A))
                  Text(score)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                }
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
      .buttonStyle(TVArtworkFocusStyle(cornerRadius: 16, focusScale: 1.08))
      .focused($isFocused)
      .onChange(of: isFocused) { _, focused in
        onFocusChanged?(focused)
      }

      // 海报正下方干净排版：聚焦时轻微下移避让放大海报并点亮文字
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
      .offset(y: isFocused ? 8 : 0)
      .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isFocused)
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
  var onFocusChanged: ((Bool) -> Void)? = nil
  let action: () -> Void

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
      .buttonStyle(TVArtworkFocusStyle(cornerRadius: 16, focusScale: 1.06))
      .focused($isFocused)
      .onChange(of: isFocused) { _, focused in
        onFocusChanged?(focused)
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
      .offset(y: isFocused ? 7 : 0)
      .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isFocused)
    }
    .frame(width: width, alignment: .leading)
  }
}

/// 统一分区标题条（克制留白、清晰层次）。
struct TVSectionHeader: View {
  let title: String
  var trailingText: String?

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title)
        .font(.system(size: 26, weight: .bold))
        .foregroundStyle(Color.white.opacity(0.94))
      Spacer()
      if let trailingText, !trailingText.isEmpty {
        Text(trailingText)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.68))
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
