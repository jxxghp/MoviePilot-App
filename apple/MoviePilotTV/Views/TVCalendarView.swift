import MoviePilotCore
import SwiftUI

/// TV 连续多周滚动播出日历：
/// - 顶部按「上周 / 本周 / 下周 / 2 周后」分 4 周连续展示 28 天日期条，带彩色排期状态点；
/// - 下方为按天分组的 2:3 海报横栏（顶部指示线高亮选中日，附剧集号与完成进度角标）；
/// - 顶部日期条与下方海报横栏双向焦点联动，之间嵌入 `TVFocusRedirector` 保证上下切换精准落点；
/// - 浏览非今天日期时支持双击 ⏯ 快捷回到今天。
struct TVCalendarView: View {
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  private enum CalendarFocus: Hashable {
    case day(String)
    case entry(String)
  }

  private struct WeekSection: Identifiable {
    let id: Int
    let label: String
    let days: [Date]
  }

  private struct DayGroup: Identifiable {
    let dateKey: String
    let date: Date
    let entries: [TVCalendarEntry]
    var id: String { dateKey }
  }

  @State private var timelineAnchorStart: Date
  @State private var selectedDateKey: String
  @State private var entries: [TVCalendarEntry] = []
  @State private var focusedBackdropURL: String?
  @State private var isLoading = true
  @State private var errorMessage: String?
  @State private var todayShortcutWindow = TVPlayPauseDoublePressWindow()
  @State private var showTodayShortcutHint = false
  @FocusState private var calendarFocus: CalendarFocus?

  private let calendar = Calendar(identifier: .gregorian)
  private let totalDays = 28

  init(onOpenDetail: @escaping (TVMediaCard) -> Void) {
    self.onOpenDetail = onOpenDetail
    let cal = Calendar(identifier: .gregorian)
    let today = cal.startOfDay(for: Date())
    let weekday = cal.component(.weekday, from: today)
    let thisWeekStart = cal.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
    let lastWeekStart = cal.date(byAdding: .day, value: -7, to: thisWeekStart) ?? thisWeekStart
    _timelineAnchorStart = State(initialValue: lastWeekStart)
    _selectedDateKey = State(initialValue: Self.isoDate(today))
  }

  private var todayKey: String {
    Self.isoDate(calendar.startOfDay(for: Date()))
  }

  private var weekSections: [WeekSection] {
    let labels = ["上周", "本周", "下周", "2 周后"]
    return (0..<4).map { weekOffset in
      let days = (0..<7).compactMap { dayOffset in
        calendar.date(byAdding: .day, value: weekOffset * 7 + dayOffset, to: timelineAnchorStart)
      }
      return WeekSection(id: weekOffset, label: labels[weekOffset], days: days)
    }
  }

  private var entriesByDateKey: [String: [TVCalendarEntry]] {
    var map: [String: [TVCalendarEntry]] = [:]
    for entry in entries {
      let key = String(entry.date.prefix(10))
      map[key, default: []].append(entry)
    }
    return map
  }

  private var populatedDayGroups: [DayGroup] {
    let byKey = entriesByDateKey
    return (0..<totalDays).compactMap { offset in
      guard let date = calendar.date(byAdding: .day, value: offset, to: timelineAnchorStart) else {
        return nil
      }
      let key = Self.isoDate(date)
      guard let dayEntries = byKey[key], !dayEntries.isEmpty else { return nil }
      return DayGroup(dateKey: key, date: date, entries: dayEntries)
    }
  }

  private var selectedEntries: [TVCalendarEntry] {
    entriesByDateKey[selectedDateKey] ?? []
  }

