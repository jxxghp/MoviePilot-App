import { userChannels, userCategories, userFeatures } from '@moviepilot/core_rust_bridge';

/** 单个用户权限大类的展示元数据。 */
export interface UserPermissionCategoryMeta {
  key: string;
  title: string;
  summary: string;
  symbolName: string;
  tintHex: string;
}

/** 单个权限快捷预设定义。 */
export interface UserPermissionPresetOption {
  id: string;
  title: string;
  summary: string;
}

/** 用户权限实时计数摘要。 */
export interface UserPermissionCounts {
  enabledCategories: number;
  totalCategories: number;
  enabledFeatures: number;
  totalFeatures: number;
}

/** 常用普通成员权限快捷预设列表。 */
export const USER_PERMISSION_PRESETS: UserPermissionPresetOption[] = [
  { id: 'libraryOnly', title: '仅媒体库', summary: '仅观影与片库浏览' },
  { id: 'standard', title: '标准成员', summary: '发现、订阅与媒体库' },
  { id: 'full', title: '全部常用', summary: '开放全部非管理模块' }
];

/** 查询权限大类的说明、鸿蒙系统符号名与语义色。 */
export function userPermissionCategoryMeta(key: string, fallbackTitle?: string): UserPermissionCategoryMeta {
  let title = fallbackTitle ?? key;
  if (!fallbackTitle) {
    for (let i = 0; i < userCategories.length; i++) {
      if (userCategories[i][0] === key) {
        title = userCategories[i][1];
        break;
      }
    }
  }
  if (key === 'discovery') {
    return {
      key,
      title,
      summary: '访问推荐榜单与探索片库',
      symbolName: 'sys.symbol.square_grid_2x2',
      tintHex: '#317AF7'
    };
  }
  if (key === 'search') {
    return {
      key,
      title,
      summary: '检索站点资源并添加下载',
      symbolName: 'sys.symbol.magnifyingglass',
      tintHex: '#32ADE6'
    };
  }
  if (key === 'subscribe') {
    return {
      key,
      title,
      summary: '管理影视、音乐订阅与日历',
      symbolName: 'sys.symbol.bell',
      tintHex: '#7B61FF'
    };
  }
  if (key === 'manage') {
    return {
      key,
      title,
      summary: '工作流、下载、整理、文件与站点',
      symbolName: 'sys.symbol.slider_horizontal_2',
      tintHex: '#F29B38'
    };
  }
  if (key === 'library') {
    return {
      key,
      title,
      summary: '浏览媒体库、收藏与播放',
      symbolName: 'sys.symbol.play_round_rectangle',
      tintHex: '#34C759'
    };
  }
  if (key === 'agent') {
    return {
      key,
      title,
      summary: '使用智能助手对话与任务',
      symbolName: 'sys.symbol.star_fill',
      tintHex: '#E85D9E'
    };
  }
  return {
    key,
    title,
    summary: '控制该模块下的访问能力',
    symbolName: 'sys.symbol.checkmark_shield',
    tintHex: '#317AF7'
  };
}

/** 查询单个细粒度功能的说明文案。 */
export function userPermissionFeatureSummary(key: string): string {
  if (key === 'discovery.recommend') { return '推荐页与榜单内容入口'; }
  if (key === 'discovery.explore') { return '探索页、媒体发现与详情浏览'; }
  if (key === 'search.resource') { return '站点资源搜索与资源结果页'; }
  if (key === 'subscribe.movie') { return '电影订阅列表与热门电影'; }
  if (key === 'subscribe.tv') { return '电视剧订阅列表与热门剧集'; }
  if (key === 'subscribe.music') { return '音乐订阅列表与自动资源搜索'; }
  if (key === 'subscribe.calendar') { return '订阅排期与追剧日历视图'; }
  if (key === 'subscribe.share') { return '订阅分享列表访问'; }
  if (key === 'manage.workflow') { return '工作流列表与分享入口'; }
  if (key === 'manage.downloading') { return '当前下载任务查看与控制'; }
  if (key === 'manage.history') { return '整理历史与入库记录'; }
  if (key === 'manage.filemanager') { return '目录浏览与文件整理管理'; }
  if (key === 'manage.site') { return '站点列表、状态与维护'; }
  return '控制该子功能的访问权限';
}

