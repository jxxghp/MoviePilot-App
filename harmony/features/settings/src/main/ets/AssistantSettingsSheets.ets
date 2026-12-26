import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  AgentMcpServerConfig,
  createDefaultAgentMcpServer,
  llmAuthTargetUrl,
  LlmModelInfo,
  LlmProviderAuthSession,
  mcpDictToLines,
  mcpLinesToDict,
  MoviePilotRepository
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyFormDivider,
  HarmonyFormInputRow,
  HarmonyFormMultilineRow,
  HarmonyFormSectionHeader,
  HarmonyFormToggleRow,
  HarmonyFormValueRow,
  HarmonySheetHeader,
  mpPrimaryText,
  mpSecondaryText,
  HarmonyDynamicLight
} from '@moviepilot/design_system';

/** LLM 提供商交互授权弹窗（支持浏览器 OAuth 与设备码轮询）。 */
@Component
export struct LlmProviderAuthSheet {
  @Prop isDark: boolean = true;
  @Prop accentHex: string = '#007AFF';
  @Prop owner: number = -1;
  @Prop providerId: string = '';
  @Prop providerName: string = '';
  @Prop initialSession: LlmProviderAuthSession | null = null;
  onFinished: (status: string) => void = () => {};
  onClose: () => void = () => {};

  @State private session: LlmProviderAuthSession | null = null;
  @State private polling: boolean = false;
  @State private openFailed: boolean = false;
  @State private statusError: string = '';
  private active: boolean = false;
  private pollTimer: number = -1;

  aboutToAppear(): void {
    this.active = true;
    this.session = this.initialSession;
    this.openAuthPage();
    this.schedulePoll(1200);
  }

  aboutToDisappear(): void {
    this.active = false;
    this.stopPoll();
  }

  private stopPoll(): void {
    if (this.pollTimer >= 0) {
      clearTimeout(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private schedulePoll(delayMs: number): void {
    this.stopPoll();
    if (!this.active || !this.session || this.session.status !== 'pending') { return; }
    this.pollTimer = setTimeout(() => { this.checkOnce(); }, delayMs);
  }

  private async openAuthPage(): Promise<void> {
    if (!this.session) { return; }
    const targetUrl = llmAuthTargetUrl(this.session);
    if (!targetUrl.length) { return; }
    this.openFailed = false;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = { action: 'ohos.want.action.viewData', uri: targetUrl };
      await ctx.startAbility(want);
    } catch {
      this.openFailed = true;
    }
  }

  private async copyCode(code: string): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
      await pasteboard.getSystemPasteboard().setData(data);
    } catch {
      this.statusError = '复制设备码失败';
    }
  }

  private async checkOnce(): Promise<void> {
    if (!this.active || !this.session || this.polling) { return; }
    if (!MoviePilotRepository.shared().canConfigureSystem(this.owner)) { return; }
    this.polling = true;
    this.statusError = '';
    try {
      const next = await MoviePilotRepository.shared().checkLlmAuth(this.owner, this.providerId, this.session);
      if (!this.active) { return; }
      this.session = next;
      if (next.status && next.status !== 'pending') {
        this.stopPoll();
        this.onFinished(next.status);
        if (next.status === 'authorized') {
          setTimeout(() => { if (this.active) { this.onClose(); } }, 450);
        }
        return;
      }
      const intervalMs = Math.max(next.intervalSeconds, 1) * 1000;
      this.schedulePoll(intervalMs);
    } catch (err) {
      if (this.active) {
        this.statusError = err instanceof Error ? err.message : '检查授权状态失败';
      }
    } finally {
      if (this.active) { this.polling = false; }
    }
  }

  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: `${this.providerName} 授权`,
        cancelText: '关闭',
        actionText: '',
        actionEnabled: false,
        onCancel: () => { this.onClose(); },
        onAction: () => {}
      })

      Scroll() {
        Column({ space: 12 }) {
          if (this.session && this.session.instructions.length > 0) {
            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Text(this.session.instructions)
                .fontSize(13.5)
                .fontColor(mpPrimaryText(this.isDark))
                .width('100%')
            }
          }
          if (this.openFailed) {
            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Text('无法自动打开授权页面，请手动点击下方按钮重试。')
                .fontSize(13)
                .fontColor('#FF9F0A')
                .width('100%')
            }
          }
          if (this.session && this.session.userCode.length > 0) {
            HarmonyFormSectionHeader({ title: '设备码' })
            CinematicPanel({ panelPadding: 16, cornerRadius: 16 }) {
              Row({ space: 10 }) {
                Text(this.session.userCode)
                  .fontSize(22)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(mpPrimaryText(this.isDark))
                  .layoutWeight(1)
                Button('复制')
                  .fontSize(13)
                  .onClick(() => { this.copyCode(this.session!.userCode); })
              }.width('100%')
            }
          }
          if (this.statusError.length > 0 || (this.session && this.session.message.length > 0)) {
            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Text(this.statusError.length > 0 ? this.statusError : this.session!.message)
                .fontSize(13)
                .fontColor(this.session?.status === 'authorized' ? '#34C759' :
                  (this.statusError.length > 0 || this.session?.status === 'failed' ? '#E84855' : mpSecondaryText(this.isDark)))
                .width('100%')
            }
          }
          Row({ space: 10 }) {
            if (this.session && llmAuthTargetUrl(this.session).length > 0) {
              Button('打开授权页面')
                .backgroundColor(this.accentHex)
                .layoutWeight(1)
                .onClick(() => { this.openAuthPage(); })
            }
            Button(this.polling ? '检查中…' : '检查授权状态')
              .backgroundColor(this.isDark ? '#2C2C2E' : '#E5E5EA')
              .fontColor(mpPrimaryText(this.isDark))
              .enabled(!this.polling && this.session?.status !== 'authorized')
              .layoutWeight(1)
              .onClick(() => { this.checkOnce(); })
          }.width('100%')
        }.width('100%').padding({ bottom: 20 })
      }.layoutWeight(1).width('100%')
    }.padding(20).width('100%').height('100%')
  }
}

