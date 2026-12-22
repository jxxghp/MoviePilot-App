import { abilityAccessCtrl, bundleManager, common, Permissions } from '@kit.AbilityKit';
import { dataSharePredicates, uniformTypeDescriptor } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { HarmonyPluginDeviceUiGate, HarmonyPluginDeviceUiLease } from './HarmonyPluginDeviceUiGate';

/** 选择器统一错误，保留调用方能够区分的失败原因。 */
export class HarmonyPluginPickerFailure extends Error {
  code: string;
  status: number;

  /** 构造可直接回传设备桥的稳定错误。 */
  constructor(code: string, status: number, message: string) {
    super(message);
    this.code = code;
    this.status = status;
  }
}

/** 已严格归一化的媒体或文件选择请求。 */
interface PluginPickerOptions {
  method: string;
  source: string;
  mediaType: string;
  multiple: boolean;
  maximum: number;
  includeBase64: boolean;
  accept: string[];
}

/** 一次请求独占的身份和系统界面上下文，不借用后续请求。 */
interface PluginPickerPending {
  token: number;
  requestId: string;
  context: common.UIAbilityContext;
  lease: HarmonyPluginDeviceUiLease;
  deliver: ((uris: string[]) => void) | null;
}

/** 系统返回的真实资源与拍摄临时文件，临时文件必须最终删除。 */
interface PluginPickerSelection {
  uris: string[];
  cameraType: string;
  temporaryPath: string;
}

/** 与共享设备合同相同的完整文件结果。 */
interface PluginPickedFile {
  name: string;
  mimeType: string;
  sizeBytes: number;
  truncated: boolean;
  base64?: string;
}

/** 选中资源的系统原始名称和媒体类别，不能从不透明 URI 的末段推定。 */
interface PluginPickerMetadata {
  name: string;
  category: string;
}

/** 实际运行三类系统选择器，并统一类型、读取、并发和宿主释放语义。 */
export class HarmonyPluginPickerService {
  static readonly MAX_BASE64_BYTES = 15 * 1024 * 1024;
  private nextToken: number = 0;
  private owner: number = HarmonyPluginDeviceUiGate.ownerIdentity();
  private gate: HarmonyPluginDeviceUiGate = HarmonyPluginDeviceUiGate.shared();
  private uploadPaths: string[] = [];
  private pending: PluginPickerPending | null = null;
  private closed: boolean = false;
  private getContext: () => common.UIAbilityContext | null;
  private isOwnerCurrent: () => boolean;
  private requestPermission: (permission: Permissions) => Promise<boolean>;
  private respond: (id: string, ok: boolean, data: string, code?: string, status?: number, message?: string) => void;

  /** 系统 API 保留真实实现，仅从宿主注入上下文、授权和响应边界。 */
  constructor(
    getContext: () => common.UIAbilityContext | null,
    isOwnerCurrent: () => boolean,
    requestPermission: (permission: Permissions) => Promise<boolean>,
    respond: (id: string, ok: boolean, data: string, code?: string, status?: number, message?: string) => void
  ) {
    this.getContext = getContext;
    this.isOwnerCurrent = isOwnerCurrent;
    this.requestPermission = requestPermission;
    this.respond = respond;
  }

  /** 区分不存在的相机、暂时无法查询及可用硬件，不把权限拒绝当设备不支持。 */
  private static cameraAvailability(context: common.UIAbilityContext | null): string {
    if (!canIUse('SystemCapability.Multimedia.Camera.Core')) { return 'unsupported'; }
    if (!context) { return 'unavailable'; }
    try {
      return camera.getCameraManager(context).getSupportedCameras().length > 0 ? 'supported' : 'unsupported';
    } catch {
      return 'unavailable';
    }
  }

  /** 旧能力数组只声明已确认存在的拍摄硬件，运行时权限仍单独报告。 */
  static hasCamera(context: common.UIAbilityContext | null): boolean {
    return HarmonyPluginPickerService.cameraAvailability(context) === 'supported';
  }

