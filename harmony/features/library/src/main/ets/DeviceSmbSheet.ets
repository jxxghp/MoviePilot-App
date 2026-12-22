import { util } from '@kit.ArkTS';
import { NativeHuksStore, RustCoreBridge } from '@moviepilot/core_rust_bridge';
import { HarmonyPlaybackRequest } from '@moviepilot/media_player';
import {
  CinematicPanel, HarmonyAppearanceStore, HarmonyFormDivider, HarmonyFormInputRow,
  HarmonyFormValueRow, HarmonySheetHeader, harmonyText, mpPrimaryText, mpSecondaryText
} from '@moviepilot/design_system';

/** 设备端 NAS 来源与 HUKS 加密的凭据记录。 */
interface DeviceSmbSource {
  id: string;
  name: string;
  host: string;
  port: number;
  share: string;
  root: string;
  username: string;
  domain: string;
  password: string;
}

/** 目录返回的项目以已配置根目录作为路径基准。 */
interface DeviceSmbEntry {
  name: string;
  path: string;
  isDirectory: boolean;
  size: number;
}

/** 本地 Rust 库返回目录、播放器租约或稳定错误码。 */
interface DeviceSmbReply {
  entries?: DeviceSmbEntry[];
  url?: string;
  token?: string;
  code?: string;
}

/** 编辑页输入草稿在取消后丢弃，不写入账户或服务端。 */
interface DeviceSmbDraft {
  id: string;
  name: string;
  host: string;
  port: string;
  share: string;
  root: string;
  username: string;
  domain: string;
  password: string;
}