/** 可搜索的模型选择弹层，支持手动输入自定义模型 ID 与刷新目录。 */
@Component
export struct LlmModelPickerSheet {
  @Prop isDark: boolean = true;
  @Prop accentHex: string = '#007AFF';
  @Prop models: LlmModelInfo[] = [];
  @Prop selectedId: string = '';
  @Prop isLoading: boolean = false;
  @Prop canRefresh: boolean = false;
  onRefresh: () => void = () => {};
  onSelect: (modelId: string, model: LlmModelInfo | null) => void = () => {};
  onClose: () => void = () => {};

  @State private query: string = '';

  private filteredModels(): LlmModelInfo[] {
    const keyword = this.query.trim().toLowerCase();
    if (!keyword.length) { return this.models; }
    const out: LlmModelInfo[] = [];
    for (let i = 0; i < this.models.length; i++) {
      const item = this.models[i];
      if (item.id.toLowerCase().includes(keyword) || item.name.toLowerCase().includes(keyword)) {
        out.push(item);
      }
    }
    return out;
  }

  private hasExactMatch(custom: string): boolean {
    for (let i = 0; i < this.models.length; i++) {
      if (this.models[i].id === custom) { return true; }
    }
    return false;
  }

  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '选择模型',
        cancelText: '关闭',
        actionText: this.isLoading ? '刷新中' : '刷新',
        actionEnabled: this.canRefresh && !this.isLoading,
        onCancel: () => { this.onClose(); },
        onAction: () => { this.onRefresh(); }
      })

      TextInput({ placeholder: '搜索或输入自定义模型 ID', text: this.query })
        .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
        .onChange((v: string) => { this.query = v; })
        .height(42)
        .borderRadius(12)
        .width('100%')

      Scroll() {
        Column({ space: 0 }) {
          if (this.query.trim().length > 0 && !this.hasExactMatch(this.query.trim())) {
            Row() {
              Text(`使用自定义模型：${this.query.trim()}`)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.accentHex)
            }
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .onClick(() => {
              this.onSelect(this.query.trim(), null);
              this.onClose();
            })
            HarmonyFormDivider()
          }
          if (this.filteredModels().length === 0) {
            Text('暂无可用模型')
              .fontSize(13.5)
              .fontColor(mpSecondaryText(this.isDark))
              .padding({ top: 20, bottom: 20 })
              .width('100%')
          } else {
            ForEach(this.filteredModels(), (item: LlmModelInfo, index: number) => {
              if (index > 0) { HarmonyFormDivider() }
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(item.name)
                    .fontSize(14.5)
                    .fontColor(mpPrimaryText(this.isDark))
                  Text(item.contextTokensK !== null ? `${item.id} · ${item.contextTokensK}K` : item.id)
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                if (item.id === this.selectedId) {
                  Text('已选').fontSize(12.5).fontColor(this.accentHex).fontWeight(FontWeight.Medium)
                }
              }
              .width('100%')
              .padding({ top: 12, bottom: 12 })
              .onClick(() => {
                this.onSelect(item.id, item);
                this.onClose();
              })
            }, (item: LlmModelInfo) => item.id)
          }
        }.width('100%').padding({ bottom: 20 })
      }.layoutWeight(1).width('100%')
    }.padding(20).width('100%').height('100%')
  }
}

