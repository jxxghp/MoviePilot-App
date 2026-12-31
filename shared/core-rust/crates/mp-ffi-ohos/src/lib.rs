//! HarmonyOS NEXT（ArkTS）ohos-rs / Node-API 导出层。
//! 与 `mp-ffi-uniffi` 保持 1:1 能力契约对齐，供 `harmony/commons/core_rust_bridge` 直接调用。

use base64::{Engine as _, engine::general_purpose::STANDARD as BASE64_STANDARD};
use mp_core_api::{ApiEndpoint, ResourceFilterCriteria, ResourceFilterEngine, ResourceItem};
use mp_core_model::{
    AgentMarkdownParser, AppDeepLink, AudioEmbeddedMetadataJson, CommunityMedalsModel,
    ExternalPlayerUrl, PendingPlaybackStop, PlayableMediaFormat, PlaybackProgressPlanner,
    PlaybackRouteCandidate, PlaybackRoutePlanner, PlaybackRoutePreference, PlaybackSyncInput,
    PlaybackSyncState, RouteProbeOutcome, ServerAddress, SubscribeProgressModel,
    build_oauth_authorize_url as model_build_oauth_authorize_url,
    build_oauth_discovery_urls as model_build_oauth_discovery_urls,
    compute_pkce_s256_challenge as model_compute_pkce_s256_challenge,
    decode_state_hex_32 as model_decode_state_hex_32,
    detect_cloudflare_access_challenge as model_detect_cloudflare_access_challenge,
    generate_pkce_pair as model_generate_pkce_pair,
    is_passkey_secure_origin as model_is_passkey_secure_origin,
    merge_cf_access_cookie as model_merge_cf_access_cookie,
    normalize_danmaku_query_title as model_normalize_danmaku_query_title,
    normalize_oauth_resource_url as model_normalize_oauth_resource_url,
    parse_audio_embedded_metadata as model_parse_audio_embedded_metadata,
    parse_oauth_callback_url as model_parse_oauth_callback_url,
    parse_oauth_server_metadata as model_parse_oauth_server_metadata,
    parse_passkey_provider_enabled as model_parse_passkey_provider_enabled,
    parse_protected_resource_metadata as model_parse_protected_resource_metadata,
    parse_protected_resource_metadata_detail as model_parse_protected_resource_metadata_detail,
    prepare_danmaku_timeline_json as model_prepare_danmaku_timeline_json,
    prepare_passkey_request as model_prepare_passkey_request,
    supports_passkey_frontend_marker as model_supports_passkey_frontend_marker,
    verify_passkey_callback as model_verify_passkey_callback,
};
use mp_core_plugin::{
    NativeCron, NativeFormExpression, PluginFormDraft, PluginUiDecoder,
    build_plugin_remote_cache_key, normalize_plugin_remote_entry,
    resolve_plugin_remote_upstream_path, validate_plugin_api_path,
    validate_plugin_shell_asset_path,
};
use mp_core_session::{NativePermissions, classify_auth_status, decode_jwt_claims};

/// 跨平台纯函数门面：供 `#[napi]`（target_env = "ohos"）与宿主机单元测试复用同一实现。
pub mod bridge {
    use super::*;

    pub fn core_version() -> String {
        env!("CARGO_PKG_VERSION").to_string()
    }

    pub fn normalize_server_address(raw: &str) -> Result<String, String> {
        ServerAddress::parse(raw)
            .map(|a| a.as_str().to_string())
            .map_err(|e| e.to_string())
    }

    pub fn server_address_contains(base_url: &str, candidate_url: &str) -> bool {
        ServerAddress::parse(base_url)
            .map(|addr| addr.contains(candidate_url))
            .unwrap_or(false)
    }

    pub fn rebase_instance_api_url(base_url: &str, raw_url: &str) -> String {
        ServerAddress::parse(base_url)
            .ok()
            .and_then(|addr| addr.rebase_instance_api_url(raw_url))
            .unwrap_or_default()
    }

    pub fn build_v3_endpoint_url(
        base_url: &str,
        segments: Vec<String>,
        query_json: &str,
        trailing_slash: bool,
    ) -> Result<String, String> {
        let addr = ServerAddress::parse(base_url).map_err(|e| e.to_string())?;
        let query: Vec<(String, String)> = if query_json.trim().is_empty() {
            Vec::new()
        } else {
            serde_json::from_str(query_json).map_err(|e| e.to_string())?
        };
        let ep = ApiEndpoint::new(segments, query, trailing_slash).map_err(|e| e.to_string())?;
        ep.build_url(&addr).map_err(|e| e.to_string())
    }

    pub fn parse_deep_link_json(raw_url: &str) -> String {
        AppDeepLink::parse(raw_url)
            .and_then(|v| serde_json::to_string(&v).ok())
            .unwrap_or_default()
    }

