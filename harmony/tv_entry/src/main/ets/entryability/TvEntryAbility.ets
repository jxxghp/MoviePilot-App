import { PlaybackPreferencesStore } from '@moviepilot/design_system';
import { UIAbility, Want, AbilityConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import {
  MoviePilotRepository,
  MpImageLoader,
  NativeHuksStore,
  harmonyPermissionsUnknown
} from '@moviepilot/core_rust_bridge';

/**
 * MoviePilot 鸿蒙智慧屏（TV）独立 EntryAbility：
 * - 初始化安全存储并恢复已持久化的电视端会话；
 * - 强制横屏沉浸式全屏展示，隐藏状态栏与导航条；
 * - 支持本地调试参数（tv_server / tv_username / tv_password / tv_tab / tv_show_connect）供实机/模拟器验收。
 */
export default class TvEntryAbility extends UIAbility {
  private captureLaunchParams(want: Want): void {
    const params = want.parameters;
    if (!params) { return; }
    const server = typeof params['tv_server'] === 'string' ? String(params['tv_server']) : '';
    const user = typeof params['tv_username'] === 'string' ? String(params['tv_username']) : '';
    const pass = typeof params['tv_password'] === 'string' ? String(params['tv_password']) : '';
    const tab = typeof params['tv_tab'] === 'string' ? String(params['tv_tab']) : '';
    const searchQuery = typeof params['tv_search_query'] === 'string' ? String(params['tv_search_query']) : '';
    const showConnect = params['tv_show_connect'] === true || params['tv_show_connect'] === 'true';
    const openProfile = params['tv_open_profile'] === true || params['tv_open_profile'] === 'true';
    const openFirstDetail = params['tv_open_first_detail'] === true || params['tv_open_first_detail'] === 'true';
    const openFirstSeason = params['tv_open_first_season'] === true || params['tv_open_first_season'] === 'true';
    const openFirstSubSheet = params['tv_open_first_sub_sheet'] === true || params['tv_open_first_sub_sheet'] === 'true';
    if (server.length > 0) { AppStorage.setOrCreate('tv_launch_server', server); }
    if (user.length > 0) { AppStorage.setOrCreate('tv_launch_user', user); }
    if (pass.length > 0) { AppStorage.setOrCreate('tv_launch_pass', pass); }
    if (tab.length > 0) { AppStorage.setOrCreate('tv_launch_tab', tab); }
    AppStorage.setOrCreate('tv_launch_search_query', searchQuery);
    AppStorage.setOrCreate('tv_launch_connect', showConnect);
    AppStorage.setOrCreate('tv_launch_profile', openProfile);
    AppStorage.setOrCreate('tv_launch_first_detail', openFirstDetail);
    AppStorage.setOrCreate('tv_launch_first_season', openFirstSeason);
    AppStorage.setOrCreate('tv_launch_first_sub_sheet', openFirstSubSheet);
  }

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.captureLaunchParams(want);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.captureLaunchParams(want);
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    if (this.context && typeof this.context.cacheDir === 'string' && this.context.cacheDir.length > 0) {
      MpImageLoader.configureDiskCache(this.context.cacheDir);
    }
    const store = NativeHuksStore.shared();
    await store.init(this.context);
    await PlaybackPreferencesStore.init(this.context);
    const activeSess = await store.loadActiveSession();
    if (activeSess && activeSess.serverUrl.length > 0 && activeSess.token.length > 0 && activeSess.keepLogin) {
      MoviePilotRepository.shared().configure(
        activeSess.serverUrl,
        activeSess.token,
        activeSess.userName || 'admin',
        activeSess.isSuperuser,
        activeSess.userAvatar || '',
        harmonyPermissionsUnknown()
      );
    }
    try {
      const win = await windowStage.getMainWindow();
      await win.setWindowLayoutFullScreen(true);
      await win.setWindowSystemBarEnable([]);
      await win.setPreferredOrientation(window.Orientation.LANDSCAPE);
    } catch {
      // 智慧屏真机默认全屏横屏，模拟器忽略不支持的窗口设置即可
    }
    windowStage.loadContent('pages/TvIndex');
  }
}
