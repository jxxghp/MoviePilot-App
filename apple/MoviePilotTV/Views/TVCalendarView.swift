import MoviePilotCore
import SwiftUI

/// TV 订阅日历页：动态氛围背景 + 一体化 Liquid Glass 7 日周历条 + 无边框磨砂排期卡片。
struct TVCalendarView: View {
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var anchorWeekStart: Date
  @State private var selectedDate: Date
  @State private var entries: [TVCalendarEntry] = []
  @State private var focusedBackdropURL: String?
  @State private var isLoading = true
  @State private var errorMessage: String?

  private let calendar = Calendar(identifier: .gregorian)

  init(onOpenDetail: @escaping (TVMediaCard) -> Void) {
    self.onOpenDetail = onOpenDetail
    let cal = Calendar(identifier: .gregorian)
    let today = cal.startOfDay(for: Date())
    let weekday = cal.component(.weekday, from: today)
    let start = cal.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
    _anchorWeekStart = State(initialValue: start)
    _selectedDate = State(initialValue: today)
  }

  private var weekDays: [Date] {
    (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: anchorWeekStart) }
  }

  private var selectedEntries: [TVCalendarEntry] {
    let key = Self.isoDate(selectedDate)
    return entries.filter { $0.date.hasPrefix(key) }
  }

  private var monthTitle: String {
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "zh_CN")
    fmt.dateFormat = "yyyy 年 M 月"
    return fmt.string(from: selectedDate)
  }

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: focusedBackdropURL ?? selectedEntries.first?.subscribe?.poster ?? entries.first?.subscribe?.poster,
        blurRadius: 48,
        dimAmount: 0.48,
        bottomFeatherStart: 0.14
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 36) {
          // 顶部月份标题与一体化玻璃周切换胶囊
          HStack(alignment: .center, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
              Text(monthTitle)
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(.white)
              Text("本周 \(TVFormatters.count(entries.count)) 条播出排期")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.68))
                .monospacedDigit()
            }

            Spacer()

            HStack(spacing: 4) {
              Button {
                shiftWeek(by: -7)
              } label: {
                Label(L10n.text("上一周"), systemImage: "chevron.left")
              }
              .buttonStyle(TVTabItemButtonStyle(isSelected: false, horizontalPadding: 20, verticalPadding: 9))

              Button(L10n.text("回到今天")) {
                jumpToToday()
              }
              .buttonStyle(
                TVTabItemButtonStyle(
                  isSelected: calendar.isDateInToday(selectedDate),
                  horizontalPadding: 20,
                  verticalPadding: 9
                )
              )

              Button {
                shiftWeek(by: 7)
              } label: {
                HStack(spacing: 6) {
                  Text(L10n.text("下一周"))
                  Image(systemName: "chevron.right")
                }
              }
              .buttonStyle(TVTabItemButtonStyle(isSelected: false, horizontalPadding: 20, verticalPadding: 9))
            }
            .padding(5)
            .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)
          }

          // 7 日一体化 Liquid Glass 周历条（清晰区分「选中日」品牌高亮与「焦点日」白环浮起，杜绝视觉倒置）
          HStack(spacing: 14) {
            ForEach(weekDays, id: \.self) { day in
              let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
              let isToday = calendar.isDateInToday(day)
              let count = countEntries(on: day)
              Button {
                selectedDate = day
              } label: {
                VStack(spacing: 8) {
                  Text("周\(Self.weekdayChar(calendar.component(.weekday, from: day)))")
                    .font(.system(size: 17, weight: .semibold))
                    .opacity(isSelected ? 0.94 : 0.74)
                  Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 36, weight: .bold))
                    .monospacedDigit()
                  HStack(spacing: 6) {
                    if count > 0 {
                      Circle()
                        .fill(prefs.accentColor)
                        .frame(width: 7, height: 7)
                      Text("\(count) 项")
                        .font(.system(size: 16, weight: .semibold))
                        .opacity(0.90)
                    } else if isToday {
                      Circle()
                        .fill(Color(hex: 0xFFD98A))
                        .frame(width: 7, height: 7)
                      Text(L10n.text("今天"))
                        .font(.system(size: 16, weight: .semibold))
                        .opacity(0.90)
                    } else {
                      Text(" ")
                        .font(.system(size: 16))
                    }
                  }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
              }
              .buttonStyle(
                TVCalendarDayButtonStyle(
                  isSelected: isSelected,
                  accentColor: prefs.accentColor
                )
              )
            }
          }
          .padding(14)
          .tvLiquidGlass(cornerRadius: 28, tintOpacity: 0.05, rimOpacity: 0.18, shadowOpacity: 0.28)

          // 当日播出
          VStack(alignment: .leading, spacing: 20) {
            Text("\(Self.displayDate(selectedDate)) 更新")
              .font(.system(size: 26, weight: .bold))
              .foregroundStyle(Color.white.opacity(0.94))

            if isLoading && entries.isEmpty {
              HStack(spacing: 14) {
                ProgressView().tint(.white)
                Text(L10n.text("正在加载本周排期…"))
                  .font(.system(size: 22))
                  .foregroundStyle(Color.white.opacity(0.68))
              }
              .frame(maxWidth: .infinity, minHeight: 220)
            } else if let errorMessage, entries.isEmpty {
              TVEmptyStateView(
                icon: "calendar.badge.exclamationmark",
                title: L10n.text("日历加载失败"),
                message: errorMessage,
                actionTitle: L10n.text("重试")
              ) {
                Task { await loadWeek() }
              }
            } else if selectedEntries.isEmpty {
              HStack(spacing: 16) {
                Image(systemName: "calendar")
                  .font(.system(size: 28, weight: .light))
                  .foregroundStyle(Color.white.opacity(0.68))
                Text(L10n.text("当天暂无订阅剧集更新，可在下方浏览本周全部播出排期。"))
                  .font(.system(size: 20))
                  .foregroundStyle(Color.white.opacity(0.74))
              }
              .padding(30)
              .frame(maxWidth: .infinity, alignment: .leading)
              .tvLiquidGlass(cornerRadius: 22, tintOpacity: 0.05, rimOpacity: 0.16, shadowOpacity: 0.22)
            } else {
              LazyVGrid(
                columns: [
                  GridItem(.flexible(), spacing: 24),
                  GridItem(.flexible(), spacing: 24),
                ],
                spacing: 22
              ) {
                ForEach(selectedEntries) { entry in
                  calendarEntryCard(entry)
                }
              }
            }
          }

          // 本周排期总览
          if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
              Text(L10n.text("本周排期总览"))
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.94))
              LazyVGrid(
                columns: [
                  GridItem(.flexible(), spacing: 22),
                  GridItem(.flexible(), spacing: 22),
                  GridItem(.flexible(), spacing: 22),
                ],
                spacing: 20
              ) {
                ForEach(entries.prefix(18)) { entry in
                  calendarEntryCard(entry, compact: true)
                }
              }
            }
          }
        }
        .padding(.horizontal, 84)
        .padding(.top, 178)
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
    }
    .task(id: "\(session.activeAccount?.id.uuidString ?? "")|\(Self.isoDate(anchorWeekStart))") {
      await loadWeek()
    }
  }

  private func calendarEntryCard(_ entry: TVCalendarEntry, compact: Bool = false) -> some View {
    let sub = entry.subscribe
    let epText = entry.episode?.episodeNumber.map { "第 \($0) 集" }
    let subtitle = [
      sub?.season.map { "第 \($0) 季" },
      epText,
      entry.episode?.name,
    ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")

    return Button {
      if let sub {
        let source = sub.mediaSource ?? (sub.tmdbID != nil ? "themoviedb" : "douban")
        let id = sub.mediaID?.value ?? sub.tmdbID.map(String.init) ?? sub.doubanID ?? ""
        if !id.isEmpty {
          onOpenDetail(
            TVMediaCard(
              id: "cal:\(entry.id)",
              title: sub.name ?? "未知作品",
              subtitle: subtitle,
              overview: nil,
              year: String(entry.date.prefix(4)),
              rating: nil,
              posterURL: sub.poster,
              backdropURL: sub.poster,
              itemType: sub.type ?? "电视剧",
              progressPercent: nil,
              isPlayed: false,
              isFavorite: false,
              isInLibrary: false,
              source: .discover(mediaSource: source, mediaID: id, mediaType: sub.type ?? "电视剧"),
              tmdbID: sub.tmdbID,
              seasonNumber: sub.season,
              episodeNumber: entry.episode?.episodeNumber,
              seriesName: sub.name
            )
          )
        }
      }
    } label: {
      HStack(spacing: compact ? 16 : 22) {
        TVRemoteImage(
          url: TVMediaAPI.imageURL(raw: sub?.poster, maxWidth: 320),
          authToken: session.activeToken,
          instanceOrigin: session.activeOrigin,
          fallbackIcon: "tv"
        )
        .frame(width: compact ? 78 : 98, height: compact ? 117 : 147)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

        VStack(alignment: .leading, spacing: 8) {
          Text(
            [String(entry.date.prefix(10)), sub?.type]
              .compactMap { $0 }
              .filter { !$0.isEmpty }
              .joined(separator: " · ")
          )
          .font(.system(size: 16, weight: .semibold))
          .opacity(0.72)
          .monospacedDigit()

          Text(sub?.name ?? "未知订阅")
            .font(.system(size: compact ? 21 : 24, weight: .bold))
            .lineLimit(1)

          if !subtitle.isEmpty {
            Text(subtitle)
              .font(.system(size: compact ? 16 : 18))
              .opacity(0.76)
              .lineLimit(2)
          }
        }
        Spacer(minLength: 0)
      }
      .padding(compact ? 14 : 18)
    }
    .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 20, focusScale: 1.03))
  }

  private func shiftWeek(by days: Int) {
    if let newStart = calendar.date(byAdding: .day, value: days, to: anchorWeekStart) {
      anchorWeekStart = newStart
      selectedDate = newStart
    }
  }

  private func jumpToToday() {
    let today = calendar.startOfDay(for: Date())
    let weekday = calendar.component(.weekday, from: today)
    anchorWeekStart = calendar.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
    selectedDate = today
  }

  private func countEntries(on day: Date) -> Int {
    let key = Self.isoDate(day)
    return entries.filter { $0.date.hasPrefix(key) }.count
  }

  private func loadWeek() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }
    do {
      entries = try await api.fetchCalendar(start: anchorWeekStart, days: 7)
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private static func isoDate(_ date: Date) -> String {
    let fmt = DateFormatter()
    fmt.calendar = Calendar(identifier: .gregorian)
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "yyyy-MM-dd"
    return fmt.string(from: date)
  }

  private static func displayDate(_ date: Date) -> String {
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "zh_CN")
    fmt.dateFormat = "M 月 d 日"
    return fmt.string(from: date)
  }

  private static func weekdayChar(_ weekday: Int) -> String {
    switch weekday {
    case 1: "日"
    case 2: "一"
    case 3: "二"
    case 4: "三"
    case 5: "四"
    case 6: "五"
    default: "六"
    }
  }
}

