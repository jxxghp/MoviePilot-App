export { LocalSearchHistory } from './src/main/ets/api/LocalSearchHistory';
export {
  RustCoreBridge,
  NativeCoreModule,
  MedalPalette,
  SubscribeProgress,
  CronSummary,
  ParsedStrmStream,
  PlaybackSyncState,
  PlaybackSyncInput,
  PlaybackSyncDecision,
  PendingPlaybackStop,
  PlaybackRouteCandidate,
  PlaybackRoutePreference,
  RouteProbeOutcome,
  PlaybackRoutePlan,
  MpDanmakuItem,
  MpDanmakuFilterOptions,
  MpPreparedDanmakuTimeline,
  CloudflareChallengeResult,
  PkcePair,
  ProtectedResourceMetadata,
  OAuthServerMetadata,
  OAuthCallbackResult,
  AudioEmbeddedMetadataResult,
  PreparedPasskeyRequest,
  PasskeyCallbackOutcome
} from './src/main/ets/bridge/RustCoreBridge';

export {
  CloudflareAccessOAuthManager,
  CloudflareAccessSession
} from './src/main/ets/api/CloudflareAccessOAuthManager';

export {
  PasskeyAuthManager
} from './src/main/ets/api/PasskeyAuthManager';

export {
  HarmonyPlaybackRouteResolver
} from './src/main/ets/api/HarmonyPlaybackRouteResolver';

export {
  HarmonyBusinessNotifications,
  HarmonyBusinessNotificationIntent,
  HarmonyBusinessNotificationStatus
} from './src/main/ets/api/HarmonyBusinessNotifications';

export {
  NativeRcpTransport,
  NativeHttpResponse,
  SseEventChunk,
  NativeSsePostRequest,
  ByteRangeFetchResult
} from './src/main/ets/network/NativeRcpTransport';

export {
  ResourceSearchBusinessError,
  ResourceSearchStreamError,
  ResourceSearchStreamProgress,
  ResourceSearchReplaceBatchCollector,
  ResourceSearchStreamReducer
} from './src/main/ets/api/ResourceSearchStream';

// 规范会话与生命周期由实际聊天页面共享消费，消息仅有一份可写状态。
export {
  AgentConversationCodec,
  AgentConversationTool,
  AgentConversationSegment,
  AgentConversationAttachment,
  AgentConversationChoiceButton,
  AgentConversationChoice,
  AgentConversationSelection,
  AgentConversationMessage,
  AgentConversationHistory,
  AgentConversationValidatedEvent
} from './src/main/ets/api/AgentConversationModel';
export {
  AgentConversationAdapter,
  AgentConversationRunContext,
  AgentConversationHistoryContext,
  AgentConversationApplyResult,
  AgentConversationProtectedDelivery
} from './src/main/ets/api/AgentConversationAdapter';
export {
  AgentConversationCallbacks,
  AgentConversationOriginID,
  AgentConversationCallbackTransaction,
  AgentConversationCallbackData,
  AgentConversationCallbackReceipt,
  AgentConversationCallbackOutcome
} from './src/main/ets/api/AgentConversationCallbacks';
export {
  AgentConversationController,
  AgentConversationService
} from './src/main/ets/api/AgentConversationController';

export {
  NativeHuksStore,
  SavedServerEntry,
  PersistedAuthSession,
  SavedCredentialPair
} from './src/main/ets/security/NativeHuksStore';

export {
  MpImageLoader,
  MpRemoteImage
} from './src/main/ets/components/MpRemoteImage';

