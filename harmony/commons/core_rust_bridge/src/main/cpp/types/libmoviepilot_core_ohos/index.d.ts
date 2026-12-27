// ohos-rs (mp-ffi-ohos) Node-API 类型声明文件，与 shared/core-rust/crates/mp-ffi-ohos 1:1 对齐。
export declare function coreVersion(): string;
/** 在后台执行设备共享的目录、播放或关闭请求。 */
export declare function deviceSmbJson(inputJson: string): Promise<string>;
/** 扫描或播放已由系统文件窗口授权的无保护蓝光光盘。 */
export declare function localBluRayJson(fd: number, isDirectory: boolean, playlist?: number): Promise<string>;
export declare function normalizeServerAddress(raw: string): string;
export declare function serverAddressContains(baseUrl: string, candidateUrl: string): boolean;
export declare function buildV3EndpointUrl(baseUrl: string, segments: string[], queryJson: string, trailingSlash: boolean): string;
export declare function parseDeepLinkJson(rawUrl: string): string;
export declare function detectPlayableMediaKind(pathOrExt: string, includeStreaming: boolean): string;
export declare function parseAgentMarkdownJson(markdown: string): string;
export declare function filterAndGroupResources(resourcesJson: string, criteriaJson: string): string;
export declare function decodeJwtClaimsJson(token: string, nowEpochSecs: number): string;
export declare function evaluatePermissionsJson(permissionsJson: string, isSuperuser: boolean): string;
export declare function classifyAuthStatusStr(status: number, body: string): string;
export declare function planPluginFormJson(documentJson: string): string;
export declare function applyPluginFormPatch(originalModelJson: string, patchJson: string): string;
export declare function evaluatePluginExpression(expr: string, modelJson: string): boolean;
export declare function analyzeCronJson(expr: string): string;
export declare function computeMedalPaletteJson(medalId: string): string;
export declare function computeSubscribeProgressJson(total: number, lack: number): string;
export declare function validatePluginBridgeApiPath(rawPath: string): string;
export declare function validatePluginShellAsset(virtualPath: string): string;
export declare function buildPluginRemoteCacheKeyJson(instanceOrigin: string, pluginId: string, versionOrHash: string): string;
export declare function normalizePluginRemoteEntryJson(pluginId: string, versionOrHash: string, rawRemoteUrl: string): string;
export declare function resolvePluginRemoteUpstreamJson(virtualPath: string): string;
export declare function detectCloudflareAccessChallengeJson(status: number, headersJson: string, body: string, requestUrl: string): string;
export declare function generatePkcePairJson(extraEntropy: string): string;
export declare function computePkceS256Challenge(codeVerifier: string): string;
export declare function buildOauthDiscoveryUrlsJson(serverUrl: string, resourceMetadataUrl: string): string;
export declare function parseProtectedResourceMetadataJson(jsonStr: string): string;
export declare function parseProtectedResourceMetadataDetailJson(jsonStr: string): string;
export declare function normalizeOauthResourceUrl(rawUrl: string): string;
export declare function parseOauthServerMetadataJson(jsonStr: string): string;
export declare function buildOauthAuthorizeUrl(
  authorizationEndpoint: string,
  clientId: string,
  redirectUri: string,
  codeChallenge: string,
  state: string,
  scope: string,
  resource: string
): string;
export declare function parseOauthCallbackUrlJson(callbackUrl: string, expectedState: string): string;
export declare function mergeCfAccessCookie(existingCookieHeader: string, cfToken: string): string;
export declare function parseAudioEmbeddedMetadataJson(headBase64: string, tailBase64: string): string;
/** 按区间读取远程原盘，返回选中标题的章节及标题列表。省略编号时播放正片。 */
export declare function remoteBluRayJson(size: number, reader: (range: string) => Promise<ArrayBuffer>, playlist?: number): Promise<string>;
/** 仅本地库按需转换使用较长的分片等待，鉴权留在 ArkTS。 */
export declare function remoteMediaJson(url: string, size: number, reader: (key: string) => Promise<ArrayBuffer>, localHls?: boolean): Promise<string>;
/** 只读取各媒体轨道的类型、下标、标题和语言。 */
export declare function playbackTracksJson(url: string): Promise<string>;

/** 按授权区间读取远程镜像中的 HDMV 图形菜单。 */
export declare function openRemoteDiscMenu(size: number, reader: (range: string) => Promise<ArrayBuffer>): Promise<string>;
/** 从系统授权文件描述符读取 HDMV 图形菜单。 */
export declare function openLocalDiscMenu(fd: number, isDirectory: boolean): Promise<string>;
/** 提交菜单导航、坐标点击、复位或关闭指令。 */
export declare function discMenuKey(session: string, key: string, x: number, y: number): Promise<string>;
