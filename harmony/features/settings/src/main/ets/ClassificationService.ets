import { JSON as StorageJSON } from '@kit.ArkTS';
import { MoviePilotRepository, NativeHttpResponse } from '@moviepilot/core_rust_bridge';
import { ClassificationPolicy, PolicyConflict, PolicyRow, ensurePolicy, policyCount, policyRow, policyRows, policyStrings, policyText, samePolicy } from './ClassificationPolicy';
import { PolicyCatalog } from './ClassificationConditions';

/** 一次完整读取后的编辑依据。 */
export interface PolicySnapshot {
  active: ClassificationPolicy;
  catalog: PolicyCatalog;
  directories: PolicyRow[];
  sources: PolicyRow[];
}

/** 关联实际发送的草稿与校验、分析结果，禁止重复使用。 */
export class PolicyReview {
  readonly issues: string[];
  readonly impact: PolicyRow | null;
  private readonly owner: number;
  private readonly body: string;
  private used: boolean = false;

  /** 只接受同一基线的影响分析，拒绝缺失或越界计数。 */
  constructor(owner: number, draft: ClassificationPolicy, issues: string[], impact: PolicyRow | null) {
    this.owner = owner;
    this.body = draft.publication();
    this.issues = issues;
    this.impact = impact;
    if (impact) {
      const count = policyCount(impact['sample_count']);
      const changed = policyCount(impact['changed_count']);
      ensurePolicy(impact['estimated'] === true && count <= 200 && changed <= count && policyRows(impact['changes']).length <= changed);
      for (const key of ['degraded_count', 'unresolved_count', 'skipped_count']) { policyCount(impact[key]); }
      policyStrings(impact['warnings']);
      if (impact['baseline_revision'] !== draft.revision || impact['candidate_revision'] !== draft.revision + 1) { throw new PolicyConflict(); }
    }
  }

  /** 明确确认后消耗复核，同一修订号的不同策略也不得套用。 */
  consume(owner: number, active: ClassificationPolicy, draft: ClassificationPolicy, restore: ClassificationPolicy | null): void {
    ensurePolicy(!this.used && this.impact !== null && owner === this.owner && this.body === draft.publication() &&
      draft.revision === active.revision && !samePolicy(active.raw, draft.raw), '请重新检查草稿');
    if (restore) { ensurePolicy(restore.revision < active.revision && samePolicy(restore.basedOn(active).raw, draft.raw)); }
    this.used = true;
  }
}

/** 绑定进入页面时的管理员代次。关闭后未完成的读取不能再衔接下一次写入。 */
export class ClassificationService {
  private readonly owner: number;
  private readonly repo: MoviePilotRepository;
  private closed: boolean = false;

  /** 所有请求沿用同一仓库的请求边界。 */
  constructor(repo: MoviePilotRepository, owner: number) {
    this.repo = repo;
    this.owner = owner;
  }

  /** 弹层消失后撤销后续请求。 */
  close(): void { this.closed = true; }

  /** 请求前和接收响应时均核对实例与权限。 */
  private check(): void { ensurePolicy(!this.closed && this.repo.canConfigureSystem(this.owner), '会话已变化，请重新进入'); }

  /** 解包业务响应，完整保留来源 ID 和规则条件包含的大整数。 */
  private async request(path: string[], method: string = 'GET', body: string = '', pairs: string[][] = []): Promise<Object> {
    this.check();
    let reply: NativeHttpResponse;
    if (method === 'POST') { reply = await this.repo.postJson(path, body); }
    else if (method === 'PUT') { reply = await this.repo.putJson(path, body); }
    else if (pairs.length > 0) { reply = await this.repo.getMultiQuery(path, pairs); }
    else { reply = await this.repo.get(path); }
    this.check();
    if (reply.status === 409) { throw new PolicyConflict(); }
    ensurePolicy(reply.status >= 200 && reply.status < 300, '分类请求未完成');
    const options: StorageJSON.ParseOptions = { bigIntMode: StorageJSON.BigIntMode.PARSE_AS_BIGINT };
    const parsed = StorageJSON.parse(reply.body, undefined, options);
    if (parsed === null) { throw new Error('分类响应为空'); }
    const root = policyRow(parsed);
    ensurePolicy(root['success'] === true && root['data'] !== undefined && root['data'] !== null, '服务端未确认操作');
    return root['data'];
  }

  /** 显式请求默认模板，绝不在读取失败时用模板兜底。 */
  async policy(template: boolean = false): Promise<ClassificationPolicy> {
    const raw = await this.request(['media', 'classification', 'policy'], 'GET', '', template ? [['template', 'default']] : []);
    return new ClassificationPolicy(policyRow(raw), template);
  }

  /** 只在值明确为空时按没有目录处理。 */
  private async directories(): Promise<PolicyRow[]> {
    const value = policyRow(await this.request(['system', 'setting', 'Directories']))['value'];
    if (value === null) { return []; }
    return policyRows(value).map((row: PolicyRow) => {
      const result: PolicyRow = { 'name': policyText(row, 'name', true) || '媒体目录' };
      for (const key of ['media_type', 'media_category_id', 'media_category']) { result[key] = policyText(row, key, true); }
      return result;
    });
  }

  /** 完整读取当前策略、字段限制、目录和媒体来源。 */
  async load(): Promise<PolicySnapshot> {
    const active = await this.policy();
    const catalog = new PolicyCatalog(policyRow(await this.request(['media', 'classification', 'fields'])));
    const directories = await this.directories();
    const sources = policyRows(await this.request(['media', 'source'])).filter((row: PolicyRow) => {
      const types = policyStrings(row['media_types'] ?? []);
      return MoviePilotRepository.allowsMediaSource(policyText(row, 'media_source')) &&
        (!types.length || types.some((type: string) => MoviePilotRepository.allowsMediaType(type)));
    });
    return { active: active, catalog: catalog, directories: directories, sources: sources };
  }

