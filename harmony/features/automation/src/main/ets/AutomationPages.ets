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
  @State private loadingShares: boolean = false;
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

  aboutToAppear(): void {
    this.loadWorkflows();
  }

  private async loadWorkflows(): Promise<void> {
    this.loading = true;
    try {
      this.workflows = await MoviePilotRepository.shared().fetchWorkflows();
    } catch {
      this.workflows = [];
    }
    this.loading = false;
  }

  private async loadSharesIfNeeded(): Promise<void> {
    if (this.shares.length > 0 || this.loadingShares) { return; }
    this.loadingShares = true;
    try {
      this.shares = await MoviePilotRepository.shared().fetchWorkflowShares();
    } catch {
      this.shares = [];
    }
    this.loadingShares = false;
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

  private openEditWorkflow(wf: MpWorkflowItem): void {
    this.wfEditCreate = false;
    this.wfEditTarget = wf;
    this.wfEditName = wf.name;
    this.wfEditDesc = wf.description;
    this.wfEditTriggerType = (wf.triggerType && wf.triggerType.length > 0) ? wf.triggerType : 'timer';
    this.wfEditTimer = wf.timer.length > 0 ? wf.timer : '0 */6 * * *';
    this.wfEditEventType = wf.eventType ?? '';
    this.wfEditSaving = false;
    this.showWfEditorSheet = true;
  }

  private async saveWorkflowForm(): Promise<void> {
    if (this.wfEditSaving || this.wfEditName.trim().length === 0) { return; }
    this.wfEditSaving = true;
    const repo = MoviePilotRepository.shared();
    const res = this.wfEditCreate
      ? await repo.createWorkflow(
        this.wfEditName.trim(),
        this.wfEditDesc.trim(),
        this.wfEditTriggerType,
        this.wfEditTimer.trim(),
        this.wfEditEventType.trim()
      )
      : await repo.updateWorkflow({
        id: this.wfEditTarget?.id ?? 0,
        name: this.wfEditName.trim(),
        description: this.wfEditDesc.trim(),
        triggerType: this.wfEditTriggerType,
        timer: this.wfEditTriggerType === 'timer' ? this.wfEditTimer.trim() : '',
        eventType: this.wfEditTriggerType === 'event' ? this.wfEditEventType.trim() : '',
        state: this.wfEditTarget?.state ?? 'W',
        result: this.wfEditTarget?.result ?? '',
        runCount: this.wfEditTarget?.runCount ?? 0,
        actionCount: this.wfEditTarget?.actionCount ?? 0,
        actions: this.wfEditTarget?.actions ?? [],
        flows: this.wfEditTarget?.flows ?? []
      });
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

  private async handleForkShare(sh: MpWorkflowShareItem): Promise<void> {
    if (this.forkingId === sh.id) { return; }
    this.forkingId = sh.id;
    const ok = await MoviePilotRepository.shared().forkWorkflow(sh);
    this.forkingId = -1;
    this.notice = ok ? `已复用工作流「${sh.shareTitle || sh.name}」` : '复用工作流失败';
    if (ok) {
      await this.loadWorkflows();
    }
  }

  // ==================== 全屏可编辑画布 ====================

  private async enterCanvas(wf: MpWorkflowItem): Promise<void> {
    this.canvasWorkflow = wf;
    this.canvasNodes = normalizeNonOverlappingNodes(wf.actions ?? []);
    this.canvasEdges = wf.flows ? wf.flows.slice() : [];
    this.selectedNodeId = '';
    this.scaleVal = 0.88;
    this.offsetX = 18;
    this.offsetY = 24;
    this.canvasDirty = false;
    this.canvasReady = false;
    this.canvasMode = true;
    this.canvasLoading = true;
    const repo = MoviePilotRepository.shared();
    const results = await Promise.all([
      repo.fetchWorkflowDetail(wf.id),
      this.actionCatalog.length > 0 ? Promise.resolve(this.actionCatalog) : repo.fetchWorkflowActionCatalog()
    ]);
    const detail = results[0];
    const catalog = results[1];
    if (detail) {
      this.canvasWorkflow = detail;
      this.canvasNodes = normalizeNonOverlappingNodes(detail.actions ?? []);
      this.canvasEdges = detail.flows ? detail.flows.slice() : [];
    }
    this.actionCatalog = catalog;
    this.canvasLoading = false;
    this.drawEdges();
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

  private toggleEdgeBetween(sourceId: string, targetId: string, enabled: boolean): void {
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

  private appendNodeFromCatalog(def: MpWorkflowActionDef): void {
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

  private openNodeEditor(node: MpWorkflowActionNode): void {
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

  private applyNodeEditorChanges(): void {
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

  private deleteSelectedNode(): void {
    if (this.selectedNodeId.length === 0) { return; }
    const removing = this.selectedNodeId;
    this.canvasNodes = this.canvasNodes.filter((n: MpWorkflowActionNode) => n.id !== removing);
    this.canvasEdges = this.canvasEdges.filter((e: MpWorkflowFlowEdge) => e.source !== removing && e.target !== removing);
    this.selectedNodeId = '';
    this.canvasDirty = true;
    this.drawEdges();
  }

  private async saveCanvas(): Promise<void> {
    if (!this.canvasWorkflow || this.canvasSaving) { return; }
    this.canvasSaving = true;
    const payload: MpWorkflowItem = {
      id: this.canvasWorkflow.id,
      name: this.canvasWorkflow.name,
      description: this.canvasWorkflow.description,
      timer: this.canvasWorkflow.timer,
      triggerType: this.canvasWorkflow.triggerType ?? 'timer',
      eventType: this.canvasWorkflow.eventType ?? '',
      state: this.canvasWorkflow.state,
      result: this.canvasWorkflow.result ?? '',
      runCount: this.canvasWorkflow.runCount,
      actionCount: this.canvasNodes.length,
      actions: this.canvasNodes,
      flows: this.canvasEdges
    };
    const res = await MoviePilotRepository.shared().updateWorkflow(payload);
    this.canvasSaving = false;
    this.notice = res.message;
    if (res.ok) {
      this.canvasWorkflow = payload;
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
      MenuItem({ content: '编排画布' })
        .onClick(() => { this.enterCanvas(wf); })
      MenuItem({ content: '编辑工作流' })
        .onClick(() => { this.openEditWorkflow(wf); })
      MenuItem({ content: '从头运行' })
        .onClick(() => { this.handleRun(wf, true); })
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
        Column({ space: 12 }) {
          Text('工作流名称 *').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          TextInput({ placeholder: '例如：自动订阅清洗', text: this.wfEditName })
            .fontColor(mpPrimaryText(this.isDark))
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .borderRadius(12)
            .onChange((v: string) => { this.wfEditName = v; })

          Text('描述（可选）').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          TextInput({ placeholder: '说明该工作流的用途', text: this.wfEditDesc })
            .fontColor(mpPrimaryText(this.isDark))
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .borderRadius(12)
            .onChange((v: string) => { this.wfEditDesc = v; })

          Text('触发方式').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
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
          }.width('100%')

          if (this.wfEditTriggerType === 'timer') {
            Text('Cron 定时表达式').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            TextInput({ placeholder: '0 */6 * * *', text: this.wfEditTimer })
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .borderRadius(12)
              .onChange((v: string) => { this.wfEditTimer = v; })
            if (this.wfEditTimer.trim().length > 0) {
              Text(RustCoreBridge.analyzeCron(this.wfEditTimer.trim()).descriptionZh)
                .fontSize(12)
                .fontColor(this.accentHex)
                .width('100%')
            }
          } else if (this.wfEditTriggerType === 'event') {
            Text('事件标识').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            TextInput({ placeholder: '例如：transfer.complete', text: this.wfEditEventType })
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .borderRadius(12)
              .onChange((v: string) => { this.wfEditEventType = v; })
          }
        }.padding({ bottom: 24 })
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
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(15).fontColor([mpSecondaryText(this.isDark)])
        TextInput({ placeholder: '搜索动作名称或类型', text: this.nodeSearchQuery })
          .layoutWeight(1)
          .height(36)
          .fontSize(14)
          .fontColor(mpPrimaryText(this.isDark))
          .placeholderColor(mpSecondaryText(this.isDark))
          .backgroundColor(Color.Transparent)
          .onChange((v: string) => { this.nodeSearchQuery = v; })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 2, bottom: 2 })
      .borderRadius(12)
      .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))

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
        Column({ space: 12 }) {
          Text(`节点类型：${this.editNodeType}`).fontSize(12).fontColor(this.accentHex).width('100%')
          Text('节点名称').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          TextInput({ placeholder: '节点名称', text: this.editNodeName })
            .fontColor(mpPrimaryText(this.isDark))
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .borderRadius(12)
            .onChange((v: string) => { this.editNodeName = v; })

          Text('节点说明').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          TextInput({ placeholder: '可选说明', text: this.editNodeDesc })
            .fontColor(mpPrimaryText(this.isDark))
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .borderRadius(12)
            .onChange((v: string) => { this.editNodeDesc = v; })

          Text('超时时间（秒，可选）').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          TextInput({ placeholder: '留空使用默认超时', text: this.editNodeTimeout })
            .type(InputType.Number)
            .fontColor(mpPrimaryText(this.isDark))
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .borderRadius(12)
            .onChange((v: string) => { this.editNodeTimeout = v; })

          if (this.editBoolParams.length > 0 || this.editTextParams.length > 0) {
            Divider().color(HarmonyThemeColors.divider(this.isDark))
            Text('动作参数').fontSize(13).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
          }

          ForEach(this.editBoolParams, (bp: WorkflowBoolParamItem, idx: number) => {
            CinematicPanel({ panelPadding: 12, cornerRadius: 12 }) {
              Row() {
                Text(bp.key).fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: bp.value })
                  .selectedColor(this.accentHex)
                  .onChange((v: boolean) => {
                    const next = this.editBoolParams.slice();
                    next[idx] = { key: bp.key, value: v };
                    this.editBoolParams = next;
                  })
              }.width('100%')
            }
          }, (bp: WorkflowBoolParamItem) => `bp_${bp.key}`)

          ForEach(this.editTextParams, (tp: WorkflowTextParamItem, idx: number) => {
            Column({ space: 4 }) {
              Text(tp.key).fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).width('100%')
              TextInput({ placeholder: tp.key, text: tp.value })
                .fontColor(mpPrimaryText(this.isDark))
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .borderRadius(12)
                .onChange((v: string) => {
                  const next = this.editTextParams.slice();
                  next[idx] = { key: tp.key, value: v, isNumeric: tp.isNumeric };
                  this.editTextParams = next;
                })
            }.width('100%')
          }, (tp: WorkflowTextParamItem) => `tp_${tp.key}`)

          Divider().color(HarmonyThemeColors.divider(this.isDark))
          Text('新增自定义参数').fontSize(13).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Row({ space: 8 }) {
            TextInput({ placeholder: '参数键', text: this.newParamKey })
              .layoutWeight(1)
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .borderRadius(12)
              .onChange((v: string) => { this.newParamKey = v; })
            TextInput({ placeholder: '参数值', text: this.newParamVal })
              .layoutWeight(1)
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .borderRadius(12)
              .onChange((v: string) => { this.newParamVal = v; })
            Button('添加')
              .height(36)
              .borderRadius(18)
              .backgroundColor(this.accentHex)
              .fontColor(Color.White)
              .fontSize(12.5)
              .onClick(() => {
                const k = this.newParamKey.trim();
                if (k.length === 0) { return; }
                const next = this.editTextParams.slice();
                next.push({ key: k, value: this.newParamVal.trim(), isNumeric: false });
                this.editTextParams = next;
                this.newParamKey = '';
                this.newParamVal = '';
              })
          }.width('100%')
        }.padding({ bottom: 24 })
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
            this.canvasMode = false;
            this.loadWorkflows();
          },
          onSecondaryClick: () => {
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
              this.selectedNodeId = '';
              this.drawEdges();
            })

          if (this.canvasLoading && this.canvasNodes.length === 0) {
            Column() {
              HarmonyWorkflowCanvasSkeleton()
            }.width('100%').padding(20)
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
                    this.selectedNodeId = nd.id;
                    this.nodeDragStartX = nd.posX;
                    this.nodeDragStartY = nd.posY;
                  })
                  .onActionUpdate((ev: GestureEvent) => {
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
          secondarySymbol: 'sys.symbol.arrow_clockwise',
          secondaryAccessibility: '刷新工作流',
          trailingText: '新增',
          trailingPrimary: true,
          onBack: () => this.onBack(),
          onSecondaryClick: () => {
            if (this.wfTabIdx === 0) {
              this.loadWorkflows();
            } else {
              this.shares = [];
              this.loadSharesIfNeeded();
            }
          },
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
            if (idx === 1) {
              this.loadSharesIfNeeded();
            }
          }
        })

        if (this.notice.length > 0) {
          Text(this.notice).fontSize(12).fontColor('#34C759').padding({ left: 16, right: 16 }).width('100%')
        }

        if (this.wfTabIdx === 0) {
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
                    Text('暂无已配置工作流').fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                    Text('点击右上角「新增」创建自动化工作流，或切至「工作流广场」一键复用社区模板。')
                      .fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).textAlign(TextAlign.Center)
                    Button('新建工作流')
                      .height(38).padding({ left: 18, right: 18 }).borderRadius(19)
                      .backgroundColor(this.accentHex).fontColor(Color.White).fontSize(13).fontWeight(FontWeight.Bold)
                      .onClick(() => this.openCreateWorkflow())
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

                            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                              NativeAdaptivePill({
                                title: '画布',
                                selected: true,
                                onTap: () => { this.enterCanvas(wf); }
                              })
                              NativeAdaptivePill({
                                title: '编辑',
                                selected: false,
                                onTap: () => { this.openEditWorkflow(wf); }
                              })
                              NativeAdaptivePill({
                                title: '运行',
                                selected: false,
                                onTap: () => { this.handleRun(wf, true); }
                              })
                              NativeAdaptivePill({
                                title: this.isPaused(wf) ? '启用' : '停用',
                                selected: false,
                                onTap: () => { this.handleToggleState(wf); }
                              })
                              NativeAdaptivePill({
                                title: '分享',
                                selected: false,
                                onTap: () => { this.handleShareWorkflow(wf); }
                              })
                              NativeAdaptivePill({
                                title: '重置',
                                selected: false,
                                onTap: () => { this.confirmResetWorkflow(wf); }
                              })
                              Button({ type: ButtonType.Circle }) {
                                SymbolGlyph($r('sys.symbol.trash')).fontSize(13).fontColor(['#E84855'])
                              }
                              .width(30).height(30)
                              .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                              .accessibilityText('删除工作流')
                              .onClick(() => this.confirmDeleteWorkflow(wf))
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
          }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
        } else {
          if (this.loadingShares) {
            HarmonyCardGridSkeleton({
              variant: 'workflow',
              fillViewport: true,
              bottomPadding: 44
            })
          } else if (this.shares.length === 0) {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.share')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              Text('暂无社区共享工作流').fontSize(14).fontColor(mpSecondaryText(this.isDark))
            }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
          } else {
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
            .padding({ left: 16, right: 16, bottom: 44 })
            .scrollBar(BarState.Off)
            .layoutWeight(1)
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