  private var headerRangeTitle: String {
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "zh_CN")
    fmt.dateFormat = "yyyy 年 M 月"
    let selected = Self.parseISODate(selectedDateKey) ?? Date()
    return fmt.string(from: selected)
  }

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: focusedBackdropURL
          ?? selectedEntries.first?.subscribe?.poster
          ?? entries.first?.subscribe?.poster,
        blurRadius: 48,
        dimAmount: 0.46,
        bottomFeatherStart: 0.14
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 26) {
          // 顶部月份标题与窗口控制
          HStack(alignment: .center, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
              Text(headerRangeTitle)
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(.white)
              Text("近 4 周共 \(TVFormatters.count(entries.count)) 条播出排期")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.68))
                .monospacedDigit()
            }

            Spacer()

            HStack(spacing: 4) {
              Button {
                shiftTimeline(byDays: -14)
              } label: {
                Label("前两周", systemImage: "chevron.left")
              }
              .buttonStyle(
                TVTabItemButtonStyle(isSelected: false, horizontalPadding: 18, verticalPadding: 9))

              Button(L10n.text("回到今天")) {
                jumpToToday()
              }
              .buttonStyle(
                TVTabItemButtonStyle(
                  isSelected: selectedDateKey == todayKey,
                  horizontalPadding: 20,
                  verticalPadding: 9
                )
              )

              Button {
                shiftTimeline(byDays: 14)
              } label: {
                HStack(spacing: 6) {
                  Text("后两周")
                  Image(systemName: "chevron.right")
                }
              }
              .buttonStyle(
                TVTabItemButtonStyle(isSelected: false, horizontalPadding: 18, verticalPadding: 9))
            }
            .padding(5)
            .tvLiquidGlass(
              cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)
          }
          .padding(.horizontal, 84)

          // 28 天分周连续日期带 + 双向同步滚动
          ScrollViewReader { stripProxy in
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(alignment: .top, spacing: 26) {
                ForEach(weekSections) { week in
                  VStack(alignment: .leading, spacing: 10) {
                    Text(week.label)
                      .font(.system(size: 16, weight: .bold))
                      .foregroundStyle(Color.white.opacity(0.62))
                      .padding(.leading, 8)
                    HStack(spacing: 10) {
                      ForEach(week.days, id: \.self) { day in
                        let key = Self.isoDate(day)
                        let dayItems = entriesByDateKey[key] ?? []
                        dayCell(date: day, key: key, items: dayItems)
                          .id(key)
                      }
                    }
                    .padding(10)
                    .tvLiquidGlass(
                      cornerRadius: 24, tintOpacity: 0.05, rimOpacity: 0.16, shadowOpacity: 0.24)
                  }
                }
              }
              .padding(.horizontal, 84)
              .padding(.vertical, 10)
            }
            .focusSection()
            .onChange(of: selectedDateKey) { _, targetKey in
              withAnimation(.easeInOut(duration: 0.24)) {
                stripProxy.scrollTo(targetKey, anchor: .center)
              }
              updateTodayShortcutHint(for: targetKey)
            }
            .onAppear {
              stripProxy.scrollTo(selectedDateKey, anchor: .center)
            }
          }

          // 焦点重定向引导条：从日期带向下精准落入选中日的第一张海报，从海报向上精准回到选中日
          TVFocusRedirector {
            if let firstEntry = selectedEntries.first {
              calendarFocus = .entry(firstEntry.id)
            } else if let firstPopulated = populatedDayGroups.first?.entries.first {
              calendarFocus = .entry(firstPopulated.id)
            } else {
              calendarFocus = .day(selectedDateKey)
            }
          }

          // 下方按天分组的 2:3 连续海报时间轨（双向联动）
          if isLoading && entries.isEmpty {
            HStack(spacing: 14) {
              ProgressView().tint(.white)
              Text(L10n.text("正在加载近四周播出排期…"))
                .font(.system(size: 22))
                .foregroundStyle(Color.white.opacity(0.68))
            }
            .frame(maxWidth: .infinity, minHeight: 320)
          } else if let errorMessage, entries.isEmpty {
            TVEmptyStateView(
              icon: "calendar.badge.exclamationmark",
              title: L10n.text("日历加载失败"),
              message: errorMessage,
              actionTitle: L10n.text("重试")
            ) {
              Task { await loadTimeline() }
            }
          } else if populatedDayGroups.isEmpty {
            TVEmptyStateView(
              icon: "calendar",
              title: L10n.text("近四周暂无订阅播出排期"),
              message: L10n.text("可在发现页或订阅页添加连载剧集，播出计划会自动同步到这里。")
            )
          } else {
            ScrollViewReader { railProxy in
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 40) {
                  ForEach(populatedDayGroups) { group in
                    dayPosterGroupView(group)
                      .id(group.dateKey)
                  }
                }
                .padding(.horizontal, 84)
                .padding(.vertical, 20)
              }
              .focusSection()
              .onChange(of: selectedDateKey) { _, targetKey in
                if populatedDayGroups.contains(where: { $0.dateKey == targetKey }) {
                  withAnimation(.easeInOut(duration: 0.28)) {
                    railProxy.scrollTo(targetKey, anchor: .leading)
                  }
                }
              }
              .onAppear {
                if populatedDayGroups.contains(where: { $0.dateKey == selectedDateKey }) {
                  railProxy.scrollTo(selectedDateKey, anchor: .leading)
                }
              }
            }
          }
        }
        .padding(.top, 166)
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
    }
    .defaultFocus($calendarFocus, .day(todayKey))
    .overlay(alignment: .topTrailing) {
      if showTodayShortcutHint && selectedDateKey != todayKey {
        TVPlayPauseDoublePressHint(actionLabel: "回到今天")
          .padding(.trailing, 84)
          .padding(.top, 114)
          .transition(.opacity)
      }
    }
    .onPlayPauseCommand {
      let now = Date().timeIntervalSinceReferenceDate
      if todayShortcutWindow.registerPress(at: now) {
        jumpToToday()
      }
    }
    .task(
      id: "\(session.activeAccount?.id.uuidString ?? "")|\(Self.isoDate(timelineAnchorStart))"
    ) {
      if calendarFocus == nil {
        calendarFocus = .day(selectedDateKey)
      }
      await loadTimeline()
    }
  }

  private func dayCell(date: Date, key: String, items: [TVCalendarEntry]) -> some View {
    let isSelected = key == selectedDateKey
    let isToday = key == todayKey
    return Button {
      selectedDateKey = key
      if let first = items.first {
        calendarFocus = .entry(first.id)
      }
    } label: {
      VStack(spacing: 6) {
        Text(
          isToday
            ? "今天"
            : "周\(Self.weekdayChar(calendar.component(.weekday, from: date)))"
        )
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(isToday && !isSelected ? Color(hex: 0xFFD98A) : .primary)
        .opacity(isSelected ? 0.96 : 0.78)

        Text("\(calendar.component(.day, from: date))")
          .font(.system(size: 30, weight: .bold))
          .monospacedDigit()

        // 彩色状态点：绿色代表已达总集数/完成，主题色代表待更新排期
        HStack(spacing: 5) {
          if items.isEmpty {
            Circle().fill(Color.clear).frame(width: 7, height: 7)
          } else {
            ForEach(Array(items.prefix(3).enumerated()), id: \.offset) { _, entry in
              Circle()
                .fill(statusDotColor(for: entry))
                .frame(width: 7, height: 7)
            }
            if items.count > 3 {
              Text("+\(items.count - 3)")
                .font(.system(size: 12, weight: .bold))
                .opacity(0.85)
            }
          }
        }
        .frame(height: 14)
      }
      .frame(width: 96, height: 102)
    }
    .buttonStyle(TVCalendarDayButtonStyle(isSelected: isSelected, accentColor: prefs.accentColor))
    .focused($calendarFocus, equals: .day(key))
    .onChange(of: calendarFocus) { _, next in
      if case .day(let focusedKey) = next, focusedKey == key {
        selectedDateKey = key
      }
    }
  }

  private func dayPosterGroupView(_ group: DayGroup) -> some View {
    let isActive = group.dateKey == selectedDateKey
    let isToday = group.dateKey == todayKey
    return VStack(alignment: .leading, spacing: 18) {
      // 顶部高亮状态指示线 + 日期标题
      VStack(alignment: .leading, spacing: 8) {
        Capsule()
          .fill(
            isActive
              ? prefs.accentColor
              : (isToday ? Color(hex: 0xFFD98A).opacity(0.70) : Color.white.opacity(0.18))
          )
          .frame(height: isActive ? 4 : 2)

        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Text(Self.displayDateWithWeekday(group.date, isToday: isToday))
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(isActive ? .white : Color.white.opacity(0.76))
          Text("\(group.entries.count) 集")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.58))
            .monospacedDigit()
        }
      }

      HStack(alignment: .top, spacing: 26) {
        ForEach(group.entries) { entry in
          calendarPosterCard(entry, dayKey: group.dateKey)
        }
      }
    }
  }

  private func calendarPosterCard(_ entry: TVCalendarEntry, dayKey: String) -> some View {
    let sub = entry.subscribe
    let card = makeCard(from: entry)
    let badgeText: String? = {
      if let s = sub?.season, let e = entry.episode?.episodeNumber {
        return String(format: "S%02dE%02d", s, e)
      }
      if let e = entry.episode?.episodeNumber {
        return "第 \(e) 集"
      }
      return sub?.type
    }()
    let isDone = isCompleted(entry)
    return TVPosterCardView(
      card: card,
      width: 244,
      badgeOverride: badgeText.map { ($0, isDone ? .success : .info) },
      onFocusChanged: { focused in
        if focused {
          selectedDateKey = dayKey
          focusedBackdropURL = sub?.poster
        }
      }
    ) {
      if case .discover(_, let id, _) = card.source, !id.isEmpty {
        onOpenDetail(card)
      }
    }
    .focused($calendarFocus, equals: .entry(entry.id))
  }

  private func makeCard(from entry: TVCalendarEntry) -> TVMediaCard {
    let sub = entry.subscribe
    let epText = [
      entry.episode?.episodeNumber.map { "第 \($0) 集" },
      entry.episode?.name,
    ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    let source = sub?.mediaSource ?? (sub?.tmdbID != nil ? "themoviedb" : "douban")
    let id = sub?.mediaID?.value ?? sub?.tmdbID.map(String.init) ?? sub?.doubanID ?? ""
    return TVMediaCard(
      id: "cal:\(entry.id)",
      title: sub?.name ?? "未知作品",
      subtitle: epText.isEmpty ? sub?.season.map { "第 \($0) 季" } : epText,
      overview: nil,
      year: String(entry.date.prefix(4)),
      rating: nil,
      posterURL: sub?.poster,
      backdropURL: sub?.poster,
      itemType: sub?.type ?? "电视剧",
      progressPercent: nil,
      isPlayed: false,
      isFavorite: false,
      isInLibrary: isCompleted(entry),
      source: .discover(mediaSource: source, mediaID: id, mediaType: sub?.type ?? "电视剧"),
      tmdbID: sub?.tmdbID,
      seasonNumber: sub?.season,
      episodeNumber: entry.episode?.episodeNumber,
      seriesName: sub?.name
    )
  }

  private func isCompleted(_ entry: TVCalendarEntry) -> Bool {
    guard let total = entry.subscribe?.totalEpisode, total > 0,
      let completed = entry.subscribe?.completedEpisode
    else { return false }
    if let epNum = entry.episode?.episodeNumber {
      return completed >= epNum
    }
    return completed >= total
  }

  private func statusDotColor(for entry: TVCalendarEntry) -> Color {
    if isCompleted(entry) { return Color(hex: 0x75E6A3) }
    if String(entry.date.prefix(10)) == todayKey { return Color(hex: 0xFFD98A) }
    return prefs.accentColor
  }

  private func shiftTimeline(byDays days: Int) {
    if let nextStart = calendar.date(byAdding: .day, value: days, to: timelineAnchorStart) {
      timelineAnchorStart = nextStart
      if let mid = calendar.date(byAdding: .day, value: 7, to: nextStart) {
        selectedDateKey = Self.isoDate(mid)
      }
    }
  }

  private func jumpToToday() {
    let today = calendar.startOfDay(for: Date())
    let weekday = calendar.component(.weekday, from: today)
    let thisWeekStart = calendar.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
    timelineAnchorStart =
      calendar.date(byAdding: .day, value: -7, to: thisWeekStart) ?? thisWeekStart
    selectedDateKey = todayKey
    showTodayShortcutHint = false
    todayShortcutWindow.dismiss()
    calendarFocus = .day(todayKey)
  }

  private func updateTodayShortcutHint(for key: String) {
    if key == todayKey {
      showTodayShortcutHint = false
      todayShortcutWindow.dismiss()
    } else {
      let now = Date().timeIntervalSinceReferenceDate
      todayShortcutWindow.show(at: now)
      withAnimation(.easeInOut(duration: 0.2)) {
        showTodayShortcutHint = true
      }
      Task {
        try? await Task.sleep(for: .seconds(TVPlayPauseDoublePressWindow.visibleSeconds))
        guard !Task.isCancelled else { return }
        if !todayShortcutWindow.isVisible(at: Date().timeIntervalSinceReferenceDate) {
          withAnimation(.easeOut(duration: 0.25)) { showTodayShortcutHint = false }
        }
      }
    }
  }

  private func loadTimeline() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }
    do {
      entries = try await api.fetchCalendar(start: timelineAnchorStart, days: totalDays)
      // 自动收录订阅剧集标题进本地搜索联想索引
      let cards = entries.map(makeCard(from:))
      TVSearchSuggestionIndex.shared.ingest(cards: cards, tier: .related)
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

  private static func parseISODate(_ raw: String) -> Date? {
    let fmt = DateFormatter()
    fmt.calendar = Calendar(identifier: .gregorian)
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "yyyy-MM-dd"
    return fmt.date(from: String(raw.prefix(10)))
  }

  private static func displayDateWithWeekday(_ date: Date, isToday: Bool) -> String {
    let cal = Calendar(identifier: .gregorian)
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "zh_CN")
    fmt.dateFormat = "M 月 d 日"
    let base = fmt.string(from: date)
    let wd = weekdayChar(cal.component(.weekday, from: date))
    return isToday ? "\(base) · 今天" : "\(base) · 周\(wd)"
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

  func makeBody(configuration: Configuration) -> some View {
    TVCalendarDayWrapper(
      configuration: configuration,
      isSelected: isSelected,
      accentColor: accentColor
    )
  }

  private struct TVCalendarDayWrapper: View {
    let configuration: Configuration
    let isSelected: Bool
    let accentColor: Color
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
      configuration.label
        .foregroundStyle(isFocused && isSelected ? Color(hex: 0x0A0C12) : .white)
        .background {
          if isFocused && isSelected {
            shape
              .fill(Color.white)
              .overlay {
                shape.strokeBorder(accentColor, lineWidth: 2.5)
              }
              .shadow(color: accentColor.opacity(0.42), radius: 16, y: 8)
          } else if isFocused {
            ZStack {
              shape.fill(.ultraThinMaterial)
              shape.fill(Color.white.opacity(0.20))
            }
            .overlay {
              shape.strokeBorder(Color.white.opacity(0.94), lineWidth: 2.5)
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
          } else {
            shape.fill(Color.white.opacity(0.05))
              .overlay {
                shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
              }
          }
        }
        .scaleEffect(
          configuration.isPressed && isFocused
            ? (reduceMotion ? 1.0 : 0.96)
            : (isFocused && !reduceMotion ? 1.06 : 1.0)
        )
        .animation(
          reduceMotion ? .easeInOut(duration: 0.10) : .easeOut(duration: 0.18), value: isFocused
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isSelected)
    }
  }
}