interface EditableMcpRow {
  config: AgentMcpServerConfig;
  argsText: string;
  envText: string;
  headersText: string;
}

interface McpTestState {
  loading: boolean;
  success: boolean;
  message: string;
  toolsText: string;
}

/** 外部 MCP 服务器配置弹层（对齐 Web `AgentMcpSettingsDialog.vue`）。 */
@Component
export struct AgentMcpSettingsSheet {
  @Prop isDark: boolean = true;
  @Prop accentHex: string = '#007AFF';
  @Prop owner: number = -1;
  @Prop initialServers: AgentMcpServerConfig[] = [];
  onSaved: (servers: AgentMcpServerConfig[]) => void = () => {};
  onClose: () => void = () => {};

  @State private rows: EditableMcpRow[] = [];
  @State private testStates: Record<string, McpTestState> = {};
  @State private saving: boolean = false;
  @State private errorMsg: string = '';

  aboutToAppear(): void {
    const mapped: EditableMcpRow[] = [];
    for (let i = 0; i < this.initialServers.length; i++) {
      const s = this.initialServers[i];
      mapped.push({
        config: s,
        argsText: s.args.join('\n'),
        envText: mcpDictToLines(s.env),
        headersText: mcpDictToLines(s.headers)
      });
    }
    this.rows = mapped;
  }

  private toPayload(row: EditableMcpRow): AgentMcpServerConfig {
    const args: string[] = [];
    const rawLines = row.argsText.split(/\r?\n/);
    for (let i = 0; i < rawLines.length; i++) {
      const line = rawLines[i].trim();
      if (line.length > 0) { args.push(line); }
    }
    const c = row.config;
    return {
      id: c.id,
      name: c.name.trim() || '未命名服务器',
      enabled: c.enabled,
      transport: c.transport || 'stdio',
      description: c.description,
      command: c.command,
      args: args,
      env: mcpLinesToDict(row.envText),
      url: c.url,
      headers: mcpLinesToDict(row.headersText),
      timeout: Math.max(1, c.timeout),
      toolPrefix: c.toolPrefix,
      requireAdmin: c.requireAdmin
    };
  }

  private updateRow(index: number, next: EditableMcpRow): void {
    const copy: EditableMcpRow[] = [];
    for (let i = 0; i < this.rows.length; i++) {
      copy.push(i === index ? next : this.rows[i]);
    }
    this.rows = copy;
  }

  private setTestState(id: string, state: McpTestState): void {
    const copy: Record<string, McpTestState> = {};
    const keys = Object.keys(this.testStates);
    for (let i = 0; i < keys.length; i++) {
      copy[keys[i]] = this.testStates[keys[i]];
    }
    copy[id] = state;
    this.testStates = copy;
  }

  private async testServer(row: EditableMcpRow): Promise<void> {
    const payload = this.toPayload(row);
    this.setTestState(payload.id, { loading: true, success: false, message: '测试中…', toolsText: '' });
    try {
      const res = await MoviePilotRepository.shared().testAgentMcpServer(this.owner, payload);
      const toolNames: string[] = [];
      for (let i = 0; i < res.tools.length; i++) { toolNames.push(res.tools[i].agentToolName); }
      this.setTestState(payload.id, {
        loading: false,
        success: true,
        message: res.message || `连接成功，发现 ${res.tools.length} 个工具`,
        toolsText: toolNames.join('、')
      });
    } catch (err) {
      this.setTestState(payload.id, {
        loading: false,
        success: false,
        message: err instanceof Error ? err.message : 'MCP 连接测试失败',
        toolsText: ''
      });
    }
  }

  private async saveAll(): Promise<void> {
    if (this.saving) { return; }
    this.saving = true;
    this.errorMsg = '';
    try {
      const payloads: AgentMcpServerConfig[] = [];
      for (let i = 0; i < this.rows.length; i++) { payloads.push(this.toPayload(this.rows[i])); }
      await MoviePilotRepository.shared().saveAgentMcpServers(this.owner, payloads);
      this.onSaved(payloads);
      this.onClose();
    } catch (err) {
      this.errorMsg = err instanceof Error ? err.message : 'MCP 配置保存失败';
    } finally {
      this.saving = false;
    }
  }

