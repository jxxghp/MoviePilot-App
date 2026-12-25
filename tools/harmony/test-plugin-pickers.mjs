/** 运行真实 Harmony 设备桥和选择器处理器，只替代系统选择、文件和格式元数据边界。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import vm from 'node:vm'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdk = process.env.DEVECO_SDK_HOME || '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk'
const ts = require(path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'))
const runtime = 'harmony/commons/plugin_host/src/main/ets/runtime/'
const fixture = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/contracts/device.json'), 'utf8'))

/** 等待微任务链穿过真实 handler 的系统调用和响应出口，不启动系统进程。 */
async function flush() {
  await new Promise(done => setImmediate(done))
}

/** 提供系统边界的显式挂起点，验证迟到结果与请求所有权。 */
function deferred() {
  let resolve
  let reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

/** 编译并执行生产源文件；测试不得重写生产选择和读取逻辑。 */
function load(name, imports, globals) {
  const sourcePath = name === 'HarmonyPluginNativeCapabilities.ets' && process.env.PICKER_NATIVE_SOURCE
    ? process.env.PICKER_NATIVE_SOURCE : path.join(root, runtime, name)
  const output = ts.transpileModule(fs.readFileSync(sourcePath, 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(output.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(output.outputText, { exports, JSON, Date, Math, Object, Array, String, Number, Set, Map,
    Uint8Array, ArrayBuffer, Error, ...globals,
    require(id) { if (id in imports) return imports[id]; if (id.startsWith('@kit.')) return {}; throw new Error(`unexpected import ${id}`) },
  })
  return exports
}

/** 创建可观察的系统替身，输入、读取、错误与预期均由每个用例独立给定。 */
function environment() {
  const files = new Map()
  const responses = []
  const operations = []
  const opens = []
  const closes = []
  const reads = []
  const removed = []
  const gallery = []
  const documents = []
  const captures = []
  const imageReleased = []
  const extractorReleased = []
  const extractorCalls = []
  const assetQueries = []
  const assetResultsClosed = []
  const assetHelpersReleased = []
  const state = { uris: [], pickerError: null, startupError: null, pickerGate: null, cameraSupported: true, cameraPresent: true,
    permission: true, permissionCalls: [], permissionGate: null, cameraResultCode: 0, cameraType: 'photo', cameraMime: 'image/jpeg',
    cameraBytes: Buffer.from('camera'), readMaximum: Infinity, readError: false, statError: false,
    metadataGate: null, assetGate: null, assetError: false, avMetadataSupported: true,
    context: { cacheDir: '/picker-cache', abilityInfo: { accessTokenId: 1 } } }
  const repo = { baseUrl: 'https://example.test/mp', userName: 'synthetic', token: 'synthetic-token',
    generation: 1, nativePasskeySession() { return this.generation } }
  const types = {
    'image/png': ['.png'], 'image/jpeg': ['.jpg', '.jpeg'], 'image/heic': ['.heic'],
    'video/quicktime': ['.mov'], 'video/mp4': ['.mp4'], 'application/pdf': ['.pdf'],
    'text/plain': ['.txt'], 'application/octet-stream': ['.bin'],
  }
  const mimeForName = name => Object.entries(types).find(([, extensions]) => extensions.some(ext => name.toLowerCase().endsWith(ext)))?.[0] || ''
  const utd = {
    getUniformDataTypeByMIMEType(value) { return value },
    getUniformDataTypeByFilenameExtension(value) { return mimeForName(value) || 'dynamic' },
    getTypeDescriptor(value) { return { filenameExtensions: types[value] || [], mimeTypes: types[value] ? [value] : [] } },
  }
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4, READ_ONLY: 8 }, WhenceType: { SEEK_SET: 0 },
    openSync(uri, mode) {
      if (mode & 1) files.set(uri, { name: path.basename(uri), bytes: Buffer.alloc(0) })
      const item = files.get(uri)
      if (!item || item.unreadable) throw new Error('unreadable selected file')
      const fd = { uri, item, offset: 0 }
      opens.push(uri)
      return { fd }
    },
    statSync(fd) {
      if (state.statError) throw new Error('stat failed')
      return { size: fd.item.size ?? fd.item.bytes.length, isFile: () => !fd.item.directory }
    },
    closeSync(file) { closes.push(file.fd.uri) },
    lseek(fd, offset) { fd.offset = offset },
    async read(fd, buffer, options) {
      reads.push({ uri: fd.uri, length: options.length })
      if (state.readError || fd.item.readFailure) throw new Error('read failed')
      const count = Math.min(buffer.byteLength, state.readMaximum, Math.max(0, fd.item.bytes.length - fd.offset))
      new Uint8Array(buffer).set(fd.item.bytes.subarray(fd.offset, fd.offset + count))
      fd.offset += count
      return count
    },
    unlinkSync(uri) { removed.push(uri); files.delete(uri) },
    copyFileSync(fd, destination) { files.set(destination, { ...fd.item, bytes: Buffer.from(fd.item.bytes) }) },
  }
  const imports = {
    '@kit.AbilityKit': { bundleManager: { BundleFlag: { GET_BUNDLE_INFO_WITH_APPLICATION: 1, GET_BUNDLE_INFO_DEFAULT: 0 },
      getBundleInfoForSelfSync: () => ({ appInfo: { accessTokenId: 1 }, versionName: 'test' }) },
      abilityAccessCtrl: { GrantStatus: { PERMISSION_GRANTED: 0 }, createAtManager: () => ({
        checkAccessTokenSync: () => state.permission ? 0 : -1,
        async requestPermissionsFromUser(ctx, permissions) {
          state.permissionCalls.push(...permissions)
          if (state.permissionGate) await state.permissionGate
          return { authResults: [state.permission ? 0 : -1] }
        },
      }) } },
    '@kit.ArkData': { uniformTypeDescriptor: utd, dataSharePredicates: {
      DataSharePredicates: class { equalTo(key, uri) { this.key = key; this.uri = uri; return this } },
    } },
    '@kit.ArkTS': { util: { TextEncoder: class {}, generateRandomUUID: () => 'synthetic-uuid',
      Base64Helper: class { encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64') } } } },
    '@kit.CoreFileKit': { fileIo, fileUri: { getUriFromPath: value => value,
      FileUri: class { constructor(uri) { this.name = files.get(uri)?.name || path.basename(uri) } } },
      picker: { DocumentViewPicker: class { async select(options) {
        if (state.startupError) throw state.startupError
        documents.push(options); operations.push('pickerOpened')
        if (state.pickerGate) await state.pickerGate
        if (state.pickerError) throw state.pickerError
        return state.uris
      } } } },
    '@kit.CameraKit': { camera: { CameraPosition: { CAMERA_POSITION_BACK: 1 },
      getCameraManager: () => ({ getSupportedCameras: () => state.cameraPresent ? [{}] : [] }) },
      cameraPicker: { PickerMediaType: { PHOTO: 'photo', VIDEO: 'video' }, async pick(ctx, mediaTypes, profile) {
        captures.push({ mediaTypes, profile }); operations.push('pickerOpened')
        if (state.pickerGate) await state.pickerGate
        if (state.pickerError) throw state.pickerError
        const saved = files.get(profile.saveUri)
        saved.bytes = state.cameraBytes
        saved.mime = state.cameraMime
        return { resultCode: state.cameraResultCode, resultUri: profile.saveUri, mediaType: state.cameraType }
      } } },
    '@kit.MediaLibraryKit': { photoAccessHelper: { PhotoKeys: { URI: 'uri' }, PhotoType: { IMAGE: 1, VIDEO: 2 },
      getPhotoAccessHelper: () => ({ async getAssets(options) {
        const uri = options.predicates.uri
        assetQueries.push({ uri, columns: Array.from(options.fetchColumns) })
        if (state.assetGate) await state.assetGate
        if (state.assetError) throw new Error('asset metadata unavailable')
        const item = files.get(uri)
        return { getCount: () => item ? 1 : 0,
          async getFirstObject() { return { uri, displayName: item.assetName || item.name,
            photoType: item.photoType ?? ((item.mime || mimeForName(item.name)).startsWith('video/') ? 2 : 1) } },
          close() { assetResultsClosed.push(uri) },
        }
      }, async release() { assetHelpersReleased.push(true) } }),
      PhotoViewMIMETypes: {
      IMAGE_TYPE: 'image/*', VIDEO_TYPE: 'video/*', IMAGE_VIDEO_TYPE: '*/*' }, PhotoViewPicker: class {
      async select(options) {
        gallery.push(options); operations.push('pickerOpened')
        if (state.pickerGate) await state.pickerGate
        if (state.pickerError) throw state.pickerError
        return { photoUris: state.uris }
      }
    } } },
    '@kit.ImageKit': { image: { createImageSource(fd) { return {
      async getImageInfo() { if (state.metadataGate) await state.metadataGate; return { mimeType: fd.item.mime || mimeForName(fd.item.name) } },
      async release() { imageReleased.push(fd.uri) },
    } } } },
    '@kit.MediaKit': { media: { async createAVMetadataExtractor() {
      extractorCalls.push(true)
      if (!state.avMetadataSupported) throw new Error('unsupported AVMetadataExtractor must not be called')
      let descriptor; return {
      set fdSrc(value) { descriptor = value },
      async fetchMetadata() { if (state.metadataGate) await state.metadataGate; return { mimeType: descriptor.fd.item.mime || mimeForName(descriptor.fd.item.name) } },
      async release() { extractorReleased.push(descriptor?.fd.uri) },
    } } } },
    '@kit.BasicServicesKit': { deviceInfo: { osFullName: 'test', sdkApiVersion: 12 } },
    '@moviepilot/core_rust_bridge': { MoviePilotRepository: { shared: () => repo } },
    '@moviepilot/media_player': {},
    '@moviepilot/design_system': { HarmonyAppearanceStore: { KEY_IS_DARK: 'dark' } },
    './HarmonyPluginCapsule': {}, './HarmonyPluginNotificationService': { HarmonyPluginNotificationService: { isReminderSupported: () => true } },
  }
  const globals = { canIUse: capability => capability === 'SystemCapability.Multimedia.Camera.Core' ? state.cameraSupported :
    capability === 'SystemCapability.Multimedia.Media.AVMetadataExtractor' ? state.avMetadataSupported : true,
    AppStorage: { get: () => false }, setTimeout, clearTimeout, setInterval: () => 1, clearInterval() {} }
  imports['@kit.ScanKit'] = { scanCore: { ScanType: { QR_CODE: 11, EAN8_CODE: 7, EAN13_CODE: 8, CODE128_CODE: 5, CODE39_CODE: 3, PDF417_CODE: 10, AZTEC_CODE: 1, DATAMATRIX_CODE: 6 } } }
  imports['./HarmonyPluginDeviceUiGate'] = load('HarmonyPluginDeviceUiGate.ets', imports, globals)
  imports['./HarmonyPluginScanService'] = load('HarmonyPluginScanService.ets', imports, globals)
  const pickerExports = load('HarmonyPluginPickerService.ets', imports, globals)
  imports['./HarmonyPluginPickerService'] = pickerExports
  const Native = load('HarmonyPluginNativeCapabilities.ets', imports, globals).HarmonyPluginNativeCapabilities
  const native = new Native(() => state.context, () => repo.baseUrl, () => repo.token,
    (id, ok, raw, code, status) => responses.push({ id, ok, data: JSON.parse(raw), code, status }), () => {}, () => {})
  // 这些监听与选择器无关；保留正式 handle、picker入口、权限方法及cleanup调用。
  for (const name of ['ensureVolumeListener', 'ensureWidgetEventPoller', 'consumePendingWidgetPluginEvent', 'unregisterVolumeListener', 'stopWidgetEventPoller']) native[name] = () => {}
  for (const name of ['cancelActiveRecording', 'stopInlinePlayback', 'clearNowPlayingSession']) native[name] = async () => {}
  const add = (uri, bytes = Buffer.from('abc'), extra = {}) => {
    files.set(uri, { name: path.basename(uri), bytes, ...extra }); state.uris.push(uri)
  }
  const call = async (method, params = {}, id = 'picker') => { assert.equal(native.handle(method, id, params), true); await flush(); return responses.find(value => value.id === id) }
  return { native, call, add, state, repo, responses, operations, opens, closes, reads, removed, gallery, documents, captures,
    imageReleased, extractorReleased, extractorCalls, assetQueries, assetResultsClosed, assetHelpersReleased, pickerExports, files, imports }
}

/** 从共享序列直接取原始请求与独立错误预期，不改写 expected。 */
function golden(id) {
  const sequence = fixture.sequences.find(item => item.id === id)
  assert.ok(sequence, id)
  return sequence
}

test('共享读取失败序列执行真实 handler，错误不冒充取消', async () => {
  const sequence = golden('device-picker-failure-not-cancel')
  const h = environment()
  h.add('/files/read.txt', Buffer.from('abc'), { unreadable: true })
  const request = sequence.actions[0].request
  const response = await h.call(request.method, request.params)
  assert.equal(response.ok, false)
  assert.equal(response.code, sequence.expected.errors[0].code)
  assert.equal(h.operations[0], sequence.expected.effects[0])
  assert.equal(h.responses.filter(item => item.ok).length, sequence.expected.results.length)
})

test('共享相机拒绝权限序列没有打开系统选择器', async () => {
  const sequence = golden('device-permission-denied-runtime')
  const h = environment()
  h.state.permission = sequence.environment.permissions.camera !== 'denied'
  const request = sequence.actions[0].request
  const response = await h.call(request.method, request.params)
  assert.equal(response.code, sequence.expected.errors[0].code)
  assert.equal(response.status, 403)
  assert.equal(h.operations.length, 0)
  assert.equal(h.responses.filter(item => item.ok).length, sequence.expected.results.length)
})

for (const kind of ['cancelled', 'metadata-large', 'count-prefix', 'exact-mime', 'extension',
  'zero-byte', 'oversize', 'short-read', 'partial-read', 'startup-failure']) {
  test(`共享Harmony黄金序列：${kind}经过真实生产处理器与系统读取边界`, async () => {
    const sequence = golden(`device-picker-${kind}-harmony`)
    assert.equal(sequence.environment.platform, 'harmony')
    const h = environment()
    const action = sequence.actions[0]
    const outcome = action.driverOutcome
    for (const [index, item] of (outcome.files || []).entries()) {
      h.add(`/selected/${item.name}`, Buffer.from(item.base64 || '', 'base64'), {
        name: item.name, mime: item.mimeType, size: item.sizeBytes, readFailure: outcome.readFailureIndex === index,
      })
    }
    if (outcome.state === 'failed') h.state.startupError = new Error('synthetic startup failure')
    await h.call(action.request.method, action.request.params)
    const actual = {
      results: h.responses.filter(item => item.ok).map(item => ({ method: action.request.method, result: item.data })),
      errors: h.responses.filter(item => !item.ok).map(item => ({ code: item.code })),
      effects: h.operations.length ? h.operations : ['noSideEffect'],
    }
    assert.deepEqual(actual, sequence.expected)
    assert.equal(h.opens.length, h.closes.length)
    if (kind === 'metadata-large') assert.equal(h.reads.length, 0)
    if (kind === 'count-prefix') assert.ok(h.opens.every(uri => !uri.endsWith('unread.png')))
  })
}

test('camera 图片、视频和any传真实模式，返回实际格式并清理沙箱文件', async () => {
  for (const [mediaType, modes, resultType, mime, name] of [
    ['image', ['photo'], 'photo', 'image/jpeg', '.jpg'],
    ['video', ['video'], 'video', 'video/quicktime', '.mov'],
    ['any', ['photo', 'video'], 'video', 'video/mp4', '.mp4'],
  ]) {
    const h = environment()
    h.state.cameraType = resultType; h.state.cameraMime = mime
    const response = await h.call('device.pickMedia', { source: 'camera', mediaType, multiple: true, maxCount: 9 })
    assert.equal(response.ok, true)
    assert.equal(h.captures.length, 1, 'source=camera 必须调用真实拍摄边界')
    assert.deepEqual(Array.from(h.captures[0].mediaTypes), modes)
    assert.equal(h.gallery.length, 0)
    assert.equal(response.data.files.length, 1)
    assert.equal(response.data.files[0].mimeType, mime)
    assert.ok(response.data.files[0].name.endsWith(name))
    assert.deepEqual(Buffer.from(response.data.files[0].base64, 'base64'), h.state.cameraBytes)
    assert.equal(h.removed.length, 1)
    assert.ok(h.captures[0].profile.saveUri.startsWith('/picker-cache/'))
    assert.equal(h.opens.length, h.closes.length)
  }
})

test('无法区分原因的相机-1和系统异常均明确失败，不假称用户取消', async () => {
  for (const failure of ['result', 'throw']) {
    const h = environment()
    if (failure === 'result') h.state.cameraResultCode = -1
    else h.state.pickerError = new Error('system terminated')
    const response = await h.call('device.pickMedia', { source: 'camera' })
    assert.equal(response.ok, false)
    assert.equal(response.code, 'PICKER_FAILED')
    assert.equal(h.removed.length, 1)
    assert.equal(h.opens.length, h.closes.length)
  }
})

test('相册按最大数量先裁剪后读取，顺序和PNG/MOV实际MIME保持', async () => {
  const h = environment()
  h.add('/files/one.png'); h.add('/files/two.mov'); h.add('/files/unreadable.jpg', Buffer.from('bad'), { unreadable: true })
  const response = await h.call('device.pickMedia', { source: 'library', mediaType: 'any', multiple: true, maxCount: 2 })
  assert.equal(response.ok, true)
  assert.deepEqual(JSON.parse(JSON.stringify(h.gallery[0])), { MIMEType: '*/*', maxSelectNumber: 2 })
  assert.deepEqual(response.data.files.map(item => item.mimeType), ['image/png', 'video/quicktime'])
  assert.deepEqual(h.opens, ['/files/one.png', '/files/two.mov'])
})

test('多选false强制最多1且默认多选上限9；真实空选择才取消', async () => {
  const h = environment()
  h.add('/files/a.png'); h.add('/files/b.png')
  const selected = await h.call('device.pickMedia', { multiple: false, maxCount: 20 })
  assert.equal(selected.data.files.length, 1)
  const multi = environment()
  const response = await multi.call('device.pickMedia', { multiple: true })
  assert.equal(multi.gallery[0].maxSelectNumber, 9)
  assert.deepEqual(response.data, { cancelled: true, files: [] })
})

test('严格参数在UI前拒绝，不静默归一化错误类型或未知字段', async () => {
  for (const params of [{ source: 'CAMERA' }, { mediaType: 'audio' }, { multiple: 1 }, { includeBase64: 'false' },
    { maxCount: 0 }, { maxCount: 21 }, { maxCount: 1.2 }, { maxCount: true }, { maxCount: NaN },
    { maxCount: Infinity }, { unknown: true }, { requestId: 'other' }]) {
    const h = environment()
    const response = await h.call('device.pickMedia', params)
    assert.equal(response.code, 'INVALID_REQUEST', JSON.stringify(params))
    assert.equal(h.operations.length, 0)
  }
  for (const accept of ['.pdf', [4], [''], ['pdf'], ['image/'], ['*/png'], ['.bad/../file']]) {
    const h = environment()
    assert.equal((await h.call('device.pickFile', { accept })).code, 'INVALID_REQUEST')
    assert.equal(h.operations.length, 0)
  }
})

test('精确MIME与扩展名预筛且OR匹配，不把PNG扩大JPEG或丢弃未知过滤', async () => {
  const h = environment()
  h.add('/files/report.PDF')
  const response = await h.call('device.pickFile', { accept: [' IMAGE/PNG ', '.PDF'], includeBase64: false })
  assert.equal(response.ok, true)
  assert.deepEqual(Array.from(h.documents[0].fileSuffixFilters), ['.png,.pdf'])
  assert.equal(response.data.files[0].mimeType, 'application/pdf')
  const mismatch = environment(); mismatch.add('/files/photo.jpg')
  assert.equal((await mismatch.call('device.pickFile', { accept: ['image/png'] })).code, 'TYPE_MISMATCH')
  const unknown = environment()
  assert.equal((await unknown.call('device.pickFile', { accept: ['application/x-unknown-test'] })).code, 'UNSUPPORTED_PARAMETER')
  assert.equal(unknown.documents.length, 0)
})

test('MIME通配结果验证有明确能力限制，类型错误不会假取消', async () => {
  const h = environment(); h.add('/files/one.png')
  assert.equal((await h.call('device.pickFile', { accept: ['image/*'] })).ok, true)
  const mismatch = environment(); mismatch.add('/files/data.pdf')
  assert.equal((await mismatch.call('device.pickFile', { accept: ['image/*'] })).code, 'TYPE_MISMATCH')
  const capability = await h.call('device.capabilities', {}, 'caps')
  assert.ok(capability.data.features['device.pickFile'].limitations.includes('UI_MIME_PREFILTER_UNAVAILABLE'))
})

test('actual MIME与扩展名已知冲突返回TYPE_MISMATCH，绝不重贴标签', async () => {
  const h = environment(); h.add('/files/not-really.png', Buffer.from('jpeg'), { mime: 'image/jpeg' })
  assert.equal((await h.call('device.pickFile')).code, 'TYPE_MISMATCH')
  assert.equal(h.reads.length, 0)
  assert.equal(h.opens.length, h.closes.length)
})

test('metadata-only大文件不读内容、不Base64、不报truncated，未知大小失败', async () => {
  const h = environment(); h.add('/files/large.txt', Buffer.alloc(0), { size: 15728641 })
  const response = await h.call('device.pickFile', { includeBase64: false })
  assert.equal(response.ok, true)
  assert.equal(response.data.files[0].sizeBytes, 15728641)
  assert.equal(response.data.files[0].truncated, false)
  assert.equal(response.data.files[0].base64, undefined)
  assert.equal(h.reads.length, 0)
  const unknown = environment(); unknown.add('/files/unknown.txt', Buffer.alloc(0), { size: NaN })
  assert.equal((await unknown.call('device.pickFile', { includeBase64: false })).code, 'READ_FAILED')
})

test('零字节与15MiB边界完整返回，超限提前拒绝且关闭句柄', async () => {
  for (const size of [0, 15728640, 15728641]) {
    const h = environment(); h.add('/files/bytes.txt', Buffer.alloc(size, 37))
    const response = await h.call('device.pickFile')
    if (size > 15728640) {
      assert.equal(response.code, 'FILE_TOO_LARGE'); assert.equal(response.status, 413); assert.equal(h.reads.length, 0)
    } else {
      assert.equal(response.ok, true)
      assert.equal(Buffer.from(response.data.files[0].base64, 'base64').length, size)
      assert.equal(response.data.files[0].sizeBytes, size)
      assert.equal(response.data.files[0].truncated, false)
      assert.ok(h.reads.every(item => item.length <= 65536))
    }
    assert.equal(h.opens.length, h.closes.length)
  }
})

test('分段短读续读完整内容，提前EOF/读异常/stat异常均失败并关闭', async () => {
  const h = environment(); h.add('/files/short.txt', Buffer.from('abcdefg')); h.state.readMaximum = 2
  const response = await h.call('device.pickFile')
  assert.equal(Buffer.from(response.data.files[0].base64, 'base64').toString(), 'abcdefg')
  for (const mode of ['short-eof', 'read', 'stat']) {
    const failed = environment(); failed.add('/files/error.txt', Buffer.from('abc'), mode === 'short-eof' ? { size: 6 } : {})
    failed.state.readError = mode === 'read'; failed.state.statError = mode === 'stat'
    const error = await failed.call('device.pickFile')
    assert.equal(error.code, 'READ_FAILED', mode)
    assert.equal(failed.opens.length, failed.closes.length)
  }
})

test('多选任一项不可读整批失败，不回部分成功', async () => {
  const h = environment(); h.add('/files/good.txt'); h.add('/files/bad.txt', Buffer.from('x'), { unreadable: true })
  const response = await h.call('device.pickFile', { multiple: true })
  assert.equal(response.code, 'READ_FAILED'); assert.equal(response.ok, false)
  assert.equal(h.opens.length, h.closes.length)
})

test('busy不会覆盖A，cleanup一次结算后迟到camera结果仅清理自己的临时文件', async () => {
  const h = environment(); const gate = deferred(); h.state.pickerGate = gate.promise
  await h.call('device.pickMedia', { source: 'camera' }, 'A')
  const busy = await h.call('device.pickFile', {}, 'B')
  assert.equal(busy.code, 'PICKER_BUSY'); assert.equal(h.captures.length, 1)
  h.native.cleanup(); await flush()
  assert.equal(h.responses.find(item => item.id === 'A').code, 'HOST_DISPOSED')
  gate.resolve(); await flush()
  assert.equal(h.responses.filter(item => item.id === 'A').length, 1)
  assert.equal(h.removed.length, 1)
  assert.equal(h.opens.length, h.closes.length)
  assert.equal(await h.call('device.pickFile', {}, 'C'), undefined)
  assert.equal(h.documents.length, 0)
})

test('异步metadata后身份切换不交付旧文件，不影响新桥请求', async () => {
  const h = environment(); h.add('/files/old.png'); const gate = deferred(); h.state.metadataGate = gate.promise
  await h.call('device.pickMedia', {}, 'old')
  h.repo.generation++; h.repo.token = 'new-synthetic-token'
  gate.resolve(); await flush()
  assert.equal(h.responses.length, 0)
  assert.equal(h.opens.length, h.closes.length)
  assert.equal(h.imageReleased.length, 1)
  const fresh = environment(); fresh.add('/files/new.txt')
  assert.equal((await fresh.call('device.pickFile', {}, 'new')).ok, true)
})

test('相机不存在明确不支持，拒绝权限保留相册能力且能力查询无授权副作用', async () => {
  const h = environment(); h.state.cameraPresent = false
  const capability = await h.call('device.capabilities')
  assert.equal(capability.data.features['device.pickMedia'].parameters['source.camera'], 'unsupported')
  assert.equal(capability.data.features['device.pickMedia'].parameters['source.library'], 'supported')
  assert.equal(capability.data.capabilities.includes('device.camera'), false)
  assert.equal((await h.call('device.pickMedia', { source: 'camera' }, 'camera')).code, 'UNSUPPORTED')
  assert.equal(h.gallery.length, 0); assert.equal(h.captures.length, 0)
  const denied = environment(); denied.state.permission = false
  const report = await denied.call('device.capabilities')
  assert.equal(report.data.features['device.pickMedia'].parameters['source.camera'], 'unavailable')
  assert.equal(report.data.features['device.pickMedia'].permission, 'denied')
  assert.equal(report.data.capabilities.includes('device.camera'), true)
  assert.equal(denied.state.permissionCalls.length, 0)
})

test('缺少AV元数据系统能力时准确报告并拒绝媒体video和any，图片仍可使用', async () => {
  const h = environment(); h.state.avMetadataSupported = false
  const report = await h.call('device.capabilities', {}, 'caps')
  const feature = report.data.features['device.pickMedia']
  assert.equal(feature.support, 'partial')
  assert.equal(feature.parameters['mediaType.image'], 'supported')
  assert.equal(feature.parameters['mediaType.video'], 'unsupported')
  assert.equal(feature.parameters['mediaType.any'], 'unsupported')
  assert.ok(feature.limitations.includes('VIDEO_METADATA_UNAVAILABLE'))
  for (const source of ['library', 'camera']) {
    for (const mediaType of ['video', 'any']) {
      const response = await h.call('device.pickMedia', { source, mediaType }, `${source}-${mediaType}`)
      assert.equal(response.code, 'UNSUPPORTED')
      assert.equal(response.status, 400)
    }
  }
  assert.equal(h.gallery.length, 0); assert.equal(h.captures.length, 0)
  assert.equal(h.state.permissionCalls.length, 0)
  h.add('/files/photo.png')
  assert.equal((await h.call('device.pickMedia', { mediaType: 'image', includeBase64: false }, 'image')).ok, true)
  assert.equal(h.extractorCalls.length, 0)
})

test('普通文档缺少AV元数据能力保留扩展名回退，绝不调用不支持的API', async () => {
  const h = environment(); h.state.avMetadataSupported = false
  h.add('/files/clip.mp4')
  const response = await h.call('device.pickFile', { accept: ['video/mp4'], includeBase64: false })
  assert.equal(response.ok, true)
  assert.equal(response.data.files[0].mimeType, 'video/mp4')
  assert.equal(h.extractorCalls.length, 0)
  assert.equal(h.opens.length, h.closes.length)
  const report = await h.call('device.capabilities', {}, 'caps')
  assert.ok(report.data.features['device.pickFile'].limitations.includes('AV_METADATA_UNAVAILABLE_EXTENSION_FALLBACK'))
})

test('选择后AV能力失效仍明确拒绝真实视频并释放URI资源，不回退或调用不支持API', async () => {
  const h = environment(); h.add('file://media/Photo/8', Buffer.from('video'), {
    name: '8', assetName: 'Clip', photoType: 2, mime: 'video/mp4',
  })
  const gate = deferred(); h.state.assetGate = gate.promise
  assert.equal(await h.call('device.pickMedia', { mediaType: 'video', includeBase64: false }), undefined)
  h.state.avMetadataSupported = false
  gate.resolve(); await flush()
  assert.equal(h.responses[0].code, 'UNSUPPORTED')
  assert.equal(h.extractorCalls.length, 0)
  assert.equal(h.assetResultsClosed.length, 1); assert.equal(h.assetHelpersReleased.length, 1)
  assert.equal(h.opens.length, h.closes.length)
})

test('同账号切换插件撤销A，旧异步回调不能结算B且新请求仍可运行', async () => {
  const h = environment(); h.native.setActivePluginId('A')
  h.add('/files/first.txt'); const gate = deferred(); h.state.pickerGate = gate.promise
  await h.call('device.pickFile', {}, 'A-request')
  h.native.setActivePluginId('B')
  assert.equal(h.responses.find(item => item.id === 'A-request').code, 'HOST_DISPOSED')
  h.state.pickerGate = null
  const busy = await h.call('device.pickFile', {}, 'B-busy')
  assert.equal(busy.code, 'PICKER_BUSY')
  gate.resolve(); await flush()
  const second = await h.call('device.pickFile', {}, 'B-request')
  assert.equal(second.ok, true)
  assert.equal(h.responses.filter(item => item.id === 'A-request').length, 1)
  assert.equal(h.responses.filter(item => item.id === 'B-request').length, 1)
  assert.equal(h.opens.length, 1)
})

test('媒体metadata-only仍给实际格式但不读取完整字节，系统权限异常不冒充取消', async () => {
  const h = environment(); h.add('/files/metadata.png')
  const response = await h.call('device.pickMedia', { includeBase64: false })
  assert.equal(response.data.files[0].mimeType, 'image/png')
  assert.equal(h.reads.length, 0); assert.equal(h.imageReleased.length, 1)
  const denied = environment(); denied.state.pickerError = { code: 201 }
  assert.equal((await denied.call('device.pickFile')).code, 'PERMISSION_DENIED')
})

test('MIME完整token语法与复合扩展名不被错误拒绝，参数与部分通配拒绝', async () => {
  for (const value of ["application/x!#$%&'+.^_`|~-", '.tar.gz']) {
    const h = environment(); h.add('/files/archive.tar.gz')
    const response = await h.call('device.pickFile', { accept: [value], includeBase64: false })
    assert.notEqual(response.code, 'INVALID_REQUEST')
  }
  for (const value of ['image/p*ng', 'image/png;charset=utf-8', 'image/**', '.bad*']) {
    const h = environment()
    assert.equal((await h.call('device.pickFile', { accept: [value] })).code, 'INVALID_REQUEST')
    assert.equal(h.documents.length, 0)
  }
})

test('不透明媒体URI采用PhotoAsset原始名称和类别，无扩展名视频仍返回实际MP4', async () => {
  const h = environment()
  const uri = 'file://media/Photo/42'
  h.add(uri, Buffer.from('actual-media'), { name: '42', assetName: 'Original clip', photoType: 2, mime: 'video/mp4' })
  const response = await h.call('device.pickMedia', { mediaType: 'any', includeBase64: false })
  assert.equal(response.ok, true)
  assert.equal(response.data.files[0].name, 'Original clip')
  assert.equal(response.data.files[0].mimeType, 'video/mp4')
  assert.deepEqual(h.assetQueries, [{ uri, columns: [] }])
  assert.equal(h.assetResultsClosed.length, 1); assert.equal(h.assetHelpersReleased.length, 1)
  assert.equal(h.extractorReleased.length, 1); assert.equal(h.reads.length, 0)
  assert.equal(h.opens.length, h.closes.length)
})

test('PhotoAsset查询失败或宿主关闭后迟到均释放metadata句柄且不交付旧文件', async () => {
  const failed = environment(); failed.add('/files/selected.png'); failed.state.assetError = true
  assert.equal((await failed.call('device.pickMedia')).code, 'READ_FAILED')
  assert.equal(failed.assetHelpersReleased.length, 1); assert.equal(failed.opens.length, failed.closes.length)
  const late = environment(); late.add('/files/selected.png')
  const gate = deferred(); late.state.assetGate = gate.promise
  await late.call('device.pickMedia', {}, 'old')
  late.native.cleanup(); gate.resolve(); await flush()
  assert.equal(late.responses.length, 1); assert.equal(late.responses[0].code, 'HOST_DISPOSED')
  assert.equal(late.assetResultsClosed.length, 1); assert.equal(late.assetHelpersReleased.length, 1)
  assert.equal(late.opens.length, late.closes.length)
})

test('requestId只接受1至128可见ASCII，尾部换行也不可借正则终行例外通过', async () => {
  for (const id of ['x'.repeat(129), '请求', 'x y', 'abc\n', 'abc\r', 'abc\t', 'abc\u007f']) {
    const h = environment()
    assert.equal((await h.call('device.pickFile', { requestId: id }, id)).code, 'INVALID_REQUEST')
    assert.equal(h.documents.length, 0)
  }
  const h = environment(); const id = 'x'.repeat(128)
  assert.equal((await h.call('device.pickFile', { requestId: id }, id)).ok, true)
})

test('文档多选按SDK的500上限并同屏OR预筛，混合MIME通配保留严格结果验证', async () => {
  const h = environment(); h.add('/files/photo.png'); h.add('/files/document.pdf')
  const response = await h.call('device.pickFile', { multiple: true, accept: ['image/png', 'application/pdf'], includeBase64: false })
  assert.equal(response.ok, true); assert.equal(response.data.files.length, 2)
  assert.equal(h.documents[0].maxSelectNumber, 500)
  assert.deepEqual(Array.from(h.documents[0].fileSuffixFilters), ['.png,.pdf'])
  const mixed = environment(); mixed.add('/files/document.pdf')
  assert.equal((await mixed.call('device.pickFile', { accept: ['image/*', '.pdf'] })).ok, true)
  assert.equal(mixed.documents[0].fileSuffixFilters, undefined)
})

/** 真实 FileSelectorParam 的最小系统边界，生产入口负责所有参数映射。 */
function htmlSelector({ mode = 0, accept = [], capture = false } = {}) {
  return { getMode: () => mode, getAcceptType: () => accept, isCapture: () => capture }
}

test('真实权限adapter经SDK或HTML capture在cleanup后等待原授权grant或reject才释放全局租约', async () => {
  for (const entry of ['sdk', 'html']) for (const outcome of ['grant', 'reject']) {
    const h = environment(); const permission = deferred(); const html = []; const feedback = []
    h.state.permission = false; h.state.permissionGate = permission.promise
    if (entry === 'sdk') await h.call('device.pickMedia', { source: 'camera' }, 'permission-old')
    else {
      h.native.handleHtmlFileSelector(htmlSelector({ capture: true, accept: ['image/*'] }),
        { handleFileList: uris => html.push(Array.from(uris)) }, message => feedback.push(message))
      await flush()
    }
    assert.deepEqual(h.state.permissionCalls, ['ohos.permission.CAMERA'])
    assert.equal(h.captures.length, 0); assert.equal(h.opens.length, 0)
    h.native.cleanup(); h.native.cleanup(); await flush()
    if (entry === 'sdk') {
      assert.equal(h.responses.length, 1); assert.equal(h.responses[0].code, 'HOST_DISPOSED'); assert.equal(h.responses[0].status, 410)
    } else assert.deepEqual(html, [[]])
    const gate = h.imports['./HarmonyPluginDeviceUiGate'].HarmonyPluginDeviceUiGate.shared()
    for (const kind of ['scan', 'sdkPicker', 'htmlPicker']) assert.equal(gate.acquire(900, kind), null)
    assert.equal(h.removed.length, 0)
    if (outcome === 'grant') { h.state.permission = true; permission.resolve() }
    else permission.reject({ code: 999 })
    await flush()
    assert.equal(h.captures.length, 0); assert.equal(h.opens.length, 0); assert.equal(h.removed.length, 0)
    assert.equal(h.responses.length, entry === 'sdk' ? 1 : 0)
    assert.equal(html.length, entry === 'html' ? 1 : 0); assert.equal(feedback.length, 0)
    const lease = gate.acquire(901, 'scan'); assert.ok(lease); gate.release(lease)
  }
})

test('cleanup不把旧路径清理当系统窗口ACK，SDK相机相册文件及HTML选择均等实际resolve或reject后解锁', async () => {
  const entries = [
    { name: 'camera', method: 'device.pickMedia', params: { source: 'camera' } },
    { name: 'photo', method: 'device.pickMedia', params: {} },
    { name: 'file', method: 'device.pickFile', params: {} },
    { name: 'htmlCamera', html: true, capture: true },
    { name: 'htmlDocument', html: true, capture: false },
  ]
  for (const entry of entries) for (const outcome of ['resolve', 'reject']) {
    const h = environment(); h.add('/files/selected.png')
    const picker = deferred(); h.state.pickerGate = picker.promise
    const html = []; const feedback = []
    if (entry.html) {
      h.native.handleHtmlFileSelector(htmlSelector({ capture: entry.capture, accept: ['image/*'] }),
        { handleFileList: uris => html.push(Array.from(uris)) }, message => feedback.push(message))
      await flush()
    } else await h.call(entry.method, entry.params, 'selection-old')
    assert.equal(h.operations.filter(item => item === 'pickerOpened').length, 1, entry.name)
    h.native.cleanup(); await flush()
    if (entry.html) assert.deepEqual(html, [[]])
    else { assert.equal(h.responses.length, 1); assert.equal(h.responses[0].code, 'HOST_DISPOSED') }
    const gate = h.imports['./HarmonyPluginDeviceUiGate'].HarmonyPluginDeviceUiGate.shared()
    for (const kind of ['scan', 'sdkPicker', 'htmlPicker']) assert.equal(gate.acquire(902, kind), null)
    assert.equal(h.removed.length, 0, '原系统选择尚未返回时不能假装物理窗口已关闭')
    if (outcome === 'resolve') picker.resolve()
    else picker.reject({ code: 999 })
    await flush()
    assert.equal(h.responses.length, entry.html ? 0 : 1); assert.equal(html.length, entry.html ? 1 : 0)
    assert.equal(feedback.length, 0); assert.equal(h.reads.length, 0)
    assert.equal(h.files.has('/files/selected.png'), true)
    const isCamera = entry.name === 'camera' || entry.name === 'htmlCamera'
    assert.equal(h.removed.length, isCamera ? 1 : 0)
    if (isCamera) assert.equal(h.removed[0], h.captures[0].profile.saveUri)
    const lease = gate.acquire(903, 'scan'); assert.ok(lease); gate.release(lease)
  }
})

test('HTML实际URI经系统driver选择和缓存复制保留原内容，直到原Web宿主释放', async () => {
  const h = environment(); h.add('/files/upload.png', Buffer.from('upload-bytes'))
  const delivered = []; const feedback = []
  assert.equal(h.native.handleHtmlFileSelector(htmlSelector({ accept: ['image/png'] }),
    { handleFileList: uris => delivered.push(Array.from(uris)) }, message => feedback.push(message)), true)
  await flush()
  assert.equal(feedback.length, 0); assert.equal(delivered.length, 1); assert.equal(delivered[0].length, 1)
  const uploaded = delivered[0][0]
  assert.ok(uploaded.startsWith('/picker-cache/plugin_upload_')); assert.notEqual(uploaded, '/files/upload.png')
  assert.equal(h.files.get(uploaded).bytes.toString(), 'upload-bytes'); assert.equal(h.reads.length, 0)
  assert.equal(h.files.has('/files/upload.png'), true); assert.equal(h.removed.includes(uploaded), false)
  h.native.cleanup(); assert.equal(h.removed.includes(uploaded), true); assert.equal(h.files.has('/files/upload.png'), true)
  assert.equal(h.opens.length, h.closes.length)
})

test('HTML相机复用capturedriver，临时原件清理而上传副本保留，拒绝参数有用户反馈', async () => {
  const h = environment(); const delivered = []; const feedback = []
  h.native.handleHtmlFileSelector(htmlSelector({ accept: ['image/*'], capture: true }),
    { handleFileList: uris => delivered.push(Array.from(uris)) }, message => feedback.push(message))
  await flush(); assert.equal(h.captures.length, 1); assert.equal(feedback.length, 0)
  const uploaded = delivered[0][0]; assert.ok(uploaded.endsWith('.jpg')); assert.equal(h.files.get(uploaded).bytes.toString(), 'camera')
  assert.equal(h.removed.includes(h.captures[0].profile.saveUri), true); assert.equal(h.files.has(uploaded), true)
  h.native.cleanup(); assert.equal(h.files.has(uploaded), false)
  for (const opts of [{ mode: 2 }, { mode: 3 }, { capture: true }, { capture: true, mode: 1, accept: ['image/png'] }]) {
    const bad = environment(); const errors = []; const lists = []
    assert.equal(bad.native.handleHtmlFileSelector(htmlSelector(opts), { handleFileList: uris => lists.push(Array.from(uris)) }, message => errors.push(message)), true)
    await flush(); assert.deepEqual(lists, [[]]); assert.equal(errors.length, 1); assert.equal(bad.captures.length, 0); assert.equal(bad.documents.length, 0)
  }
})

test('HTML/SDK互斥全局租约并在系统晚返回前保持占用，cleanup只结算原result一次', async () => {
  const h = environment(); h.add('/files/late.txt'); const pending = deferred(); h.state.pickerGate = pending.promise
  const html = []; h.native.handleHtmlFileSelector(htmlSelector(), { handleFileList: uris => html.push(Array.from(uris)) }, () => {})
  await flush(); assert.equal((await h.call('device.pickFile', {}, 'busy')).code, 'PICKER_BUSY')
  h.native.cleanup(); assert.deepEqual(html, [[]]); assert.equal(h.removed.length, 0)
  const gate = h.imports['./HarmonyPluginDeviceUiGate'].HarmonyPluginDeviceUiGate.shared()
  assert.equal(gate.acquire(800, 'scan'), null)
  pending.resolve(); await flush(); assert.equal(html.length, 1); assert.equal(h.reads.length, 0)
  const lease = gate.acquire(800, 'scan'); assert.ok(lease); gate.release(lease)
})

test('HTML被scanner/其它Web占用时只回空列表与提示，不回落默认picker', async () => {
  const h = environment(); const gate = h.imports['./HarmonyPluginDeviceUiGate'].HarmonyPluginDeviceUiGate.shared()
  const lease = gate.acquire(800, 'scan'); const lists = []; const feedback = []
  assert.equal(h.native.handleHtmlFileSelector(htmlSelector(), { handleFileList: uris => lists.push(Array.from(uris)) }, message => feedback.push(message)), true)
  await flush(); assert.deepEqual(lists, [[]]); assert.equal(feedback.length, 1); assert.equal(h.documents.length, 0)
  gate.release(lease)
})

test('真实NativeCapabilities分发scanCode保留prompt并经过Kit格式adapter与唯一响应出口', async () => {
  const h = environment(); const { HarmonyPluginScanManager } = h.imports['./HarmonyPluginScanService']
  const manager = HarmonyPluginScanManager.shared(); const operations = []; let presentation; let callback
  manager.driver = { availability: () => 'supported', permission: () => 'granted', init() { operations.push('init') },
    start(_view, result) { callback = result; operations.push('start') },
    async stop() { operations.push('stop') }, async release() { operations.push('release') },
    observeBackground() { return () => {} } }
  manager.attachHost(state => { presentation = state })
  await h.call('device.scanCode', { prompt: ' 原文 😀 ', requestId: 'wire-scan' }, 'wire-scan')
  assert.equal(presentation.prompt, ' 原文 😀 '); const token = presentation.token
  manager.mounted(token); manager.surfaceReady(token, 'real-handler-surface', 400, 500); await flush()
  callback(null, [{ originalValue: '00123原文', scanType: 5 }]); await flush()
  assert.equal(h.responses.length, 0); assert.equal(presentation, null)
  manager.surfaceDestroyed(token, 'real-handler-surface'); manager.didDismiss(token); await flush()
  assert.equal(h.responses.length, 1); assert.deepEqual(h.responses[0].data, { cancelled: false, value: '00123原文', format: 'CODE_128' })
  assert.deepEqual(operations, ['init','start','stop','release'])
})
