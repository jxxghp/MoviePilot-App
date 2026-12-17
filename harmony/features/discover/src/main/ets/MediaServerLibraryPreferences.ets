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
  private static key(account: string, library: MpMediaServerLibrary): string {
    const digest = cryptoFramework.createMd('SHA256');
    digest.updateSync({ data: new util.TextEncoder().encodeInto(
      JSON.stringify([account, library.serverName, library.id])
    ) });
    return Array.from(digest.digestSync().data)
      .map((value: number) => value.toString(16).padStart(2, '0')).join('');
  }

  /** 读取已有选择，兼容新安装和无效的本机记录。 */
  static restore(
    context: common.Context | undefined, account: string, library: MpMediaServerLibrary
  ): MediaServerLibraryPreferences {
    const fallback: MediaServerLibraryPreferences = { sort: 'DateCreated', genre: '' };
    if (!context || !account) { return fallback; }
    try {
      const storage = preferences.getPreferencesSync(context, { name: 'mp_media_library_preferences_v1' });
      const raw = storage.getSync(MediaServerLibraryPreferenceStore.key(account, library), '');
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
      storage.putSync(MediaServerLibraryPreferenceStore.key(account, library), JSON.stringify(value));
      await storage.flush();
    } catch { /* 本机偏好存储不可用时继续浏览。 */ }
  }
}
