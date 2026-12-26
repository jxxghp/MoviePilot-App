import SwiftUI

/// MoviePilot 品牌六边形播放标徽。
struct TVBrandLogoMark: View {
  var size: CGFloat = 44
  @EnvironmentObject private var prefs: TVPreferencesStore

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        .fill(prefs.accentColor.opacity(0.22))
        .overlay {
          RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .strokeBorder(prefs.accentColor.opacity(0.55), lineWidth: 2)
        }
      Image(systemName: "play.fill")
        .font(.system(size: size * 0.42, weight: .bold))
        .foregroundStyle(.white)
        .offset(x: size * 0.03)
    }
    .frame(width: size, height: size)
  }
}

/// 标准 2:3 竖版海报卡片，遵守 `aesthetic-optimization-spec.md` §2.1 & T03 角标规范：
/// 右上角固定 `#000000@66%` 评分角标，左上角柔和翡翠已入库勾标。
struct TVPosterCardView: View {
  let card: TVMediaCard
  var width: CGFloat = 240
  var showSubtitle: Bool = true
  let action: () -> Void

  @EnvironmentObject private var session: TVSessionManager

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
    Button(action: action) {
      ZStack(alignment: .bottomLeading) {
        TVRemoteImage(
          url: TVMediaAPI.imageURL(raw: card.posterURL, maxWidth: 500),
          authToken: session.activeToken,
          instanceOrigin: session.activeOrigin,
          fallbackIcon: card.isMusic ? "music.note" : "film"
        )
        .frame(width: width, height: width * 1.5)

        LinearGradient(
          colors: [.clear, Color.black.opacity(0.25), Color.black.opacity(0.84)],
          startPoint: .center,
          endPoint: .bottom
        )

        VStack {
          HStack(spacing: 8) {
            if card.isPlayed {
              statusCircle(icon: "checkmark", color: Color(hex: 0x75E6A3))
            } else if card.isFavorite {
              statusCircle(icon: "heart.fill", color: Color(hex: 0xF58FBD))
            } else if card.isInLibrary {
              statusCircle(icon: "checkmark", color: Color(hex: 0x75E6A3))
            }
            Spacer()
            if let score = TVFormatters.rating(card.rating) {
              HStack(spacing: 4) {
                Image(systemName: "star.fill")
                  .font(.system(size: 13, weight: .bold))
                  .foregroundStyle(Color(hex: 0xFFD98A))
                Text(score)
                  .font(.system(size: 15, weight: .bold))
                  .foregroundStyle(.white)
                  .monospacedDigit()
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(Capsule().fill(Color.black.opacity(0.66)))
            }
          }
          .padding(12)
          Spacer()
        }

        VStack(alignment: .leading, spacing: 4) {
          Text(card.title)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
          if showSubtitle && !posterMetaText.isEmpty {
            Text(posterMetaText)
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.76))
              .lineLimit(1)
          }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
      }
      .frame(width: width, height: width * 1.5)
    }
    .buttonStyle(TVFocusCardStyle(cornerRadius: 18, focusScale: 1.07))
  }

  private func statusCircle(icon: String, color: Color) -> some View {
    Image(systemName: icon)
      .font(.system(size: 13, weight: .bold))
      .foregroundStyle(color)
      .frame(width: 30, height: 30)
      .background(Circle().fill(Color.black.opacity(0.66)))
  }
}

/// 16:9 宽幅继续观看/合集卡片，带底部细进度条。
struct TVWideCardView: View {
  let title: String
  let subtitle: String?
  let imageURL: String?
  var badgeText: String?
  var progressPercent: Double?
  var width: CGFloat = 410
  var fallbackIcon: String = "play.tv"
  let action: () -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  var body: some View {
    Button(action: action) {
      ZStack(alignment: .bottomLeading) {
        TVRemoteImage(
          url: TVMediaAPI.imageURL(raw: imageURL, maxWidth: 960),
          authToken: session.activeToken,
          instanceOrigin: session.activeOrigin,
          fallbackIcon: fallbackIcon
        )
        .frame(width: width, height: width * 9.0 / 16.0)

        LinearGradient(
          colors: [.clear, Color.black.opacity(0.32), Color.black.opacity(0.86)],
          startPoint: .top,
          endPoint: .bottom
        )

        if let badgeText, !badgeText.isEmpty {
          VStack {
            HStack {
              Spacer()
              Text(badgeText)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.black.opacity(0.66)))
            }
            .padding(14)
            Spacer()
          }
        }

        VStack(alignment: .leading, spacing: 6) {
          Text(title)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
          if let subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(.system(size: 16, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.76))
              .lineLimit(1)
          }
          if let pct = progressPercent, pct > 0 {
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.24))
                Capsule().fill(prefs.accentColor)
                  .frame(width: geo.size.width * min(1, max(0.02, pct / 100.0)))
              }
            }
            .frame(height: 5)
            .padding(.top, 2)
          }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
      }
      .frame(width: width, height: width * 9.0 / 16.0)
    }
    .buttonStyle(TVFocusCardStyle(cornerRadius: 18, focusScale: 1.05))
  }
}

/// 统一分区标题条。
struct TVSectionHeader: View {
  let title: String
  var trailingText: String?

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title)
        .font(.system(size: 28, weight: .bold))
        .foregroundStyle(.white)
      Spacer()
      if let trailingText, !trailingText.isEmpty {
        Text(trailingText)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.55))
          .monospacedDigit()
      }
    }
    .padding(.horizontal, 80)
  }
}

/// 优雅的空态与错误提示卡片。
struct TVEmptyStateView: View {
  let icon: String
  let title: String
  let message: String
  var actionTitle: String?
  var action: (() -> Void)?

  var body: some View {
    VStack(spacing: 20) {
      Image(systemName: icon)
        .font(.system(size: 56, weight: .light))
        .foregroundStyle(Color.white.opacity(0.45))
      Text(title)
        .font(.system(size: 30, weight: .semibold))
        .foregroundStyle(.white)
      Text(message)
        .font(.system(size: 21))
        .foregroundStyle(Color.white.opacity(0.65))
        .multilineTextAlignment(.center)
        .frame(maxWidth: 680)
      if let actionTitle, let action {
        Button(actionTitle, action: action)
          .buttonStyle(TVPillButtonStyle(variant: .primary))
          .padding(.top, 8)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 340)
    .padding(40)
  }
}

/// 轻量底部反馈 Toast。
struct TVToastBanner: View {
  let message: String
  var isError: Bool = false

  var body: some View {
    HStack(spacing: 12) {
      Circle()
        .fill(isError ? Color(hex: 0xFF8A94) : Color(hex: 0x75E6A3))
        .frame(width: 10, height: 10)
      Text(message)
        .font(.system(size: 20, weight: .medium))
        .foregroundStyle(.white)
    }
    .padding(.horizontal, 26)
    .padding(.vertical, 14)
    .tvGlassCard(cornerRadius: 999, opacity: 0.22)
    .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
  }
}
