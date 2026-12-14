import { JSON as StorageJSON } from '@kit.ArkTS';
import { MoviePilotRepository, NativeHttpResponse } from '@moviepilot/core_rust_bridge';
import { NOTICE_SCENES, NoticeContext, NoticeFields, NoticeOptions, NoticePreview, NoticeRow,
  checkNotice, noticeLength, noticeRow } from './NoticeTemplates';

/** 版本冲突应保留原草稿供管理员核对。 */
export class NoticeConflict extends Error {
  /** 只暴露冲突类型。 */
  constructor() { super('远端模板已更改'); }
}

/** 已受理只表示服务器接受任务。 */
export interface NoticeResult {
  accepted: boolean;
  preview: NoticePreview;
}

/** 编辑器私有的管理员会话，绑定原实例与最近的有效预览。 */
export class NoticeService {
  private readonly repo: MoviePilotRepository;
  private readonly owner: number;
  private readonly root: string[] = ['system', 'notification', 'template'];
  private closed: boolean = false;
  private reviewed: string = '';
  private generation: number = 0;

  /** 捕获打开渠道时的管理员代次。 */
  constructor(repo: MoviePilotRepository, owner: number) {
    this.repo = repo;
    this.owner = owner;
  }

  /** 草稿变化和写入操作一律撤销已有许可。 */
  invalidate(): void { this.reviewed = ''; this.generation++; }

  /** 退出后拒绝迟到结果和后续写入。 */
  close(): void { this.closed = true; this.invalidate(); }

  /** 发送和返回时均检查实例、账号和权限。 */
  private check(): void { checkNotice(!this.closed && this.repo.canConfigureSystem(this.owner)); }

  /** 请求体与修订号分开传输，HTTP 成功还须核对业务状态。 */
  private async request(path: string[], body: string = '', query: Record<string, string> = {}): Promise<NoticeRow> {
    this.check();
    let reply: NativeHttpResponse;
    if (!body.length) { reply = await this.repo.get(path, query); }
    else if (Object.keys(query).length) { reply = await this.repo.postJsonQuery(path, query, body); }
    else { reply = await this.repo.postJson(path, body); }
    this.check();
    if (reply.status === 409) { throw new NoticeConflict(); }
    checkNotice(reply.status >= 200 && reply.status < 300);
    const parsed = StorageJSON.parse(reply.body);
    if (parsed === null) { throw new Error('响应为空'); }
    const result = noticeRow(parsed);
    checkNotice(result['success'] === true);
    return noticeRow(result['data']);
  }

  /** 一次性读取场景与完整配置。 */
  async load(scene: string): Promise<NoticeContext> {
    this.invalidate();
    checkNotice(Object.keys(NOTICE_SCENES).includes(scene));
    return new NoticeContext(scene, await this.request(this.root.concat([scene, 'context'])), this.owner);
  }

  /** 过滤条件由固定来源处理，不带空媒体类型。 */
  async options(scene: string, query: string, media: string, page: number): Promise<NoticeOptions> {
    checkNotice(Object.keys(NOTICE_SCENES).includes(scene) && Number.isSafeInteger(page) && page > 0 && noticeLength(query) <= 100);
    const params: Record<string, string> = { 'query': query, 'page': String(page), 'count': '20' };
    if (media.length) {
      checkNotice(['电影', '电视剧', '音乐'].includes(media) && MoviePilotRepository.allowsMediaType(media));
      params['media_type'] = media;
    }
    return new NoticeOptions(await this.request(this.root.concat([scene, 'context', 'options']), '', params), page);
  }

  /** 保存与预览完全独立，从服务端重新读取和比对后才更新界面。 */
  async save(base: NoticeContext, fields: NoticeFields): Promise<NoticeContext> {
    this.invalidate();
    checkNotice(this.owner === base.owner);
    const sent = base.updating(fields);
    const params: Record<string, string> = { 'expected_revision': base.revision };
    const receipt = await this.request(['system', 'setting', 'NotificationTemplates'], StorageJSON.stringify(sent), params);
    const latest = await this.load(base.scene);
    base.confirm(sent, receipt, latest);
    return latest;
  }

  /** 只有本轮通过校验的最新预览才可用于试发。 */
  async preview(body: string): Promise<NoticePreview> {
    this.invalidate();
    const generation = this.generation;
    checkNotice(body.length > 0);
    const result = new NoticePreview(await this.request(this.root.concat(['preview']), body));
    checkNotice(generation === this.generation);
    if (result.valid) { this.reviewed = body; }
    return result;
  }

  /** 消耗一次确认，试发后即使失败也需重新预览。 */
  async send(body: string): Promise<NoticeResult> {
    const approved = this.reviewed;
    this.invalidate();
    checkNotice(body.length > 0 && body === approved);
    const parsed = StorageJSON.parse(body);
    if (parsed === null) { throw new Error('草稿无效'); }
    const payload = noticeRow(parsed);
    payload['target'] = 'all';
    const receipt = await this.request(this.root.concat(['test']), StorageJSON.stringify(payload));
    const preview = new NoticePreview(noticeRow(receipt['preview']));
    checkNotice(typeof receipt['accepted'] === 'boolean' && (!receipt['accepted'] || preview.valid));
    return { accepted: receipt['accepted'] === true, preview: preview };
  }
}
