import { bundleManager, common } from '@kit.AbilityKit';
import { updateManager } from '@kit.AppGalleryKit';
import { http } from '@kit.NetworkKit';

const STORE_BUNDLE = 'com.moviepilot.client';
const RELEASES = 'https://github.com/jxxghp/MoviePilot-App/releases';
const RELEASE_API = 'https://api.github.com/repos/jxxghp/MoviePilot-App/releases/latest';

/** 当前包名决定渠道，系统提供已安装的版本。 */
export interface HarmonyClientInstallation {
  version: string;
  appGallery: boolean;
}

/** GitHub 可比较平台版本，应用市场直接返回该包名是否有可用更新。 */
export interface HarmonyClientRelease {
  available: boolean;
  version?: string;
  url?: string;
}

/** GitHub 稳定发布元数据仅使用标签和产物文件名。 */
interface PublishedRelease {
  tag_name: string;
  draft: boolean;
  prerelease: boolean;
  assets: PublishedAsset[];
}

/** 发布包名提供鸿蒙的独立版本号。 */
interface PublishedAsset {
  name: string;
}

/** 从已安装包读取真实渠道与版本，读取失败交给界面明确显示。 */
export function harmonyClientInstallation(): HarmonyClientInstallation {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    return { version: info.versionName, appGallery: info.name === STORE_BUNDLE };
  } catch {
    return { version: '', appGallery: false };
  }
}

/** 选择与已安装包对应的固定入口，检查失败时入口仍可操作。 */
export function harmonyClientReleasePage(appGallery: boolean): string {
  return appGallery ? 'store://appgallery.huawei.com/app/detail?id=' + STORE_BUNDLE : RELEASES;
}

/** 只比较稳定版数字版本，不用 GitHub 标签代替鸿蒙独立版本。 */
function versionParts(version: string): number[] {
  if (!/^\d+\.\d+\.\d+$/.test(version)) { return []; }
  const values = version.split('.').map((part: string): number => Number(part));
  return values.every((value: number): boolean => Number.isSafeInteger(value)) ? values : [];
}

/** 比较三段数字，同版本重构从发行详情页查看。 */
function isNewer(candidate: number[], installed: number[]): boolean {
  for (let i = 0; i < candidate.length; i++) {
    if (candidate[i] !== installed[i]) { return candidate[i] > installed[i]; }
  }
  return false;
}

/** 读取当前 GitHub 稳定版的鸿蒙 HAP，签名商店附件不作为侧载版本。 */
export function parseHarmonyClientRelease(json: string, installedVersion: string): HarmonyClientRelease {
  const release = JSON.parse(json) as PublishedRelease;
  const installed = versionParts(installedVersion);
  if (!release || release.draft !== false || release.prerelease !== false ||
    typeof release.tag_name !== 'string' || !release.tag_name.startsWith('v') ||
    versionParts(release.tag_name.slice(1)).length === 0 || !Array.isArray(release.assets) || installed.length === 0) {
    throw new Error('版本信息无效');
  }
  let version = '';
  let latest: number[] = [];
  for (const asset of release.assets) {
    const match = asset && typeof asset.name === 'string'
      ? /^MoviePilot-(\d+\.\d+\.\d+)-harmony-unsigned\.hap$/.exec(asset.name) : null;
    if (!match) { continue; }
    const candidate = versionParts(match[1]);
    if (candidate.length === 0) { continue; }
    if (latest.length === 0 || isNewer(candidate, latest)) {
      version = match[1];
      latest = candidate;
    }
  }
  if (latest.length === 0) { throw new Error('发布未包含鸿蒙 HAP'); }
  return { available: isNewer(latest, installed), version: version, url: RELEASES + '/tag/' + release.tag_name };
}

/** 从所选分发渠道检查更新，公开 GitHub 请求不使用实例凭据或 Cookie。 */
export async function checkHarmonyClientRelease(context: common.UIAbilityContext,
  installed: HarmonyClientInstallation): Promise<HarmonyClientRelease> {
  if (installed.version.length === 0) { throw new Error('当前版本不可用'); }
  if (installed.appGallery) {
    if (!canIUse('SystemCapability.AppGalleryService.Distribution.Update')) { throw new Error('系统更新接口不可用'); }
    const result = await updateManager.checkAppUpdate(context);
    if (result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST) {
      return { available: true };
    }
    if (result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_NOT_EXIST) {
      return { available: false };
    }
    throw new Error('应用市场返回未知结果');
  }

  const client = http.createHttp();
  try {
    const response = await client.request(RELEASE_API, {
      method: http.RequestMethod.GET,
      header: { 'Accept': 'application/vnd.github+json' },
      usingCache: false,
      connectTimeout: 15000,
      readTimeout: 15000,
      maxLimit: 2 * 1024 * 1024,
      expectDataType: http.HttpDataType.STRING
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') { throw new Error('无法读取发布信息'); }
    return parseHarmonyClientRelease(response.result, installed.version);
  } finally {
    client.destroy();
  }
}
