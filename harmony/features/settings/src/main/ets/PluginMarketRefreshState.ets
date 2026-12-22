/** 上游插件市场刷新任务（`plugin_market_refresh`）的调度快照。 */
export interface PluginMarketRefreshScheduleSnapshot {
  isRunning: boolean;
  startedAt?: string;
  finishedAt?: string;
  success?: boolean;
  progressStatus?: string;
  errorMessage?: string;
}

/** 单次轮询后的任务状态判定结果。 */
export interface PluginMarketRefreshPollOutcome {
  kind: 'pending' | 'succeeded' | 'failed';
  message: string;
}

/** 上游插件市场刷新任务标识。 */
export const PLUGIN_MARKET_REFRESH_JOB_ID: string = 'plugin_market_refresh';

/** 默认失败文案。 */
export const PLUGIN_MARKET_REFRESH_DEFAULT_FAILURE: string = '上游插件仓库刷新失败，请稍后重试';

/** 超时文案。 */
export const PLUGIN_MARKET_REFRESH_TIMEOUT_MESSAGE: string = '等待上游插件仓库刷新超时，请稍后重试';

/** 将空白字符串归一化为空值，避免后端启动时清空 `finished_at` 被误判为已完成。 */
export function normalizeScheduleToken(value: string | undefined): string | undefined {
  if (value === undefined) { return undefined; }
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

/** 判断调度任务原始状态与进度详情是否处于运行中。 */
export function isSchedulerItemRunning(
  status: string | undefined,
  statusI18n: string | undefined,
  progressEnable: boolean | undefined,
  progressDetailEnable: boolean | undefined,
  progressDetailStatus: string | undefined
): boolean {
  const s = (status ?? '').trim();
  const si = (statusI18n ?? '').trim();
  const ps = (progressDetailStatus ?? '').trim().toLowerCase();
  return s.includes('运行') || si.includes('运行') ||
    s.toLowerCase().includes('running') || si.toLowerCase().includes('running') ||
    progressEnable === true || progressDetailEnable === true || ps === 'running';
}

/** 跟踪 `plugin_market_refresh` 调度任务的运行与终态转换，兼容快速完成、首次执行与失败回传。 */
export class PluginMarketRefreshTracker {
  private readonly previousStartedAt: string | undefined;
  private readonly previousFinishedAt: string | undefined;
  private sawRunning: boolean = false;

  constructor(baseline: PluginMarketRefreshScheduleSnapshot | undefined) {
    this.previousStartedAt = normalizeScheduleToken(baseline?.startedAt);
    this.previousFinishedAt = normalizeScheduleToken(baseline?.finishedAt);
  }

  /** 根据最新轮询快照推进状态机；若任务仍在运行则始终保持等待。 */
  observe(snapshot: PluginMarketRefreshScheduleSnapshot | undefined): PluginMarketRefreshPollOutcome {
    if (!snapshot) {
      return { kind: 'pending', message: '' };
    }
    if (snapshot.isRunning) {
      this.sawRunning = true;
      return { kind: 'pending', message: '' };
    }
    const finishedAt = normalizeScheduleToken(snapshot.finishedAt);
    const startedAt = normalizeScheduleToken(snapshot.startedAt);
    const hasNewFinishedAt = finishedAt !== undefined && finishedAt !== this.previousFinishedAt;
    const hasNewStartedAt = startedAt !== undefined && startedAt !== this.previousStartedAt;
    if (!this.sawRunning && !hasNewFinishedAt && !hasNewStartedAt) {
      return { kind: 'pending', message: '' };
    }
    const progressStatus = normalizeScheduleToken(snapshot.progressStatus)?.toLowerCase();
    if (snapshot.success === false || progressStatus === 'failed') {
      const errorMessage = normalizeScheduleToken(snapshot.errorMessage);
      return {
        kind: 'failed',
        message: errorMessage ?? PLUGIN_MARKET_REFRESH_DEFAULT_FAILURE
      };
    }
    return { kind: 'succeeded', message: '' };
  }
}
