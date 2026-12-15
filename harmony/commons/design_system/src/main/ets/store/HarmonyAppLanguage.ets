import i18n from '@ohos.i18n';
import { moviePilotStringResources } from './GeneratedStringResources';

/** 原生语言选择器的稳定标识、自称和短标签。 */
export interface HarmonyLocaleOption {
  code: string;
  label: string;
  shortLabel: string;
}

export const HARMONY_LOCALE_OPTIONS: HarmonyLocaleOption[] = [
  { code: 'zh-CN', label: '简体中文', shortLabel: '简体' },
  { code: 'zh-TW', label: '繁體中文', shortLabel: '繁體' },
  { code: 'en-US', label: 'English', shortLabel: 'EN' }
];

/** 读取系统首选语言顺序，供未设置语言的实例回退。 */
export function harmonySystemLanguages(fallback: string = ''): string[] {
  try {
    return i18n.System.getPreferredLanguageList();
  } catch {
    return [fallback];
  }
}

/** 返回受支持的选项，用于显示已有表单右侧的值。 */
export function harmonyLocaleOption(code: string): HarmonyLocaleOption {
  return HARMONY_LOCALE_OPTIONS.find((option: HarmonyLocaleOption) => option.code === code)
    ?? HARMONY_LOCALE_OPTIONS[0];
}

/** 通过窗口的资源管理器读取已选语言，避免改变系统或其他应用的语言。 */
export function harmonyText(locale: string, uiContext: UIContext, key: string, ...args: (string | number)[]): string {
  const name = moviePilotStringResources.get(key);
  const manager = uiContext.getHostContext()?.resourceManager;
  if (!name || !manager) { return key; }
  try {
    const configuration = manager.getOverrideConfiguration();
    configuration.locale = locale.replace('-', '_');
    return manager.getOverrideResourceManager(configuration).getStringByNameSync(name, ...args);
  } catch {
    return key;
  }
}