  /** 仅展示与当前策略对应的倒序历史记录。 */
  async history(active: ClassificationPolicy): Promise<ClassificationPolicy[]> {
    const result = policyRow(await this.request(['media', 'classification', 'history']));
    if (result['active_revision'] !== active.revision) { throw new PolicyConflict(); }
    const rows = policyRows(result['items']);
    ensurePolicy(rows.length <= 10);
    let last = active.revision;
    return rows.map((row: PolicyRow) => {
      const value = new ClassificationPolicy(row);
      ensurePolicy(value.revision < last);
      last = value.revision;
      return value;
    });
  }

  /** 校验不通过只展示原因，绝不发起分析或写入。 */
  async review(active: ClassificationPolicy, draft: ClassificationPolicy, catalog: PolicyCatalog): Promise<PolicyReview> {
    ensurePolicy(active.revision === draft.revision && !samePolicy(active.raw, draft.raw));
    ensurePolicy(MoviePilotRepository.allowsMediaType('音乐') || draft.preservesMusic(active), '请重新读取音乐配置');
    catalog.check(draft);
    draft.checkReferences(active, await this.directories());
    const body: PolicyRow = { 'policy': draft.raw };
    const validation = policyRow(await this.request(['media', 'classification', 'validate'], 'POST', StorageJSON.stringify(body)));
    const issues = policyRows(validation['issues']);
    const messages = issues.map((row: PolicyRow) => {
      const path = row['path'];
      ensurePolicy(Array.isArray(path));
      return (path as Object[]).join('.') + ' ' + policyText(row, 'message');
    });
    const valid = validation['valid'] === true && issues.every((row: PolicyRow) => row['severity'] === 'warning');
    const impact = valid ? policyRow(await this.request(['media', 'classification', 'impact'], 'POST', draft.publication())) : null;
    return new PolicyReview(this.owner, draft, messages, impact);
  }

  /** 发布或回滚前重查引用，核对回执及独立回读的完整策略。 */
  async publish(review: PolicyReview, active: ClassificationPolicy, current: ClassificationPolicy,
    restore: ClassificationPolicy | null): Promise<ClassificationPolicy> {
    this.check();
    review.consume(this.owner, active, current, restore);
    current.checkReferences(active, await this.directories());
    ensurePolicy(MoviePilotRepository.allowsMediaType('音乐') || current.preservesMusic(active), '请重新读取音乐配置');
    let receipt: PolicyRow;
    if (restore) {
      const body: PolicyRow = { 'expected_revision': active.revision };
      const response = policyRow(await this.request(['media', 'classification', 'rollback', String(restore.revision)], 'POST', StorageJSON.stringify(body)));
      ensurePolicy(response['restored_from_revision'] === restore.revision);
      receipt = policyRow(response['policy']);
    } else {
      receipt = policyRow(await this.request(['media', 'classification', 'policy'], 'PUT', current.publication()));
    }
    const latest = await this.policy();
    ensurePolicy(latest.revision === current.revision + 1 && samePolicy(latest.raw, receipt) && samePolicy(current.basedOn(latest).raw, receipt),
      '发布结果与回读不一致');
    return latest;
  }

  /** 不预览来源、身份或媒体类型缺失的记录。 */
  private accepts(item: PolicyRow, type: string): boolean {
    const id = item['media_id'];
    const source = policyText(item, 'media_source', true);
    return ['电影', '电视剧', '音乐'].includes(type) && MoviePilotRepository.allowsMediaType(type) && item['type'] === type &&
      source.trim().length > 0 && MoviePilotRepository.allowsMediaSource(source) && (typeof id === 'string' ? id.trim().length > 0 :
        (typeof id === 'number' && Number.isSafeInteger(id) && id > 0) || (typeof id === 'bigint' && id > 0));
  }

  /** 来源使用重复查询参数，搜索结果保留原始媒体事实。 */
  async search(title: string, type: string, sources: string[]): Promise<PolicyRow[]> {
    ensurePolicy(title.trim().length > 0 && MoviePilotRepository.allowsMediaType(type));
    const pairs: string[][] = [['title', title.trim()], ['type', type === '音乐' ? 'music' : 'media'], ['page', '1'], ['count', '20']];
    for (const key of Array.from(new Set(sources))) {
      ensurePolicy(MoviePilotRepository.allowsMediaSource(key));
      pairs.push(['media_source', key]);
    }
    const values = policyRows(await this.request(['media', 'search'], 'GET', '', pairs));
    return values.filter((row: PolicyRow) => this.accepts(row, type));
  }

  /** 已发布模式完全省略草稿字段，两种预览均不触发保存。 */
  async preview(item: PolicyRow, type: string, draft: ClassificationPolicy | null): Promise<PolicyRow> {
    ensurePolicy(this.accepts(item, type));
    const input: PolicyRow = { 'kind': 'media', 'media': item };
    const body: PolicyRow = { 'input': input };
    if (draft) { body['policy'] = draft.raw; }
    const reply = policyRow(await this.request(['media', 'classification', 'preview'], 'POST', StorageJSON.stringify(body)));
    const result = policyRow(reply['result']);
    policyText(result, 'state');
    policyCount(result['policy_revision']);
    policyStrings(result['labels']);
    policyRows(reply['warnings']);
    for (const trace of policyRows(reply['trace'])) {
      policyText(trace, 'rule_id');
      ensurePolicy(typeof trace['matched'] === 'boolean');
      policyRows(trace['conditions']);
    }
    return reply;
  }
}