/// 日历周条专用按钮样式：解耦「选中日」与「焦点日」状态，防止聚焦未选日期抢占选中视觉主导权。
private struct TVCalendarDayButtonStyle: ButtonStyle {
  let isSelected: Bool
  let accentColor: Color

  /// 根据选中日和遥控器焦点设置日历样式。
  func makeBody(configuration: Configuration) -> some View {
    TVCalendarDayWrapper(
      configuration: configuration,
      isSelected: isSelected,
      accentColor: accentColor
    )
  }

  /// 单独响应焦点变化，保留选中日期标识。
  private struct TVCalendarDayWrapper: View {
    let configuration: Configuration
    let isSelected: Bool
    let accentColor: Color
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
      configuration.label
        .foregroundStyle(isFocused && isSelected ? Color(hex: 0x0A0C12) : .white)
        .background {
          if isFocused && isSelected {
            shape
              .fill(Color.white)
              .overlay {
                shape.strokeBorder(accentColor, lineWidth: 2.5)
              }
              .shadow(color: accentColor.opacity(0.42), radius: 18, y: 8)
          } else if isFocused {
            ZStack {
              shape.fill(.ultraThinMaterial)
              shape.fill(Color.white.opacity(0.20))
            }
            .overlay {
              shape.strokeBorder(Color.white.opacity(0.92), lineWidth: 2.5)
            }
            .shadow(color: Color.white.opacity(0.24), radius: 14, y: 4)
          } else if isSelected {
            ZStack {
              shape.fill(.ultraThinMaterial)
              shape.fill(
                LinearGradient(
                  colors: [accentColor.opacity(0.46), accentColor.opacity(0.24)],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                )
              )
            }
            .overlay {
              shape.strokeBorder(accentColor.opacity(0.90), lineWidth: 2.0)
            }
            .shadow(color: accentColor.opacity(0.28), radius: 14, y: 6)
          } else {
            ZStack {
              shape.fill(.ultraThinMaterial)
              shape.fill(Color.white.opacity(0.05))
            }
            .overlay {
              shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
            }
          }
        }
        .scaleEffect(
          configuration.isPressed
            ? (reduceMotion ? 1.0 : 0.97)
            : (isFocused && !reduceMotion ? 1.05 : 1.0)
        )
        .animation(
          reduceMotion ? .easeInOut(duration: 0.10) : .spring(response: 0.22, dampingFraction: 0.82),
          value: isFocused
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isSelected)
    }
  }
}
