import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { MpMediaServerLibrary } from '@moviepilot/core_rust_bridge';

/** 媒体库当前用户保存的排序和类型筛选。 */
export interface MediaServerLibraryPreferences {
  sort: string;
  genre: string;
}

/** 在本机存储中按实例账号和媒体库隔离浏览偏好。 */
export class MediaServerLibraryPreferenceStore {
  /** 将变长的实例和媒体库标识编码成系统可接受的固定长度偏好键。 */
  private static key(account: string, server: string, libraryId: string): string {
    const digest = cryptoFramework.createMd('SHA256');
    digest.updateSync({ data: new util.TextEncoder().encodeInto(
      JSON.stringify([account, server, libraryId])
    ) });
    return Array.from(digest.digestSync().data)
      .map((value: number) => value.toString(16).padStart(2, '0')).join('');
  }

  /** 读取当前账号在指定服务器的上次分库，空服务器名代表发现页来源。 */
  static selection(context: common.Context | undefined, account: string, server: string): string {
    if (!context || !account) { return ''; }
    try {
      const storage = preferences.getPreferencesSync(context, { name: 'mp_media_library_preferences_v1' });
      const value = storage.getSync(MediaServerLibraryPreferenceStore.key(account, server, '') + '_s', '');
      return typeof value === 'string' ? value : '';
    } catch { return ''; }
  }

  /** 保存用户主动切换的分库或发现页筛选。 */
  static async saveSelection(
    context: common.Context | undefined, account: string, server: string, value: string
  ): Promise<void> {
    if (!context || !account) { return; }
    try {
      const storage = preferences.getPreferencesSync(context, { name: 'mp_media_library_preferences_v1' });
      storage.putSync(MediaServerLibraryPreferenceStore.key(account, server, '') + '_s', value);
      await storage.flush();
    } catch { /* 当前选择仍在页面生效。 */ }
  }

  /** 读取已有选择，兼容新安装和无效的本机记录。 */
  static restore(
    context: common.Context | undefined, account: string, library: MpMediaServerLibrary
  ): MediaServerLibraryPreferences {
    const fallback: MediaServerLibraryPreferences = { sort: 'DateCreated', genre: '' };
    if (!context || !account) { return fallback; }
    try {
      const storage = preferences.getPreferencesSync(context, { name: 'mp_media_library_preferences_v1' });
      const raw = storage.getSync(MediaServerLibraryPreferenceStore.key(account, library.serverName, library.id), '');
      if (typeof raw !== 'string' || !raw) { return fallback; }
      const record = JSON.parse(raw) as MediaServerLibraryPreferences;
      const sorts = ['DateCreated', 'PremiereDate', 'CommunityRating', 'SortName'];
      return {
        sort: sorts.includes(record.sort) ? record.sort : fallback.sort,
        genre: typeof record.genre === 'string' ? record.genre : fallback.genre
      };
    } catch { return fallback; }
  }

  /** 保存选择，持久化失败时当前页面仍使用用户刚选的值。 */
  static async save(
    context: common.Context | undefined, account: string, library: MpMediaServerLibrary,
    value: MediaServerLibraryPreferences
  ): Promise<void> {
    if (!context || !account) { return; }
    try {
      const storage = preferences.getPreferencesSync(context, { name: 'mp_media_library_preferences_v1' });
      storage.putSync(MediaServerLibraryPreferenceStore.key(account, library.serverName, library.id), JSON.stringify(value));
      await storage.flush();
    } catch { /* 本机偏好存储不可用时继续浏览。 */ }
  }
}
