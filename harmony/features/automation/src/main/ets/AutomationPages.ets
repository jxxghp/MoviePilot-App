import { LengthMetrics } from '@kit.ArkUI';
import {
  RustCoreBridge,
  MoviePilotRepository,
  MpWorkflowItem,
  MpWorkflowActionNode,
  MpWorkflowFlowEdge,
  MpWorkflowActionDef,
  MpWorkflowShareItem
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  NativeBackHeader,
  HarmonyPillTabBar,
  HarmonySheetHeader,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyThemeColors,
  HarmonyCardGridSkeleton,
  HarmonyWorkflowCanvasSkeleton,
  HarmonyFormDivider,
  HarmonyFormSectionHeader,
  HarmonyFormSectionFooter,
  HarmonyFormInputRow,
  HarmonyEntityLogoPill,
  HarmonyFormToggleRow,
  HarmonyFormValueRow,
  HarmonyFormSearchBar,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';

interface WorkflowBoolParamItem {
  key: string;
  value: boolean;
}

interface WorkflowTextParamItem {
  key: string;
  value: string;
  isNumeric: boolean;
}

const NODE_CARD_W: number = 164;
const NODE_CARD_H: number = 78;

function parseJsonRecordSafe(raw: string): Record<string, Object> {
  if (!raw || raw.trim().length === 0) {
    return {};
  }
  try {
    const parsed: Object = JSON.parse(raw);
    if (parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return parsed as Record<string, Object>;
    }
  } catch {
    // ignore malformed json
  }
  return {};
}

function countNodeParams(dataJson: string | undefined): number {
  if (!dataJson || dataJson.length <= 2) {
    return 0;
  }
  return Object.keys(parseJsonRecordSafe(dataJson)).length;
}

function normalizeNonOverlappingNodes(input: MpWorkflowActionNode[]): MpWorkflowActionNode[] {
  const out: MpWorkflowActionNode[] = [];
  for (let i = 0; i < input.length; i++) {
    const cur = input[i];
    let x = cur.posX;
    let y = cur.posY;
    for (let j = 0; j < out.length; j++) {
      const prev = out[j];
      if (Math.abs(x - prev.posX) < NODE_CARD_W * 0.85 && Math.abs(y - prev.posY) < NODE_CARD_H * 0.85) {
        x = prev.posX + NODE_CARD_W + 48;
      }
    }
    out.push({
      id: cur.id,
      name: cur.name,
      type: cur.type,
      description: cur.description ?? '',
      posX: Math.round(x),
      posY: Math.round(y),
      dataJson: cur.dataJson ?? '{}',
      timeout: cur.timeout,
      failPolicy: cur.failPolicy
    });
  }
  return out;
}

/**
 * 鸿蒙工作流中心与全屏可编辑节点画布（全量对齐 iOS `NativeWorkflowsPage` + `NativeWorkflowCanvasPage`）：
 * - 列表态支持新增/编辑工作流（定时/事件/手动）、完整五态徽章、从头/继续运行、启停、分享到社区、重置状态、删除与社区一键复用；
 * - 画布态全屏呈现，加载 `/api/v1/workflow/{id}` 详情与 `/api/v1/workflow/actions` 动作目录，支持拖拽节点重排、
 *   带方向箭头贝塞尔连线、添加/删除节点、动态节点参数编辑、连线管理与保存回写 `PUT /api/v1/workflow/{id}`。
 */
@Component
export struct HarmonyWorkflowCanvasPage {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;

  @State private wfTabIdx: number = 0; // 0: 我的工作流, 1: 工作流广场
  @State private workflows: MpWorkflowItem[] = [];
  @State private shares: MpWorkflowShareItem[] = [];
  @State private loading: boolean = true;
  @State private refreshingWorkflows: boolean = false;
  @State private refreshingShares: boolean = false;
  @State private workflowLoadError: string = '';
  @State private loadingShares: boolean = false;
  @State private loadingMoreShares: boolean = false;
  @State private failedSharePage: number = 0;
  @State private sharesHaveMore: boolean = false;
  @State private shareDraft: string = '';
  private shareName: string = '';
  private appliedShareName: string = '';
  private shareOwner: number = -1;
  private shareGeneration: number = 0;
  private shareNextPage: number = 1;
  private sharesReady: boolean = false;
  private static readonly SHARE_PAGE_SIZE: number = 30;
  @State private busyWfId: number = -1;
  @State private forkingId: number = -1;
  @State private notice: string = '';

  // 新增 / 编辑工作流弹层
  @State private showWfEditorSheet: boolean = false;
  @State private wfEditCreate: boolean = true;
  @State private wfEditTarget: MpWorkflowItem | null = null;
  @State private wfEditName: string = '';
  @State private wfEditDesc: string = '';
  @State private wfEditTriggerType: string = 'timer';
  @State private wfEditTimer: string = '0 */6 * * *';
  @State private wfEditEventType: string = '';
  @State private wfEditSaving: boolean = false;

  // 全屏可编辑画布态
  @State private canvasMode: boolean = false;
  @State private canvasWorkflow: MpWorkflowItem | null = null;
  @State private canvasNodes: MpWorkflowActionNode[] = [];
  @State private canvasEdges: MpWorkflowFlowEdge[] = [];
  @State private actionCatalog: MpWorkflowActionDef[] = [];
  @State private canvasLoading: boolean = false;
  @State private canvasDetailLoaded: boolean = false;
  @State private canvasDetailError: string = '';
  @State private canvasSaving: boolean = false;
  @State private canvasDirty: boolean = false;
  @State private scaleVal: number = 0.90;
  @State private offsetX: number = 18;
  @State private offsetY: number = 24;
  @State private selectedNodeId: string = '';
  private panStartX: number = 18;
  private panStartY: number = 24;
  private pinchStartScale: number = 0.90;
  private nodeDragStartX: number = 0;
  private nodeDragStartY: number = 0;
  private canvasReady: boolean = false;
  private canvasRequestId: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  // 画布 3 枚编辑弹层：添加节点 / 编辑节点参数 / 连线管理
  @State private showAddNodeSheet: boolean = false;
  @State private nodeSearchQuery: string = '';
  @State private showNodeEditorSheet: boolean = false;
  @State private editNodeId: string = '';
  @State private editNodeType: string = '';
  @State private editNodeName: string = '';
  @State private editNodeDesc: string = '';
  @State private editNodeTimeout: string = '';
  @State private editBoolParams: WorkflowBoolParamItem[] = [];
  @State private editTextParams: WorkflowTextParamItem[] = [];
  @State private newParamKey: string = '';
  @State private newParamVal: string = '';
  @State private showLinkSheet: boolean = false;

  onBack: () => void = () => {};

  /** 进入工作流页面时读取自己的工作流。 */
  aboutToAppear(): void {
    this.loadWorkflows();
    if (this.wfTabIdx === 1) { this.loadSharePage(true); }
  }

  /** 离开页面时使仍在读取的社区工作流失效。 */
  aboutToDisappear(): void {
    this.shareGeneration += 1;
    this.loadingShares = false;
    this.loadingMoreShares = false;
  }

  /** 读取工作流列表；请求失败时展示错误态，不伪装成空列表。 */
  private async loadWorkflows(): Promise<void> {
    this.loading = true;
    this.workflowLoadError = '';
    try {
      this.workflows = await MoviePilotRepository.shared().fetchWorkflows();
    } catch {
      this.workflows = [];
      this.workflowLoadError = '工作流列表读取失败，请检查连接后重试';
    }
    this.loading = false;
  }

  /** 只提交明确的搜索词，清空后恢复服务端的默认目录。 */
  private submitShareSearch(): void {
    this.shareName = this.shareDraft.trim();
    this.loadSharePage(true);
  }

  /** 刷新从第一页开始，后续页保留已经显示的工作流与服务端顺序。 */
  private async loadSharePage(reset: boolean): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.authLifecycleGeneration();
    if (reset) {
      this.shareGeneration += 1;
      this.loadingShares = true;
      this.loadingMoreShares = false;
      if (this.shareOwner >= 0 && this.shareOwner !== owner) {
        this.shareDraft = '';
        this.shareName = '';
      }
      if (this.shareOwner !== owner || this.appliedShareName !== this.shareName) {
        this.shareOwner = owner;
        this.appliedShareName = this.shareName;
        this.shares = [];
        this.sharesReady = false;
        this.sharesHaveMore = false;
      }
    } else {
      if (this.shareOwner !== owner || this.loadingShares || this.loadingMoreShares ||
        !this.sharesHaveMore || this.failedSharePage === 1) { return; }
      this.loadingMoreShares = true;
    }
    const requested = this.shareGeneration;
    const page = reset ? 1 : this.shareNextPage;
    this.failedSharePage = 0;
    try {
      const batch = await repo.fetchWorkflowShares(page, HarmonyWorkflowCanvasPage.SHARE_PAGE_SIZE, this.shareName);
      if (requested !== this.shareGeneration || owner !== repo.authLifecycleGeneration()) { return; }
      const shown: MpWorkflowShareItem[] = reset ? [] : this.shares.slice();
      const known = new Set<number>(shown.map((item: MpWorkflowShareItem): number => item.id));
      for (const item of batch) {
        if (!known.has(item.id)) {
          known.add(item.id);
          shown.push(item);
        }
      }
      this.shares = shown;
      this.shareNextPage = page + 1;
      this.sharesHaveMore = batch.length >= HarmonyWorkflowCanvasPage.SHARE_PAGE_SIZE;
      this.sharesReady = true;
    } catch {
      if (requested === this.shareGeneration && owner === repo.authLifecycleGeneration()) {
        this.failedSharePage = page;
      }
    } finally {
      if (requested === this.shareGeneration && owner === repo.authLifecycleGeneration()) {
        this.loadingShares = false;
        this.loadingMoreShares = false;
      }
    }
  }

  private stateLabel(state: string): string {
    const st = (state || '').toUpperCase();
    if (st === 'R') { return '运行中'; }
    if (st === 'S') { return '已完成'; }
    if (st === 'F') { return '失败'; }
    if (st === 'P' || st === 'PAUSE' || st === 'STOP') { return '已停用'; }
    return '待触发';
  }

  private stateColor(state: string): string {
    const st = (state || '').toUpperCase();
    if (st === 'R') { return '#317AF7'; }
    if (st === 'S') { return '#34C759'; }
    if (st === 'F') { return '#E84855'; }
    if (st === 'P' || st === 'PAUSE' || st === 'STOP') { return '#F29B38'; }
    return this.accentHex;
  }

  private isPaused(wf: MpWorkflowItem): boolean {
    const st = (wf.state || '').toUpperCase();
    return st === 'P' || st === 'PAUSE' || st === 'STOP';
  }

  private triggerSummary(wf: MpWorkflowItem): string {
    const tt = (wf.triggerType || 'timer').toLowerCase();
    if (tt === 'event') {
      return `事件 · ${(wf.eventType && wf.eventType.length > 0) ? wf.eventType : '未设置'}`;
    }
    if (tt === 'manual') {
      return '手动触发';
    }
    return wf.timer.length > 0 ? RustCoreBridge.analyzeCron(wf.timer).descriptionZh : '手动触发';
  }

  private openCreateWorkflow(): void {
    this.wfEditCreate = true;
    this.wfEditTarget = null;
    this.wfEditName = '';
    this.wfEditDesc = '';
    this.wfEditTriggerType = 'timer';
    this.wfEditTimer = '0 */6 * * *';
    this.wfEditEventType = '';
    this.wfEditSaving = false;
    this.showWfEditorSheet = true;
  }

  /** 打开基本信息编辑前读取完整详情，保存始终使用本次读取的定义版本。 */
  private async openEditWorkflow(wf: MpWorkflowItem): Promise<void> {
    this.notice = '正在读取工作流详情';
    let detail: MpWorkflowItem | null = null;
    try {
      detail = await MoviePilotRepository.shared().fetchWorkflowDetail(wf.id);
    } catch {
      detail = null;
    }
    if (!detail) {
      this.notice = '工作流详情读取失败，未打开编辑，请重试';
      return;
    }
    if (detail.definitionRevision === undefined || detail.definitionRevision < 0) {
      this.notice = '当前后端未提供工作流定义版本，请先升级 MoviePilot 后端';
      return;
    }
    this.notice = '';
    this.wfEditCreate = false;
    this.wfEditTarget = detail;
    this.wfEditName = detail.name;
    this.wfEditDesc = detail.description;
    this.wfEditTriggerType = (detail.triggerType && detail.triggerType.length > 0) ? detail.triggerType : 'timer';
    this.wfEditTimer = detail.timer;
    this.wfEditEventType = detail.eventType ?? '';
    this.wfEditSaving = false;
    this.showWfEditorSheet = true;
  }

  /** 使用打开编辑时取得的完整详情版本执行 CAS，失败时保留表单草稿。 */
  private async saveWorkflowForm(): Promise<void> {
    if (this.wfEditSaving || this.wfEditName.trim().length === 0) { return; }
    this.wfEditSaving = true;
    const repo = MoviePilotRepository.shared();
    let res: MpOperationOutcome;
    try {
    if (this.wfEditCreate) {
      res = await repo.createWorkflow(
        this.wfEditName.trim(),
        this.wfEditDesc.trim(),
        this.wfEditTriggerType,
        this.wfEditTimer.trim(),
        this.wfEditEventType.trim()
      );
    } else {
      const detail = this.wfEditTarget;
      if (!detail) {
        this.wfEditSaving = false;
        this.notice = '工作流详情读取失败，未保存任何修改，请重新打开后重试';
        return;
      }
      if (detail.definitionRevision === undefined || detail.definitionRevision < 0) {
        this.wfEditSaving = false;
        this.notice = '当前后端未提供工作流定义版本，请先升级 MoviePilot 后端';
        return;
      }
      res = await repo.updateWorkflow({
        id: detail.id,
        name: this.wfEditName.trim(),
        description: this.wfEditDesc.trim(),
        triggerType: this.wfEditTriggerType,
        timer: this.wfEditTriggerType === 'timer' ? this.wfEditTimer.trim() : '',
        eventType: this.wfEditTriggerType === 'event' ? this.wfEditEventType.trim() : '',
        state: detail.state,
        result: detail.result,
        runCount: detail.runCount,
        actionCount: detail.actionCount,
        actions: detail.actions,
        flows: detail.flows,
        rawJson: detail.rawJson,
        definitionRevision: detail.definitionRevision
      });
    }
    } catch {
      this.wfEditSaving = false;
      this.notice = '保存工作流失败，草稿已保留';
      return;
    }
    this.wfEditSaving = false;
    this.notice = res.message;
    if (res.ok) {
      this.showWfEditorSheet = false;
      await this.loadWorkflows();
    }
  }

  private async handleRun(wf: MpWorkflowItem, fromBegin: boolean = true): Promise<void> {
    if (this.busyWfId === wf.id) { return; }
    this.busyWfId = wf.id;
    const ok = await MoviePilotRepository.shared().runWorkflow(wf.id, fromBegin);
    this.busyWfId = -1;
    this.notice = ok
      ? (fromBegin ? `已从头执行工作流「${wf.name}」` : `已继续执行工作流「${wf.name}」`)
      : '执行工作流失败';
    if (ok) { await this.loadWorkflows(); }
  }

  private async handleToggleState(wf: MpWorkflowItem): Promise<void> {
    if (this.busyWfId === wf.id) { return; }
    this.busyWfId = wf.id;
    const paused = this.isPaused(wf);
    const ok = paused
      ? await MoviePilotRepository.shared().startWorkflow(wf.id)
      : await MoviePilotRepository.shared().pauseWorkflow(wf.id);
    this.busyWfId = -1;
    this.notice = ok ? (paused ? `已启用「${wf.name}」` : `已停用「${wf.name}」`) : '切换工作流状态失败';
    if (ok) { await this.loadWorkflows(); }
  }

  private async handleShareWorkflow(wf: MpWorkflowItem): Promise<void> {
    if (this.busyWfId === wf.id) { return; }
    this.busyWfId = wf.id;
    const res = await MoviePilotRepository.shared().shareWorkflow(wf);
    this.busyWfId = -1;
    this.notice = res.message;
    if (res.ok) {
      this.shares = [];
    }
  }

  private confirmResetWorkflow(wf: MpWorkflowItem): void {
    this.getUIContext().showAlertDialog({
      title: '重置工作流状态',
      message: `确定要重置工作流「${wf.name}」的执行状态和上下文进度吗？`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认重置',
        fontColor: '#F29B38',
        action: () => {
          MoviePilotRepository.shared().resetWorkflow(wf.id).then(async (res) => {
            this.notice = res.message;
            if (res.ok) { await this.loadWorkflows(); }
          });
        }
      }
    });
  }

  private confirmDeleteWorkflow(wf: MpWorkflowItem): void {
    this.getUIContext().showAlertDialog({
      title: '删除工作流',
      message: `确定要永久删除工作流「${wf.name}」吗？此操作不可撤销。`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: () => {
          this.executeDeleteWorkflow(wf);
        }
      }
    });
  }

  private async executeDeleteWorkflow(wf: MpWorkflowItem): Promise<void> {
    this.busyWfId = wf.id;
    const ok = await MoviePilotRepository.shared().deleteWorkflow(wf.id);
    this.busyWfId = -1;
    this.notice = ok ? `已删除工作流「${wf.name}」` : '删除工作流失败';
    if (ok) {
      await this.loadWorkflows();
    }
  }

  /** 复用本账号可见的工作流分享并刷新自己的工作流列表。 */
  private async handleForkShare(sh: MpWorkflowShareItem): Promise<void> {
    const repo = MoviePilotRepository.shared();
    if (this.forkingId === sh.id || this.shareOwner !== repo.authLifecycleGeneration()) { return; }
    const owner = this.shareOwner;
    this.forkingId = sh.id;
    const ok = await repo.forkWorkflow(sh);
    this.forkingId = -1;
    if (owner !== repo.authLifecycleGeneration()) { return; }
    this.notice = ok ? `已复用工作流「${sh.shareTitle || sh.name}」` : '复用工作流失败';
    if (ok) {
      await this.loadWorkflows();
    }
  }

  // ==================== 全屏可编辑画布 ====================

  /** 先加载含定义版本的完整详情，成功前不开放编辑或保存。 */
  private async enterCanvas(wf: MpWorkflowItem): Promise<void> {
    const requestId = ++this.canvasRequestId;
    this.canvasWorkflow = wf;
    this.canvasNodes = [];
    this.canvasEdges = [];
    this.selectedNodeId = '';
    this.scaleVal = 0.88;
    this.offsetX = 18;
    this.offsetY = 24;
    this.canvasDirty = false;
    this.canvasSaving = false;
    this.canvasDetailLoaded = false;
    this.canvasDetailError = '';
    this.canvasReady = false;
    this.canvasMode = true;
    this.canvasLoading = true;
    const repo = MoviePilotRepository.shared();
    try {
      const detail = await repo.fetchWorkflowDetail(wf.id);
      if (requestId !== this.canvasRequestId || !this.canvasMode) { return; }
      if (!detail) {
        this.canvasDetailError = '工作流详情读取失败，请重试';
      } else if (detail.definitionRevision === undefined || detail.definitionRevision < 0) {
        this.canvasDetailError = '当前后端未提供工作流定义版本，请先升级 MoviePilot 后端';
        this.canvasWorkflow = detail;
      } else if (!detail.rawJson || detail.rawJson.length < 2) {
        this.canvasDetailError = '工作流详情不完整，未开放编辑，请重新加载';
        this.canvasWorkflow = detail;
      } else {
        this.canvasWorkflow = detail;
        this.canvasNodes = detail.actions ? detail.actions.slice() : [];
        this.canvasEdges = detail.flows ? detail.flows.slice() : [];
        this.canvasDetailLoaded = true;
      }
      if (this.actionCatalog.length === 0) {
        try {
          this.actionCatalog = await repo.fetchWorkflowActionCatalog();
        } catch {
          this.actionCatalog = [];
        }
      }
    } catch {
      if (requestId === this.canvasRequestId) {
        this.canvasDetailError = '工作流详情读取失败，请重试';
      }
    } finally {
      if (requestId === this.canvasRequestId) {
        this.canvasLoading = false;
        this.drawEdges();
      }
    }
  }

  /** 重新请求当前工作流详情，详情门禁未通过前仍禁止编辑。 */
  private async retryCanvasDetail(): Promise<void> {
    if (this.canvasWorkflow) { await this.enterCanvas(this.canvasWorkflow); }
  }

  private selectedNodeObj(): MpWorkflowActionNode | null {
    if (this.selectedNodeId.length === 0) { return null; }
    for (let i = 0; i < this.canvasNodes.length; i++) {
      if (this.canvasNodes[i].id === this.selectedNodeId) {
        return this.canvasNodes[i];
      }
    }
    return null;
  }

  private filteredCatalog(): MpWorkflowActionDef[] {
    const q = this.nodeSearchQuery.trim().toLowerCase();
    if (q.length === 0) { return this.actionCatalog; }
    return this.actionCatalog.filter((item: MpWorkflowActionDef) => {
      return item.name.toLowerCase().includes(q)
        || item.type.toLowerCase().includes(q)
        || item.description.toLowerCase().includes(q);
    });
  }

  private otherCanvasNodes(): MpWorkflowActionNode[] {
    return this.canvasNodes.filter((n: MpWorkflowActionNode) => n.id !== this.selectedNodeId);
  }

  private hasEdgeBetween(sourceId: string, targetId: string): boolean {
    for (let i = 0; i < this.canvasEdges.length; i++) {
      if (this.canvasEdges[i].source === sourceId && this.canvasEdges[i].target === targetId) {
        return true;
      }
    }
    return false;
  }

  /** 仅在完整详情加载后修改连线，避免基于列表快照覆盖定义。 */
  private toggleEdgeBetween(sourceId: string, targetId: string, enabled: boolean): void {
    if (!this.canvasDetailLoaded || this.canvasSaving) { return; }
    if (enabled) {
      if (!this.hasEdgeBetween(sourceId, targetId)) {
        const next = this.canvasEdges.slice();
        next.push({
          id: `edge_${sourceId}_${targetId}`,
          source: sourceId,
          target: targetId,
          animated: true
        });
        this.canvasEdges = next;
      }
    } else {
      this.canvasEdges = this.canvasEdges.filter(
        (e: MpWorkflowFlowEdge) => !(e.source === sourceId && e.target === targetId)
      );
    }
    this.canvasDirty = true;
    this.drawEdges();
  }

  /** 仅在完整详情加载后追加动作节点。 */
  private appendNodeFromCatalog(def: MpWorkflowActionDef): void {
    if (!this.canvasDetailLoaded || this.canvasSaving) { return; }
    const anchor = this.selectedNodeObj() ?? (this.canvasNodes.length > 0 ? this.canvasNodes[this.canvasNodes.length - 1] : null);
    const newId = `node_${Date.now().toString(16).slice(-6)}_${this.canvasNodes.length + 1}`;
    const newX = anchor ? anchor.posX + NODE_CARD_W + 64 : 32;
    const newY = anchor ? anchor.posY : 56;
    const nextNodes = this.canvasNodes.slice();
    nextNodes.push({
      id: newId,
      name: def.name.length > 0 ? def.name : def.type,
      type: def.type,
      description: def.description,
      posX: Math.round(newX),
      posY: Math.round(newY),
      dataJson: def.dataJson.length > 0 ? def.dataJson : '{}'
    });
    this.canvasNodes = nextNodes;
    if (anchor) {
      const nextEdges = this.canvasEdges.slice();
      nextEdges.push({
        id: `edge_${anchor.id}_${newId}`,
        source: anchor.id,
        target: newId,
        animated: true
      });
      this.canvasEdges = nextEdges;
    }
    this.selectedNodeId = newId;
    this.canvasDirty = true;
    this.showAddNodeSheet = false;
    this.drawEdges();
  }

  /** 仅在完整详情加载后打开节点参数编辑器。 */
  private openNodeEditor(node: MpWorkflowActionNode): void {
    if (!this.canvasDetailLoaded || this.canvasSaving) { return; }
    this.editNodeId = node.id;
    this.editNodeType = node.type;
    this.editNodeName = node.name;
    this.editNodeDesc = node.description ?? '';
    this.editNodeTimeout = (node.timeout !== undefined && node.timeout > 0) ? String(node.timeout) : '';
    const parsed = parseJsonRecordSafe(node.dataJson ?? '{}');
    const keys = Object.keys(parsed).sort();
    const bools: WorkflowBoolParamItem[] = [];
    const texts: WorkflowTextParamItem[] = [];
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const v = parsed[k];
      if (typeof v === 'boolean') {
        bools.push({ key: k, value: v });
      } else if (typeof v === 'number') {
        texts.push({ key: k, value: String(v), isNumeric: true });
      } else if (typeof v === 'string') {
        texts.push({ key: k, value: v, isNumeric: false });
      } else {
        texts.push({ key: k, value: JSON.stringify(v), isNumeric: false });
      }
    }
    this.editBoolParams = bools;
    this.editTextParams = texts;
    this.newParamKey = '';
    this.newParamVal = '';
    this.showNodeEditorSheet = true;
  }

  /** 应用节点参数草稿；详情门禁未通过时不接受编辑。 */
  private applyNodeEditorChanges(): void {
    if (!this.canvasDetailLoaded || this.canvasSaving) { return; }
    const rebuilt: Record<string, Object> = {};
    for (let i = 0; i < this.editBoolParams.length; i++) {
      rebuilt[this.editBoolParams[i].key] = this.editBoolParams[i].value;
    }
    for (let i = 0; i < this.editTextParams.length; i++) {
      const item = this.editTextParams[i];
      if (item.isNumeric && item.value.trim().length > 0 && !Number.isNaN(Number(item.value.trim()))) {
        rebuilt[item.key] = Number(item.value.trim());
      } else if ((item.value.startsWith('{') && item.value.endsWith('}')) || (item.value.startsWith('[') && item.value.endsWith(']'))) {
        try {
          rebuilt[item.key] = JSON.parse(item.value) as Object;
        } catch {
          rebuilt[item.key] = item.value;
        }
      } else {
        rebuilt[item.key] = item.value;
      }
    }
    const parsedTimeout = parseInt(this.editNodeTimeout.trim(), 10);
    const nextNodes: MpWorkflowActionNode[] = [];
    for (let i = 0; i < this.canvasNodes.length; i++) {
      const cur = this.canvasNodes[i];
      if (cur.id === this.editNodeId) {
        nextNodes.push({
          id: cur.id,
          type: cur.type,
          name: this.editNodeName.trim().length > 0 ? this.editNodeName.trim() : cur.name,
          description: this.editNodeDesc.trim(),
          posX: cur.posX,
          posY: cur.posY,
          dataJson: JSON.stringify(rebuilt),
          timeout: !Number.isNaN(parsedTimeout) && parsedTimeout > 0 ? parsedTimeout : undefined,
          failPolicy: cur.failPolicy
        });
      } else {
        nextNodes.push(cur);
      }
    }
    this.canvasNodes = nextNodes;
    this.canvasDirty = true;
    this.showNodeEditorSheet = false;
    this.drawEdges();
  }

  /** 删除选中节点及关联连线；仅在详情完整时允许变更。 */
  private deleteSelectedNode(): void {
    if (!this.canvasDetailLoaded || this.canvasSaving) { return; }
    if (this.selectedNodeId.length === 0) { return; }
    const removing = this.selectedNodeId;
    this.canvasNodes = this.canvasNodes.filter((n: MpWorkflowActionNode) => n.id !== removing);
    this.canvasEdges = this.canvasEdges.filter((e: MpWorkflowFlowEdge) => e.source !== removing && e.target !== removing);
    this.selectedNodeId = '';
    this.canvasDirty = true;
    this.drawEdges();
  }

  /** 使用详情版本提交节点定义；失败时保留草稿，成功后本地版本递增。 */
  private async saveCanvas(): Promise<void> {
    if (!this.canvasWorkflow || this.canvasSaving) { return; }
    if (!this.canvasDetailLoaded || this.canvasWorkflow.definitionRevision === undefined
      || this.canvasWorkflow.definitionRevision < 0) {
      this.notice = this.canvasDetailError.length > 0
        ? this.canvasDetailError : '工作流详情未完整读取，请重试后再保存';
      return;
    }
    this.canvasSaving = true;
    const requestId = this.canvasRequestId;
    const revision = this.canvasWorkflow.definitionRevision;
    const payload: MpWorkflowItem = {
      id: this.canvasWorkflow.id,
      name: this.canvasWorkflow.name,
      description: this.canvasWorkflow.description,
      timer: this.canvasWorkflow.timer,
      triggerType: this.canvasWorkflow.triggerType ?? 'timer',
      eventType: this.canvasWorkflow.eventType ?? '',
      state: this.canvasWorkflow.state,
      result: this.canvasWorkflow.result,
      runCount: this.canvasWorkflow.runCount,
      actionCount: this.canvasNodes.length,
      actions: this.canvasNodes.slice(),
      flows: this.canvasEdges.slice(),
      rawJson: this.canvasWorkflow.rawJson,
      definitionRevision: this.canvasWorkflow.definitionRevision
    };
    let res: MpOperationOutcome;
    try {
      res = await MoviePilotRepository.shared().updateWorkflow(payload);
    } catch {
      if (requestId !== this.canvasRequestId || !this.canvasMode) { return; }
      this.canvasSaving = false;
      this.notice = '保存工作流失败，草稿已保留';
      return;
    }
    if (requestId !== this.canvasRequestId || !this.canvasMode) { return; }
    this.canvasSaving = false;
    this.notice = res.message;
    if (res.ok) {
      payload.definitionRevision = revision + 1;
      this.canvasWorkflow = payload;
      this.workflows = this.workflows.map((item: MpWorkflowItem) => item.id === payload.id ? payload : item);
      this.canvasDirty = false;
    }
  }

  private drawEdges(): void {
    if (!this.canvasReady) { return; }
    const w = this.ctx.width > 0 ? this.ctx.width : 1200;
    const h = this.ctx.height > 0 ? this.ctx.height : 1200;
    this.ctx.clearRect(0, 0, w, h);

    // 点阵网格
    const step = 28 * this.scaleVal;
    if (step > 8) {
      this.ctx.fillStyle = this.isDark ? '#1EFFFFFF' : '#1A000000';
      let gx = ((this.offsetX % step) + step) % step;
      while (gx < w) {
        let gy = ((this.offsetY % step) + step) % step;
        while (gy < h) {
          this.ctx.beginPath();
          this.ctx.arc(gx, gy, 1.3, 0, Math.PI * 2);
          this.ctx.fill();
          gy += step;
        }
        gx += step;
      }
    }

    // 贝塞尔连线 + 方向箭头
    this.ctx.lineCap = 'round';
    for (let i = 0; i < this.canvasEdges.length; i++) {
      const edge = this.canvasEdges[i];
      const src = this.canvasNodes.find((n: MpWorkflowActionNode) => n.id === edge.source);
      const dst = this.canvasNodes.find((n: MpWorkflowActionNode) => n.id === edge.target);
      if (!src || !dst) { continue; }
      const highlighted = this.selectedNodeId.length === 0
        || edge.source === this.selectedNodeId
        || edge.target === this.selectedNodeId;
      const isHorizontal = dst.posX > src.posX + NODE_CARD_W * 0.55;
      let sx: number;
      let sy: number;
      let ex: number;
      let ey: number;
      let c1x: number;
      let c1y: number;
      let c2x: number;
      let c2y: number;
      if (isHorizontal) {
        sx = (src.posX + NODE_CARD_W) * this.scaleVal + this.offsetX;
        sy = (src.posY + NODE_CARD_H * 0.5) * this.scaleVal + this.offsetY;
        ex = dst.posX * this.scaleVal + this.offsetX;
        ey = (dst.posY + NODE_CARD_H * 0.5) * this.scaleVal + this.offsetY;
        const span = Math.max(36 * this.scaleVal, Math.abs(ex - sx) * 0.48);
        c1x = sx + span; c1y = sy;
        c2x = ex - span; c2y = ey;
      } else {
        sx = (src.posX + NODE_CARD_W * 0.5) * this.scaleVal + this.offsetX;
        sy = (src.posY + NODE_CARD_H) * this.scaleVal + this.offsetY;
        ex = (dst.posX + NODE_CARD_W * 0.5) * this.scaleVal + this.offsetX;
        ey = dst.posY * this.scaleVal + this.offsetY;
        const span = Math.max(32 * this.scaleVal, Math.abs(ey - sy) * 0.50);
        c1x = sx; c1y = sy + span;
        c2x = ex; c2y = ey - span;
      }
      const strokeColor = highlighted ? this.accentHex : (this.isDark ? '#55FFFFFF' : '#55000000');
      this.ctx.strokeStyle = strokeColor;
      this.ctx.lineWidth = (highlighted ? 2.8 : 2.0) * this.scaleVal;
      this.ctx.beginPath();
      this.ctx.moveTo(sx, sy);
      this.ctx.bezierCurveTo(c1x, c1y, c2x, c2y, ex, ey);
      this.ctx.stroke();

      // 方向箭头
      const angle = Math.atan2(ey - c2y, ex - c2x);
      const aLen = 8.5 * this.scaleVal;
      const spread = 0.45;
      this.ctx.beginPath();
      this.ctx.moveTo(ex, ey);
      this.ctx.lineTo(ex - aLen * Math.cos(angle - spread), ey - aLen * Math.sin(angle - spread));
      this.ctx.moveTo(ex, ey);
      this.ctx.lineTo(ex - aLen * Math.cos(angle + spread), ey - aLen * Math.sin(angle + spread));
      this.ctx.stroke();

      this.ctx.fillStyle = strokeColor;
      this.ctx.beginPath();
      this.ctx.arc(sx, sy, 3.2 * this.scaleVal, 0, Math.PI * 2);
      this.ctx.fill();
    }
  }

  @Builder
  private workflowCardMenuBuilder(wf: MpWorkflowItem) {
    Menu() {
      MenuItem({ content: '编辑工作流' })
        .onClick(() => { this.openEditWorkflow(wf); })
      MenuItem({ content: '继续运行' })
        .onClick(() => { this.handleRun(wf, false); })
      MenuItem({ content: this.isPaused(wf) ? '启用工作流' : '停用工作流' })
        .onClick(() => { this.handleToggleState(wf); })
      MenuItem({ content: '分享到社区' })
        .onClick(() => { this.handleShareWorkflow(wf); })
      MenuItem({ content: '重置状态' })
        .onClick(() => { this.confirmResetWorkflow(wf); })
      MenuItem({ content: '删除工作流' })
        .contentFontColor('#E84855')
        .onClick(() => { this.confirmDeleteWorkflow(wf); })
    }
  }

  @Builder
  private wfEditorSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.wfEditCreate ? '新增工作流' : '编辑工作流',
        cancelText: '取消',
        actionText: this.wfEditSaving ? '保存中' : '保存',
        actionEnabled: !this.wfEditSaving && this.wfEditName.trim().length > 0,
        onCancel: () => { this.showWfEditorSheet = false; },
        onAction: () => { this.saveWorkflowForm(); }
      })
      Scroll() {
        Column({ space: 14 }) {
          HarmonyFormSectionHeader({ title: '基本信息' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            Column() {
              HarmonyFormInputRow({
                label: '工作流名称',
                value: this.wfEditName,
                placeholder: '例如：自动订阅清洗',
                onChange: (v: string) => { this.wfEditName = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '描述',
                value: this.wfEditDesc,
                placeholder: '可选，说明该工作流用途',
                onChange: (v: string) => { this.wfEditDesc = v; }
              })
            }.width('100%')
          }

          HarmonyFormSectionHeader({ title: '触发方式' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            Column() {
              Row({ space: 8 }) {
                NativeAdaptivePill({
                  title: '定时调度',
                  selected: this.wfEditTriggerType === 'timer',
                  onTap: () => { this.wfEditTriggerType = 'timer'; }
                })
                NativeAdaptivePill({
                  title: '事件触发',
                  selected: this.wfEditTriggerType === 'event',
                  onTap: () => { this.wfEditTriggerType = 'event'; }
                })
                NativeAdaptivePill({
                  title: '仅手动',
                  selected: this.wfEditTriggerType === 'manual',
                  onTap: () => { this.wfEditTriggerType = 'manual'; }
                })
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })

              if (this.wfEditTriggerType === 'timer') {
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: 'Cron 表达式',
                  value: this.wfEditTimer,
                  placeholder: '0 */6 * * *',
                  onChange: (v: string) => { this.wfEditTimer = v; }
                })
              } else if (this.wfEditTriggerType === 'event') {
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '事件标识',
                  value: this.wfEditEventType,
                  placeholder: '例如：transfer.complete',
                  onChange: (v: string) => { this.wfEditEventType = v; }
                })
              }
            }.width('100%')
          }

          if (this.wfEditTriggerType === 'timer' && this.wfEditTimer.trim().length > 0) {
            Text(RustCoreBridge.analyzeCron(this.wfEditTimer.trim()).descriptionZh)
              .fontSize(12)
              .fontColor(this.accentHex)
              .padding({ left: 6, right: 6 })
              .width('100%')
          }
        }.width('100%').padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  @Builder
  private addNodeSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '添加动作节点',
        cancelText: '关闭',
        onCancel: () => { this.showAddNodeSheet = false; }
      })
      HarmonyFormSearchBar({
        value: this.nodeSearchQuery,
        placeholder: '搜索动作名称或类型',
        onChange: (v: string) => { this.nodeSearchQuery = v; }
      })

      Scroll() {
        Column({ space: 8 }) {
          if (this.filteredCatalog().length === 0) {
            Text('暂无匹配的动作节点').fontSize(13).fontColor(mpSecondaryText(this.isDark)).margin({ top: 24 })
          } else {
            ForEach(this.filteredCatalog(), (def: MpWorkflowActionDef) => {
              Column() {
                CinematicPanel({ panelPadding: 14, cornerRadius: 14, interactive: true }) {
                  Column({ space: 3 }) {
                    Text(def.name).fontSize(14.5).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
                    Text(def.type).fontSize(11.5).fontColor(this.accentHex).width('100%')
                    if (def.description.length > 0) {
                      Text(def.description).fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(2).width('100%')
                    }
                  }.width('100%')
                }
              }
              .width('100%')
              .onClick(() => this.appendNodeFromCatalog(def))
            }, (def: MpWorkflowActionDef) => def.type)
          }
        }.padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  @Builder
  private nodeEditorSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '节点参数配置',
        cancelText: '取消',
        actionText: '应用',
        onCancel: () => { this.showNodeEditorSheet = false; },
        onAction: () => { this.applyNodeEditorChanges(); }
      })
      Scroll() {
        Column({ space: 14 }) {
          HarmonyFormSectionHeader({ title: '节点信息' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            Column() {
              HarmonyFormValueRow({
                label: '节点类型',
                value: this.editNodeType,
                valueColor: this.accentHex,
                showChevron: false
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '节点名称',
                value: this.editNodeName,
                placeholder: '节点名称',
                onChange: (v: string) => { this.editNodeName = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '节点说明',
                value: this.editNodeDesc,
                placeholder: '可选说明',
                onChange: (v: string) => { this.editNodeDesc = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '超时时间 (秒)',
                value: this.editNodeTimeout,
                placeholder: '留空使用默认',
                inputType: InputType.Number,
                onChange: (v: string) => { this.editNodeTimeout = v; }
              })
            }.width('100%')
          }

          if (this.editBoolParams.length > 0 || this.editTextParams.length > 0) {
            HarmonyFormSectionHeader({ title: '动作参数' })
            CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
              Column() {
                ForEach(this.editBoolParams, (bp: WorkflowBoolParamItem, idx: number) => {
                  Column() {
                    if (idx > 0) {
                      HarmonyFormDivider()
                    }
                    HarmonyFormToggleRow({
                      label: bp.key,
                      checked: bp.value,
                      onChange: (v: boolean) => {
                        const next = this.editBoolParams.slice();
                        next[idx] = { key: bp.key, value: v };
                        this.editBoolParams = next;
                      }
                    })
                  }.width('100%')
                }, (bp: WorkflowBoolParamItem) => `bp_${bp.key}`)

                ForEach(this.editTextParams, (tp: WorkflowTextParamItem, idx: number) => {
                  Column() {
                    if (idx > 0 || this.editBoolParams.length > 0) {
                      HarmonyFormDivider()
                    }
                    HarmonyFormInputRow({
                      label: tp.key,
                      value: tp.value,
                      placeholder: tp.key,
                      inputType: tp.isNumeric ? InputType.Number : InputType.Normal,
                      onChange: (v: string) => {
                        const next = this.editTextParams.slice();
                        next[idx] = { key: tp.key, value: v, isNumeric: tp.isNumeric };
                        this.editTextParams = next;
                      }
                    })
                  }.width('100%')
                }, (tp: WorkflowTextParamItem) => `tp_${tp.key}`)
              }.width('100%')
            }
          }

          HarmonyFormSectionHeader({ title: '新增自定义参数' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            Column() {
              HarmonyFormInputRow({
                label: '参数键',
                value: this.newParamKey,
                placeholder: '例如：timeout',
                onChange: (v: string) => { this.newParamKey = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '参数值',
                value: this.newParamVal,
                placeholder: '参数内容',
                onChange: (v: string) => { this.newParamVal = v; }
              })
            }.width('100%')
          }
          Button('添加自定义参数')
            .width('100%')
            .height(42)
            .borderRadius(21)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .fontColor(this.newParamKey.trim().length > 0 ? this.accentHex : mpSecondaryText(this.isDark))
            .fontWeight(FontWeight.Medium)
            .fontSize(14)
            .enabled(this.newParamKey.trim().length > 0)
            .onClick(() => {
              const k = this.newParamKey.trim();
              if (k.length === 0) { return; }
              const next = this.editTextParams.slice();
              next.push({ key: k, value: this.newParamVal.trim(), isNumeric: false });
              this.editTextParams = next;
              this.newParamKey = '';
              this.newParamVal = '';
            })
        }.width('100%').padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  @Builder
  private linkSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '连线管理',
        cancelText: '完成',
        onCancel: () => { this.showLinkSheet = false; }
      })
      Text(`从「${this.selectedNodeObj()?.name ?? ''}」指向下游节点`)
        .fontSize(12.5)
        .fontColor(mpSecondaryText(this.isDark))
        .width('100%')

      Scroll() {
        Column({ space: 8 }) {
          if (this.otherCanvasNodes().length === 0) {
            Text('画布中暂无其他节点，请先添加更多动作节点。')
              .fontSize(13)
              .fontColor(mpSecondaryText(this.isDark))
              .margin({ top: 24 })
          } else {
            ForEach(this.otherCanvasNodes(), (target: MpWorkflowActionNode) => {
              CinematicPanel({ panelPadding: 14, cornerRadius: 14 }) {
                Row() {
                  Column({ space: 2 }) {
                    Text(target.name).fontSize(14.5).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                    Text(target.type).fontSize(11.5).fontColor(mpSecondaryText(this.isDark))
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                  Toggle({
                    type: ToggleType.Switch,
                    isOn: this.hasEdgeBetween(this.selectedNodeId, target.id)
                  })
                    .selectedColor(this.accentHex)
                    .onChange((v: boolean) => {
                      this.toggleEdgeBetween(this.selectedNodeId, target.id, v);
                    })
                }.width('100%')
              }
            }, (target: MpWorkflowActionNode) => `lnk_${target.id}_${this.hasEdgeBetween(this.selectedNodeId, target.id)}`)
          }
        }.padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  build() {
    Column({ space: 8 }) {
      if (this.canvasMode) {
        NativeBackHeader({
          title: this.canvasWorkflow?.name ?? '工作流画布',
          subtitle: `${this.canvasNodes.length} 节点 · ${this.canvasEdges.length} 连线`,
          secondarySymbol: 'sys.symbol.plus',
          secondaryAccessibility: '添加动作节点',
          trailingText: this.canvasSaving ? '保存中' : '保存',
          trailingPrimary: true,
          onBack: () => {
            this.canvasRequestId++;
            this.canvasMode = false;
            this.loadWorkflows();
          },
          onSecondaryClick: () => {
            if (!this.canvasDetailLoaded || this.canvasSaving) {
              this.notice = this.canvasDetailError.length > 0 ? this.canvasDetailError : '请先完整加载工作流详情';
              return;
            }
            this.nodeSearchQuery = '';
            this.showAddNodeSheet = true;
          },
          onTrailingClick: () => { this.saveCanvas(); }
        })

        Row({ space: 8 }) {
          if (this.canvasWorkflow) {
            NativeAdaptiveBadge({
              text: this.stateLabel(this.canvasWorkflow.state),
              tintHex: this.stateColor(this.canvasWorkflow.state)
            })
          }
          if (this.canvasDirty) {
            NativeAdaptiveBadge({ text: '未保存', tintHex: '#F29B38' })
          }
          Blank()
          Button('-')
            .width(30).height(28).borderRadius(14)
            .fontSize(14).fontWeight(FontWeight.Bold)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .fontColor(mpPrimaryText(this.isDark))
            .onClick(() => {
              this.scaleVal = Math.max(0.5, Number((this.scaleVal - 0.12).toFixed(2)));
              this.drawEdges();
            })
          Text(`${Math.round(this.scaleVal * 100)}%`)
            .fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accentHex)
            .padding({ left: 6, right: 6, top: 4, bottom: 4 })
            .borderRadius(10)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .onClick(() => {
              this.scaleVal = 0.88;
              this.offsetX = 18;
              this.offsetY = 24;
              this.drawEdges();
            })
          Button('+')
            .width(30).height(28).borderRadius(14)
            .fontSize(14).fontWeight(FontWeight.Bold)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .fontColor(mpPrimaryText(this.isDark))
            .onClick(() => {
              this.scaleVal = Math.min(1.6, Number((this.scaleVal + 0.12).toFixed(2)));
              this.drawEdges();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        if (this.notice.length > 0) {
          Text(this.notice).fontSize(12).fontColor('#34C759').padding({ left: 16, right: 16 }).width('100%')
        }

        Stack({ alignContent: Alignment.TopStart }) {
          Canvas(this.ctx)
            .width('100%')
            .height('100%')
            .onReady(() => {
              this.canvasReady = true;
              this.drawEdges();
            })
            .onClick(() => {
              if (!this.canvasDetailLoaded) { return; }
              this.selectedNodeId = '';
              this.drawEdges();
            })

          if (this.canvasLoading) {
            Column() {
              HarmonyWorkflowCanvasSkeleton()
            }.width('100%').padding(20)
          } else if (!this.canvasDetailLoaded) {
            Column({ space: 12 }) {
              Text(this.canvasDetailError.length > 0 ? this.canvasDetailError : '工作流详情尚未加载')
                .fontSize(14).fontColor(mpSecondaryText(this.isDark)).textAlign(TextAlign.Center)
              Button('重新加载详情')
                .height(38).padding({ left: 18, right: 18 }).borderRadius(19)
                .backgroundColor(this.accentHex).fontColor(Color.White).fontSize(13).fontWeight(FontWeight.Bold)
                .onClick(() => { this.retryCanvasDetail(); })
            }
            .width('100%').height('100%').padding(28)
            .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
          } else if (this.canvasNodes.length === 0) {
            Column({ space: 10 }) {
              Text('当前工作流还没有节点').fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              Text('点击右上角「+」添加动作节点并自动编排连线，拖动节点即可调整位置。')
                .fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).textAlign(TextAlign.Center)
              Button('添加动作节点')
                .height(38).padding({ left: 18, right: 18 }).borderRadius(19)
                .backgroundColor(this.accentHex).fontColor(Color.White).fontSize(13).fontWeight(FontWeight.Bold)
                .onClick(() => {
                  this.nodeSearchQuery = '';
                  this.showAddNodeSheet = true;
                })
            }
            .width('100%')
            .height('100%')
            .padding(28)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.canvasNodes, (nd: MpWorkflowActionNode) => {
              Column({ space: 3 }) {
                Row({ space: 6 }) {
                  Column()
                    .width(7).height(7).borderRadius(3.5)
                    .backgroundColor(this.selectedNodeId === nd.id ? this.accentHex : '#34C759')
                  Text(nd.name)
                    .fontSize(12.5)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }.width('100%')
                Text(nd.type)
                  .fontSize(10)
                  .fontColor(this.accentHex)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                if ((nd.description ?? '').length > 0) {
                  Text(nd.description ?? '')
                    .fontSize(10.5)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
              }
              .width(NODE_CARD_W)
              .height(NODE_CARD_H)
              .padding({ left: 11, right: 11, top: 8, bottom: 8 })
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Start)
              .borderRadius(14)
              .backgroundColor(this.selectedNodeId === nd.id
                ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '44' : '22')
                : (this.isDark ? '#E01B2230' : '#F5FFFFFF'))
              .border({
                width: this.selectedNodeId === nd.id ? 1.5 : 0.85,
                color: this.selectedNodeId === nd.id ? this.accentHex : HarmonyThemeColors.borderSubtle(this.isDark),
                radius: 14
              })
              .scale({ x: this.scaleVal, y: this.scaleVal, centerX: 0, centerY: 0 })
              .position({
                x: nd.posX * this.scaleVal + this.offsetX,
                y: nd.posY * this.scaleVal + this.offsetY
              })
              .onClick(() => {
                this.selectedNodeId = nd.id;
                this.drawEdges();
              })
              .gesture(
                PanGesture()
                  .onActionStart(() => {
                    if (!this.canvasDetailLoaded || this.canvasSaving) { return; }
                    this.selectedNodeId = nd.id;
                    this.nodeDragStartX = nd.posX;
                    this.nodeDragStartY = nd.posY;
                  })
                  .onActionUpdate((ev: GestureEvent) => {
                    if (!this.canvasDetailLoaded || this.canvasSaving) { return; }
                    const nextX = Math.round(this.nodeDragStartX + ev.offsetX / this.scaleVal);
                    const nextY = Math.round(this.nodeDragStartY + ev.offsetY / this.scaleVal);
                    const nextNodes: MpWorkflowActionNode[] = [];
                    for (let idx = 0; idx < this.canvasNodes.length; idx++) {
                      const item = this.canvasNodes[idx];
                      if (item.id === nd.id) {
                        nextNodes.push({
                          id: item.id,
                          name: item.name,
                          type: item.type,
                          description: item.description,
                          posX: nextX,
                          posY: nextY,
                          dataJson: item.dataJson,
                          timeout: item.timeout,
                          failPolicy: item.failPolicy
                        });
                      } else {
                        nextNodes.push(item);
                      }
                    }
                    this.canvasNodes = nextNodes;
                    this.canvasDirty = true;
                    this.drawEdges();
                  })
              )
            }, (nd: MpWorkflowActionNode) => `${nd.id}_${nd.name}_${nd.posX}_${nd.posY}`)
          }
        }
        .width('100%')
        .layoutWeight(1)
        .clip(true)
        .backgroundColor(this.isDark ? '#10FFFFFF' : '#08000000')
        .gesture(
          GestureGroup(GestureMode.Parallel,
            PanGesture()
              .onActionStart(() => {
                this.panStartX = this.offsetX;
                this.panStartY = this.offsetY;
              })
              .onActionUpdate((ev: GestureEvent) => {
                this.offsetX = Math.round(this.panStartX + ev.offsetX);
                this.offsetY = Math.round(this.panStartY + ev.offsetY);
                this.drawEdges();
              }),
            PinchGesture()
              .onActionStart(() => {
                this.pinchStartScale = this.scaleVal;
              })
              .onActionUpdate((ev: GestureEvent) => {
                this.scaleVal = Math.max(0.5, Math.min(1.6, Number((this.pinchStartScale * ev.scale).toFixed(2))));
                this.drawEdges();
              })
          )
        )

        // 底部节点检视 / 快捷选中条
        if (this.selectedNodeObj() !== null) {
          Column() {
            CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(this.selectedNodeObj()!.name)
                      .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${this.selectedNodeObj()!.type} · 参数 ${countNodeParams(this.selectedNodeObj()!.dataJson)} 项`)
                      .fontSize(11.5).fontColor(mpSecondaryText(this.isDark))
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                  Button({ type: ButtonType.Circle }) {
                    SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([mpSecondaryText(this.isDark)])
                  }
                  .width(28).height(28).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .onClick(() => {
                    this.selectedNodeId = '';
                    this.drawEdges();
                  })
                }.width('100%')

                Row({ space: 8 }) {
                  NativeAdaptivePill({
                    title: '编辑参数',
                    selected: true,
                    onTap: () => {
                      const nd = this.selectedNodeObj();
                      if (nd) { this.openNodeEditor(nd); }
                    }
                  })
                  NativeAdaptivePill({
                    title: '连线',
                    selected: false,
                    onTap: () => { this.showLinkSheet = true; }
                  })
                  Button('删除节点')
                    .height(30).padding({ left: 12, right: 12 }).borderRadius(15)
                    .fontSize(12).fontWeight(FontWeight.Medium)
                    .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                    .fontColor('#E84855')
                    .onClick(() => this.deleteSelectedNode())
                }.width('100%')
              }
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 14 })
        } else if (this.canvasNodes.length > 0) {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.canvasNodes, (nd: MpWorkflowActionNode) => {
                NativeAdaptivePill({
                  title: nd.name,
                  selected: false,
                  onTap: () => {
                    this.selectedNodeId = nd.id;
                    this.drawEdges();
                  }
                })
              }, (nd: MpWorkflowActionNode) => `chip_${nd.id}_${nd.name}`)
            }.padding({ left: 16, right: 16, top: 4, bottom: 14 })
          }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
        }
      } else {
        NativeBackHeader({
          title: (this.loading && this.workflows.length === 0) ? '工作流' : `工作流 (${this.workflows.length})`,
          trailingText: '新增',
          trailingPrimary: true,
          onBack: () => this.onBack(),
          onTrailingClick: () => { this.openCreateWorkflow(); }
        })

        HarmonyPillTabBar({
          tabs: [
            (this.loading && this.workflows.length === 0) ? '我的工作流' : `我的工作流 (${this.workflows.length})`,
            '工作流广场'
          ],
          selectedIndex: this.wfTabIdx,
          onSelect: (idx: number) => {
            this.wfTabIdx = idx;
            if (idx === 1 && (this.shareOwner !== MoviePilotRepository.shared().authLifecycleGeneration() ||
              (!this.sharesReady && !this.loadingShares))) {
              this.loadSharePage(true);
            }
          }
        })

        if (this.notice.length > 0) {
          Text(this.notice).fontSize(12).fontColor('#34C759').padding({ left: 16, right: 16 }).width('100%')
        }

        if (this.wfTabIdx === 0) {
          Refresh({ refreshing: $$this.refreshingWorkflows }) {
          Scroll() {
            Column({ space: 12 }) {
              if (this.loading && this.workflows.length === 0) {
                HarmonyCardGridSkeleton({
                  variant: 'workflow',
                  count: 3,
                  horizontalPadding: 0,
                  bottomPadding: 8
                })
              } else if (this.workflows.length === 0) {
                CinematicPanel({ panelPadding: 24, cornerRadius: 18 }) {
                  Column({ space: 10 }) {
                    if (this.workflowLoadError.length > 0) {
                      Text(this.workflowLoadError).fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                      Button('重试')
                        .height(38).padding({ left: 18, right: 18 }).borderRadius(19)
                        .backgroundColor(this.accentHex).fontColor(Color.White).fontSize(13).fontWeight(FontWeight.Bold)
                        .onClick(() => { this.loadWorkflows(); })
                    } else {
                      Text('暂无已配置工作流').fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                      Text('点击右上角「新增」创建自动化工作流，或切至「工作流广场」一键复用社区模板。')
                        .fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).textAlign(TextAlign.Center)
                      Button('新建工作流')
                        .height(38).padding({ left: 18, right: 18 }).borderRadius(19)
                        .backgroundColor(this.accentHex).fontColor(Color.White).fontSize(13).fontWeight(FontWeight.Bold)
                        .onClick(() => this.openCreateWorkflow())
                    }
                  }.width('100%').alignItems(HorizontalAlign.Center)
                }
              } else {
                Grid() {
                  ForEach(this.workflows, (wf: MpWorkflowItem) => {
                    GridItem() {
                      Column() {
                        CinematicPanel({ panelPadding: 14, cornerRadius: 18, interactive: true }) {
                          Column({ space: 8 }) {
                            Row({ space: 8 }) {
                              Text(wf.name)
                                .fontSize(15)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(mpPrimaryText(this.isDark))
                                .maxLines(1)
                                .textOverflow({ overflow: TextOverflow.Ellipsis })
                                .layoutWeight(1)
                              NativeAdaptiveBadge({
                                text: this.stateLabel(wf.state),
                                tintHex: this.stateColor(wf.state)
                              })
                              NativeAdaptiveBadge({ text: `${wf.actionCount} 节点`, tintHex: this.accentHex })
                            }.width('100%')

                            if (wf.description.length > 0) {
                              Text(wf.description).fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(2).width('100%')
                            }
                            if ((wf.result ?? '').length > 0) {
                              Text(`最近结果：${wf.result}`)
                                .fontSize(11.5)
                                .fontColor((wf.state || '').toUpperCase() === 'F' ? '#E84855' : mpSecondaryText(this.isDark))
                                .maxLines(2)
                                .width('100%')
                            }
                            Row({ space: 8 }) {
                              Text(this.triggerSummary(wf))
                                .fontSize(11.5)
                                .fontColor(this.accentHex)
                                .maxLines(1)
                                .textOverflow({ overflow: TextOverflow.Ellipsis })
                                .layoutWeight(1)
                              Text(`已执行 ${wf.runCount} 次`).fontSize(11.5).fontColor(mpSecondaryText(this.isDark))
                            }.width('100%')

                            Row() {
                              Blank()
                              NativeAdaptivePill({
                                title: '运行',
                                selected: false,
                                onTap: () => { this.handleRun(wf, true); }
                              })
                            }.width('100%')
                          }
                        }
                      }
                      .width('100%')
                      .onClick(() => { this.enterCanvas(wf); })
                      .bindContextMenu(this.workflowCardMenuBuilder(wf), ResponseType.LongPress)
                    }
                  }, (wf: MpWorkflowItem) => `${wf.id}_${wf.state}_${wf.runCount}_${wf.actionCount}`)
                }
                .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
                .columnsGap(12)
                .rowsGap(12)
                .width('100%')
              }
            }.padding({ left: 16, right: 16, bottom: 44 })
          }.align(Alignment.Top).scrollBar(BarState.Off).width('100%').height('100%')
          }
          .onRefreshing(() => {
            this.loadWorkflows().finally(() => { this.refreshingWorkflows = false; });
          })
          .layoutWeight(1)
        } else {
          Row({ space: 8 }) {
            HarmonyFormSearchBar({
              value: this.shareDraft,
              placeholder: '搜索社区工作流',
              onChange: (value: string) => {
                this.shareDraft = value;
                if (value.trim().length === 0 && this.shareName.length > 0) { this.submitShareSearch(); }
              },
              onSubmit: () => this.submitShareSearch()
            }).layoutWeight(1)
            NativeAdaptivePill({ title: '搜索', onTap: () => this.submitShareSearch() })
          }.width('100%').padding({ left: 16, right: 16, top: 4, bottom: 6 })
          if (this.failedSharePage === 1) {
            Row({ space: 10 }) {
              Text('暂时无法载入社区工作流').fontSize(13).fontColor(mpSecondaryText(this.isDark))
              NativeAdaptivePill({ title: '重试', onTap: () => { this.loadSharePage(true); } })
            }.width('100%').justifyContent(FlexAlign.Center).padding(8)
          }
          if (this.loadingShares && this.shares.length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'workflow',
              fillViewport: true,
              bottomPadding: 44
            })
          } else if (this.shares.length === 0 && this.failedSharePage === 0) {
            Refresh({ refreshing: $$this.refreshingShares }) {
              Scroll() {
                Column({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.share')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
                  Text('暂无匹配的社区工作流').fontSize(14).fontColor(mpSecondaryText(this.isDark))
                }
                .width('100%')
                .constraintSize({ minHeight: '100%' })
                .justifyContent(FlexAlign.Center)
              }
              .width('100%')
              .height('100%')
              .scrollBar(BarState.Off)
            }
            .onRefreshing(() => {
              this.loadSharePage(true).finally(() => { this.refreshingShares = false; });
            })
            .layoutWeight(1)
          } else if (this.shares.length > 0) {
            Refresh({ refreshing: $$this.refreshingShares }) {
            Grid() {
              ForEach(this.shares, (sh: MpWorkflowShareItem) => {
                GridItem() {
                  CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
                    Column({ space: 6 }) {
                      Row({ space: 8 }) {
                        Text(sh.shareTitle || sh.name)
                          .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                        NativeAdaptiveBadge({ text: `${sh.count} 复用`, tintHex: this.accentHex })
                      }.width('100%')

                      if (sh.shareComment.length > 0) {
                        Text(sh.shareComment)
                          .fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(2).width('100%')
                      }

                      Row({ space: 8 }) {
                        Text(`分享者：${sh.shareUser || '社区用户'}`)
                          .fontSize(11.5).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                        Button(this.forkingId === sh.id ? '复用中…' : '复用工作流')
                          .height(30).padding({ left: 12, right: 12 }).borderRadius(15)
                          .fontSize(12).fontWeight(FontWeight.Bold)
                          .backgroundColor(this.accentHex).fontColor(Color.White)
                          .enabled(this.forkingId !== sh.id)
                          .onClick(() => { this.handleForkShare(sh); })
                      }.width('100%')
                    }
                  }
                }
              }, (sh: MpWorkflowShareItem) => `${sh.id}_${sh.count}`)
            }
            .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
            .columnsGap(12)
            .rowsGap(10)
            .padding({ left: 16, right: 16, bottom: this.sharesHaveMore ? 12 : 44 })
            .scrollBar(BarState.Off)
            .width('100%')
            .height('100%')
            }
            .onRefreshing(() => {
              this.loadSharePage(true).finally(() => { this.refreshingShares = false; });
            })
            .layoutWeight(1)
          }
          if (this.sharesHaveMore && !this.loadingShares && this.failedSharePage !== 1) {
            Row() {
              if (this.loadingMoreShares) {
                LoadingProgress().width(24).height(24).color(this.accentHex)
              } else {
                NativeAdaptivePill({
                  title: this.failedSharePage > 1 ? '读取失败，重试' : '加载更多',
                  onTap: () => { this.loadSharePage(false); }
                })
              }
            }.width('100%').justifyContent(FlexAlign.Center).padding({ bottom: 24 })
          }
        }
      }

      Blank().width(0).height(0).bindSheet($$this.showWfEditorSheet, this.wfEditorSheetBuilder(), {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showAddNodeSheet, this.addNodeSheetBuilder(), {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showNodeEditorSheet, this.nodeEditorSheetBuilder(), {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showLinkSheet, this.linkSheetBuilder(), {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
    }.width('100%').height('100%')
  }
}