export {
  MoviePilotRepository,
  MpPopularSubscription,
  MpPopularSubscriptionFilters,
  MpPopularSubscriptionPage,
  AGENT_ATTACHMENT_MAX_BYTES,
  MpLoginResult,
  MpUsageReportingConfig,
  MpMediaItem,
  mediaServerUnplayedEpisodeCount,
  mediaServerShowsWatchedBadge,
  MpMediaSearchSource,
  MpCastMember,
  MpSeasonInfo,
  MpMediaDetailBundle,
  MpDashboardStats,
  MpPluginDashboardMeta,
  MpPluginDashboardData,
  MpDownloaderSample,
  MpSystemUpdateStatus,
  MpSystemUpdateItem,
  MpCommunityMedal,
  MpCommunityState,
  MpCalendarEpisodeItem,
  MpWorkflowActionNode,
  MpWorkflowFlowEdge,
  MpWorkflowActionDef,
  MpWorkflowShareItem,
  MpAuthorizationItem,
  MpAuthorizationChannel,
  MpAuthorizationSnapshot,
  MpAuthorizationBatchTarget,
  MpAuthorizationBatchResult,
  MpAuthorizationCode,
  MpApiError,
  isMpConflictError,
  MpAdminStorageConfig,
  isStorageConfigured,
  adminStorageReference,
  MpStorageCatalogOption,
  MpStorageInstancePayload,
  MpStorageManageResult,
  MpStorageUsage,
  MpChannelConnectionInfo,
  MpNotificationSendTime,
  MpNotificationRule,
  MpNotificationRoute,
  MpInteractionMatch,
  MpAdmissionRule,
  MpInteractionPolicy,
  MpChannelPlatformCapabilities,
  MpChannelSettings,
  MpNotificationRuleAccount,
  MpChannelConnectionForm,
  MpChannelConnectionEditPayload,
  MpChannelConnectionReferences,
  MpNotificationRouteEditPayload,
  MpInteractionPolicyEditPayload,
  MpChannelCredentialRotateResult,
  MpChannelManageResult,
  MpNotificationSwitchItem,
  MpSubscribeItem,
  MpSubscribeTypeCounts,
  MpSubscribePageResult,
  MpSubscribeOption,
  MpSiteItem,
  MpResourceItem,
  MpDownloadTask,
  MpStorageFile,
  MpStorageActionResult,
  MpStorageRecognizeResult,
  MpStorageNameRecommendation,
  MpExploreFilterOptions,
  MpTransferHistoryItem,
  MpTransferHistoryPage,
  MpWorkflowItem,
  MpPluginMarketPage,
  MpPluginItem,
  shouldFallbackLegacyPluginMarket,
  normalizeLegacyPluginRepoKey,
  buildLegacyPluginMarketPage,
  MpRecommendSource,
  MpOperationOutcome,
  MpUserItem,
  MpUserSavePayload,
  MpMessageItem,
  MpMediaServerLibrary,
  MpMediaServerBrowsePage,
  MpMediaServerBrowseIndexEntry,
  MpSubscribeCreateOptions,
  defaultSubscribeConfigKey,
  isEnabledSubscribeFlag,
  shouldShowEditDialogFromSettingPayload,
  mediaSubscriptionIsComplete,
  mediaServerLibraryItemType,
  MpSubscribeShareItem,
  MpPersonDetail,
  MpSchedulerItem,
  MpSimpleSettingItem,
  MpSiteUserDataRecord,
  MpMusicAlbum,
  MpMusicTrackItem,
  MpMusicAlbumDetail,
  MpMusicArtistDetail,
  MpLocalFolder, MpLocalLibraries, MpServiceConfig, MpMediaServerOptions, mediaServerOptions, validMediaServerOptions,
  downloaderOptions, validDownloaderMapping, MpDownloaderOptions, MpDownloaderMapping,
  MpDirectoryCategory,
  resolveDirectoryCategory,
  MpDirectoryConfig,
  MpStorageConfig,
  storageReference,
  findStorage,
  resolveStorage,
  storageAllowsLinks,
  storageDirectoryUri,
  storageFileRequestItem,
  stringifyStorageRequest,
  MpFilterRuleGroup,
  MpSubscribeRuleSettings,
  MpExternalSubtitle,
  MpPlaybackChapter,
  MpVideoStreamInfo,
  PlaybackLease,
  playbackNow,
  MpDanmakuCacheStats,
  MpDanmakuConfig,
  MpDanmakuConfigTestResult,
  MpDanmakuCacheClearResult,
  MpDanmakuEpisodeCandidate,
  MpDanmakuMatchResponse,
  MpDanmakuAnimeSearchItem,
  MpDanmakuBangumi,
  MpDanmakuCommentsRaw,
  MpDanmakuMatchParams,
  MpDanmakuSaveBindingParams,
  MpDanmakuDeleteBindingParams,
  MpProgressReportOptions,
  MpMediaServerAccountBinding,
  MpMediaServerAccountBindResult,
  GITHUB_DEVICE_VERIFICATION_PAGE,
  MpGitHubTokenStatus,
  MpGitHubDeviceCode,
  MpGitHubDevicePoll,
  MpManualTransferTargetHint,
  MpManualTransferHistoryHint,
  MpManualTransferPreviewItem,
  MpManualTransferResult,
  MpAgentCommand,
  MpAgentSessionSummary,
  MpAgentToolEntry,
  MpAgentAttachment,
  MpAgentChoiceButton,
  MpAgentChoiceCard,
  MpAgentChatMessage,
  MpAgentPetDeclaration,
  MpAgentGlobalPolicy,
  parseResourceSearchEnable,
  MpAgentPetSelection,
  MpNetworkTestTarget,
  MpNetworkTestOutcome,
  MpNetworkCheckItem,
  MpSystemModuleItem,
  MpSystemModuleTestResult,
  MpRecognizeMetaField,
  MpRecognizeResult,
  MpRuleTestResult,
  MpResolvedMediaIdentity,
  MpMediaStatusResult,
  MpSubscribeMutationResult,
  MpSubscribeDownloadFile,
  MpSubscribeLibraryFile,
  MpSubscribeEpisodeFiles,
  MpSubscribeFilesInfo,
  MpTmdbEpisodeItem,
  MpMediaServerStream,
  MpMediaTrackOption,
  MpMediaServerSource,
  MpPlaybackSource,
  MpMediaServerPerson,
  MpMediaServerEpisode,
  MpMediaRatingBadge,
  MpMediaServerDetail,
  MpMediaServerPart,
  multipartDetailItemId,
  playableMediaParts,
  formatByteSize,
  formatSpeed
} from './src/main/ets/api/MoviePilotRepository';