/** 按当前实例功能策略筛选指定分类下允许编辑的细粒度功能列表。 */
export function visibleUserPermissionFeatures(
  categoryKey: string,
  musicEnabled: boolean,
  resourceSearchEnable: boolean
): string[][] {
  return userFeatures.filter((feature: string[]) =>
    feature[0].startsWith(categoryKey + '.') &&
    (feature[0] !== 'subscribe.music' || musicEnabled) &&
    (feature[0] !== 'search.resource' || resourceSearchEnable) &&
    (resourceSearchEnable || !['manage.site', 'manage.downloading'].includes(feature[0]))
  );
}

/** 计算指定快捷方案对应的可见分类目标状态。 */
export function presetUserCategories(presetId: string, resourceSearchEnable: boolean): Record<string, boolean> {
  const result: Record<string, boolean> = {};
  for (let i = 0; i < userCategories.length; i++) {
    const key = userCategories[i][0];
    if (key === 'search' && !resourceSearchEnable) { continue; }
    if (presetId === 'libraryOnly') {
      result[key] = key === 'library';
    } else if (presetId === 'standard') {
      result[key] = key === 'discovery' || key === 'search' || key === 'subscribe' || key === 'library';
    } else {
      result[key] = true;
    }
  }
  return result;
}

/** 判断当前权限开关状态是否精确匹配某个快捷方案。 */
export function matchingUserPermissionPreset(
  categoryState: (key: string) => boolean,
  featureState: (key: string) => boolean,
  musicEnabled: boolean,
  resourceSearchEnable: boolean
): string {
  for (let i = 0; i < USER_PERMISSION_PRESETS.length; i++) {
    const presetId = USER_PERMISSION_PRESETS[i].id;
    const expected = presetUserCategories(presetId, resourceSearchEnable);
    const keys = Object.keys(expected);
    let matched = true;
    for (let j = 0; j < keys.length; j++) {
      const catKey = keys[j];
      const expectedOn = expected[catKey];
      if (categoryState(catKey) !== expectedOn) {
        matched = false;
        break;
      }
      if (expectedOn) {
        const feats = visibleUserPermissionFeatures(catKey, musicEnabled, resourceSearchEnable);
        for (let k = 0; k < feats.length; k++) {
          if (!featureState(feats[k][0])) {
            matched = false;
            break;
          }
        }
        if (!matched) { break; }
      }
    }
    if (matched) { return presetId; }
  }
  return '';
}

/** 汇总当前已启用的可见分类和细分功能数量。 */
export function computeUserPermissionCounts(
  categoryState: (key: string) => boolean,
  featureState: (key: string) => boolean,
  musicEnabled: boolean,
  resourceSearchEnable: boolean
): UserPermissionCounts {
  let enabledCategories = 0;
  let totalCategories = 0;
  let enabledFeatures = 0;
  let totalFeatures = 0;
  for (let i = 0; i < userCategories.length; i++) {
    const key = userCategories[i][0];
    if (key === 'search' && !resourceSearchEnable) { continue; }
    totalCategories++;
    const isOn = categoryState(key);
    if (isOn) { enabledCategories++; }
    const feats = visibleUserPermissionFeatures(key, musicEnabled, resourceSearchEnable);
    totalFeatures += feats.length;
    if (isOn) {
      for (let j = 0; j < feats.length; j++) {
        if (featureState(feats[j][0])) { enabledFeatures++; }
      }
    }
  }
  return {
    enabledCategories,
    totalCategories,
    enabledFeatures,
    totalFeatures
  };
}

/** 为 #RRGGBB 色值附加 #AARRGGBB 透明度前缀，供鸿蒙 ArkUI 浅色/深色半透明底色使用。 */
export function tintHexWithAlpha(hex: string, alphaHex: string): string {
  const clean = hex.startsWith('#') ? hex.slice(1) : hex;
  if (clean.length === 6) {
    return `#${alphaHex}${clean}`;
  }
  return hex;
}

/** 生成渠道标识折叠摘要。 */
export function formatBoundChannelSummary(profile: Record<string, string>): string {
  const bound: string[] = [];
  for (let i = 0; i < userChannels.length; i++) {
    const key = userChannels[i][0];
    const title = userChannels[i][1];
    const value = (profile[key] ?? '').trim();
    if (value.length > 0) {
      bound.push(title);
    }
  }
  if (bound.length === 0) {
    return '可选 · 关联消息渠道账号';
  }
  if (bound.length > 2) {
    return `已绑定 ${bound.length} 项 · ${bound[0]}、${bound[1]} 等`;
  }
  return `已绑定 ${bound.length} 项 · ${bound.join('、')}`;
}