/** 鸿蒙设备共享的管理、导航与播放入口，使用系统半模态和表单行。 */
@Component
export struct HarmonyDeviceSmbSheet {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_PENDING_LOCALE) pendingLocale: string = '';
  @State private sources: DeviceSmbSource[] = [];
  @State private entries: DeviceSmbEntry[] = [];
  @State private draft: DeviceSmbDraft | null = null;
  @State private removal: DeviceSmbSource | null = null;
  @State private selected: DeviceSmbSource | null = null;
  @State private path: string = '';
  @State private busy: boolean = false;
  @State private loaded: boolean = false;
  @State private message: string = '';
  private generation: number = 0;
  onCancel: () => void = () => {};
  onPlay: (req: HarmonyPlaybackRequest) => void = () => {};

  /** 打开半模态时读取设备存储，连接与登录页使用同一来源。 */
  aboutToAppear(): void { this.load().catch(() => {}); }

  /** 离开时使目录和起播的迟到响应失效。 */
  aboutToDisappear(): void { this.generation++; }

  /** 使用当前页面语言的 SSOT 词条。 */
  private label(key: string): string {
    return harmonyText(this.pendingLocale || this.locale, this.getUIContext(), key);
  }

  /** 从安全存储重新读取最近提交的来源，供失败后重试。 */
  private async load(): Promise<void> {
    const generation = ++this.generation;
    this.busy = true;
    this.message = '';
    try {
      const raw = await NativeHuksStore.shared().updateDeviceSmbSources();
      if (generation !== this.generation) { return; }
      this.sources = this.parseSources(raw);
      this.loaded = true;
    } catch {
      if (generation === this.generation) { this.message = '无法读取设备共享'; }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
  }

  /** 拒绝无效来源清单，保留安全存储原记录。 */
  private parseSources(raw: string): DeviceSmbSource[] {
    const parsed = JSON.parse(raw) as DeviceSmbSource[];
    if (!Array.isArray(parsed)) { throw new Error('invalid'); }
    return parsed;
  }

  /** 建立编辑草稿，新增来源使用独立 UUID。 */
  private edit(source: DeviceSmbSource | null = null): void {
    this.message = '';
    this.draft = {
      id: source?.id ?? util.generateRandomUUID(true), name: source?.name ?? '', host: source?.host ?? '',
      port: source ? String(source.port) : '', share: source?.share ?? '', root: source?.root ?? '',
      username: source?.username ?? '', domain: source?.domain ?? '', password: source?.password ?? ''
    };
  }

  /** 逐项编辑草稿，保持组件状态更新及表单输入归属。 */
  private update(field: string, value: string): void {
    const draft = this.draft;
    if (!draft) { return; }
    switch (field) {
      case 'name': draft.name = value; break;
      case 'host': draft.host = value; break;
      case 'port': draft.port = value; break;
      case 'share': draft.share = value; break;
      case 'root': draft.root = value; break;
      case 'domain': draft.domain = value; break;
      case 'username': draft.username = value; break;
      case 'password': draft.password = value; break;
    }
    this.draft = {
      id: draft.id, name: draft.name, host: draft.host, port: draft.port,
      share: draft.share, root: draft.root, domain: draft.domain,
      username: draft.username, password: draft.password
    };
  }

  /** 校验表单并保存，真实错误保留到下一次提交。 */
  private async save(): Promise<void> {
    const d = this.draft;
    if (this.busy || !d) { return; }
    const portValue = d.port.trim() || '445';
    const port = Number(portValue);
    const share = d.share.trim();
    const host = d.host.trim();
    if (!host || !share || !/^\d+$/.test(portValue) || !Number.isInteger(port) || port < 1 || port > 65535) {
      this.message = '请输入主机、有效端口和共享名称。';
      return;
    }
    const next: DeviceSmbSource = {
      id: d.id, name: d.name.trim() || share, host, share, port,
      root: d.root, domain: d.domain, username: d.username, password: d.password
    };
    if (await this.write(d.id, next)) { this.draft = null; }
  }

  /** 在最近提交的清单里更新或删除对应来源，提交成功后撤销旧连接。 */
  private async write(id: string, replacement?: DeviceSmbSource): Promise<boolean> {
    if (this.busy) { return false; }
    const generation = this.generation;
    this.busy = true;
    this.message = '';
    try {
      const raw = await NativeHuksStore.shared().updateDeviceSmbSources((current: string): string => {
        const sources = this.parseSources(current);
        const index = sources.findIndex((source: DeviceSmbSource) => source.id === id);
        if (replacement) {
          if (index >= 0) { sources[index] = replacement; }
          else { sources.push(replacement); }
        } else if (index >= 0) {
          sources.splice(index, 1);
        }
        return JSON.stringify(sources);
      });
      await RustCoreBridge.deviceSmbJson(JSON.stringify({ operation: 'close_source', source_id: id }));
      if (generation !== this.generation) { return false; }
      this.sources = this.parseSources(raw);
      return true;
    } catch {
      if (generation === this.generation) { this.message = '无法保存设备共享'; }
      return false;
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
  }

  /** 仅拒绝过期结果，目录可以返回或重新加载。 */
  private async browse(source: DeviceSmbSource, path: string): Promise<void> {
    const generation = ++this.generation;
    this.selected = source;
    this.path = path;
    this.entries = [];
    this.message = '';
    this.busy = true;
    const raw = await RustCoreBridge.deviceSmbJson(JSON.stringify({ operation: 'list', source, path }));
    if (generation !== this.generation) { return; }
    this.busy = false;
    const result = JSON.parse(raw) as DeviceSmbReply;
    if (result.entries) { this.entries = result.entries; }
    else { this.message = this.readError(result.code); }
  }

  /** 为现有播放器创建独立的设备媒体流，迟到的租约立即释放。 */
  private async play(source: DeviceSmbSource, item: DeviceSmbEntry): Promise<void> {
    const kind = this.kind(item.name);
    if (!kind || this.busy) { return; }
    this.busy = true;
    this.message = '';
    const generation = ++this.generation;
    const raw = await RustCoreBridge.deviceSmbJson(JSON.stringify({ operation: 'play', source, path: item.path }));
    const result = JSON.parse(raw) as DeviceSmbReply;
    const token = result.token ?? '';
    if (generation !== this.generation) {
      if (token) { await RustCoreBridge.deviceSmbJson(JSON.stringify({ operation: 'close', token })); }
      return;
    }
    this.busy = false;
    if (!result.url || !token) { this.message = this.readError(result.code); return; }
    this.onCancel();
    this.onPlay({
      url: result.url, title: item.name, subtitle: source.name, isAudio: kind === 'audio',
      isSessionBound: false, localStreamToken: token, fileName: item.name, fileSize: item.size,
      itemId: `local:smb:${source.id}:${item.path}`
    });
  }

  /** 按现有播放器支持的媒体格式展示播放入口。 */
  private kind(name: string): string {
    return RustCoreBridge.isStrmPath(name) ? '' : RustCoreBridge.detectPlayableMediaKind(name) ?? '';
  }

  /** 将只读连接故障呈现为明确的当前操作错误。 */
  private readError(code: string | undefined): string {
    switch (code) {
      case 'authentication': return '无法登录共享，请检查账号、密码及共享权限。';
      case 'not_found': return '共享名称或目录不存在。';
      case 'invalid_source':
      case 'invalid_path': return '请检查主机、端口、共享名和目录。';
      default: return '无法读取设备共享，请检查网络连接后重试。';
    }
  }

  /** 返回上级目录、源列表或退出半模态。 */
  private goBack(): void {
    if (this.draft) {
      if (!this.busy) { this.draft = null; this.message = ''; }
    } else if (this.selected && this.path.length > 0) {
      const parent = this.path.includes('/') ? this.path.substring(0, this.path.lastIndexOf('/')) : '';
      this.browse(this.selected, parent).catch(() => {});
    } else if (this.selected) {
      this.generation++;
      this.selected = null;
      this.busy = false;
      this.message = '';
    } else if (!this.busy) {
      this.onCancel();
    }
  }

  /** 用既有右侧输入组件绘制所有 SMB 字段。 */
  @Builder
  private input(label: string, field: string, value: string, numeric: boolean = false, password: boolean = false) {
    HarmonyFormInputRow({
      label: this.label(label), value, placeholder: numeric ? '445' : '', enabledInput: !this.busy,
      inputType: numeric ? InputType.Number : InputType.Normal, isPassword: password,
      onChange: (next: string) => this.update(field, next)
    })
  }

  /** 展示源、选中目录或编辑内容。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.selected?.name || this.label('设备 SMB'),
        cancelText: this.label(this.selected || this.draft ? '返回' : '关闭'),
        actionText: this.draft ? this.label('保存') :
          !this.selected && this.loaded && !this.removal ? this.label('添加共享') : '',
        actionEnabled: !this.busy,
        onCancel: () => this.goBack(),
        onAction: () => {
          if (this.draft) { this.save().catch(() => {}); }
          else if (!this.busy) { this.edit(); }
        }
      })
      if (this.busy) {
        LoadingProgress().width(24).height(24).color(this.accentHex)
      }
      if (this.message.length > 0) {
        Text(this.label(this.message)).fontSize(13).fontColor(mpPrimaryText(this.isDark))
        if (!this.draft) {
          Button(this.label('重试')).onClick(() => {
            if (this.selected) { this.browse(this.selected, this.path).catch(() => {}); }
            else { this.load().catch(() => {}); }
          })
        }
      }
      if (this.removal) {
        Row({ space: 12 }) {
          Text(this.label('删除共享？')).fontColor(mpPrimaryText(this.isDark))
          Button(this.label('取消')).enabled(!this.busy).onClick(() => { this.removal = null; })
          Button(this.label('删除')).enabled(!this.busy).onClick(() => {
            const source = this.removal;
            if (source) {
              this.write(source.id)
                .then((ok: boolean) => { if (ok) { this.removal = null; } }).catch(() => {});
            }
          })
        }
      }
      Scroll() {
        Column({ space: 10 }) {
          if (this.draft) {
            CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
              Column() {
                this.input('名称', 'name', this.draft.name)
                HarmonyFormDivider()
                this.input('主机', 'host', this.draft.host)
                HarmonyFormDivider()
                this.input('端口', 'port', this.draft.port, true)
                HarmonyFormDivider()
                this.input('共享名称', 'share', this.draft.share)
                HarmonyFormDivider()
                this.input('起始目录', 'root', this.draft.root)
                HarmonyFormDivider()
                this.input('域', 'domain', this.draft.domain)
                HarmonyFormDivider()
                this.input('用户名', 'username', this.draft.username)
                HarmonyFormDivider()
                this.input('密码', 'password', this.draft.password, false, true)
              }
            }
          } else if (this.selected) {
            if (!this.busy && this.message.length === 0 && this.entries.length === 0) {
              Text(this.label('目录为空')).fontColor(mpSecondaryText(this.isDark))
            }
            ForEach(this.entries, (item: DeviceSmbEntry) => {
              Column() {
                CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
                  HarmonyFormValueRow({
                    label: item.name, value: '', placeholder: '', showChevron: item.isDirectory,
                    onTap: () => {
                      const source = this.selected;
                      if (!source || this.busy) { return; }
                      if (item.isDirectory) { this.browse(source, item.path).catch(() => {}); }
                      else { this.play(source, item).catch(() => {}); }
                    }
                  })
                }
              }
              .enabled(item.isDirectory || this.kind(item.name).length > 0)
            }, (item: DeviceSmbEntry) => item.path)
          } else if (this.loaded) {
            if (this.sources.length === 0 && !this.busy) {
              Text(this.label('尚未添加设备 SMB')).fontColor(mpSecondaryText(this.isDark))
            }
            ForEach(this.sources, (source: DeviceSmbSource) => {
              Column() {
                CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
                  HarmonyFormValueRow({
                    label: source.name, value: source.host,
                    onTap: () => {
                      if (!this.removal && !this.busy) { this.browse(source, '').catch(() => {}); }
                    }
                  })
                }
              }
              .bindContextMenu(this.sourceMenu(source), ResponseType.LongPress)
            }, (source: DeviceSmbSource) => source.id)
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 28 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .height('100%')
    .width('100%')
  }

  /** 提供与文件管理器现有长按菜单一致的编辑入口。 */
  @Builder
  private sourceMenu(source: DeviceSmbSource) {
    Menu() {
      MenuItem({ content: this.label('编辑') }).onClick(() => { if (!this.busy) { this.edit(source); } })
      MenuItem({ content: this.label('删除') }).onClick(() => { if (!this.busy) { this.removal = source; } })
    }
  }
}