export {
  HarmonyPermissionCategory,
  HarmonyPermissionStatus,
  HarmonyPermissionState,
  HarmonyPermissionsSnapshot,
  HarmonyPermissionRequirement,
  harmonyPermissionsUnknown,
  harmonyPermissionsLoading,
  parseHarmonyPermissions,
  harmonyPermissionAllows,
  harmonyRouteRequirement,
  harmonyRouteDeniedReason
} from './src/main/ets/api/HarmonyPermissions';

export { SubscribeAirSchedule, SubscribeAirSnapshot, SubscribeAirProjection } from './src/main/ets/api/SubscribeAirSchedule';

export {
  NativeWidgetSessionEnvelope,
  NativeWidgetReadStatus,
  NativeWidgetReadGuard,
  nativeWidgetSampleTime,
  NATIVE_WIDGET_SNAPSHOT_TTL_MS,
  nativeWidgetScopeForIdentity,
  nativeWidgetSessionEnvelope
} from './src/main/ets/api/NativeWidgetSession';

export {
  NativeWidgetBackground, WidgetBackgroundRegistration, WidgetBackgroundStatus, WidgetBackgroundResult
} from './src/main/ets/api/NativeWidgetBackground';

export {
  HarmonyUsageReporter
} from './src/main/ets/api/HarmonyUsageReporter';

export {
  HarmonyPlaybackSyncTracker,
  HarmonyPlaybackProgressReporter,
  sanitizeHarmonyHttpHeaderValue,
  PLAYBACK_SYNC_REVISION_KEY,
  FAVORITES_SYNC_REVISION_KEY
} from './src/main/ets/api/HarmonyPlaybackProgressReporter';