  /** 只查询权限状态，能力查询不会弹出授权窗口。 */
  private static cameraPermission(): string {
    try {
      const token = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION)
        .appInfo.accessTokenId;
      return abilityAccessCtrl.createAtManager().checkAccessTokenSync(token, 'ohos.permission.CAMERA') ===
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED ? 'granted' : 'denied';
    } catch {
      return 'undetermined';
    }
  }

  /** 提供逐参数能力及系统界面不能表达的限制，保留相册与相机的独立可用性。 */
  static features(context: common.UIAbilityContext | null): Record<string, Object> {
    const availability = HarmonyPluginPickerService.cameraAvailability(context);
    const permission = HarmonyPluginPickerService.cameraPermission();
    const cameraState = availability === 'supported' && permission === 'denied' ? 'unavailable' : availability;
    const videoMetadataAvailable = canIUse('SystemCapability.Multimedia.Media.AVMetadataExtractor');
    const videoState = videoMetadataAvailable ? 'supported' : 'unsupported';
    const mediaParameters: Record<string, string> = {
      'source': 'supported', 'source.library': 'supported', 'source.camera': cameraState,
      'mediaType': 'supported', 'mediaType.image': 'supported', 'mediaType.video': videoState,
      'mediaType.any': videoState, 'multiple': 'supported', 'maxCount': 'supported', 'includeBase64': 'supported'
    };
    const mediaLimits: string[] = ['SINGLE_CAPTURE', 'MAX_COUNT_20', 'MAX_BASE64_BYTES_15728640'];
    if (availability === 'unsupported') { mediaLimits.push('CAMERA_UNAVAILABLE'); }
    if (availability === 'unavailable') { mediaLimits.push('CAMERA_AVAILABILITY_UNKNOWN'); }
    if (permission === 'denied') { mediaLimits.push('CAMERA_PERMISSION_REQUIRED'); }
    if (!videoMetadataAvailable) { mediaLimits.push('VIDEO_METADATA_UNAVAILABLE'); }
    const mediaFeature: Record<string, Object> = {
      'support': 'partial', 'parameters': mediaParameters, 'permission': permission,
      'resultObservation': 'direct', 'limitations': mediaLimits
    };
    const fileParameters: Record<string, string> = {
      'accept': 'supported', 'multiple': 'supported', 'includeBase64': 'supported'
    };
    const fileLimits = ['ACCEPT_REQUIRES_SYSTEM_TYPE_MAPPING', 'UI_MIME_PREFILTER_UNAVAILABLE', 'SYSTEM_SUFFIX_FILTER_100_CHARACTERS',
      'FILE_PICKER_MAX_500', 'MAX_BASE64_BYTES_15728640'];
    if (!videoMetadataAvailable) { fileLimits.push('AV_METADATA_UNAVAILABLE_EXTENSION_FALLBACK'); }
    const fileFeature: Record<string, Object> = {
      'support': 'partial', 'parameters': fileParameters, 'resultObservation': 'direct',
      'limitations': fileLimits
    };
    return { 'device.pickMedia': mediaFeature, 'device.pickFile': fileFeature };
  }

  /** 释放时先撤销请求身份；系统迟到结果只能清理自己的资源。 */
  cleanup(): void {
    if (this.closed) { return; }
    this.closed = true;
    const pending = this.pending;
    this.pending = null;
    if (pending?.deliver) { pending.deliver([]); pending.deliver = null; }
    else if (pending && this.isOwnerCurrent()) {
      this.respond(pending.requestId, false, '{}', 'HOST_DISPOSED', 410, '选择器所属插件已关闭');
    }
    for (const path of this.uploadPaths) { this.removeTemporary(path); }
    this.uploadPaths = [];
  }

  /** 严格解析后占用请求槽，只有真实取消才返回空取消结果。 */
  async handle(method: string, requestId: string, payload: Record<string, Object>): Promise<void> {
    let pending: PluginPickerPending | null = null;
    let selection: PluginPickerSelection | null = null;
    try {
      const options = this.parse(method, requestId, payload);
      if (this.closed || !this.isOwnerCurrent()) {
        throw new HarmonyPluginPickerFailure('HOST_DISPOSED', 410, '选择器所属插件已关闭');
      }
      if (this.pending) { throw new HarmonyPluginPickerFailure('PICKER_BUSY', 409, '已有打开的媒体或文件选择器'); }
      const context = this.getContext();
      if (!context) { throw new HarmonyPluginPickerFailure('PICKER_FAILED', 500, '当前界面无法打开选择器'); }
      const lease = this.gate.acquire(this.owner, 'sdkPicker');
      if (!lease) { throw new HarmonyPluginPickerFailure('PICKER_BUSY', 409, '已有设备界面正在使用'); }
      pending = { token: ++this.nextToken, requestId, context, lease, deliver: null };
      this.pending = pending;
      // 文件过滤的可表达性也在打开系统界面之前确认。
      const suffixes = options.method === 'device.pickFile' ? this.suffixFilters(options.accept) : [];
      selection = await this.select(pending, options, suffixes);
      this.assertCurrent(pending);
      if (selection.uris.length === 0) {
        this.complete(pending, true, '{"cancelled":true,"files":[]}');
        return;
      }
      const files: PluginPickedFile[] = [];
      for (const uri of selection.uris.slice(0, options.maximum)) {
        this.assertCurrent(pending);
        files.push(await this.readFile(pending, uri, options, selection.cameraType));
      }
      this.assertCurrent(pending);
      this.complete(pending, true, JSON.stringify({ cancelled: false, files }));
    } catch (error) {
      const failure = this.failure(error, 'PICKER_FAILED', '打开选择器失败');
      if (pending) {
        this.complete(pending, false, '{}', failure);
      } else if (this.isOwnerCurrent()) {
        this.respond(requestId, false, '{}', failure.code, failure.status, failure.message);
      }
    } finally {
      if (selection && selection.temporaryPath.length > 0) {
        // 结果或旧回调失效都不得留下本次拍摄临时文件。
        this.removeTemporary(selection.temporaryPath);
      }
      if (pending) { this.gate.release(pending.lease); }
    }
  }

  /** 接管 ArkWeb file input；始终消费事件，避免忙时又打开默认系统选择器。 */
  handleHtml(selector: FileSelectorParam, result: FileSelectorResult, feedback: (message: string) => void): boolean {
    this.selectHtml(selector, result, feedback).catch((): void => {});
    return true;
  }

  /** HTML 复用真实系统驱动和严格类型校验，只交付 URI，不导出 Base64。 */
  private async selectHtml(selector: FileSelectorParam, result: FileSelectorResult, feedback: (message: string) => void): Promise<void> {
    let pending: PluginPickerPending | null = null;
    let selection: PluginPickerSelection | null = null;
    let delivered: boolean = false;
    const deliver = (uris: string[]): void => {
      if (delivered) { return; }
      delivered = true;
      result.handleFileList(uris);
    };
    const copies: string[] = [];
    try {
      if (this.closed || !this.isOwnerCurrent()) { throw new HarmonyPluginPickerFailure('HOST_DISPOSED', 410, '上传页面已关闭'); }
      const mode = selector.getMode();
      if (mode !== 0 && mode !== 1) { throw new HarmonyPluginPickerFailure('UNSUPPORTED_PARAMETER', 400, '此上传入口不支持选择目录或保存文件'); }
      const accepts = selector.getAcceptType().filter((entry: string): boolean => entry.length > 0);
      const payload: Record<string, Object> = { 'accept': accepts, 'multiple': mode === 1, 'includeBase64': false };
      const options = this.parse('device.pickFile', 'html-upload', payload);
      const capture = selector.isCapture();
      if (capture) {
        if (mode === 1) { throw new HarmonyPluginPickerFailure('UNSUPPORTED_PARAMETER', 400, '相机上传只支持拍摄一个文件'); }
        const imageOnly = accepts.length > 0 && accepts.every((entry: string): boolean => entry.toLowerCase().startsWith('image/'));
        const videoOnly = accepts.length > 0 && accepts.every((entry: string): boolean => entry.toLowerCase().startsWith('video/'));
        if (!imageOnly && !videoOnly) { throw new HarmonyPluginPickerFailure('UNSUPPORTED_PARAMETER', 400, '相机上传需要明确的图片或视频类型'); }
        options.source = 'camera';
        options.mediaType = imageOnly ? 'image' : 'video';
      }
      if (this.pending) { throw new HarmonyPluginPickerFailure('PICKER_BUSY', 409, '已有选择器正在使用'); }
      const context = this.getContext();
      if (!context) { throw new HarmonyPluginPickerFailure('PICKER_FAILED', 500, '当前页面无法打开选择器'); }
      const suffixes = capture ? [] : this.suffixFilters(options.accept);
      const lease = this.gate.acquire(this.owner, 'htmlPicker');
      if (!lease) { throw new HarmonyPluginPickerFailure('PICKER_BUSY', 409, '扫码或选择器正在使用，请稍后重试'); }
      pending = { token: ++this.nextToken, requestId: 'html-upload', context, lease, deliver };
      this.pending = pending;
      // capture 复用相机分支，但读文件仍按原 accept 验证，不能默默忽略类型。
      const driverOptions: PluginPickerOptions = { method: capture ? 'device.pickMedia' : options.method,
        source: options.source, mediaType: options.mediaType, maximum: options.maximum,
        multiple: options.multiple, includeBase64: false, accept: options.accept };
      selection = await this.select(pending, driverOptions, suffixes);
      this.assertCurrent(pending);
      const uris: string[] = [];
      for (const uri of selection.uris.slice(0, options.maximum)) {
        const metadata = await this.readFile(pending, uri, options, selection.cameraType);
        this.assertCurrent(pending);
        // 复制到原 Web 持有的沙箱文件，既不依赖临时媒体 URI 授权，也不整文件读进内存。
        const safeName = metadata.name.replace(/[^a-zA-Z0-9._-]/g, '_');
        const path = `${context.cacheDir}/plugin_upload_${util.generateRandomUUID()}_${safeName}`;
        copies.push(path);
        const source = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
        try { fileIo.copyFileSync(source.fd, path); } finally { fileIo.closeSync(source); }
        this.assertCurrent(pending);
        uris.push(fileUri.getUriFromPath(path));
      }
      this.uploadPaths.push(...copies);
      copies.splice(0, copies.length);
      pending.deliver = null;
      deliver(uris);
    } catch (error) {
      deliver([]);
      if (!this.closed && this.isOwnerCurrent()) { feedback(this.failure(error, 'PICKER_FAILED', '打开上传选择器失败').message); }
    } finally {
      for (const path of copies) { this.removeTemporary(path); }
      if (selection?.temporaryPath) { this.removeTemporary(selection.temporaryPath); }
      if (pending) {
        if (this.pending?.token === pending.token) { this.pending = null; }
        this.gate.release(pending.lease);
      }
    }
  }

  /** 未知业务字段、错误类型和越界数值在任何系统副作用前拒绝。 */
  private parse(method: string, requestId: string, payload: Record<string, Object>): PluginPickerOptions {
    const allowed = method === 'device.pickMedia'
      ? ['source', 'mediaType', 'multiple', 'maxCount', 'includeBase64', 'requestId']
      : ['accept', 'multiple', 'includeBase64', 'requestId'];
    for (const key of Object.keys(payload)) {
      if (allowed.indexOf(key) < 0) { throw new HarmonyPluginPickerFailure('INVALID_REQUEST', 400, `未知选择参数：${key}`); }
    }
    if (payload['requestId'] !== undefined &&
      (typeof payload['requestId'] !== 'string' || (payload['requestId'] as string).length < 1 ||
        (payload['requestId'] as string).length > 128 || /[^!-~]/.test(payload['requestId'] as string) || payload['requestId'] !== requestId)) {
      throw new HarmonyPluginPickerFailure('INVALID_REQUEST', 400, '选择请求标识不匹配');
    }
    for (const key of ['multiple', 'includeBase64']) {
      if (payload[key] !== undefined && typeof payload[key] !== 'boolean') {
        throw new HarmonyPluginPickerFailure('INVALID_REQUEST', 400, `${key} 必须为布尔值`);
      }
    }
    const multiple = payload['multiple'] === true;
    const includeBase64 = payload['includeBase64'] !== false;
    const source = payload['source'] === undefined ? 'library' : payload['source'];
    const mediaType = payload['mediaType'] === undefined ? 'image' : payload['mediaType'];
    if (typeof source !== 'string' || ['camera', 'library'].indexOf(source as string) < 0 ||
      typeof mediaType !== 'string' || ['image', 'video', 'any'].indexOf(mediaType as string) < 0) {
      throw new HarmonyPluginPickerFailure('INVALID_REQUEST', 400, '媒体来源或类型无效');
    }
    const maxCount = payload['maxCount'] === undefined ? (multiple ? 9 : 1) : payload['maxCount'];
    if (typeof maxCount !== 'number' || !Number.isInteger(maxCount as number) ||
      (maxCount as number) < 1 || (maxCount as number) > 20) {
      throw new HarmonyPluginPickerFailure('INVALID_REQUEST', 400, 'maxCount 必须是 1 至 20 的整数');
    }
    const accept: string[] = [];
    if (payload['accept'] !== undefined) {
      if (!Array.isArray(payload['accept'])) { throw new HarmonyPluginPickerFailure('INVALID_REQUEST', 400, 'accept 必须是字符串数组'); }
      const raw = payload['accept'] as Object[];
      for (const entry of raw) {
        if (typeof entry !== 'string') { throw new HarmonyPluginPickerFailure('INVALID_REQUEST', 400, 'accept 项必须为字符串'); }
        const value = (entry as string).trim().toLowerCase();
        if (!/^(\.[a-z0-9][a-z0-9._+-]*|[a-z0-9!#$%&'+.^_`|~-]+\/(\*|[a-z0-9!#$%&'+.^_`|~-]+)|\*\/\*)$/.test(value)) {
          throw new HarmonyPluginPickerFailure('INVALID_REQUEST', 400, 'accept 项必须为 MIME 或文件扩展名');
        }
        if (accept.indexOf(value) < 0) { accept.push(value); }
      }
    }
    return { method, source: source as string, mediaType: mediaType as string, multiple,
      maximum: multiple ? (method === 'device.pickFile' ? 500 : maxCount as number) : 1, includeBase64, accept };
  }

  /** MIME 精确类型交给系统 UTD 映射；扩展名直接过滤，未知映射不能放开为任意文件。 */
  private suffixFilters(accept: string[]): string[] {
    if (accept.length === 0 || accept.indexOf('*/*') >= 0) { return []; }
    const suffixes: string[] = [];
    let wildcard = false;
    for (const value of accept) {
      if (value.endsWith('/*')) { wildcard = true; continue; }
      let extensions: string[] = [];
      try {
        const descriptor = value.startsWith('.') ? null :
          uniformTypeDescriptor.getTypeDescriptor(uniformTypeDescriptor.getUniformDataTypeByMIMEType(value));
        extensions = value.startsWith('.') ? [value] : descriptor ? descriptor.filenameExtensions : [];
      } catch {
        throw new HarmonyPluginPickerFailure('UNSUPPORTED_PARAMETER', 400, '系统无法映射该文件类型');
      }
      if (extensions.length === 0) {
        throw new HarmonyPluginPickerFailure('UNSUPPORTED_PARAMETER', 400, '系统无法映射该文件类型');
      }
      for (const extension of extensions) {
        const suffix = extension.startsWith('.') ? extension.toLowerCase() : `.${extension.toLowerCase()}`;
        if (suffixes.indexOf(suffix) < 0) { suffixes.push(suffix); }
      }
    }
    if (wildcard) { return []; }
    // 单个逗号后缀组选项表达 OR，避免多个下拉选项默认只显示第一种类型。
    const combined = suffixes.join(',');
    if (combined.length > 100) {
      throw new HarmonyPluginPickerFailure('UNSUPPORTED_PARAMETER', 400, '文件类型过滤超出系统范围');
    }
    return [combined];
  }

  /** 调用真实相机、媒体库或文档选择器，保持来源和 mediaType。 */
  private async select(pending: PluginPickerPending, options: PluginPickerOptions, suffixes: string[]): Promise<PluginPickerSelection> {
    if (options.method === 'device.pickFile') {
      const selectOptions: picker.DocumentSelectOptions = { maxSelectNumber: options.maximum };
      if (suffixes.length > 0) { selectOptions.fileSuffixFilters = suffixes; }
      const uris = await new picker.DocumentViewPicker().select(selectOptions);
      return { uris, cameraType: '', temporaryPath: '' };
    }
    if (options.mediaType !== 'image' && !canIUse('SystemCapability.Multimedia.Media.AVMetadataExtractor')) {
      throw new HarmonyPluginPickerFailure('UNSUPPORTED', 400, '当前设备不支持视频格式识别，请选择图片');
    }
    if (options.source === 'library') {
      const filter = options.mediaType === 'image' ? photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE :
        options.mediaType === 'video' ? photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE : photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE;
      const result = await new photoAccessHelper.PhotoViewPicker().select({ MIMEType: filter, maxSelectNumber: options.maximum });
      return { uris: result.photoUris, cameraType: '', temporaryPath: '' };
    }
    if (HarmonyPluginPickerService.cameraAvailability(pending.context) === 'unsupported') {
      throw new HarmonyPluginPickerFailure('UNSUPPORTED', 400, '当前设备不支持相机拍摄');
    }
    const granted = await this.requestPermission('ohos.permission.CAMERA');
    this.assertCurrent(pending);
    if (!granted) { throw new HarmonyPluginPickerFailure('PERMISSION_DENIED', 403, '未获得相机权限'); }
    const types: cameraPicker.PickerMediaType[] = [];
    if (options.mediaType !== 'video') { types.push(cameraPicker.PickerMediaType.PHOTO); }
    if (options.mediaType !== 'image') { types.push(cameraPicker.PickerMediaType.VIDEO); }
    const path = `${pending.context.cacheDir}/plugin_capture_${util.generateRandomUUID()}.capture`;
    let opened: fileIo.File | null = null;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      fileIo.closeSync(opened);
      opened = null;
      const result = await cameraPicker.pick(pending.context, types, {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK, saveUri: fileUri.getUriFromPath(path)
      });
      if (result.resultCode !== 0 || result.resultUri.length === 0) {
        throw new HarmonyPluginPickerFailure('PICKER_FAILED', 500, '相机未返回明确的成功结果');
      }
      if (types.indexOf(result.mediaType) < 0) { throw new HarmonyPluginPickerFailure('TYPE_MISMATCH', 400, '相机返回的媒体类型不匹配'); }
      return { uris: [result.resultUri], cameraType: result.mediaType === cameraPicker.PickerMediaType.VIDEO ? 'video' : 'image', temporaryPath: path };
    } catch (error) {
      this.removeTemporary(path);
      throw error as Error;
    } finally {
      if (opened) { fileIo.closeSync(opened); }
    }
  }

  /** 相册授权 URI 通过 PhotoAsset 获取原始名称和类别，查询结果与服务都在失败和迟到时释放。 */
  private async selectedMetadata(pending: PluginPickerPending, uri: string, options: PluginPickerOptions, cameraType: string): Promise<PluginPickerMetadata> {
    if (options.method !== 'device.pickMedia' || options.source !== 'library') {
      return { name: new fileUri.FileUri(uri).name, category: cameraType };
    }
    const helper = photoAccessHelper.getPhotoAccessHelper(pending.context);
    let result: photoAccessHelper.FetchResult<photoAccessHelper.PhotoAsset> | null = null;
    try {
      const predicates = new dataSharePredicates.DataSharePredicates();
      predicates.equalTo(photoAccessHelper.PhotoKeys.URI, uri);
      result = await helper.getAssets({ fetchColumns: [], predicates });
      this.assertCurrent(pending);
      if (result.getCount() !== 1) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '无法获取所选媒体的准确元数据'); }
      const asset = await result.getFirstObject();
      this.assertCurrent(pending);
      const category = asset.photoType === photoAccessHelper.PhotoType.IMAGE ? 'image' :
        asset.photoType === photoAccessHelper.PhotoType.VIDEO ? 'video' : '';
      if (asset.uri !== uri || asset.displayName.length === 0 || category.length === 0) {
        throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '所选媒体的系统元数据不完整');
      }
      return { name: asset.displayName, category };
    } finally {
      try { if (result) { result.close(); } } finally { await helper.release(); }
    }
  }

  /** 根据实际系统图像或音视频元数据识别 MIME，扩展名仅作为缺失时的回退。 */
  private async actualMime(pending: PluginPickerPending, fd: number, size: number, name: string, categoryHint: string): Promise<string> {
    let extensionMime = '';
    const dot = name.lastIndexOf('.');
    if (dot >= 0) {
      try {
        const descriptor = uniformTypeDescriptor.getTypeDescriptor(
          uniformTypeDescriptor.getUniformDataTypeByFilenameExtension(name.substring(dot).toLowerCase()));
        extensionMime = descriptor && descriptor.mimeTypes.length > 0 ? descriptor.mimeTypes[0].toLowerCase() : '';
      } catch { /* 未知扩展名保持未知，不能伪造具体编码。 */ }
    }
    const category = categoryHint || extensionMime.split('/')[0];
    let actual = '';
    if (category === 'image' && size > 0) {
      let source: image.ImageSource | null = null;
      try {
        source = image.createImageSource(fd);
        actual = (await source.getImageInfo()).mimeType.toLowerCase();
      } catch {
        if (categoryHint.length > 0) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '无法读取媒体图片格式'); }
      } finally {
        if (source) { await source.release(); }
      }
    } else if ((category === 'video' || category === 'audio') && size > 0) {
      if (!canIUse('SystemCapability.Multimedia.Media.AVMetadataExtractor')) {
        if (categoryHint.length > 0) {
          throw new HarmonyPluginPickerFailure('UNSUPPORTED', 400, '当前设备不支持视频格式识别');
        }
        // 普通文档没有实际媒体元数据时，按合同保留扩展名回退，且不调用不支持的系统 API。
      } else {
        let extractor: media.AVMetadataExtractor | null = null;
        try {
          extractor = await media.createAVMetadataExtractor();
          this.assertCurrent(pending);
          extractor.fdSrc = { fd, offset: 0, length: size };
          actual = (await extractor.fetchMetadata()).mimeType?.toLowerCase() ?? '';
        } catch (error) {
          if (error instanceof HarmonyPluginPickerFailure) { throw error; }
          if (categoryHint.length > 0) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '无法读取媒体视频格式'); }
        } finally {
          if (extractor) { await extractor.release(); }
        }
      }
    }
    this.assertCurrent(pending);
    if (actual.length > 0 && actual !== 'application/octet-stream' && extensionMime.length > 0 &&
      extensionMime !== 'application/octet-stream' && actual !== extensionMime) {
      throw new HarmonyPluginPickerFailure('TYPE_MISMATCH', 400, '文件格式与名称扩展名不一致');
    }
    const resolved = actual && actual !== 'application/octet-stream' ? actual : extensionMime || 'application/octet-stream';
    if (categoryHint.length > 0 && !resolved.startsWith(`${categoryHint}/`)) {
      throw new HarmonyPluginPickerFailure('TYPE_MISMATCH', 400, '媒体文件的实际格式不匹配');
    }
    return resolved;
  }

  /** 完整读取前先校验元数据和类型，所有失败均关闭文件而非跳过项目。 */
  private async readFile(pending: PluginPickerPending, uri: string, options: PluginPickerOptions, cameraType: string): Promise<PluginPickedFile> {
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(file.fd);
      const size = stat.size;
      if (!stat.isFile()) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '所选资源不是普通文件'); }
      if (!Number.isSafeInteger(size) || size < 0) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '无法获取准确的文件大小'); }
      if (options.includeBase64 && size > HarmonyPluginPickerService.MAX_BASE64_BYTES) {
        throw new HarmonyPluginPickerFailure('FILE_TOO_LARGE', 413, '文件超过 15 MiB 字节上限');
      }
      const metadata = await this.selectedMetadata(pending, uri, options, cameraType);
      this.assertCurrent(pending);
      let name = metadata.name;
      if (name.length === 0) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '无法获取文件名称'); }
      const mime = await this.actualMime(pending, file.fd, size, name, metadata.category);
      this.assertCurrent(pending);
      if (cameraType.length > 0) {
        const extensions = uniformTypeDescriptor.getTypeDescriptor(uniformTypeDescriptor.getUniformDataTypeByMIMEType(mime)).filenameExtensions;
        if (extensions.length === 0) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '无法获取拍摄格式扩展名'); }
        const extension = extensions[0].startsWith('.') ? extensions[0] : `.${extensions[0]}`;
        name = `camera_${pending.token}${extension}`;
      }
      this.validateType(options, name, mime);
      const result: PluginPickedFile = { name, mimeType: mime, sizeBytes: size, truncated: false };
      if (options.includeBase64) {
        const bytes = await this.readComplete(pending, file.fd, size);
        result.base64 = new util.Base64Helper().encodeToStringSync(bytes);
      }
      return result;
    } catch (error) {
      throw this.failure(error, 'READ_FAILED', '读取所选文件失败');
    } finally {
      if (file) {
        try { fileIo.closeSync(file); } catch (error) { throw this.failure(error, 'READ_FAILED', '关闭所选文件失败'); }
      }
    }
  }

  /** 按固定块有界读取并额外核对 EOF，短读可续读，提前 EOF 或文件变化均拒绝。 */
  private async readComplete(pending: PluginPickerPending, fd: number, expected: number): Promise<Uint8Array> {
    const result = new Uint8Array(expected);
    let offset = 0;
    while (offset <= expected) {
      this.assertCurrent(pending);
      const length = Math.min(64 * 1024, expected + 1 - offset);
      const buffer = new ArrayBuffer(length);
      fileIo.lseek(fd, offset, fileIo.WhenceType.SEEK_SET);
      const count = await fileIo.read(fd, buffer, { length });
      this.assertCurrent(pending);
      if (!Number.isInteger(count) || count < 0 || count > length) {
        throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '系统返回无效读取长度');
      }
      if (count === 0) {
        if (offset !== expected) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '文件在完整读取前结束'); }
        return result;
      }
      if (offset + count > HarmonyPluginPickerService.MAX_BASE64_BYTES) {
        throw new HarmonyPluginPickerFailure('FILE_TOO_LARGE', 413, '文件超过 15 MiB 字节上限');
      }
      if (offset + count > expected) { throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '文件大小在读取时发生变化'); }
      result.set(new Uint8Array(buffer, 0, count), offset);
      offset += count;
    }
    throw new HarmonyPluginPickerFailure('READ_FAILED', 500, '文件长度校验失败');
  }

  /** 校验实际返回类型；错误类型不能被过滤成空取消或冒充其它文件。 */
  private validateType(options: PluginPickerOptions, name: string, mime: string): void {
    if (options.method === 'device.pickMedia') {
      const accepted = options.mediaType === 'any' ? (mime.startsWith('image/') || mime.startsWith('video/')) : mime.startsWith(`${options.mediaType}/`);
      if (!accepted) { throw new HarmonyPluginPickerFailure('TYPE_MISMATCH', 400, '所选文件不是请求的媒体类型'); }
      return;
    }
    if (options.accept.length === 0 || options.accept.some((value: string): boolean => value === '*/*' ||
      (value.startsWith('.') ? name.toLowerCase().endsWith(value) :
        value.endsWith('/*') ? mime.startsWith(value.substring(0, value.length - 1)) : mime === value))) { return; }
    throw new HarmonyPluginPickerFailure('TYPE_MISMATCH', 400, '所选文件不符合 accept 类型');
  }

  /** 每次异步系统边界后校验不可变请求身份和当前宿主。 */
  private assertCurrent(pending: PluginPickerPending): void {
    if (this.closed || !this.pending || this.pending.token !== pending.token ||
      !this.isOwnerCurrent() || this.getContext() !== pending.context) {
      throw new HarmonyPluginPickerFailure('HOST_DISPOSED', 410, '选择请求所属宿主已失效');
    }
  }

  /** 仅当前请求可结算一次，旧请求不能清除或回应新的请求。 */
  private complete(pending: PluginPickerPending, ok: boolean, data: string, failure?: HarmonyPluginPickerFailure): void {
    if (!this.pending || this.pending.token !== pending.token) { return; }
    this.pending = null;
    if (!this.isOwnerCurrent()) { return; }
    this.respond(pending.requestId, ok, data, failure?.code, failure?.status, failure?.message);
  }

  /** 保留显式业务失败，将系统权限错误与一般失败分开。 */
  private failure(error: Object, fallbackCode: string, message: string): HarmonyPluginPickerFailure {
    if (error instanceof HarmonyPluginPickerFailure) { return error; }
    const code = error ? (error as BusinessError).code : 0;
    if (code === 201 || code === 13900012 || code === 7400102) {
      return new HarmonyPluginPickerFailure('PERMISSION_DENIED', 403, '未获得选择或读取权限');
    }
    return new HarmonyPluginPickerFailure(fallbackCode, 500, message);
  }

  /** 仅清理本次创建的应用沙箱文件，迟到相机回调也走同一出口。 */
  private removeTemporary(path: string): void {
    try { fileIo.unlinkSync(path); } catch { /* 系统可能已清理，不读取或删除其它路径。 */ }
  }
}