  @Builder
  private transportMenuBuilder(index: number, row: EditableMcpRow) {
    Menu() {
      MenuItem({ content: `stdio${row.config.transport === 'stdio' ? ' ✓' : ''}` })
        .onClick(() => {
          const c = row.config;
          this.updateRow(index, {
            config: {
              id: c.id, name: c.name, enabled: c.enabled, transport: 'stdio', description: c.description,
              command: c.command, args: c.args, env: c.env, url: c.url, headers: c.headers,
              timeout: c.timeout, toolPrefix: c.toolPrefix, requireAdmin: c.requireAdmin
            },
            argsText: row.argsText, envText: row.envText, headersText: row.headersText
          });
        })
      MenuItem({ content: `SSE${row.config.transport === 'sse' ? ' ✓' : ''}` })
        .onClick(() => {
          const c = row.config;
          this.updateRow(index, {
            config: {
              id: c.id, name: c.name, enabled: c.enabled, transport: 'sse', description: c.description,
              command: c.command, args: c.args, env: c.env, url: c.url, headers: c.headers,
              timeout: c.timeout, toolPrefix: c.toolPrefix, requireAdmin: c.requireAdmin
            },
            argsText: row.argsText, envText: row.envText, headersText: row.headersText
          });
        })
      MenuItem({ content: `HTTP${row.config.transport === 'http' ? ' ✓' : ''}` })
        .onClick(() => {
          const c = row.config;
          this.updateRow(index, {
            config: {
              id: c.id, name: c.name, enabled: c.enabled, transport: 'http', description: c.description,
              command: c.command, args: c.args, env: c.env, url: c.url, headers: c.headers,
              timeout: c.timeout, toolPrefix: c.toolPrefix, requireAdmin: c.requireAdmin
            },
            argsText: row.argsText, envText: row.envText, headersText: row.headersText
          });
        })
    }
  }