export { NativePasskeyAuthenticator } from './src/main/ets/api/NativePasskeyAuthenticator';
export { NativePasskeyProtocol, NativePasskeyInfo, NativePasskeyAvailability } from './src/main/ets/api/NativePasskeyProtocol';

export { userChannels, userCategories, userFeatures } from './src/main/ets/api/UserFormOptions';

export { SiteDraft, SiteEditor } from './src/main/ets/api/SiteEditor';
export { DownloadClient, DownloadTarget, DownloadTaskSettings, DownloadSourcePlan, editableDownload }
  from './src/main/ets/api/DownloadTaskSettings';
export { ScrapingPolicy } from './src/main/ets/api/ScrapingPolicy';
export { ScrapingField } from './src/main/ets/api/ScrapingField';
export { scrapingFields } from './src/main/ets/api/ScrapingForm';
export { SystemPolicy } from './src/main/ets/api/SystemPolicy';
export { SystemField } from './src/main/ets/api/SystemField';
export { SitePolicy } from './src/main/ets/api/SitePolicy';
export { siteFields } from './src/main/ets/api/SiteFormOptions';
export {
  LlmAuthStatus,
  LlmProviderAuthMethod,
  LlmProviderUrlPreset,
  LlmProviderInfo,
  LlmServerToolCapability,
  LlmModelInfo,
  LlmModelCatalogData,
  LlmProviderAuthSession,
  LlmTestResult,
  LlmSettingsSnapshot,
  AgentMcpServerConfig,
  AgentMcpToolInfo,
  AgentMcpTestResult,
  parseLlmAuthStatus,
  parseLlmProviders,
  parseLlmModelCatalog,
  parseLlmAuthSession,
  mergeLlmAuthSession,
  llmAuthPollAction,
  validatedLlmAuthUrl,
  llmAuthTargetUrl,
  parseLlmTestResult,
  modelSupportsBuiltinWebSearch,
  showsLlmApiProtocolField,
  canRefreshLlmModels,
  matchingLlmPresetId,
  buildLlmSnapshot,
  canTestLlmSnapshot,
  llmSnapshotKey,
  llmTestParams,
  createAgentMcpServerId,
  createDefaultAgentMcpServer,
  parseAgentMcpServers,
  serializeAgentMcpServer,
  parseAgentMcpTestResult,
  mcpDictToLines,
  mcpLinesToDict
} from './src/main/ets/api/LlmProviderSettings';
export {
  PluginSourceIdentity,
  PluginSourceCandidate,
  PluginSourceOptions,
  PluginSourceInstallOutcome,
  PluginSourceConfirmation,
  safePluginSourceUrl,
  isValidPluginSourceId,
  resolvePluginManagementSourceId,
  pluginSourceKeyLabel,
  pluginSourceTypeLabel,
  hasTrustedOnlinePluginSource,
  hasUnsupportedPluginSourceType,
  hasValidPluginSourceRevision,
  shouldShowPluginPayloadSource,
  isOnlinePluginSourceCandidate,
  localPluginSourceDisplayPath,
  pluginSourceActionCandidates,
  pluginSourceLocalCandidate,
  buildPluginSourceConfirmation,
  parsePluginSourceOptionsResponse,
  parsePluginSourceInstallResponse
} from './src/main/ets/api/PluginSourceBinding';
export {
  TvPairingTarget,
  TvPairingOutcome,
  isLocalTvPairingHost,
  parseTvPairingTarget,
  submitTvPairingAuthorization
} from './src/main/ets/api/TVPairingHelper';
export {
  SubscribeSortOption,
  SubscribeSortableItem,
  SUBSCRIBE_SORT_OPTIONS,
  subscribeServerSortBy,
  subscribeServerSortOrder,
  subscribeOrderConfigKey,
  mergeSubscribeOrderIds,
  availableSubscribeSortOptions,
  normalizeSubscribeSortMode,
  parseSubscribeTimestamp,
  compareSubscribeByDateDesc,
  sortSubscriptions
} from './src/main/ets/api/SubscribeSort';
