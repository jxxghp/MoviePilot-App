import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/** 手机与智慧屏分别在本机按实例、账号保留最近八个搜索词。 */
export class LocalSearchHistory {
  private prefs?: preferences.Preferences;
  private key: string = '';

  /** 在已登录的页面内绑定本机搜索历史，存储不可用时仍允许搜索。 */
  restore(context: common.Context | undefined, server: string, user: string): string[] {
    this.prefs = undefined;
    this.key = JSON.stringify([server, user]);
    if (!context || !server || !user) { return []; }
    try {
      const prefs = preferences.getPreferencesSync(context, { name: 'media_search_history' });
      const raw = prefs.getSync(this.key, '[]');
      this.prefs = prefs;
      if (typeof raw === 'string') {
        const entries = JSON.parse(raw) as string[];
        return entries.filter((word: string) => typeof word === 'string' && word.length > 0).slice(0, 8);
      }
    } catch { return []; }
    return [];
  }

  /** 去重并更新顺序，空词表示清除当前账号的记录。 */
  save(history: string[], keyword: string): string[] {
    const next = keyword ? history.filter((word: string) => word !== keyword).slice(0, 7) : [];
    if (keyword) { next.unshift(keyword); }
    try {
      if (this.prefs) {
        this.prefs.putSync(this.key, JSON.stringify(next));
        this.prefs.flush().catch(() => {});
      }
    } catch { /* 本次会话仍可使用内存记录。 */ }
    return next;
  }
}
