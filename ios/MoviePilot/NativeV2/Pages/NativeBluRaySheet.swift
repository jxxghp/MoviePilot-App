import Foundation
import MoviePilotCore
import SwiftUI
import UniformTypeIdentifiers

/// 从系统文件提供者选择光盘目录或 ISO，并提供原生播放列表入口。
@MainActor
struct NativeBluRaySheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var showsImporter = false
  @State private var selectingFolder = false
  @State private var selection: URL?
  @State private var disc: NativeBluRayDisc?
  @State private var lease: SecurityScopedResourceLease?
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
                selectingFolder = false
                showsImporter = true
              } label: {
                Label(L10n.text("选择 ISO 镜像"), systemImage: "opticaldisc")
              }
              .accessibilityIdentifier("native-bluray-select-iso")
              Spacer()
              if loading { ProgressView() }
            }
            CinematicFormRow {
              Button {
                selectingFolder = true
                showsImporter = true
              } label: {
                Label(L10n.text("选择蓝光文件夹"), systemImage: "folder")
              }
              .accessibilityIdentifier("native-bluray-select-folder")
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
      allowedContentTypes: selectingFolder ? [.folder] : [.item]
    ) { result in
      switch result {
      case .success(let url):
        guard selectingFolder || url.pathExtension.caseInsensitiveCompare("iso") == .orderedSame
        else {
          errorMessage = L10n.text("无法读取蓝光光盘，请检查文件或文件夹。")
          return
        }
        selection = url
      case .failure:
        errorMessage = L10n.text("无法读取蓝光光盘，请检查文件或文件夹。")
      }
    }
    .task(id: selection) {
      if let selection { await read(selection) }
    }
  }

  /// 读取列表元数据时保持文件权限，并丢弃切换来源或退出后的结果。
  private func read(_ url: URL) async {
    let currentLease = SecurityScopedResourceLease(url: url)
    loading = true
    errorMessage = nil
    disc = nil
    lease = nil
    let outcome = await Task.detached(priority: .userInitiated) {
      withExtendedLifetime(currentLease) {
        Result { try NativeBluRayDisc.read(url) }
      }
    }.value
    guard !Task.isCancelled else { return }
    loading = false
    switch outcome {
    case .success(let result):
      disc = result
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
        disc, playlist: playlist, securityScopeLease: playbackLease)
    }
  }
}
