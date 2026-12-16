import Foundation
import MoviePilotCore
import SwiftUI
import UniformTypeIdentifiers

/// 从系统文件提供者选择光盘目录或 ISO，并提供原生播放列表入口。
@MainActor
struct NativeBluRaySheet: View {
  /// 光盘与外挂字幕按各自的系统选择范围申请访问。
  private enum ImportTarget {
    case iso
    case folder
    case subtitles
  }

  @Environment(\.dismiss) private var dismiss
  @State private var showsImporter = false
  @State private var importTarget: ImportTarget = .iso
  @State private var selection: URL?
  @State private var selectionRevision = 0
  @State private var disc: NativeBluRayDisc?
  @State private var lease: SecurityScopedResourceLease?
  @State private var discoveredSubtitles: [URL] = []
  @State private var selectedSubtitles: [URL: SecurityScopedResourceLease] = [:]
  @State private var loading = false
  @State private var errorMessage: String?

  /// 复用文件管理的渐变、表单行和弹窗工具栏。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        Form {
          CinematicFormSection {
            CinematicFormRow {
              Button {
                importTarget = .iso
                showsImporter = true
              } label: {
                Label(L10n.text("选择 ISO 镜像"), systemImage: "opticaldisc")
              }
              .accessibilityIdentifier("native-bluray-select-iso")
              Spacer()
              if loading { ProgressView() }
            }
            #if !AETHER_ENGINE_LEGACY
              CinematicFormRow {
                Button {
                  importTarget = .folder
                  showsImporter = true
                } label: {
                  Label(L10n.text("选择蓝光文件夹"), systemImage: "folder")
                }
                .accessibilityIdentifier("native-bluray-select-folder")
              }
            #endif
            if disc != nil {
              CinematicFormDivider()
              subtitlePickerRow
            }
          }
          if let errorMessage {
            CinematicFormSection {
              CinematicFormRow {
                Text(errorMessage).foregroundStyle(.secondary)
              }
            }
          }
          if let disc {
            CinematicFormSection {
              ForEach(disc.playlists) { playlist in
                Button {
                  play(disc, playlist)
                } label: {
                  CinematicFormRow {
                    Text(
                      playlist.id == disc.mainPlaylistID
                        ? L10n.text("播放正片")
                        : L10n.format("播放列表 %@", String(format: "%05u", playlist.id)))
                    Spacer()
                    Text(
                      Duration.milliseconds(playlist.durationMs).formatted(
                        .time(pattern: .hourMinuteSecond))
                    )
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    Image(systemName: "play.circle").foregroundStyle(NativeTheme.brand)
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("native-bluray-playlist-\(playlist.id)")
              }
            }
          }
        }
        .scrollContentBackground(.hidden)
      }
      .navigationTitle(L10n.text("蓝光光盘"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button(L10n.text("完成")) { dismiss() }.tint(.primary)
        }
      }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
    .fileImporter(
      isPresented: $showsImporter,
      // 文件提供者可能将 ISO 标为通用文件，返回后再按文件后缀与盘结构确认。
      allowedContentTypes: importTarget == .folder ? [.folder] : [.item],
      allowsMultipleSelection: importTarget == .subtitles,
      onCompletion: finishImport
    )
    .task(id: selectionRevision) {
      if let selection { await read(selection) }
    }
  }

  /// 字幕选择沿用同一组表单行，右侧显示已带入的文件。
  private var subtitlePickerRow: some View {
    Button {
      importTarget = .subtitles
      showsImporter = true
    } label: {
      CinematicFormRow {
        Label(L10n.text("选择字幕"), systemImage: "captions.bubble")
        Spacer()
        let subtitles = subtitleURLs
        if subtitles.count == 1, let subtitle = subtitles.first {
          Text(subtitle.lastPathComponent).lineLimit(1).foregroundStyle(.secondary)
        } else if subtitles.count > 1 {
          Text(L10n.format("%d 项内容", subtitles.count)).foregroundStyle(.secondary)
        }
      }
      .contentShape(Rectangle())
    }
    .accessibilityIdentifier("native-bluray-select-subtitles")
  }

  /// 优先保留明确选取的字幕，同一路径的授权只使用一次。
  private var subtitleURLs: [URL] {
    let selected = selectedSubtitles.keys.sorted {
      $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
    }
    let chosenPaths = Set(selected.map(\.standardizedFileURL.path))
    return Array(
      (selected + discoveredSubtitles.filter { !chosenPaths.contains($0.standardizedFileURL.path) })
        .prefix(NativeBluRayDisc.subtitleLimit))
  }

  /// 光盘选取成功后才替换当前来源，字幕权限不写入磁盘。
  private func finishImport(_ result: Result<[URL], Error>) {
    guard case .success(let urls) = result else {
      errorMessage =
        importTarget == .subtitles
        ? L10n.text("无法读取部分字幕，请选择 SRT、ASS、SSA 或 VTT 文件。")
        : L10n.text("无法读取蓝光光盘，请检查文件或文件夹。")
      return
    }
    guard !urls.isEmpty else { return }
    if importTarget == .subtitles {
      var accepted: [URL: SecurityScopedResourceLease] = [:]
      for url in urls where accepted.count < NativeBluRayDisc.subtitleLimit {
        let fileLease = SecurityScopedResourceLease(url: url)
        if NativeBluRayDisc.isReadableSubtitle(url) { accepted[url] = fileLease }
      }
      if !accepted.isEmpty { selectedSubtitles = accepted }
      errorMessage =
        accepted.count == urls.count
        ? nil : L10n.text("无法读取部分字幕，请选择 SRT、ASS、SSA 或 VTT 文件。")
    } else if let url = urls.first,
      importTarget == .folder || url.pathExtension.caseInsensitiveCompare("iso") == .orderedSame
    {
      selection = url
      selectionRevision += 1
    } else {
      errorMessage = L10n.text("无法读取蓝光光盘，请检查文件或文件夹。")
    }
  }

  /// 读取列表元数据时保持文件权限，并丢弃切换来源或退出后的结果。
  private func read(_ url: URL) async {
    let currentLease = SecurityScopedResourceLease(url: url)
    loading = true
    errorMessage = nil
    disc = nil
    lease = nil
    discoveredSubtitles = []
    selectedSubtitles = [:]
    let outcome = await Task.detached(priority: .userInitiated) {
      withExtendedLifetime(currentLease) {
        Result {
          let disc = try NativeBluRayDisc.read(url)
          return (disc, NativeBluRayDisc.sidecarSubtitles(in: url))
        }
      }
    }.value
    guard !Task.isCancelled else { return }
    loading = false
    switch outcome {
    case .success(let (result, subtitles)):
      disc = result
      discoveredSubtitles = subtitles
      lease = currentLease
    case .failure(let error):
      selection = nil
      errorMessage = error.localizedDescription
    }
  }

  /// 将新的安全作用域交给播放控制器，退出播放后仍可从原列表选片。
  private func play(_ disc: NativeBluRayDisc, _ playlist: NativeBluRayDisc.Playlist) {
    guard let selection, let lease else { return }
    let playbackLease = SecurityScopedResourceLease(url: selection)
    errorMessage = withExtendedLifetime(lease) {
      NativeMediaPlaybackLauncher.shared.playLocalBluRay(
        disc, playlist: playlist, subtitles: subtitleURLs,
        preferredSubtitle: selectedSubtitles.count == 1 ? selectedSubtitles.keys.first : nil,
        securityScopeLease: playbackLease,
        subtitleLeases: selectedSubtitles.keys.map { SecurityScopedResourceLease(url: $0) })
    }
  }
}