  private patchConfig(index: number, row: EditableMcpRow, name: string, value: string | boolean | number): void {
    const c = row.config;
    const nextCfg: AgentMcpServerConfig = {
      id: c.id,
      name: name === 'name' ? value as string : c.name,
      enabled: name === 'enabled' ? value as boolean : c.enabled,
      transport: c.transport,
      description: name === 'description' ? value as string : c.description,
      command: name === 'command' ? value as string : c.command,
      args: c.args,
      env: c.env,
      url: name === 'url' ? value as string : c.url,
      headers: c.headers,
      timeout: name === 'timeout' ? Math.max(1, value as number) : c.timeout,
      toolPrefix: name === 'toolPrefix' ? value as string : c.toolPrefix,
      requireAdmin: name === 'requireAdmin' ? value as boolean : c.requireAdmin
    };
    this.updateRow(index, { config: nextCfg, argsText: row.argsText, envText: row.envText, headersText: row.headersText });
  }

  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '外部 MCP 工具',
        cancelText: '取消',
        actionText: this.saving ? '保存中' : '保存',
        actionEnabled: !this.saving,
        onCancel: () => { this.onClose(); },
        onAction: () => { this.saveAll(); }
      })

      if (this.errorMsg.length > 0) {
        Text(this.errorMsg).fontSize(12.5).fontColor('#E84855').width('100%')
      }

      Row({ space: 8 }) {
        Text('配置外部 MCP 服务器并测试工具').fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
        Button('添加')
          .fontSize(12.5)
          .backgroundColor(this.accentHex)
          .onClick(() => {
            const copy = this.rows.slice();
            copy.push({ config: createDefaultAgentMcpServer(), argsText: '', envText: '', headersText: '' });
            this.rows = copy;
          })
      }.width('100%')

      Scroll() {
        Column({ space: 14 }) {
          if (this.rows.length === 0) {
            Text('尚未配置 MCP 服务器。').fontSize(13.5).fontColor(mpSecondaryText(this.isDark))
              .padding({ top: 18, bottom: 18 }).width('100%')
          }
          ForEach(this.rows, (row: EditableMcpRow, index: number) => {
            HarmonyFormSectionHeader({ title: row.config.name || '未命名服务器' })
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormInputRow({
                  label: '服务器名称', value: row.config.name, placeholder: '新的 MCP 服务器',
                  enabledInput: !this.saving, onChange: (v: string) => { this.patchConfig(index, row, 'name', v); }
                })
                HarmonyFormDivider()
                Row() {
                  HarmonyFormValueRow({ label: '传输协议', value: row.config.transport.toUpperCase(), isPicker: true })
                }.width('100%').bindMenu(this.transportMenuBuilder(index, row))
                HarmonyFormDivider()
                HarmonyFormToggleRow({
                  label: '启用服务器', checked: row.config.enabled,
                  onChange: (v: boolean) => { this.patchConfig(index, row, 'enabled', v); }
                })
                HarmonyFormDivider()
                HarmonyFormToggleRow({
                  label: '仅管理员可调用', checked: row.config.requireAdmin,
                  onChange: (v: boolean) => { this.patchConfig(index, row, 'requireAdmin', v); }
                })
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '超时时间（秒）', value: String(row.config.timeout), inputType: InputType.Number,
                  enabledInput: !this.saving, onChange: (v: string) => { this.patchConfig(index, row, 'timeout', Number(v) || 30); }
                })
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '工具名前缀', value: row.config.toolPrefix, placeholder: '可选',
                  enabledInput: !this.saving, onChange: (v: string) => { this.patchConfig(index, row, 'toolPrefix', v); }
                })
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '说明', value: row.config.description, placeholder: '可选',
                  enabledInput: !this.saving, onChange: (v: string) => { this.patchConfig(index, row, 'description', v); }
                })
                if (row.config.transport === 'stdio') {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '启动命令', value: row.config.command, placeholder: 'npx',
                    enabledInput: !this.saving, onChange: (v: string) => { this.patchConfig(index, row, 'command', v); }
                  })
                  HarmonyFormDivider()
                  HarmonyFormMultilineRow({
                    label: '启动参数（每行一个）', value: row.argsText, enabledInput: !this.saving,
                    onChange: (v: string) => {
                      this.updateRow(index, { config: row.config, argsText: v, envText: row.envText, headersText: row.headersText });
                    }
                  })
                  HarmonyFormDivider()
                  HarmonyFormMultilineRow({
                    label: '环境变量（KEY=VALUE）', value: row.envText, enabledInput: !this.saving,
                    onChange: (v: string) => {
                      this.updateRow(index, { config: row.config, argsText: row.argsText, envText: v, headersText: row.headersText });
                    }
                  })
                } else {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '服务地址', value: row.config.url, placeholder: 'http://127.0.0.1:3001/api/v1/mcp',
                    enabledInput: !this.saving, onChange: (v: string) => { this.patchConfig(index, row, 'url', v); }
                  })
                  HarmonyFormDivider()
                  HarmonyFormMultilineRow({
                    label: '请求头（KEY=VALUE）', value: row.headersText, enabledInput: !this.saving,
                    onChange: (v: string) => {
                      this.updateRow(index, { config: row.config, argsText: row.argsText, envText: row.envText, headersText: v });
                    }
                  })
                }
                if (this.testStates[row.config.id] && this.testStates[row.config.id].message.length > 0) {
                  HarmonyFormDivider()
                  Column({ space: 4 }) {
                    Text(this.testStates[row.config.id].message)
                      .fontSize(12)
                      .fontColor(this.testStates[row.config.id].success ? '#34C759' : '#E84855')
                    if (this.testStates[row.config.id].toolsText.length > 0) {
                      Text(`工具：${this.testStates[row.config.id].toolsText}`)
                        .fontSize(11.5)
                        .fontColor(mpSecondaryText(this.isDark))
                    }
                  }.alignItems(HorizontalAlign.Start).width('100%').padding({ left: 16, right: 16, top: 8, bottom: 8 })
                }
                HarmonyFormDivider()
                Row({ space: 10 }) {
                  Button(this.testStates[row.config.id]?.loading ? '测试中…' : '测试连接')
                    .fontSize(12.5)
                    .backgroundColor(this.isDark ? '#2C2C2E' : '#E5E5EA')
                    .fontColor(mpPrimaryText(this.isDark))
                    .enabled(!this.testStates[row.config.id]?.loading)
                    .onClick(() => { this.testServer(row); })
                  Blank()
                  Button('删除')
                    .fontSize(12.5)
                    .backgroundColor('#00000000')
                    .fontColor('#E84855')
                    .onClick(() => {
                      const next: EditableMcpRow[] = [];
                      for (let i = 0; i < this.rows.length; i++) {
                        if (i !== index) { next.push(this.rows[i]); }
                      }
                      this.rows = next;
                    })
                }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 })
              }.width('100%')
            }
          }, (row: EditableMcpRow) => row.config.id)
        }.width('100%').padding({ bottom: 20 })
      }.layoutWeight(1).width('100%')
    }.padding(20).width('100%').height('100%')
  }
}
