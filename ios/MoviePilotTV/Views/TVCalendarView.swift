import SwiftUI

/// TV 订阅日历页：7 天横向周历条（上一周 / 回到今天 / 下一周）+ 当日更新卡片 + 本周排期总览。
struct TVCalendarView: View {
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var anchorWeekStart: Date
  @State private var selectedDate: Date
  @State private var entries: [TVCalendarEntry] = []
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
    ScrollView(.vertical, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 34) {
        // 标题与周切换
        HStack(spacing: 18) {
          VStack(alignment: .leading, spacing: 4) {
            Text("订阅日历")
              .font(.system(size: 40, weight: .bold))
              .foregroundStyle(.white)
            Text(monthTitle)
              .font(.system(size: 20, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.62))
          }
          Spacer()
          Button {
            shiftWeek(by: -7)
          } label: {
            Label("上一周", systemImage: "chevron.left")
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))

          Button("回到今天") {
            jumpToToday()
          }
          .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 24, verticalPadding: 11))

          Button {
            shiftWeek(by: 7)
          } label: {
            HStack(spacing: 8) {
              Text("下一周")
              Image(systemName: "chevron.right")
            }
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))
        }

        // 7 日横向周历条
        HStack(spacing: 18) {
          ForEach(weekDays, id: \.self) { day in
            let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
            let isToday = calendar.isDateInToday(day)
            let count = countEntries(on: day)
            Button {
              selectedDate = day
            } label: {
              VStack(spacing: 10) {
                Text("周\(Self.weekdayChar(calendar.component(.weekday, from: day)))")
                  .font(.system(size: 18, weight: .medium))
                  .foregroundStyle(isSelected ? Color(hex: 0x0C0F16).opacity(0.72) : Color.white.opacity(0.62))
                Text("\(calendar.component(.day, from: day))")
                  .font(.system(size: 36, weight: .bold))
                  .foregroundStyle(isSelected ? Color(hex: 0x0C0F16) : .white)
                  .monospacedDigit()
                if count > 0 {
                  Text("\(count) 项")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSelected ? Color(hex: 0x0C0F16) : prefs.accentColor)
                } else if isToday {
                  Text("今天")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSelected ? Color(hex: 0x0C0F16) : Color(hex: 0xFFD98A))
                } else {
                  Text(" ")
                    .font(.system(size: 15))
                }
              }
              .frame(maxWidth: .infinity)
              .padding(.vertical, 22)
              .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                  .fill(isSelected ? Color.white : Color.white.opacity(0.08))
                  .overlay {
                    if isToday && !isSelected {
                      RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(prefs.accentColor.opacity(0.75), lineWidth: 2)
                    }
                  }
              }
            }
            .buttonStyle(TVFocusCardStyle(cornerRadius: 22, focusScale: 1.05))
          }
        }

        // 当日播出
        VStack(alignment: .leading, spacing: 18) {
          Text("\(Self.displayDate(selectedDate)) 更新")
            .font(.system(size: 28, weight: .bold))
            .foregroundStyle(.white)

          if isLoading && entries.isEmpty {
            HStack {
              ProgressView().tint(.white)
              Text("正在加载本周排期…")
                .font(.system(size: 22))
                .foregroundStyle(Color.white.opacity(0.68))
            }
            .frame(maxWidth: .infinity, minHeight: 220)
          } else if let errorMessage, entries.isEmpty {
            TVEmptyStateView(
              icon: "calendar.badge.exclamationmark",
              title: "日历加载失败",
              message: errorMessage,
              actionTitle: "重试"
            ) {
              Task { await loadWeek() }
            }
          } else if selectedEntries.isEmpty {
            HStack(spacing: 16) {
              Image(systemName: "calendar")
                .font(.system(size: 30))
                .foregroundStyle(Color.white.opacity(0.45))
              Text("当天没有订阅更新，下方可查看本周全部排期。")
                .font(.system(size: 21))
                .foregroundStyle(Color.white.opacity(0.62))
            }
            .padding(32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tvGlassCard(cornerRadius: 22, opacity: 0.06)
          } else {
            LazyVGrid(
              columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible(), spacing: 24)],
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
          VStack(alignment: .leading, spacing: 18) {
            Text("本周排期总览（\(TVFormatters.count(entries.count)) 条）")
              .font(.system(size: 26, weight: .bold))
              .foregroundStyle(.white)
            LazyVGrid(
              columns: [GridItem(.flexible(), spacing: 22), GridItem(.flexible(), spacing: 22), GridItem(.flexible(), spacing: 22)],
              spacing: 18
            ) {
              ForEach(entries.prefix(18)) { entry in
                calendarEntryCard(entry, compact: true)
              }
            }
          }
        }
      }
      .padding(.horizontal, 80)
      .padding(.top, 130)
      .padding(.bottom, 96)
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
      HStack(spacing: compact ? 14 : 20) {
        TVRemoteImage(
          url: TVMediaAPI.imageURL(raw: sub?.poster, maxWidth: 320),
          authToken: session.activeToken,
          instanceOrigin: session.activeOrigin,
          fallbackIcon: "tv"
        )
        .frame(width: compact ? 82 : 106, height: compact ? 123 : 158)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            TVBadge(text: String(entry.date.prefix(10)), tone: .info)
            if let type = sub?.type, !type.isEmpty {
              TVBadge(text: type, tone: .neutral)
            }
          }
          Text(sub?.name ?? "未知订阅")
            .font(.system(size: compact ? 21 : 25, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
          if !subtitle.isEmpty {
            Text(subtitle)
              .font(.system(size: compact ? 16 : 18))
              .foregroundStyle(Color.white.opacity(0.72))
              .lineLimit(2)
          }
        }
        Spacer(minLength: 0)
      }
      .padding(compact ? 14 : 18)
      .tvGlassCard(cornerRadius: 20, opacity: 0.08)
    }
    .buttonStyle(TVFocusCardStyle(cornerRadius: 20, focusScale: 1.03))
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