    pub fn detect_playable_media_kind(path_or_ext: &str, include_streaming: bool) -> String {
        let kind = if path_or_ext.contains('.') && !path_or_ext.starts_with('.') {
            PlayableMediaFormat::kind_for_path(path_or_ext, include_streaming)
        } else {
            PlayableMediaFormat::kind_for_extension(path_or_ext, include_streaming)
        };
        match kind {
            Some(mp_core_model::PlayableMediaKind::Video) => "video".to_string(),
            Some(mp_core_model::PlayableMediaKind::Audio) => "audio".to_string(),
            None => String::new(),
        }
    }

    pub fn parse_strm_json(raw_text: &str, fallback_file_name: &str) -> Result<String, String> {
        let fallback = (!fallback_file_name.trim().is_empty()).then_some(fallback_file_name.trim());
        let spec = PlayableMediaFormat::parse_strm_content(raw_text, fallback)?;
        serde_json::to_string(&spec).map_err(|e| e.to_string())
    }

    pub fn parse_agent_markdown_json(markdown: &str) -> String {
        let blocks = AgentMarkdownParser::parse(markdown);
        serde_json::to_string(&blocks).unwrap_or_else(|_| "[]".to_string())
    }

    pub fn filter_and_group_resources(
        resources_json: &str,
        criteria_json: &str,
    ) -> Result<String, String> {
        let items: Vec<ResourceItem> =
            serde_json::from_str(resources_json).map_err(|e| e.to_string())?;
        let criteria: ResourceFilterCriteria = if criteria_json.trim().is_empty() {
            ResourceFilterCriteria::default()
        } else {
            serde_json::from_str(criteria_json).map_err(|e| e.to_string())?
        };
        serde_json::to_string(&ResourceFilterEngine::evaluate(&items, &criteria))
            .map_err(|e| e.to_string())
    }

    pub fn decode_jwt_claims_json(token: &str, now_epoch_secs: i64) -> String {
        serde_json::to_string(&decode_jwt_claims(token, now_epoch_secs))
            .unwrap_or_else(|_| "{}".to_string())
    }

    pub fn evaluate_permissions_json(permissions_json: &str, is_superuser: bool) -> String {
        let val = serde_json::from_str(permissions_json).unwrap_or(serde_json::json!({}));
        serde_json::to_string(&NativePermissions::from_json(&val, is_superuser))
            .unwrap_or_else(|_| "{}".to_string())
    }

    pub fn classify_auth_status_str(status: u16, body: &str) -> String {
        match classify_auth_status(status, body) {
            mp_core_session::SessionAuthDecision::Valid => "valid",
            mp_core_session::SessionAuthDecision::UnauthorizedMustLogout => "logout",
            mp_core_session::SessionAuthDecision::ForbiddenKeepSession => "forbidden",
        }
        .to_string()
    }

    pub fn plan_plugin_form_json(document_json: &str) -> Result<String, String> {
        let doc: serde_json::Value =
            serde_json::from_str(document_json).map_err(|e| e.to_string())?;
        serde_json::to_string(&PluginUiDecoder::plan(&doc)).map_err(|e| e.to_string())
    }

    pub fn apply_plugin_form_patch(
        original_model_json: &str,
        patch_json: &str,
    ) -> Result<String, String> {
        let orig: serde_json::Value =
            serde_json::from_str(original_model_json).map_err(|e| e.to_string())?;
        let patch: serde_json::Value =
            serde_json::from_str(patch_json).map_err(|e| e.to_string())?;
        serde_json::to_string(&PluginFormDraft::apply_patch(&orig, &patch))
            .map_err(|e| e.to_string())
    }

    pub fn evaluate_plugin_expression(expr: &str, model_json: &str) -> bool {
        let model = serde_json::from_str(model_json).unwrap_or(serde_json::Value::Null);
        NativeFormExpression::evaluate(expr, &model)
    }

    pub fn analyze_cron_json(expr: &str) -> String {
        serde_json::to_string(&NativeCron::analyze(expr)).unwrap_or_else(|_| "{}".to_string())
    }

    pub fn compute_medal_palette_json(medal_id: &str) -> String {
        serde_json::to_string(&CommunityMedalsModel::palette_for_medal(medal_id))
            .unwrap_or_else(|_| "{}".to_string())
    }

    pub fn compute_subscribe_progress_json(total: i32, lack: i32) -> String {
        serde_json::to_string(&SubscribeProgressModel::compute(total, lack))
            .unwrap_or_else(|_| "{}".to_string())
    }

    pub fn plan_playback_sync_step_json(
        state_json: &str,
        input_json: &str,
    ) -> Result<String, String> {
        let state: PlaybackSyncState = if state_json.trim().is_empty() {
            PlaybackSyncState::default()
        } else {
            serde_json::from_str(state_json).map_err(|e| e.to_string())?
        };
        let input: PlaybackSyncInput =
            serde_json::from_str(input_json).map_err(|e| e.to_string())?;
        serde_json::to_string(&PlaybackProgressPlanner::step(&state, &input))
            .map_err(|e| e.to_string())
    }

    pub fn normalize_pending_playback_stops_json(
        entries_json: &str,
        now_epoch_ms: i64,
    ) -> Result<String, String> {
        let entries: Vec<PendingPlaybackStop> = if entries_json.trim().is_empty() {
            Vec::new()
        } else {
            serde_json::from_str(entries_json).map_err(|e| e.to_string())?
        };
        let normalized = PlaybackProgressPlanner::normalize_pending_stops(entries, now_epoch_ms);
        serde_json::to_string(&normalized).map_err(|e| e.to_string())
    }

