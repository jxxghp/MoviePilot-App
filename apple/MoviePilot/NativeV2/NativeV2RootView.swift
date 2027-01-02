import Combine
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UniformTypeIdentifiers

/// 可运行的原生账号/服务入口；只有已认证快照可以进入账号页。
@MainActor
struct NativeV2RootView: View {
  /// 显式下一项焦点让键盘推动表单滚动，不要求用户点中键盘边缘的输入框。
  private enum Field: Hashable { case address, username, password, confirmation, otp }

  @StateObject private var discovery = NativeServerDiscovery()
  @ObservedObject private var model: NativeAppModel
  @ObservedObject private var manager: NativeSessionManager
  @ObservedObject private var routeHub = NativeSystemRouteHub.shared
  @ObservedObject private var playbackLauncher = NativeMediaPlaybackLauncher.shared
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var pendingForget: SavedInstance?
  @State private var showsAPIKey = false
  @State private var showsPassword = false
  @State private var hasCompletedInitialBoot = false
  @State private var showsSelfSignedCertHint = false
  @State private var certProbeTask: Task<Void, Never>?
  @FocusState private var focused: Field?
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.colorScheme) private var colorScheme

  private var showsColdBootSplash: Bool {
    guard !hasCompletedInitialBoot, model.selected != nil else { return false }
    if case .authenticated = manager.state {
      return manager.currentSession == nil
    }
    if model.busy { return true }
    if case .disconnected = manager.state { return true }
    if case .connecting = manager.state { return true }
    return false
  }

  /// 显式观察会话发布者，避免仅刷新表单而漏掉异步失效状态。
  init(model: NativeAppModel) {
    self.model = model
    manager = model.manager
  }

  /// 单一 Cinematic 背景贯通安全区；已认证主壳由 TabView 承载各标签独立导航栈。
  var body: some View {
    ZStack {
      if showsColdBootSplash {
        NativeLaunchSplashView()
      } else {
        if case .authenticated(let snapshot) = manager.state,
          let session = manager.currentSession, session.scope == snapshot.scope
        {
          NativeV2MainShell(
            session: session,
            snapshot: snapshot,
            currentLanguage: model.language,
            onSelectLanguage: { model.selectLanguage($0) },
            onSwitchServer: { model.beginSwitchServer() },
            onLogout: { model.logout() }
          )
          .nativeProvideVerticalBarEdge()
          .id(snapshot.scope.generation)
          .task(id: snapshot.scope) {
            PlaybackProgressReporter.shared.restoreLocalProgress(using: session)
          }
          .onReceive(NotificationCenter.default.publisher(for: .playbackNetworkRestored)) { _ in
            PlaybackProgressReporter.shared.restoreLocalProgress(using: session)
          }
          .opacity(model.isSwitchingServer ? 0 : 1)
          .allowsHitTesting(!model.isSwitchingServer)
          .accessibilityHidden(model.isSwitchingServer)
        }
        if showingEntryForm {
          NavigationStack {
            ZStack {
              CinematicBackground()
              if !model.isSwitchingServer, case .authenticated = manager.state {
                Form {
                  brand.id("native-v2-top")
                  CinematicFormSection {
                    CinematicFormRow {
                      HStack(spacing: 12) {
                        ProgressView()
                        Text(L10n.text("正在准备 MoviePilot…"))
                      }
                      .accessibilityElement(children: .combine)
                    }
                  }
                }
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .frame(maxWidth: 680)
              } else if model.form == .login {
                loginScreen
              } else if model.form == .connection {
                connectionScreen
              } else {
                ScrollViewReader { scroll in
                  Form {
                    brand.id("native-v2-top")
                    if let message = model.messageKey {
                      CinematicFormSection {
                        CinematicFormRow(symbol: "info.circle") {
                          Text(L10n.text(message)).font(.callout)
                            .accessibilityIdentifier("native-v2-message")
                            .accessibilityAddTraits(.updatesFrequently)
                        }
                        if case .failed(_, .api) = manager.state, let selected = model.selected {
                          CinematicFormDivider()
                          CinematicFormRow {
                            rowAction("重试连接", id: "native-v2-retry") { model.connect(selected) }
                          }
                        }
                      }
                    }
                    if model.busy {
                      CinematicFormSection {
                        CinematicFormRow {
                          HStack(spacing: 12) {
                            ProgressView()
                            Text(L10n.text("正在连接…"))
                          }
                          .accessibilityElement(children: .combine)
                          .accessibilityIdentifier("native-v2-progress")
                        }
                      }
                    }
                    authentication
                  }
                  .scrollContentBackground(.hidden)
                  .scrollDismissesKeyboard(.interactively)
                  .frame(maxWidth: 680)
                  .onChange(of: authenticated) { _ in
                    if showingEntryForm { scroll.scrollTo("native-v2-top", anchor: .top) }
                  }
                  .onChange(of: model.form) { _ in
                    if showingEntryForm { scroll.scrollTo("native-v2-top", anchor: .top) }
                  }
                }
              }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .nativeTopNavigationBar()
            .toolbar { toolbar }
          }
          if let miniMusic = playbackLauncher.miniMusicState {
            unauthenticatedMiniMusicBar(miniMusic)
              .transition(.move(edge: .bottom).combined(with: .opacity))
              .zIndex(45)
          }
          if let banner = routeHub.bannerMessage {
            unauthenticatedBannerOverlay(banner)
              .transition(.move(edge: .top).combined(with: .opacity))
              .zIndex(60)
          }
        }
      }
    }
    .onAppear {
      playbackLauncher.presentPendingExternalPlaybackIfNeeded()
    }
    .onChange(of: model.busy) { busy in
      if !busy {
        switch manager.state {
        case .disconnected, .connecting:
          break
        default:
          hasCompletedInitialBoot = true
        }
      }
    }
    .alert(
      L10n.text("删除服务？"),
      isPresented: Binding(
        get: { pendingForget != nil }, set: { if !$0 { pendingForget = nil } }),
      presenting: pendingForget
    ) { instance in
      Button(L10n.text("删除"), role: .destructive) {
        pendingForget = nil
        model.forget(instance)
      }
      Button(L10n.text("取消"), role: .cancel) { pendingForget = nil }
    } message: { _ in
      Text(L10n.text("将移除此服务的本机登录信息和缓存。"))
    }
    .environment(\.locale, Locale(identifier: model.language.rawValue))
    .nativeAppearanceRoot()
    .onChange(of: routeHub.pendingTarget) { target in
      guard target != nil else { return }
      if authenticated {
        hasCompletedInitialBoot = true
        if model.isSwitchingServer {
          model.cancelSwitchServer()
        }
      }
    }
    .onChange(of: model.selected?.id) { _ in
      concealSecrets()
      showsSelfSignedCertHint = false
      certProbeTask?.cancel()
    }
    .onChange(of: model.form) { _ in concealSecrets() }
    .onChange(of: model.address) { _ in
      showsSelfSignedCertHint = false
      certProbeTask?.cancel()
    }
    .onChange(of: model.busy) { busy in
      if busy {
        showsSelfSignedCertHint = false
        certProbeTask?.cancel()
      } else {
        evaluateSelfSignedCertificateFailureIfNeeded()
      }
    }
    .onChange(of: manager.state) { _ in
      evaluateSelfSignedCertificateFailureIfNeeded()
    }
    .onChange(of: scenePhase) { phase in
      if phase == .active {
        model.resumeSystemIntegrations()
      } else {
        concealSecrets()
      }
    }
    // UIKit 承载的 UIHostingController 不保证发布 SwiftUI scenePhase，直接观察系统场景通知。
    .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)) { _ in
      concealSecrets()
    }
    .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { _ in
      model.resumeSystemIntegrations()
      if let session = manager.currentSession {
        PlaybackProgressReporter.shared.restoreLocalProgress(using: session)
      }
    }
  }

  /// 身份页与输入页切换后重置滚动位置，避免沿用大字登录页底部偏移而藏住当前账号。
  private var authenticated: Bool {
    if case .authenticated = manager.state { return true }
    return false
  }

  /// 是否显示连接/认证表单层（未登录，或用户正在从设置页切换服务）。
  private var showingEntryForm: Bool {
    !authenticated || model.isSwitchingServer
  }

  /// 标题只反映真实可用的入口，不把此基础阶段命名为完整首页。
  private var title: String {
    if !model.isSwitchingServer, case .authenticated = manager.state { return "" }
    switch model.form {
    case .connection: return L10n.text("连接服务")
    case .login: return L10n.text("登录")
    case .initialization: return L10n.text("首次设置")
    }
  }

  /// 极简编排式品牌页眉：去发光与去厚重图标盒，使用纯矢量 LaunchMark 徽标配左对齐大标题，聚焦连接与登录表单主体。
  private var brand: some View {
    Section {
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 10) {
          Image("LaunchMark")
            .resizable()
            .scaledToFit()
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)

          Text("MoviePilot")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.90))
        }

        VStack(alignment: .leading, spacing: 6) {
          Text(title)
            .font(.system(size: 32, weight: .bold))
            .tracking(-0.5)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)

          if model.form == .connection {
            Text(L10n.text("你的媒体世界，随时连接。"))
              .font(.subheadline)
              .foregroundStyle(.primary.opacity(0.60))
          } else if let addressText = model.selected?.address.url.absoluteString {
            Button {
              model.changeServer()
            } label: {
              HStack(spacing: 8) {
                Circle()
                  .fill(NativeTheme.success)
                  .frame(width: 7, height: 7)
                Text(addressText)
                  .font(.caption.monospaced().weight(.medium))
                  .foregroundStyle(.primary.opacity(0.88))
                  .lineLimit(1)
                  .truncationMode(.middle)
                  .accessibilityIdentifier("native-v2-server")
                Image(systemName: "arrow.triangle.2.circlepath")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(.primary.opacity(0.52))
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 7)
              .background {
                Capsule()
                  .fill(NativeTheme.chipFill)
                  .overlay {
                    Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
                  }
              }
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 4)
      .padding(.top, 10)
      .padding(.bottom, 6)
    }
    .listRowBackground(Color.clear).listRowSeparator(.hidden)
    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
  }

  /// 紧凑连接页：与登录页保持一致的横排品牌页眉、单张输入卡与语义次按钮，保留原生左滑删除已保存服务。
  private var connectionScreen: some View {
    ScrollViewReader { scroll in
      List {
        Section {
          connectionHeader
            .id("native-v2-top")
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(
              EdgeInsets(top: model.saved.isEmpty ? 28 : 10, leading: 20, bottom: 0, trailing: 20))

          if model.messageKey != nil || model.busy {
            loginStatusArea
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .listRowInsets(EdgeInsets(top: 18, leading: 20, bottom: 0, trailing: 20))
          }

          connectionAddressCard
            .onAppear { discovery.start() }
            .onDisappear { discovery.stop() }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 24, leading: 20, bottom: 0, trailing: 20))

          ForEach(discovery.addresses.keys.sorted(), id: \.self) { name in
            if let url = discovery.addresses[name] {
              Button {
                model.address = url
                focused = nil
              } label: {
                CinematicPanel(padding: 13, cornerRadius: 18, showsShadow: false) {
                  HStack(spacing: 12) {
                    Image(systemName: "wifi").foregroundStyle(appearance.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                      Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                      Text(url).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(
                      systemName: model.address == url ? "checkmark.circle.fill" : "arrow.up.left"
                    )
                    .foregroundStyle(appearance.accentColor)
                  }
                }
              }
              .buttonStyle(.plain)
              .disabled(model.busy)
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 0, trailing: 20))
            }
          }

          connectionActionsArea
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))

          if model.hasActiveCloudflareSession || model.cloudflareChallengeDetected
            || model.cloudflareAuthenticating
          {
            loginCloudflareStrip
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 0, trailing: 20))
          }

          Text(L10n.text("支持 HTTPS、局域网地址和部署子路径。"))
            .font(.caption)
            .foregroundStyle(.secondary.opacity(0.85))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 14, leading: 24, bottom: 6, trailing: 24))
        }

        if !model.saved.isEmpty {
          Section {
            ForEach(model.saved, id: \.id) { instance in
              savedServerRow(instance)
            }
          } header: {
            HStack(spacing: 6) {
              Text(L10n.text("已保存的服务"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
              Text("\(model.saved.count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(NativeTheme.chipFill, in: Capsule())
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .textCase(nil)
          }
          .listRowSeparator(.hidden)
          .disabled(model.busy)
        }
      }
      .listStyle(.plain)
      .scrollContentBackground(.hidden)
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)
      .environment(\.defaultMinListHeaderHeight, 1)
      .frame(maxWidth: 480)
      .frame(maxWidth: .infinity)
      .onChange(of: authenticated) { _ in
        if showingEntryForm { scroll.scrollTo("native-v2-top", anchor: .top) }
      }
      .onChange(of: model.form) { _ in
        if showingEntryForm { scroll.scrollTo("native-v2-top", anchor: .top) }
      }
    }
  }

  /// 紧凑连接页眉：与登录页保持同一视觉重心，用徽标 + 标题 + 副标题 + 一句说明收拢顶部空间。
  private var connectionHeader: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 13) {
        Image("LaunchMark")
          .resizable()
          .scaledToFit()
          .frame(width: 44, height: 44)
          .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 2) {
          Text(L10n.text("连接服务"))
            .font(.title.weight(.bold))
            .tracking(-0.4)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)

          Text("MoviePilot")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        }
      }

      Text(L10n.text("你的媒体世界，随时连接。"))
        .font(.subheadline)
        .foregroundStyle(.secondary.opacity(0.9))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// 连接页单张地址输入卡片：支持清除与未带协议头时的快捷补全。
  private var connectionAddressCard: some View {
    CinematicPanel(padding: 0, cornerRadius: 22, showsShadow: false) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 14) {
          Image(systemName: "link")
            .font(.body.weight(.medium))
            .foregroundStyle(focused == .address ? appearance.accentColor : .secondary)
            .frame(width: 24)
            .accessibilityHidden(true)
          HStack(spacing: 8) {
            TextField(
              L10n.text("MoviePilot 服务地址"), text: $model.address,
              prompt: fieldPrompt("MoviePilot 服务地址")
            )
            .font(.body)
            .keyboardType(.URL).textInputAutocapitalization(.never)
            .autocorrectionDisabled().submitLabel(.go).focused($focused, equals: .address)
            .accessibilityIdentifier("native-v2-address")
            .onSubmit {
              focused = nil
              model.connectAddress()
            }
            if !model.address.isEmpty {
              Button {
                model.address = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
                  .font(.system(size: 18))
                  .frame(width: 44, height: 44).contentShape(Rectangle())
              }
              .buttonStyle(.plain).foregroundStyle(.secondary)
              .accessibilityLabel(L10n.text("清除地址"))
              .accessibilityIdentifier("native-v2-clear-address")
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 56)
        .padding(.horizontal, 18)
        .padding(.vertical, 5)

        if !model.address.lowercased().hasPrefix("http://")
          && !model.address.lowercased().hasPrefix("https://")
        {
          CinematicFormDivider()
          HStack(spacing: 8) {
            Text(L10n.text("快捷前缀"))
              .font(.caption.weight(.medium))
              .foregroundStyle(.secondary)
            ForEach(["https://", "http://"], id: \.self) { prefix in
              Button {
                model.address = prefix + model.address
                focused = .address
              } label: {
                Text(prefix)
                  .font(.caption.monospaced().weight(.semibold))
                  .foregroundStyle(appearance.accentColor)
                  .padding(.horizontal, 12)
                  .padding(.vertical, 7)
                  .background {
                    Capsule()
                      .fill(appearance.accentColor.opacity(colorScheme == .light ? 0.13 : 0.18))
                      .overlay {
                        Capsule().strokeBorder(
                          appearance.accentColor.opacity(0.36), lineWidth: 0.75)
                      }
                  }
                  .frame(minHeight: 44)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 18)
          .padding(.vertical, 11)
        }
      }
    }
    .disabled(model.busy)
  }

  /// 连接主按钮与可选 Cloudflare Access 暖琥珀色次按钮。
  private var connectionActionsArea: some View {
    VStack(spacing: 12) {
      CinematicGlassGroup {
        primary(
          "连接",
          id: "native-v2-connect",
          disabled: model.address.isEmpty || model.busy,
          height: 52
        ) {
          model.connectAddress()
        }
      }

      if model.resolvedCloudflareTargetAddress != nil || model.cloudflareChallengeDetected {
        CinematicGlassGroup {
          cloudflareSecondaryButton
        }
      }
    }
  }

  /// 紧凑已保存服务卡片行，保留原生左滑删除操作与完整 URL 展示。
  private func savedServerRow(_ instance: SavedInstance) -> some View {
    let host = instance.address.url.host ?? instance.address.url.absoluteString
    let isSelected = model.selected?.id == instance.id
    return Button {
      model.connect(instance)
    } label: {
      CinematicPanel(padding: 13, cornerRadius: 18, showsShadow: false) {
        HStack(spacing: 12) {
          ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(
                (isSelected ? NativeTheme.success : appearance.accentColor)
                  .opacity(colorScheme == .light ? 0.12 : 0.17)
              )
              .frame(width: 36, height: 36)
            Image(systemName: "server.rack")
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(isSelected ? NativeTheme.success : appearance.accentColor)
          }
          .accessibilityHidden(true)

          VStack(alignment: .leading, spacing: 2) {
            Text(host)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            Text(instance.address.url.absoluteString)
              .font(.caption.monospaced())
              .foregroundStyle(.secondary)
              .lineLimit(2)
              .truncationMode(.middle)
          }
          Spacer(minLength: 8)
          if isSelected {
            Image(systemName: "checkmark.circle.fill")
              .font(.body)
              .foregroundStyle(NativeTheme.success)
              .accessibilityLabel(L10n.text("当前服务"))
          } else {
            Image(systemName: "chevron.right")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary.opacity(0.75))
              .accessibilityHidden(true)
          }
        }
      }
    }
    .buttonStyle(.plain)
    .listRowBackground(Color.clear)
    .listRowSeparator(.hidden)
    .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
    .accessibilityLabel(
      isSelected ? "\(host)，\(L10n.text("当前服务"))" : "\(L10n.text("连接服务")) \(host)"
    )
    .accessibilityIdentifier("native-v2-saved-\(instance.address.url.absoluteString)")
    .swipeActions(allowsFullSwipe: false) {
      Button(L10n.text("删除"), role: .destructive) { pendingForget = instance }
    }
  }

  /// 极简居中主视觉登录页：上半区以无框通透的 MoviePilot 品牌图标、标题标语与轻盈实例胶囊自然承托视觉重心，下方紧接凭据卡片与操作区。
  private var loginScreen: some View {
    GeometryReader { proxy in
      let isCompactHeight = proxy.size.height < 720
      ZStack(alignment: .top) {
        loginHeroAmbientBackdrop(compact: isCompactHeight)

        ScrollViewReader { scroll in
          ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .center, spacing: 0) {
              loginHeroHeader(compact: isCompactHeight)
                .id("native-v2-top")
                .padding(.top, isCompactHeight ? 10 : 28)

              if model.messageKey != nil || model.busy {
                loginStatusArea
                  .padding(.top, 18)
              }

              loginCredentialCard
                .padding(.top, isCompactHeight ? 20 : 28)

              loginPreferenceStrip
                .padding(.top, 12)

              loginActionsArea
                .padding(.top, 16)

              if model.hasActiveCloudflareSession || model.cloudflareChallengeDetected
                || model.cloudflareAuthenticating
              {
                loginCloudflareStrip
                  .padding(.top, 14)
              }

              Text(L10n.text("密码仅在本机安全保存，验证码不会保存。"))
                .font(.caption)
                .foregroundStyle(.secondary.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 16)
                .padding(.horizontal, 4)

              Spacer(minLength: 24)
            }
            .frame(maxWidth: 440, alignment: .center)
            .frame(
              minHeight: proxy.size.height.isFinite ? max(proxy.size.height - 20, 0) : 0,
              alignment: .top
            )
            .padding(.horizontal, 22)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
          }
          .scrollDismissesKeyboard(.interactively)
          .onChange(of: authenticated) { _ in
            if showingEntryForm { scroll.scrollTo("native-v2-top", anchor: .top) }
          }
          .onChange(of: model.form) { _ in
            if showingEntryForm { scroll.scrollTo("native-v2-top", anchor: .top) }
          }
        }
      }
    }
  }

  /// 极简顶部柔和氛围光：自然延伸至状态栏后方，衬托品牌图标的通透层次，无任何多余线条或框体。
  private func loginHeroAmbientBackdrop(compact: Bool) -> some View {
    let height: CGFloat = compact ? 230 : 300
    let accent = appearance.accentColor
    return RadialGradient(
      stops: [
        .init(color: accent.opacity(colorScheme == .light ? 0.14 : 0.24), location: 0.0),
        .init(color: accent.opacity(colorScheme == .light ? 0.05 : 0.08), location: 0.52),
        .init(color: Color.clear, location: 1.0),
      ],
      center: UnitPoint(x: 0.5, y: 0.26),
      startRadius: 10,
      endRadius: compact ? 180 : 240
    )
    .frame(maxWidth: .infinity)
    .frame(height: height)
    .ignoresSafeArea(edges: .top)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  /// 极简登录页眉：直接呈现无灰底遮罩的明亮 LaunchMark 矢量标志、居中品牌标题、一句标语与轻盈实例胶囊。
  private func loginHeroHeader(compact: Bool) -> some View {
    let logoSize: CGFloat = compact ? 70 : 86
    let accent = appearance.accentColor

    return VStack(spacing: compact ? 12 : 16) {
      ZStack {
        Circle()
          .fill(
            RadialGradient(
              colors: [
                accent.opacity(colorScheme == .light ? 0.22 : 0.34),
                accent.opacity(colorScheme == .light ? 0.06 : 0.10),
                Color.clear,
              ],
              center: .center,
              startRadius: 6,
              endRadius: logoSize * 0.85
            )
          )
          .frame(width: logoSize * 1.7, height: logoSize * 1.7)

        Image("LaunchMark")
          .resizable()
          .scaledToFit()
          .frame(width: logoSize, height: logoSize)
          .brightness(colorScheme == .light ? 0.02 : 0.06)
          .saturation(1.08)
          .shadow(
            color: accent.opacity(colorScheme == .light ? 0.22 : 0.38),
            radius: 18,
            x: 0,
            y: 6
          )
      }
      .frame(width: logoSize, height: logoSize)
      .accessibilityHidden(true)

      VStack(spacing: 6) {
        Text("MoviePilot")
          .font(.system(size: compact ? 26 : 30, weight: .bold))
          .tracking(-0.5)
          .foregroundStyle(.primary)
          .accessibilityAddTraits(.isHeader)

        Text(L10n.text("你的媒体世界，随时连接。"))
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }

      if let addressText = model.selected?.address.url.absoluteString {
        loginServerPill(addressText: addressText)
          .padding(.top, 2)
      }
    }
    .frame(maxWidth: .infinity)
  }

  /// 轻盈单行实例地址胶囊：以状态圆点、等宽完整地址与切换图标直达服务切换，不额外叠加厚重卡片。
  private func loginServerPill(addressText: String) -> some View {
    let statusTint: Color =
      model.cloudflareChallengeDetected
      ? NativeTheme.warning
      : (model.busy ? appearance.accentColor : NativeTheme.success)

    return Button {
      model.changeServer()
    } label: {
      HStack(spacing: 8) {
        if model.busy {
          ProgressView()
            .controlSize(.mini)
            .tint(statusTint)
        } else {
          Circle()
            .fill(statusTint)
            .frame(width: 7, height: 7)
        }

        Text(addressText)
          .font(.footnote.monospaced().weight(.medium))
          .foregroundStyle(.primary.opacity(0.90))
          .lineLimit(1)
          .truncationMode(.middle)
          .accessibilityIdentifier("native-v2-server")

        Image(systemName: "arrow.triangle.2.circlepath")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .background {
        Capsule()
          .fill(NativeTheme.chipFill)
          .overlay {
            Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
          }
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  /// 紧凑内联提示与连接进度条，仅在有反馈或请求进行时出现。
  private var loginStatusArea: some View {
    VStack(spacing: 8) {
      if let message = model.messageKey {
        HStack(spacing: 10) {
          Image(systemName: "info.circle.fill")
            .font(.subheadline)
            .foregroundStyle(appearance.accentColor)
            .accessibilityHidden(true)
          Text(L10n.text(message))
            .font(.footnote)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .accessibilityIdentifier("native-v2-message")
            .accessibilityAddTraits(.updatesFrequently)
          Spacer(minLength: 4)
          if case .failed(_, .api) = manager.state, let selected = model.selected {
            Button(L10n.text("重试连接")) {
              model.connect(selected)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(appearance.accentColor)
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-v2-retry")
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(NativeTheme.chipFill)
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
            }
        }
      }

      if showsSelfSignedCertHint {
        HStack(alignment: .top, spacing: 10) {
          Image(systemName: "lock.trianglebadge.exclamationmark.fill")
            .font(.subheadline)
            .foregroundStyle(NativeTheme.warning)
            .padding(.top, 1)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text("HTTPS 证书不受系统信任"))
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.primary)
            Text(
              L10n.text(
                "若使用 NAS 自签名证书，请先在 iOS「设置 → 通用 → VPN 与设备管理」安装描述文件并在「关于本机 → 证书信任设置」中启用完全信任；或改用受信任的反向代理 HTTPS 证书。"
              )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(NativeTheme.warning.opacity(colorScheme == .light ? 0.10 : 0.14))
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(NativeTheme.warning.opacity(0.30), lineWidth: 0.7)
            }
        }
        .accessibilityIdentifier("native-v2-self-signed-cert-hint")
      }

      if model.busy {
        HStack(spacing: 10) {
          ProgressView()
            .controlSize(.small)
          Text(L10n.text("正在连接…"))
            .font(.footnote)
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(NativeTheme.chipFill)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-v2-progress")
      }
    }
  }

  /// 登录页单张凭据卡片：用户名、密码与按需出现的二次验证码，保留舒适的触控行高与呼吸感。
  private var loginCredentialCard: some View {
    CinematicPanel(padding: 0, cornerRadius: 22, showsShadow: false) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 14) {
          Image(systemName: "person")
            .font(.body.weight(.medium))
            .foregroundStyle(focused == .username ? appearance.accentColor : .secondary)
            .frame(width: 24)
            .accessibilityHidden(true)
          TextField(L10n.text("用户名"), text: $model.username, prompt: fieldPrompt("用户名"))
            .font(.body)
            .textContentType(.username).textInputAutocapitalization(.never)
            .autocorrectionDisabled().disabled(model.fixedUsername)
            .focused($focused, equals: .username).submitLabel(.next)
            .onSubmit { focused = .password }
            .accessibilityIdentifier("native-v2-username")
        }
        .frame(minHeight: 56)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)

        CinematicFormDivider()

        compactPasswordField(
          "密码", text: $model.password, field: .password, id: "native-v2-password")

        if model.needsOTP {
          CinematicFormDivider()
          HStack(spacing: 14) {
            Image(systemName: "lock.shield")
              .font(.body.weight(.medium))
              .foregroundStyle(focused == .otp ? appearance.accentColor : .secondary)
              .frame(width: 24)
              .accessibilityHidden(true)
            TextField(
              L10n.text("身份验证器验证码"), text: $model.otp, prompt: fieldPrompt("身份验证器验证码")
            )
            .font(.body)
            .textContentType(.oneTimeCode).keyboardType(.numberPad)
            .focused($focused, equals: .otp)
            .accessibilityIdentifier("native-v2-otp")
          }
          .frame(minHeight: 56)
          .padding(.horizontal, 18)
          .padding(.vertical, 6)
        }
      }
    }
    .disabled(model.busy)
  }

  /// 紧凑偏好行：默认单行并排，超大字号或宽文案自动折行为双行以避免截断。
  private var loginPreferenceStrip: some View {
    let sessionToggle = Toggle(
      L10n.text("保持登录"),
      isOn: Binding(get: { model.rememberSession }, set: { model.setRememberSession($0) })
    )
    .toggleStyle(CompactLoginCheckToggleStyle(accent: appearance.accentColor))
    .accessibilityIdentifier("native-v2-remember-session")

    let passwordToggle = Toggle(
      L10n.text("记住账号密码"),
      isOn: Binding(get: { model.rememberCredentials }, set: { model.setRememberCredentials($0) })
    )
    .toggleStyle(CompactLoginCheckToggleStyle(accent: appearance.accentColor))
    .accessibilityIdentifier("native-v2-remember-password")

    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 22) {
        sessionToggle
        passwordToggle
        Spacer(minLength: 0)
      }
      VStack(alignment: .leading, spacing: 2) {
        sessionToggle
        passwordToggle
      }
    }
    .padding(.horizontal, 6)
    .disabled(model.busy)
  }

  /// 主登录操作与并排次级认证入口（通行密钥 / Cloudflare）。
  private var loginActionsArea: some View {
    VStack(spacing: 14) {
      CinematicGlassGroup {
        let isDisabled = model.username.isEmpty || model.password.isEmpty || model.busy
        primary(
          "登录",
          id: "native-v2-login",
          disabled: isDisabled,
          loading: model.busy && !model.passkeyAuthenticating,
          height: 52
        ) {
          model.login()
        }
      }

      if model.passkeySupported || model.resolvedCloudflareTargetAddress != nil {
        CinematicGlassGroup {
          HStack(spacing: 12) {
            if model.passkeySupported { passkeySecondaryButton }
            if model.resolvedCloudflareTargetAddress != nil { cloudflareSecondaryButton }
          }
        }
      }
    }
  }

  /// 单行 Cloudflare Access 网关授权状态条，仅在已授权或命中拦截时展示。
  private var loginCloudflareStrip: some View {
    HStack(spacing: 10) {
      Image(systemName: "shield.lefthalf.filled")
        .font(.footnote.weight(.medium))
        .foregroundStyle(
          model.hasActiveCloudflareSession ? NativeTheme.success : appearance.accentColor
        )
        .accessibilityHidden(true)

      Text(
        model.hasActiveCloudflareSession
          ? L10n.text("Cloudflare Access 已授权")
          : L10n.text("检测到 Cloudflare Access 验证要求")
      )
      .font(.footnote.weight(.medium))
      .foregroundStyle(model.hasActiveCloudflareSession ? NativeTheme.success : .secondary)
      .lineLimit(1)

      Spacer(minLength: 6)

      if model.cloudflareAuthenticating {
        ProgressView()
          .controlSize(.small)
      } else if model.hasActiveCloudflareSession {
        Button(role: .destructive) {
          model.clearCloudflareAccess()
        } label: {
          Text(L10n.text("清除"))
            .font(.footnote.weight(.medium))
            .foregroundStyle(NativeTheme.danger)
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy || model.cloudflareAuthenticating)
        .accessibilityLabel(L10n.text("清除 Cloudflare Access 授权"))
        .accessibilityIdentifier("native-v2-cf-access-clear")
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 9)
    .background {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(NativeTheme.chipFill)
        .overlay {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
        }
    }
  }

  /// 登录页密码输入行：保留明文切换与舒适的 56pt 行高，避免表单显得拥挤。
  private func compactPasswordField(
    _ title: String, text: Binding<String>, field: Field, id: String
  ) -> some View {
    HStack(spacing: 14) {
      Image(systemName: "lock")
        .font(.body.weight(.medium))
        .foregroundStyle(focused == field ? appearance.accentColor : .secondary)
        .frame(width: 24)
        .accessibilityHidden(true)
      HStack(spacing: 8) {
        Group {
          if showsPassword {
            TextField(L10n.text(title), text: text, prompt: fieldPrompt(title))
          } else {
            SecureField(L10n.text(title), text: text, prompt: fieldPrompt(title))
          }
        }
        .font(.body)
        .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
        .focused($focused, equals: field)
        .submitLabel(model.needsOTP ? .next : .done)
        .onSubmit {
          focused = model.needsOTP ? .otp : nil
        }
        .accessibilityIdentifier(id)
        Button {
          showsPassword.toggle()
        } label: {
          Image(systemName: showsPassword ? "eye.slash" : "eye")
            .font(.system(size: 18))
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(L10n.text(showsPassword ? "隐藏密码" : "显示密码"))
        .accessibilityIdentifier("native-v2-show-password")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(minHeight: 56)
    .padding(.horizontal, 18)
    .padding(.vertical, 6)
  }

  /// 登录与首次创建使用独立字段语义；验证码只在服务端挑战后出现。
  private var authentication: some View {
    Group {
      CinematicFormSection(
        model.form == .initialization ? L10n.text("创建管理员") : nil,
        footer: model.form == .initialization
          ? L10n.text("密码为 6–50 位，至少包含字母、数字、符号中的两类。API Key 仅提交到此服务。") : nil
      ) {
        HStack(spacing: 14) {
          Image(systemName: "person")
            .font(.body.weight(.medium))
            .foregroundStyle(focused == .username ? appearance.accentColor : .secondary)
            .frame(width: 24)
            .accessibilityHidden(true)
          TextField(L10n.text("用户名"), text: $model.username, prompt: fieldPrompt("用户名"))
            .textContentType(.username).textInputAutocapitalization(.never)
            .autocorrectionDisabled().disabled(model.fixedUsername)
            .focused($focused, equals: .username).submitLabel(.next)
            .onSubmit { focused = .password }
            .accessibilityIdentifier("native-v2-username")
        }
        .frame(minHeight: 50)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        CinematicFormDivider()
        passwordField("密码", text: $model.password, field: .password, id: "native-v2-password")
        if model.form == .initialization {
          CinematicFormDivider()
          passwordField(
            "确认密码", text: $model.confirmation, field: .confirmation,
            id: "native-v2-confirmation")
          CinematicFormDivider()
          CinematicFormRow {
            VStack(alignment: .leading, spacing: 8) {
              Text("API Key").font(.caption).foregroundStyle(.secondary)
              HStack {
                Group {
                  if showsAPIKey {
                    TextField("API Key", text: $model.apiKey, prompt: fieldPrompt("API Key"))
                  } else {
                    SecureField("API Key", text: $model.apiKey, prompt: fieldPrompt("API Key"))
                  }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("native-v2-api-key")
                Button {
                  showsAPIKey.toggle()
                } label: {
                  Image(systemName: showsAPIKey ? "eye.slash" : "eye")
                    .font(.system(size: 18))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.text(showsAPIKey ? "隐藏 API Key" : "显示 API Key"))
                .accessibilityIdentifier("native-v2-show-api-key")
                Button {
                  UIPasteboard.general.setItems(
                    [[UTType.utf8PlainText.identifier: model.apiKey]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
                } label: {
                  Image(systemName: "doc.on.doc")
                    .font(.system(size: 18))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.text("复制 API Key"))
                .accessibilityIdentifier("native-v2-copy-api-key")
              }
            }
          }
          CinematicFormDivider()
          CinematicFormRow(symbol: "arrow.clockwise") {
            rowAction("重新生成 API Key", id: "native-v2-regenerate-api-key") {
              model.regenerateKey()
            }
          }
        } else if model.needsOTP {
          CinematicFormDivider()
          HStack(spacing: 14) {
            Image(systemName: "lock.shield")
              .font(.body.weight(.medium))
              .foregroundStyle(focused == .otp ? appearance.accentColor : .secondary)
              .frame(width: 24)
              .accessibilityHidden(true)
            TextField(
              L10n.text("身份验证器验证码"), text: $model.otp, prompt: fieldPrompt("身份验证器验证码")
            )
            .textContentType(.oneTimeCode).keyboardType(.numberPad)
            .focused($focused, equals: .otp)
            .accessibilityIdentifier("native-v2-otp")
          }
          .frame(minHeight: 50)
          .padding(.horizontal, 18)
          .padding(.vertical, 6)
        }
      }
      .disabled(model.busy)
      if model.form == .login {
        CinematicFormSection(
          footer: L10n.text("密码仅在本机安全保存，验证码不会保存。")
        ) {
          CinematicFormRow(symbol: "checkmark.shield") {
            Toggle(
              L10n.text("保持登录"),
              isOn: Binding(
                get: { model.rememberSession }, set: { model.setRememberSession($0) })
            )
            .tint(appearance.accentColor)
            .accessibilityIdentifier("native-v2-remember-session")
          }
          CinematicFormDivider()
          CinematicFormRow(symbol: "key.horizontal") {
            Toggle(
              L10n.text("记住账号密码"),
              isOn: Binding(
                get: { model.rememberCredentials }, set: { model.setRememberCredentials($0) })
            )
            .tint(appearance.accentColor)
            .accessibilityIdentifier("native-v2-remember-password")
          }
        }
        .disabled(model.busy)
      }
      if model.form == .initialization {
        actionSection {
          let isDisabled =
            model.username.isEmpty || model.password.isEmpty || model.confirmation.isEmpty
            || model.apiKey.isEmpty || model.busy
          primary("创建管理员", id: "native-v2-initialize", disabled: isDisabled) {
            model.initialize()
          }
        }
      } else {
        Section {
          CinematicGlassGroup {
            let isDisabled = model.username.isEmpty || model.password.isEmpty || model.busy
            primary(
              "登录",
              id: "native-v2-login",
              disabled: isDisabled,
              loading: model.busy && !model.passkeyAuthenticating
            ) {
              model.login()
            }
          }
          .listRowBackground(Color.clear).listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

          if model.passkeySupported || model.resolvedCloudflareTargetAddress != nil {
            CinematicGlassGroup {
              HStack(spacing: 10) {
                if model.passkeySupported { passkeySecondaryButton }
                if model.resolvedCloudflareTargetAddress != nil { cloudflareSecondaryButton }
              }
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
          }
        }
      }
      if model.hasActiveCloudflareSession || model.cloudflareChallengeDetected
        || model.cloudflareAuthenticating
      {
        cloudflareAccessSection
      }
    }
  }

  /// Cloudflare Access Managed OAuth 网关认证入口：支持一键拉起系统授权会话、查看授权态与清除。
  private var cloudflareAccessSection: some View {
    CinematicFormSection(
      footer: model.cloudflareChallengeDetected
        ? L10n.text("当前服务位于 Cloudflare Access 保护后，请先完成网关授权再连接。")
        : L10n.text("若服务部署在 Cloudflare Access 网关后，可先完成 OAuth 授权；不影响 MoviePilot 账号令牌。")
    ) {
      CinematicFormRow(symbol: "shield.lefthalf.filled") {
        if model.form == .login {
          HStack(spacing: 10) {
            Text(
              model.hasActiveCloudflareSession
                ? L10n.text("Cloudflare Access 已授权")
                : L10n.text("检测到 Cloudflare Access 验证要求")
            )
            .font(.subheadline.weight(.medium))
            .foregroundStyle(model.hasActiveCloudflareSession ? NativeTheme.success : .secondary)
            Spacer(minLength: 8)
            if model.cloudflareAuthenticating { ProgressView() }
          }
        } else {
          Button {
            model.authenticateCloudflareAccess()
          } label: {
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                Text(
                  model.cloudflareAuthenticating
                    ? L10n.text("正在进行 Cloudflare Access 认证…")
                    : (model.hasActiveCloudflareSession
                      ? L10n.text("重新进行 Cloudflare Access 认证")
                      : L10n.text("通过 Cloudflare Access 认证"))
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(
                  model.cloudflareChallengeDetected ? appearance.accentColor : .primary)
                if model.hasActiveCloudflareSession {
                  Text(L10n.text("已获取 Cloudflare Access 网关凭据"))
                    .font(.caption2)
                    .foregroundStyle(NativeTheme.success)
                }
              }
              Spacer(minLength: 8)
              if model.cloudflareAuthenticating {
                ProgressView()
              } else {
                Image(systemName: "arrow.up.forward.app")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(appearance.accentColor)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(
            model.busy || model.cloudflareAuthenticating
              || model.resolvedCloudflareTargetAddress == nil
          )
          .accessibilityIdentifier("native-v2-cf-access-auth")
        }
      }
      if model.hasActiveCloudflareSession {
        CinematicFormDivider()
        CinematicFormRow(symbol: "trash") {
          Button(role: .destructive) {
            model.clearCloudflareAccess()
          } label: {
            Text(L10n.text("清除 Cloudflare Access 授权"))
              .font(.subheadline)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .buttonStyle(.plain)
          .foregroundStyle(NativeTheme.danger)
          .disabled(model.busy || model.cloudflareAuthenticating)
          .accessibilityIdentifier("native-v2-cf-access-clear")
        }
      }
    }
  }

  /// 显式可见性只影响当前草稿；用户可检查手动输入，截图与暂离时默认重新遮盖。
  private func passwordField(
    _ title: String, text: Binding<String>, field: Field, id: String
  ) -> some View {
    HStack(spacing: 14) {
      Image(systemName: "lock")
        .font(.body.weight(.medium))
        .foregroundStyle(focused == field ? appearance.accentColor : .secondary)
        .frame(width: 24)
        .accessibilityHidden(true)
      HStack(spacing: 8) {
        Group {
          if showsPassword {
            TextField(L10n.text(title), text: text, prompt: fieldPrompt(title))
          } else {
            SecureField(L10n.text(title), text: text, prompt: fieldPrompt(title))
          }
        }
        .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
        .focused($focused, equals: field)
        .submitLabel(
          field == .password && (model.form == .initialization || model.needsOTP) ? .next : .done
        )
        .onSubmit {
          focused =
            field == .password
            ? (model.form == .initialization ? .confirmation : (model.needsOTP ? .otp : nil)) : nil
        }
        .accessibilityIdentifier(id)
        if field == .password {
          Button {
            showsPassword.toggle()
          } label: {
            Image(systemName: showsPassword ? "eye.slash" : "eye")
              .font(.system(size: 18))
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
          .accessibilityLabel(L10n.text(showsPassword ? "隐藏密码" : "显示密码"))
          .accessibilityIdentifier("native-v2-show-password")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(minHeight: 50)
    .padding(.horizontal, 18)
    .padding(.vertical, 6)
  }

  /// 换实例、换表单或离开前台后，不继承用户刚刚打开的明文显示选项。
  private func concealSecrets() {
    showsPassword = false
    showsAPIKey = false
    focused = nil
  }

  /// 透底表面上的空字段保持可读；只调整原生 prompt，字段标签与输入语义保持不变。
  private func fieldPrompt(_ key: String) -> Text {
    Text(L10n.text(key)).foregroundColor(.secondary)
  }

  /// 将行内点击区域放进按钮标签，辅助功能边界与实际触控区共同覆盖至少 44pt。
  private func rowAction(
    _ key: String, id: String, role: ButtonRole? = nil, action: @escaping () -> Void
  ) -> some View {
    Button(role: role, action: action) {
      Text(L10n.text(key)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityIdentifier(id)
  }

  /// Cloudflare Access 图标按钮与通行密钥按钮共享登录页的次级认证行，以暖琥珀色区分网关认证语义。
  private var cloudflareSecondaryButton: some View {
    let isDisabled = model.busy || model.cloudflareAuthenticating
    let tint = NativeTheme.warning
    return Button {
      model.authenticateCloudflareAccess()
    } label: {
      HStack(spacing: 6) {
        if model.cloudflareAuthenticating {
          ProgressView().tint(tint)
        } else {
          Image(systemName: "shield.lefthalf.filled")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isDisabled ? Color.primary.opacity(0.42) : tint)
        }
        Text("Cloudflare")
          .font(.footnote.weight(.semibold))
          .lineLimit(1)
          .foregroundStyle(isDisabled ? Color.primary.opacity(0.45) : Color.primary.opacity(0.94))
      }
      .frame(maxWidth: .infinity, minHeight: 46)
      .background {
        Capsule()
          .fill(
            tint.opacity(
              isDisabled
                ? (colorScheme == .light ? 0.06 : 0.08)
                : (colorScheme == .light ? 0.13 : 0.18)
            )
          )
          .overlay {
            Capsule().strokeBorder(
              tint.opacity(
                isDisabled
                  ? (colorScheme == .light ? 0.16 : 0.22)
                  : (colorScheme == .light ? 0.36 : 0.44)
              ),
              lineWidth: 0.85
            )
          }
      }
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(isDisabled || model.resolvedCloudflareTargetAddress == nil)
    .accessibilityIdentifier("native-v2-cf-access-auth")
  }

  /// 次级玻璃胶囊通行密钥登录按钮：使用主题强调色柔光着底，无需填写账号密码即可直接唤起系统通行密钥面板。
  private var passkeySecondaryButton: some View {
    let isDisabled = model.busy || model.cloudflareAuthenticating
    let tint = appearance.accentColor
    return Button {
      focused = nil
      UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
      model.loginWithPasskey()
    } label: {
      HStack(spacing: 6) {
        if model.passkeyAuthenticating {
          ProgressView()
            .tint(tint)
        } else {
          Image(systemName: "person.badge.key.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isDisabled ? Color.primary.opacity(0.42) : tint)
        }
        Text(L10n.text("通行密钥"))
          .font(.footnote.weight(.semibold))
          .lineLimit(1)
          .foregroundStyle(isDisabled ? Color.primary.opacity(0.45) : Color.primary.opacity(0.94))
      }
      .frame(maxWidth: .infinity, minHeight: 46)
      .background {
        Capsule()
          .fill(
            tint.opacity(
              isDisabled
                ? (colorScheme == .light ? 0.06 : 0.08)
                : (colorScheme == .light ? 0.13 : 0.20)
            )
          )
          .overlay {
            Capsule().strokeBorder(
              tint.opacity(
                isDisabled
                  ? (colorScheme == .light ? 0.16 : 0.22)
                  : (colorScheme == .light ? 0.36 : 0.46)
              ),
              lineWidth: 0.85
            )
          }
      }
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(isDisabled)
    .accessibilityIdentifier("native-passkey-login")
  }

  /// 主题强调色渐变胶囊主操作按钮（禁用态转为低饱和通透玻璃胶囊），按当前强调色亮度自动派生高对比前景色，并先收起键盘再提交。
  private func primary(
    _ key: String, id: String, disabled: Bool, loading: Bool = false, height: CGFloat = 52,
    action: @escaping () -> Void
  ) -> some View {
    let activeForeground = NativeTheme.onAccentForeground(
      for: appearance.accentColor, colorScheme: colorScheme)
    return Button {
      focused = nil
      UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
      action()
    } label: {
      HStack(spacing: 8) {
        if loading {
          ProgressView()
            .tint(disabled ? .secondary : activeForeground)
        }
        Text(L10n.text(key))
          .font(.body.weight(.semibold))
          .foregroundStyle(
            disabled ? Color.primary.opacity(0.62) : activeForeground
          )
      }
      .frame(maxWidth: .infinity, minHeight: height)
      .background {
        if disabled {
          Capsule()
            .fill(
              colorScheme == .light
                ? Color.black.opacity(0.06)
                : Color.white.opacity(0.085)
            )
            .overlay {
              Capsule().strokeBorder(
                colorScheme == .light
                  ? Color.black.opacity(0.14)
                  : Color.white.opacity(0.18),
                lineWidth: 0.8)
            }
        } else {
          Capsule()
            .fill(
              LinearGradient(
                colors: [
                  appearance.accentColor,
                  appearance.accentColor.opacity(colorScheme == .light ? 0.88 : 0.82),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
            .overlay {
              Capsule().strokeBorder(activeForeground.opacity(0.24), lineWidth: 0.7)
            }
        }
      }
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .accessibilityIdentifier(id)
  }

  /// 主动作与正文材质分开，避免把 Liquid Glass 叠加进整块表单背景。
  private func actionSection<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    Section {
      CinematicGlassGroup { content() }
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
    }
  }

  /// 换地址在忙碌时仍可取消；从设置切换服务进入连接页时提供左上角返回；语言始终用自身名称，误选后也能找回。
  @ToolbarContentBuilder
  private var toolbar: some ToolbarContent {
    if showingEntryForm, model.form == .connection, authenticated || model.canCancelSwitchServer {
      ToolbarItem(placement: .navigationBarLeading) {
        Button {
          model.cancelSwitchServer()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "chevron.left")
              .font(.body.weight(.semibold))
            Text(L10n.text("返回"))
          }
        }
        .tint(.primary)
        .accessibilityLabel(L10n.text("返回"))
        .accessibilityIdentifier("native-v2-cancel-switch")
      }
    } else if showingEntryForm, model.form != .connection {
      ToolbarItem(placement: .navigationBarLeading) {
        Button {
          model.changeServer()
        } label: {
          Image(systemName: "server.rack")
        }
        .tint(.primary)
        .accessibilityLabel(L10n.text("更改地址"))
        .accessibilityIdentifier("native-v2-change-server")
      }
    }
    if showingEntryForm {
      ToolbarItem(placement: .navigationBarTrailing) {
        Menu {
          languageOptions
        } label: {
          Image(systemName: "globe")
        }
        .tint(.primary)
        .accessibilityLabel(L10n.text("语言"))
        .accessibilityIdentifier("native-v2-language")
      }
    }
    if showingEntryForm {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button(L10n.text("完成")) {
          focused = nil
          UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
      }
    }
  }

  /// 登录前系统集成提示横幅（如暂不支持的文件类型、无效链接或需要先完成登录的提示）。
  private func unauthenticatedBannerOverlay(_ message: String) -> some View {
    VStack {
      HStack(spacing: 10) {
        Image(systemName: "info.circle.fill")
          .foregroundStyle(NativeTheme.brand)
        Text(message)
          .font(.footnote)
          .foregroundStyle(.primary)
          .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
        Button {
          routeHub.bannerMessage = nil
        } label: {
          Image(systemName: "xmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("关闭提示"))
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .strokeBorder(.primary.opacity(0.16), lineWidth: 0.7)
      }
      .padding(.horizontal, 16)
      .padding(.top, 56)
      Spacer(minLength: 0)
    }
  }

  /// 未登录状态下最小化本地/外部音频播放时仍提供悬浮迷你控制条，方便随时还原或停止。
  private func unauthenticatedMiniMusicBar(_ state: NativeMiniMusicState) -> some View {
    VStack {
      Spacer(minLength: 0)
      HStack(spacing: 11) {
        Group {
          if let artwork = state.artwork {
            Image(uiImage: artwork).resizable().scaledToFill()
          } else {
            ZStack {
              LinearGradient(
                colors: [NativeTheme.brand.opacity(0.68), NativeTheme.brand.opacity(0.32)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
              Image(systemName: "music.note")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            }
          }
        }
        .frame(width: 38, height: 38)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

        VStack(alignment: .leading, spacing: 2) {
          Text(state.title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
          if !state.subtitle.isEmpty {
            Text(state.subtitle)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Button {
          playbackLauncher.toggleMinimizedPlayPause()
        } label: {
          Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
            .font(.subheadline.weight(.semibold))
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.isPlaying ? L10n.text("暂停播放") : L10n.text("继续播放"))

        Button {
          playbackLauncher.stopMinimizedAudio()
        } label: {
          Image(systemName: "xmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("关闭音乐播放"))
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .strokeBorder(.primary.opacity(0.16), lineWidth: 0.7)
      }
      .contentShape(Rectangle())
      .onTapGesture {
        playbackLauncher.expandMinimizedAudio()
      }
      .frame(maxWidth: 520)
      .padding(.horizontal, 16)
      .padding(.bottom, 14)
    }
    .frame(maxWidth: .infinity)
  }

  /// 登录前工具栏和登录后账号页提供同一组系统语言选项。
  private var languageOptions: some View {
    ForEach(AppLanguage.allCases, id: \.self) { language in
      Button {
        model.selectLanguage(language)
      } label: {
        if model.language == language {
          Label(language.title, systemImage: "checkmark")
        } else {
          Text(language.title)
        }
      }
    }
  }

  /// 当 HTTPS 连接以不可用失败时，通过默认系统证书校验区分自签名/不受信任证书错误（`-1202` 等）并给出本地引导提示。
  private func evaluateSelfSignedCertificateFailureIfNeeded() {
    certProbeTask?.cancel()
    guard !model.busy else { return }
    let targetURL: URL? = {
      if case .failed(let instance, .api(.unavailable)) = manager.state,
        instance.address.url.scheme?.lowercased() == "https"
      {
        return instance.address.url
      }
      if model.messageKey == "无法连接服务，请重试或更改地址。",
        let raw = URL(string: model.address.trimmingCharacters(in: .whitespacesAndNewlines)),
        raw.scheme?.lowercased() == "https"
      {
        return raw
      }
      return nil
    }()
    guard let targetURL else {
      showsSelfSignedCertHint = false
      return
    }
    certProbeTask = Task { @MainActor in
      var request = URLRequest(url: targetURL)
      request.httpMethod = "HEAD"
      request.timeoutInterval = 5
      do {
        _ = try await URLSession.shared.data(for: request)
        guard !Task.isCancelled else { return }
        showsSelfSignedCertHint = false
      } catch let urlError as URLError {
        guard !Task.isCancelled else { return }
        let certErrorCodes: Set<URLError.Code> = [
          .serverCertificateUntrusted,
          .serverCertificateHasUnknownRoot,
          .serverCertificateHasBadDate,
          .serverCertificateNotYetValid,
          .secureConnectionFailed,
        ]
        showsSelfSignedCertHint =
          certErrorCodes.contains(urlError.code)
          || urlError.errorCode == NSURLErrorServerCertificateUntrusted
      } catch {
        guard !Task.isCancelled else { return }
        let nsError = error as NSError
        showsSelfSignedCertHint =
          nsError.domain == NSURLErrorDomain
          && nsError.code == NSURLErrorServerCertificateUntrusted
      }
    }
  }
}

/// 紧凑勾选开关样式：以勾选框替代完整设置行开关，压缩登录页纵向高度，同时保留原生开关辅助功能语义。
private struct CompactLoginCheckToggleStyle: ToggleStyle {
  let accent: Color
  @Environment(\.colorScheme) private var colorScheme

  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack(spacing: 8) {
        ZStack {
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(configuration.isOn ? accent : Color.clear)
            .frame(width: 20, height: 20)
            .overlay {
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                  configuration.isOn
                    ? accent
                    : (colorScheme == .light
                      ? Color.black.opacity(0.28) : Color.white.opacity(0.32)),
                  lineWidth: 1.4
                )
            }
          if configuration.isOn {
            Image(systemName: "checkmark")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(.white)
          }
        }
        configuration.label
          .font(.subheadline)
          .foregroundStyle(.primary.opacity(0.86))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityRepresentation {
      Toggle(isOn: configuration.$isOn) {
        configuration.label
      }
    }
  }
}

/// 连接表单只浏览 MoviePilot 发布的服务。结果仅供用户选择，不主动连接或传输凭据。
@MainActor
private final class NativeServerDiscovery: NSObject, ObservableObject,
  @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate
{
  @Published private(set) var addresses: [String: String] = [:]
  private var browser: NetServiceBrowser?
  private var services: [String: NetService] = [:]

  /// 浏览和解析都驻留主线程，离开连接页后忽略迟到的回调。
  func start() {
    guard browser == nil else { return }
    let current = NetServiceBrowser()
    browser = current
    current.delegate = self
    current.searchForServices(ofType: "_moviepilot._tcp.", inDomain: "local.")
  }

  /// 页面退出时撤销所有解析任务，切换网络不会复用陈旧的地址。
  func stop() {
    browser?.delegate = nil
    browser?.stop()
    browser = nil
    for service in services.values {
      service.delegate = nil
      service.stop()
    }
    services.removeAll()
    addresses.removeAll()
  }

  /// 以实例名区分局域网内的多个广播。
  func netServiceBrowser(
    _ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool
  ) {
    guard browser === self.browser else { return }
    services[service.name]?.stop()
    services[service.name] = service
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  /// 撤销广播时同步移除该行及尚未完成的解析。
  func netServiceBrowser(
    _ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool
  ) {
    guard browser === self.browser else { return }
    services.removeValue(forKey: service.name)?.stop()
    addresses.removeValue(forKey: service.name)
  }

  /// 后端按网卡发布 IPv4 地址，按实际端口展示数值地址。
  func netServiceDidResolveAddress(_ sender: NetService) {
    guard services[sender.name] === sender, (1...65535).contains(sender.port) else { return }
    for data in sender.addresses ?? [] where data.count >= MemoryLayout<sockaddr_in>.size {
      var address = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
      guard address.sin_family == AF_INET else { continue }
      var host = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      guard inet_ntop(AF_INET, &address.sin_addr, &host, socklen_t(INET_ADDRSTRLEN)) != nil else {
        continue
      }
      let ip = String(
        decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
      addresses[sender.name] = "http://\(ip):\(sender.port)"
      return
    }
  }
}