    pub fn plan_playback_routes_json(
        routes_json: &str,
        prefs_json: &str,
        probes_json: &str,
    ) -> Result<String, String> {
        let routes: Vec<PlaybackRouteCandidate> = if routes_json.trim().is_empty() {
            Vec::new()
        } else {
            serde_json::from_str(routes_json).map_err(|e| e.to_string())?
        };
        let prefs: PlaybackRoutePreference = if prefs_json.trim().is_empty() {
            PlaybackRoutePreference::default()
        } else {
            serde_json::from_str(prefs_json).map_err(|e| e.to_string())?
        };
        let probes: Vec<RouteProbeOutcome> = if probes_json.trim().is_empty() {
            Vec::new()
        } else {
            serde_json::from_str(probes_json).map_err(|e| e.to_string())?
        };
        match PlaybackRoutePlanner::plan(&routes, &prefs, &probes) {
            Some(plan) => serde_json::to_string(&plan).map_err(|e| e.to_string()),
            None => Ok(String::new()),
        }
    }

    pub fn is_same_http_origin(url_a: &str, url_b: &str) -> bool {
        PlaybackRoutePlanner::is_same_http_origin(url_a, url_b)
    }

    pub fn build_external_player_url(
        template: &str,
        media_url: &str,
        title: &str,
    ) -> Result<String, String> {
        ExternalPlayerUrl::build_external_player_url(template, media_url, title)
    }

    pub fn validate_plugin_bridge_api_path(raw_path: &str) -> Result<String, String> {
        validate_plugin_api_path(raw_path)
    }

    pub fn validate_plugin_shell_asset(virtual_path: &str) -> Result<String, String> {
        validate_plugin_shell_asset_path(virtual_path)
    }

    pub fn build_plugin_remote_cache_key_json(
        instance_origin: &str,
        plugin_id: &str,
        version_or_hash: &str,
    ) -> Result<String, String> {
        let key = build_plugin_remote_cache_key(instance_origin, plugin_id, version_or_hash);
        serde_json::to_string(&key).map_err(|e| e.to_string())
    }

    pub fn normalize_plugin_remote_entry_json(
        plugin_id: &str,
        version_or_hash: &str,
        raw_remote_url: &str,
    ) -> Result<String, String> {
        let plan = normalize_plugin_remote_entry(plugin_id, version_or_hash, raw_remote_url)?;
        serde_json::to_string(&plan).map_err(|e| e.to_string())
    }

    pub fn resolve_plugin_remote_upstream_json(virtual_path: &str) -> Result<String, String> {
        let target = resolve_plugin_remote_upstream_path(virtual_path)?;
        serde_json::to_string(&target).map_err(|e| e.to_string())
    }

    pub fn prepare_danmaku_timeline_json(
        raw_payload_json: &str,
        filter_options_json: &str,
    ) -> Result<String, String> {
        model_prepare_danmaku_timeline_json(raw_payload_json, filter_options_json)
    }

    pub fn normalize_danmaku_query_title(
        series_name: &str,
        title: &str,
        season: i32,
        episode: i32,
        file_name: &str,
    ) -> String {
        model_normalize_danmaku_query_title(
            (!series_name.trim().is_empty()).then_some(series_name),
            (!title.trim().is_empty()).then_some(title),
            (season >= 0).then_some(season),
            (episode >= 0).then_some(episode),
            (!file_name.trim().is_empty()).then_some(file_name),
        )
    }

    pub fn detect_cloudflare_access_challenge_json(
        status: u16,
        headers_json: &str,
        body: &str,
        request_url: &str,
    ) -> String {
        let result =
            model_detect_cloudflare_access_challenge(status, headers_json, body, request_url);
        serde_json::to_string(&result)
            .unwrap_or_else(|_| r#"{"isChallenge":false,"reason":""}"#.into())
    }

    pub fn generate_pkce_pair_json(extra_entropy: &str) -> String {
        serde_json::to_string(&model_generate_pkce_pair(extra_entropy))
            .unwrap_or_else(|_| "{}".into())
    }

    pub fn compute_pkce_s256_challenge(code_verifier: &str) -> String {
        model_compute_pkce_s256_challenge(code_verifier)
    }

    pub fn build_oauth_discovery_urls_json(
        server_url: &str,
        resource_metadata_url: &str,
    ) -> String {
        let meta = (!resource_metadata_url.trim().is_empty()).then_some(resource_metadata_url);
        serde_json::to_string(&model_build_oauth_discovery_urls(server_url, meta))
            .unwrap_or_else(|_| "[]".into())
    }

    pub fn parse_protected_resource_metadata_json(json_str: &str) -> Result<String, String> {
        let urls = model_parse_protected_resource_metadata(json_str)?;
        serde_json::to_string(&urls).map_err(|e| e.to_string())
    }

    pub fn parse_protected_resource_metadata_detail_json(json_str: &str) -> Result<String, String> {
        let detail = model_parse_protected_resource_metadata_detail(json_str)?;
        serde_json::to_string(&detail).map_err(|e| e.to_string())
    }

    pub fn normalize_oauth_resource_url(raw_url: &str) -> String {
        model_normalize_oauth_resource_url(raw_url).unwrap_or_default()
    }

    pub fn parse_oauth_server_metadata_json(json_str: &str) -> Result<String, String> {
        let meta = model_parse_oauth_server_metadata(json_str)?;
        serde_json::to_string(&meta).map_err(|e| e.to_string())
    }

    pub fn build_oauth_authorize_url(
        authorization_endpoint: &str,
        client_id: &str,
        redirect_uri: &str,
        code_challenge: &str,
        state: &str,
        scope: &str,
        resource: &str,
    ) -> Result<String, String> {
        let opt_resource = (!resource.trim().is_empty()).then_some(resource);
        model_build_oauth_authorize_url(
            authorization_endpoint,
            client_id,
            redirect_uri,
            code_challenge,
            state,
            scope,
            opt_resource,
        )
    }

    pub fn parse_oauth_callback_url_json(callback_url: &str, expected_state: &str) -> String {
        serde_json::to_string(&model_parse_oauth_callback_url(
            callback_url,
            expected_state,
        ))
        .unwrap_or_else(|_| r#"{"valid":false,"stateMatched":false}"#.into())
    }

    /// 兼容旧桥接调用并保留 Cookie，不将 OAuth 令牌写成 Access JWT Cookie。
    pub fn merge_cf_access_cookie(existing_cookie_header: &str, cf_token: &str) -> String {
        model_merge_cf_access_cookie(existing_cookie_header, cf_token)
    }

    pub fn parse_audio_embedded_metadata_json(head_base64: &str, tail_base64: &str) -> String {
        let head = BASE64_STANDARD
            .decode(head_base64.trim().as_bytes())
            .unwrap_or_default();
        let tail_vec = if tail_base64.trim().is_empty() {
            Vec::new()
        } else {
            BASE64_STANDARD
                .decode(tail_base64.trim().as_bytes())
                .unwrap_or_default()
        };
        let tail = (!tail_vec.is_empty()).then_some(tail_vec.as_slice());
        let parsed = model_parse_audio_embedded_metadata(&head, tail);
        let json_payload: AudioEmbeddedMetadataJson = parsed.into();
        serde_json::to_string(&json_payload).unwrap_or_else(|_| "{}".into())
    }

    pub fn is_passkey_secure_origin(server_url: &str) -> bool {
        model_is_passkey_secure_origin(server_url)
    }

    pub fn parse_passkey_provider_enabled(body: &str) -> Result<bool, String> {
        model_parse_passkey_provider_enabled(body).map_err(|e| e.as_code().to_string())
    }

    pub fn supports_passkey_frontend_marker(body: &str) -> bool {
        model_supports_passkey_frontend_marker(body)
    }

    pub fn prepare_passkey_request_json(
        start_body: &str,
        server_url: &str,
        state_hex: &str,
    ) -> Result<String, String> {
        let state_bytes =
            model_decode_state_hex_32(state_hex).map_err(|e| e.as_code().to_string())?;
        let prepared = model_prepare_passkey_request(start_body, server_url, &state_bytes)
            .map_err(|e| e.as_code().to_string())?;
        serde_json::to_string(&prepared).map_err(|e| e.to_string())
    }

    pub fn verify_passkey_callback_json(
        callback_url: &str,
        server_url: &str,
        expected_state: &str,
        expected_challenge: &str,
        transaction_token: &str,
    ) -> String {
        let outcome = model_verify_passkey_callback(
            callback_url,
            server_url,
            expected_state,
            expected_challenge,
            transaction_token,
        );
        serde_json::to_string(&outcome)
            .unwrap_or_else(|_| r#"{"ok":false,"errorCode":"invalid"}"#.into())
    }
}

/// 限制 ArkTS 数值在精确整数范围，允许播放列表编号零。
#[cfg(any(test, target_env = "ohos"))]
fn disc_request(size: f64, playlist: Option<f64>) -> Option<(u64, Option<u32>)> {
    if !(1.0..=9_007_199_254_740_991.0).contains(&size) || size.fract() != 0.0 {
        return None;
    }
    if playlist.is_some_and(|id| !(0.0..=99_999.0).contains(&id) || id.fract() != 0.0) {
        return None;
    }
    Some((size as u64, playlist.map(|id| id as u32)))
}

/// 本地按需转换的单片可能等待关键帧探测和转码，略长于 ArkTS 的 90 秒网络上限。
#[cfg(any(test, target_env = "ohos"))]
fn remote_read_timeout(size: u64, local_hls: bool) -> std::time::Duration {
    std::time::Duration::from_secs(if size == 0 && local_hls { 100 } else { 25 })
}

#[cfg(target_env = "ohos")]
mod tracks;

#[cfg(target_env = "ohos")]
mod napi_exports {
    use super::bridge;
    use napi_derive_ohos::napi;
    use napi_ohos::bindgen_prelude::AsyncTask;
    use napi_ohos::{Env, Result, Task};
    use std::os::fd::OwnedFd;

    /// 在 Node-API 后台线程执行设备共享命令，保持 ArkUI 可响应。
    pub struct DeviceSmbTask(String);

    impl Task for DeviceSmbTask {
        type Output = String;
        type JsValue = String;

        /// 运行有超时的连接、读取或释放操作。
        fn compute(&mut self) -> Result<Self::Output> {
            Ok(mp_device_smb::handle_json(&self.0))
        }

        /// 仅返回结构化结果，避免将传入的凭据混入系统回执。
        fn resolve(&mut self, _env: Env, output: Self::Output) -> Result<Self::JsValue> {
            Ok(output)
        }
    }

    /// 将设备端共享与播放器命令提交至原生后台线程。
    #[napi]
    pub fn device_smb_json(input_json: String) -> AsyncTask<DeviceSmbTask> {
        AsyncTask::new(DeviceSmbTask(input_json))
    }

    use napi_ohos::Status;
    use napi_ohos::bindgen_prelude::{ArrayBuffer, PromiseRaw};
    use napi_ohos::threadsafe_function::{ThreadsafeFunction, ThreadsafeFunctionCallMode};

    /// ArkTS 只接收字节区间或已验证的子资源路径，媒体服务器认证与网络 I/O 都留在原播放会话。
    type ReadRange = ThreadsafeFunction<
        String,
        PromiseRaw<'static, ArrayBuffer<'static>>,
        String,
        Status,
        false,
    >;

    /// 在后台读取媒体轨道，独立持有描述符，避免切源后误读其他文件。
    pub struct TrackTask(String, Option<std::fs::File>);

    impl Task for TrackTask {
        type Output = String;
        type JsValue = String;

        /// 元数据不可用时仍允许播放和选择外挂字幕。
        fn compute(&mut self) -> Result<String> {
            Ok(super::tracks::inspect(&self.0, self.1.take()).unwrap_or_else(|| "[]".into()))
        }

        /// 仅向当前播放页传递格式列表。
        fn resolve(&mut self, _env: Env, value: String) -> Result<String> {
            Ok(value)
        }
    }

    /// IJK 的 ArkTS 接口只返回合并后的流信息，使用系统元数据接口补全各轨道下标。
    #[napi]
    pub fn playback_tracks_json(url: String) -> AsyncTask<TrackTask> {
        let file = url
            .strip_prefix("/proc/self/fd/")
            .and_then(|v| v.parse::<u32>().ok())
            .and_then(|fd| std::fs::File::open(format!("/proc/self/fd/{fd}")).ok());
        AsyncTask::new(TrackTask(url, file))
    }

    /// 后台任务持有读取方法直到本机流接管。
    pub struct RemoteMediaTask {
        size: u64,
        reader: Option<ReadRange>,
        url: Option<String>,
        local_hls: bool,
        playlist: Option<u32>,
        menu: bool,
    }

    impl Task for RemoteMediaTask {
        type Output = String;
        type JsValue = String;

        /// libbluray 是同步接口，仅在原生工作线程等待，避免阻塞 ArkUI 事件循环。
        fn compute(&mut self) -> Result<String> {
            let fetch = self
                .reader
                .take()
                .ok_or_else(|| napi_ohos::Error::from_reason("missing reader"))?;
            let timeout = if self.menu {
                std::time::Duration::from_secs(6)
            } else {
                super::remote_read_timeout(self.size, self.local_hls)
            };
            let read = move |key: String| {
                let (tx, rx) = std::sync::mpsc::sync_channel(1);
                let status = fetch.call_with_return_value(
                    key,
                    ThreadsafeFunctionCallMode::NonBlocking,
                    move |result, _| {
                        result?.then(move |data| {
                            let _ = tx.send(data.value.to_vec());
                            Ok(())
                        })?;
                        Ok(())
                    },
                );
                if status != Status::Ok {
                    return vec![];
                }
                rx.recv_timeout(timeout).unwrap_or_default()
            };
            if self.menu {
                return Ok(mp_device_smb::remote_disc_menu(
                    self.size,
                    move |pos, length| read(format!("{}-{}", pos, pos + length as u64 - 1)),
                ));
            }
            Ok(match self.url.take() {
                None => mp_device_smb::remote_bluray_title_json(
                    self.size,
                    self.playlist,
                    move |pos, length| read(format!("{}-{}", pos, pos + length as u64 - 1)),
                ),
                Some(url) => mp_device_smb::remote_media_json(url, self.size, read),
            })
        }

        /// 只回传本机流信息及可选标题，不传输上游凭据。
        fn resolve(&mut self, _env: Env, value: String) -> Result<String> {
            Ok(value)
        }
    }

    /// 未指定标题时播放正片。大小和编号必须可无损转换，避免负数或小数误选编号零。
    #[napi]
    pub fn remote_blu_ray_json(
        size: f64,
        reader: ReadRange,
        playlist: Option<f64>,
    ) -> Result<AsyncTask<RemoteMediaTask>> {
        let (size, playlist) = super::disc_request(size, playlist)
            .ok_or_else(|| napi_ohos::Error::from_reason("invalid disc size or playlist"))?;
        Ok(AsyncTask::new(RemoteMediaTask {
            size,
            reader: Some(reader),
            url: None,
            local_hls: false,
            playlist,
            menu: false,
        }))
    }

    /// 原画按区间读取，转码只允许访问同源分片。
    #[napi]
    pub fn remote_media_json(
        url: String,
        size: f64,
        reader: ReadRange,
        local_hls: Option<bool>,
    ) -> AsyncTask<RemoteMediaTask> {
        AsyncTask::new(RemoteMediaTask {
            size: size as u64,
            reader: Some(reader),
            url: Some(url),
            local_hls: local_hls.unwrap_or(false),
            playlist: None,
            menu: false,
        })
    }

    /// 通过远程回调独立打开菜单，不改变正在播放的流。
    #[napi]
    pub fn open_remote_disc_menu(
        size: f64,
        reader: ReadRange,
    ) -> Result<AsyncTask<RemoteMediaTask>> {
        let (size, _) = super::disc_request(size, None)
            .ok_or_else(|| napi_ohos::Error::from_reason("invalid disc size"))?;
        Ok(AsyncTask::new(RemoteMediaTask {
            size,
            reader: Some(reader),
            url: None,
            local_hls: false,
            playlist: None,
            menu: true,
        }))
    }

    /// 文件授权续存与按键均在工作线程处理。
    pub enum NavigationTask {
        Local(Option<OwnedFd>, bool),
        Input(String, String, i32, i32),
    }

    impl Task for NavigationTask {
        type Output = String;
        type JsValue = String;

        /// 将耗时的镜像解析和图层编码与 UI 隔离。
        fn compute(&mut self) -> Result<String> {
            Ok(match self {
                Self::Local(file, directory) => {
                    mp_device_smb::local_disc_menu(file.take(), *directory)
                }
                Self::Input(session, key, x, y) => {
                    mp_device_smb::disc_menu_key(session, key, *x, *y)
                }
            })
        }

        /// 返回序列化的受限图层或导航结果。
        fn resolve(&mut self, _env: Env, value: String) -> Result<String> {
            Ok(value)
        }
    }

    /// 保存调用时的授权对象，避免选择器关闭文件导致后台访问错误。
    #[napi]
    pub fn open_local_disc_menu(fd: i32, is_directory: bool) -> AsyncTask<NavigationTask> {
        AsyncTask::new(NavigationTask::Local(
            mp_device_smb::duplicate_bluray_source(fd, is_directory),
            is_directory,
        ))
    }

    /// 仅将有限按键、原图坐标和当前会话传入独立光盘实例。
    #[napi]
    pub fn disc_menu_key(
        session: String,
        key: String,
        x: i32,
        y: i32,
    ) -> AsyncTask<NavigationTask> {
        AsyncTask::new(NavigationTask::Input(session, key, x, y))
    }

    /// 在系统选择器授权的描述符上执行扫描或启动光盘播放。
    pub struct BluRayTask {
        file: Option<OwnedFd>,
        is_directory: bool,
        playlist: Option<u32>,
    }

    impl Task for BluRayTask {
        type Output = String;
        type JsValue = String;

        /// 在后台持有独立描述符，前台界面销毁时也不会复用到其他文件。
        fn compute(&mut self) -> Result<Self::Output> {
            Ok(mp_device_smb::handle_bluray_json(
                self.file.take(),
                self.is_directory,
                self.playlist,
            ))
        }

        /// 返回可播放列表或本机播放租约。
        fn resolve(&mut self, _env: Env, output: Self::Output) -> Result<Self::JsValue> {
            Ok(output)
        }
    }

    /// 复制当前授权描述符后将光盘操作交给 Node-API 后台线程。
    #[napi]
    pub fn local_blu_ray_json(
        fd: i32,
        is_directory: bool,
        playlist: Option<u32>,
    ) -> AsyncTask<BluRayTask> {
        AsyncTask::new(BluRayTask {
            file: mp_device_smb::duplicate_bluray_source(fd, is_directory),
            is_directory,
            playlist,
        })
    }

    #[napi]
    pub fn core_version() -> String {
        bridge::core_version()
    }

    #[napi]
    pub fn normalize_server_address(raw: String) -> Result<String> {
        bridge::normalize_server_address(&raw).map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn server_address_contains(base_url: String, candidate_url: String) -> bool {
        bridge::server_address_contains(&base_url, &candidate_url)
    }

    #[napi]
    pub fn build_v3_endpoint_url(
        base_url: String,
        segments: Vec<String>,
        query_json: String,
        trailing_slash: bool,
    ) -> Result<String> {
        bridge::build_v3_endpoint_url(&base_url, segments, &query_json, trailing_slash)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn parse_deep_link_json(raw_url: String) -> String {
        bridge::parse_deep_link_json(&raw_url)
    }

    #[napi]
    pub fn detect_playable_media_kind(path_or_ext: String, include_streaming: bool) -> String {
        bridge::detect_playable_media_kind(&path_or_ext, include_streaming)
    }

    #[napi]
    pub fn parse_strm_json(raw_text: String, fallback_file_name: String) -> Result<String> {
        bridge::parse_strm_json(&raw_text, &fallback_file_name)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn parse_agent_markdown_json(markdown: String) -> String {
        bridge::parse_agent_markdown_json(&markdown)
    }

    #[napi]
    pub fn filter_and_group_resources(
        resources_json: String,
        criteria_json: String,
    ) -> Result<String> {
        bridge::filter_and_group_resources(&resources_json, &criteria_json)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn decode_jwt_claims_json(token: String, now_epoch_secs: i64) -> String {
        bridge::decode_jwt_claims_json(&token, now_epoch_secs)
    }

    #[napi]
    pub fn evaluate_permissions_json(permissions_json: String, is_superuser: bool) -> String {
        bridge::evaluate_permissions_json(&permissions_json, is_superuser)
    }

    #[napi]
    pub fn classify_auth_status_str(status: u16, body: String) -> String {
        bridge::classify_auth_status_str(status, &body)
    }

    #[napi]
    pub fn plan_plugin_form_json(document_json: String) -> Result<String> {
        bridge::plan_plugin_form_json(&document_json).map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn apply_plugin_form_patch(
        original_model_json: String,
        patch_json: String,
    ) -> Result<String> {
        bridge::apply_plugin_form_patch(&original_model_json, &patch_json)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn evaluate_plugin_expression(expr: String, model_json: String) -> bool {
        bridge::evaluate_plugin_expression(&expr, &model_json)
    }

    #[napi]
    pub fn analyze_cron_json(expr: String) -> String {
        bridge::analyze_cron_json(&expr)
    }

    #[napi]
    pub fn compute_medal_palette_json(medal_id: String) -> String {
        bridge::compute_medal_palette_json(&medal_id)
    }

    #[napi]
    pub fn compute_subscribe_progress_json(total: i32, lack: i32) -> String {
        bridge::compute_subscribe_progress_json(total, lack)
    }

    #[napi]
    pub fn plan_playback_sync_step_json(state_json: String, input_json: String) -> Result<String> {
        bridge::plan_playback_sync_step_json(&state_json, &input_json)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn normalize_pending_playback_stops_json(
        entries_json: String,
        now_epoch_ms: i64,
    ) -> Result<String> {
        bridge::normalize_pending_playback_stops_json(&entries_json, now_epoch_ms)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn plan_playback_routes_json(
        routes_json: String,
        prefs_json: String,
        probes_json: String,
    ) -> Result<String> {
        bridge::plan_playback_routes_json(&routes_json, &prefs_json, &probes_json)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn is_same_http_origin(url_a: String, url_b: String) -> bool {
        bridge::is_same_http_origin(&url_a, &url_b)
    }

    #[napi]
    pub fn build_external_player_url(
        template: String,
        media_url: String,
        title: String,
    ) -> Result<String> {
        bridge::build_external_player_url(&template, &media_url, &title)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn validate_plugin_bridge_api_path(raw_path: String) -> Result<String> {
        bridge::validate_plugin_bridge_api_path(&raw_path).map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn validate_plugin_shell_asset(virtual_path: String) -> Result<String> {
        bridge::validate_plugin_shell_asset(&virtual_path).map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn build_plugin_remote_cache_key_json(
        instance_origin: String,
        plugin_id: String,
        version_or_hash: String,
    ) -> Result<String> {
        bridge::build_plugin_remote_cache_key_json(&instance_origin, &plugin_id, &version_or_hash)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn normalize_plugin_remote_entry_json(
        plugin_id: String,
        version_or_hash: String,
        raw_remote_url: String,
    ) -> Result<String> {
        bridge::normalize_plugin_remote_entry_json(&plugin_id, &version_or_hash, &raw_remote_url)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn resolve_plugin_remote_upstream_json(virtual_path: String) -> Result<String> {
        bridge::resolve_plugin_remote_upstream_json(&virtual_path)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn prepare_danmaku_timeline_json(
        raw_payload_json: String,
        filter_options_json: String,
    ) -> Result<String> {
        bridge::prepare_danmaku_timeline_json(&raw_payload_json, &filter_options_json)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn normalize_danmaku_query_title(
        series_name: String,
        title: String,
        season: i32,
        episode: i32,
        file_name: String,
    ) -> String {
        bridge::normalize_danmaku_query_title(&series_name, &title, season, episode, &file_name)
    }

    #[napi]
    pub fn detect_cloudflare_access_challenge_json(
        status: u16,
        headers_json: String,
        body: String,
        request_url: String,
    ) -> String {
        bridge::detect_cloudflare_access_challenge_json(status, &headers_json, &body, &request_url)
    }

    #[napi]
    pub fn generate_pkce_pair_json(extra_entropy: String) -> String {
        bridge::generate_pkce_pair_json(&extra_entropy)
    }

    #[napi]
    pub fn compute_pkce_s256_challenge(code_verifier: String) -> String {
        bridge::compute_pkce_s256_challenge(&code_verifier)
    }

    #[napi]
    pub fn build_oauth_discovery_urls_json(
        server_url: String,
        resource_metadata_url: String,
    ) -> String {
        bridge::build_oauth_discovery_urls_json(&server_url, &resource_metadata_url)
    }

    #[napi]
    pub fn parse_protected_resource_metadata_json(json_str: String) -> Result<String> {
        bridge::parse_protected_resource_metadata_json(&json_str)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn parse_protected_resource_metadata_detail_json(json_str: String) -> Result<String> {
        bridge::parse_protected_resource_metadata_detail_json(&json_str)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn normalize_oauth_resource_url(raw_url: String) -> String {
        bridge::normalize_oauth_resource_url(&raw_url)
    }

    #[napi]
    pub fn parse_oauth_server_metadata_json(json_str: String) -> Result<String> {
        bridge::parse_oauth_server_metadata_json(&json_str).map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn build_oauth_authorize_url(
        authorization_endpoint: String,
        client_id: String,
        redirect_uri: String,
        code_challenge: String,
        state: String,
        scope: String,
        resource: String,
    ) -> Result<String> {
        bridge::build_oauth_authorize_url(
            &authorization_endpoint,
            &client_id,
            &redirect_uri,
            &code_challenge,
            &state,
            &scope,
            &resource,
        )
        .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn parse_oauth_callback_url_json(callback_url: String, expected_state: String) -> String {
        bridge::parse_oauth_callback_url_json(&callback_url, &expected_state)
    }

    /// 保留已有 Cookie；OAuth 网关令牌由原生传输通过专用请求头发送。
    #[napi]
    pub fn merge_cf_access_cookie(existing_cookie_header: String, cf_token: String) -> String {
        bridge::merge_cf_access_cookie(&existing_cookie_header, &cf_token)
    }

    #[napi]
    pub fn parse_audio_embedded_metadata_json(head_base64: String, tail_base64: String) -> String {
        bridge::parse_audio_embedded_metadata_json(&head_base64, &tail_base64)
    }

    #[napi]
    pub fn rebase_instance_api_url(base_url: String, raw_url: String) -> String {
        bridge::rebase_instance_api_url(&base_url, &raw_url)
    }

    #[napi]
    pub fn is_passkey_secure_origin(server_url: String) -> bool {
        bridge::is_passkey_secure_origin(&server_url)
    }

    #[napi]
    pub fn parse_passkey_provider_enabled(body: String) -> Result<bool> {
        bridge::parse_passkey_provider_enabled(&body).map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn supports_passkey_frontend_marker(body: String) -> bool {
        bridge::supports_passkey_frontend_marker(&body)
    }

    #[napi]
    pub fn prepare_passkey_request_json(
        start_body: String,
        server_url: String,
        state_hex: String,
    ) -> Result<String> {
        bridge::prepare_passkey_request_json(&start_body, &server_url, &state_hex)
            .map_err(napi_ohos::Error::from_reason)
    }

    #[napi]
    pub fn verify_passkey_callback_json(
        callback_url: String,
        server_url: String,
        expected_state: String,
        expected_challenge: String,
        transaction_token: String,
    ) -> String {
        bridge::verify_passkey_callback_json(
            &callback_url,
            &server_url,
            &expected_state,
            &expected_challenge,
            &transaction_token,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::bridge;

    /// 校验真实大文件长度、默认正片和手选零号标题，拒绝不能无损表达的参数。
    #[test]
    fn validate_remote_disc_arguments() {
        let size = 97_123_456_789.0;
        assert_eq!(
            super::disc_request(size, None),
            Some((97_123_456_789, None))
        );
        assert_eq!(
            super::disc_request(size, Some(0.0)),
            Some((97_123_456_789, Some(0)))
        );
        for invalid in [f64::NAN, f64::INFINITY, -1.0, 1.5, 100_000.0] {
            assert!(super::disc_request(size, Some(invalid)).is_none());
        }
        for invalid in [f64::NAN, f64::INFINITY, 0.0, 0.1, 9_007_199_254_740_992.0] {
            assert!(super::disc_request(invalid, None).is_none());
        }
    }

    /// 只有显式声明的本地 HLS 能延长等待，不影响普通线路及原盘。
    #[test]
    fn local_hls_read_budget_is_scoped() {
        assert_eq!(super::remote_read_timeout(0, true).as_secs(), 100);
        assert_eq!(super::remote_read_timeout(0, false).as_secs(), 25);
        assert_eq!(super::remote_read_timeout(100, true).as_secs(), 25);
    }

    /// 验证公开桥接接口的基本行为。
    #[test]
    fn ohos_bridge_smoke_test() {
        assert_eq!(bridge::core_version(), env!("CARGO_PKG_VERSION"));
        let parsed = bridge::parse_deep_link_json("moviepilot://media/tmdb/550?type=movie");
        assert!(parsed.contains("\"media_id\":\"550\""));
        let palette = bridge::compute_medal_palette_json("gold_contributor");
        assert!(palette.contains("#D4AF37"));
    }
}
