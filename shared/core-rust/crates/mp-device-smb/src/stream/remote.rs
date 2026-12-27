//! 鸿蒙播放器的同源媒体代理。HTTP 和鉴权只在平台会话内执行。

use super::*;
use std::collections::BTreeMap;
use url::Url;

/// 主清单独立持有，子资源按最近登记或读取时间淘汰，双向索引共用会话锁。
#[derive(Default)]
struct HlsRoutes {
    by_path: HashMap<String, (Url, u64)>,
    by_url: HashMap<Url, String>,
    order: BTreeMap<u64, String>,
    sequence: u64,
}

impl HlsRoutes {
    /// 播放器会反复请求同一子清单，读取时也要延长其本机路径的寿命。
    fn touch(&mut self, path: &str) -> Option<&Url> {
        let (target, stamp) = self.by_path.get_mut(path)?;
        self.order.remove(stamp);
        self.sequence += 1;
        *stamp = self.sequence;
        self.order.insert(*stamp, path.to_owned());
        Some(target)
    }

    /// 只为新的完整地址分配路径，签名变化时仍能正确切换到新地址。
    fn insert(&mut self, path: String, target: Url) {
        if self.by_path.len() >= 32_768
            && let Some((_, expired)) = self.order.pop_first()
            && let Some((old, _)) = self.by_path.remove(&expired)
        {
            self.by_url.remove(&old);
        }
        self.sequence += 1;
        self.order.insert(self.sequence, path.clone());
        self.by_url.insert(target.clone(), path.clone());
        self.by_path.insert(path, (target, self.sequence));
    }
}

/// 原始文件按区间读取，HLS 只允许访问清单登记的同源资源。
pub(super) struct RemoteSource {
    pub(super) fetch: Box<dyn Fn(String) -> Vec<u8> + Send + Sync>,
    pub(super) size: u64,
    local: Url,
    primary: Url,
    routes: Mutex<HlsRoutes>,
}

impl RemoteSource {
    /// 保留子清单及分片扩展名，播放器只能看到本机随机地址。
    fn register(&self, base: &Url, reference: &str) -> Option<String> {
        let target = base.join(reference).ok()?;
        if target.origin() != base.origin()
            || target.password().is_some()
            || !target.username().is_empty()
        {
            return None;
        }
        let mut routes = self.routes.lock().ok()?;
        if let Some(path) = routes.by_url.get(&target).cloned() {
            routes.touch(&path)?;
            return self.local.join(&path).ok().map(Into::into);
        }
        // 本地自适应流的主、子清单和 TS 共用 /stream，扩展名只出现在查询参数中。
        let child = target.path().ends_with("/mediaserver/stream")
            && target.query_pairs().any(|(key, value)| {
                key == "quality" && matches!(value.as_ref(), "480.m3u8" | "720.m3u8")
            })
            && !target.query_pairs().any(|(key, _)| key == "segment");
        let ext = target
            .path()
            .rsplit_once('.')
            .map(|(_, ext)| ext)
            .filter(|s| s.len() <= 8 && s.bytes().all(|b| b.is_ascii_alphanumeric()))
            .unwrap_or(if child { "m3u8" } else { "ts" });
        let url = self
            .local
            .join(&format!("{}.{}", Uuid::new_v4(), ext))
            .ok()?;
        routes.insert(url.path().to_owned(), target);
        Some(url.into())
    }

    /// 重写主清单、子清单、密钥与初始化片段，不能解析的地址整条拒绝。
    fn rewrite(&self, base: &Url, data: &[u8]) -> Option<Vec<u8>> {
        let playlist = std::str::from_utf8(data).ok()?;
        let mut output = String::new();
        for line in playlist.lines().map(str::trim) {
            if line.starts_with('#') {
                let mut rest = line;
                while let Some((prefix, value)) = rest.split_once("URI=") {
                    let (target, tail) = value.strip_prefix('"')?.split_once('"')?;
                    output.push_str(prefix);
                    output.push_str("URI=\"");
                    output.push_str(&self.register(base, target)?);
                    output.push('"');
                    rest = tail;
                }
                output.push_str(rest);
            } else if !line.is_empty() {
                output.push_str(&self.register(base, line)?);
            }
            output.push('\n');
        }
        Some(output.into_bytes())
    }

    /// 网络读取不占用 Tokio 调度线程。已撤销或未经登记的路径不会触发请求。
    pub(super) async fn load_segment(self: &Arc<Self>, path: &str) -> Option<Resource> {
        let target = if path == self.local.path() {
            self.primary.clone()
        } else {
            self.routes.lock().ok()?.touch(path)?.clone()
        };
        let source = Arc::clone(self);
        let local = self.local.join(path).ok()?;
        tokio::task::spawn_blocking(move || {
            let bytes = (source.fetch)(target.to_string());
            if bytes.is_empty() {
                return None;
            }
            let (body, mime) = if bytes.starts_with(b"#EXTM3U") {
                (
                    source.rewrite(&target, &bytes)?,
                    "application/vnd.apple.mpegurl",
                )
            } else {
                (
                    bytes,
                    mime_guess::from_path(target.path())
                        .first_raw()
                        .unwrap_or("video/mp2t"),
                )
            };
            Some(Resource::new(&local, mime, Reader::Segment(body.into())))
        })
        .await
        .ok()
        .flatten()
    }
}

/// 为原画文件或转码清单创建一条可撤销的本地播放流，复用原有 Range 服务。
pub fn remote_media_json(
    url: String,
    size: u64,
    fetch: impl Fn(String) -> Vec<u8> + Send + Sync + 'static,
) -> String {
    let open = async move {
        let target = Url::parse(&url).ok()?;
        if !matches!(target.scheme(), "http" | "https") || target.host().is_none() {
            return None;
        }
        let reservation = reserve(Uuid::new_v4()).ok()?;
        let name = if size == 0 { "master.m3u8" } else { "media" };
        let (listener, local) = endpoint(&reservation, name).await.ok()?;
        let source = RemoteSource {
            fetch: Box::new(fetch),
            size,
            local: local.clone(),
            primary: target,
            routes: Mutex::default(),
        };
        let resource = Arc::new(Resource::new(
            &local,
            "application/octet-stream",
            Reader::Remote(Arc::new(source)),
        ));
        let reply = playing_reply(&reservation, local);
        tokio::spawn(async move {
            listen(listener, resource, &reservation.cancel).await;
            drop(reservation);
        });
        serde_json::to_string(&reply).ok()
    };
    super::super::playback_runtime()
        .as_ref()
        .ok()
        .and_then(|runtime| runtime.block_on(open))
        .unwrap_or_else(|| r#"{"status":"failed"}"#.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 动态清单刷新超过旧上限时，仍能读取全部分片且不会重复注册同一地址。
    #[test]
    fn growing_event_playlist_reuses_routes() {
        let source = RemoteSource {
            primary: Url::parse("https://media.test/video/master.m3u8").unwrap(),
            fetch: Box::new(|_| vec![]),
            size: 0,
            local: Url::parse("http://127.0.0.1:1234/stream/session/master.m3u8").unwrap(),
            routes: Mutex::default(),
        };
        let mut event = String::from("#EXTM3U\n#EXT-X-PLAYLIST-TYPE:EVENT\n");
        let mut first = None;
        for n in 1..=260 {
            event.push_str(&format!("chunk.ts?part={n}\n"));
            let updated =
                String::from_utf8(source.rewrite(&source.primary, event.as_bytes()).unwrap())
                    .unwrap();
            let path = updated.lines().nth(2).unwrap();
            assert_eq!(first.get_or_insert_with(|| path.to_owned()), path);
        }
        let routes = source.routes.lock().unwrap();
        assert_eq!(routes.by_path.len(), 260);
        assert_eq!(routes.order.len(), 260);
    }

    /// 验证本地回环入口不会代理远程媒体协议以外的地址。
    #[test]
    fn remote_media_rejects_non_network_sources() {
        let response = remote_media_json("file:///video.m3u8".to_owned(), 0, |_| panic!());
        assert_eq!(response, r#"{"status":"failed"}"#);
    }

    /// 同一路径的嵌套清单应保留鉴权使用的完整目标，并给本机解码器分配正确后缀。
    #[test]
    fn local_adaptive_playlist_preserves_rendition_and_segments() {
        let base = Url::parse(
            "https://media.test/api/v1/mediaserver/stream?itemid=i&server=MoviePilot+Local&media_source_id=v_auto",
        )
        .unwrap();
        let source = RemoteSource {
            primary: base.clone(),
            fetch: Box::new(|_| vec![]),
            size: 0,
            local: Url::parse("http://127.0.0.1:1234/stream/session/master.m3u8").unwrap(),
            routes: Mutex::default(),
        };
        for quality in ["480", "720"] {
            let child = format!(
                "stream?itemid=i&server=MoviePilot+Local&media_source_id=v_auto&quality={quality}.m3u8"
            );
            let remote = base.join(&child).unwrap();
            let local = source.register(&base, &child).unwrap();
            assert!(local.ends_with(".m3u8"));
            assert!(!local.contains("MoviePilot"));
            let path = Url::parse(&local).unwrap();
            assert_eq!(
                source.routes.lock().unwrap().touch(path.path()),
                Some(&remote)
            );
            let fragment = format!("{child}&segment=2.ts");
            let ts = source.register(&remote, &fragment).unwrap();
            assert!(ts.ends_with(".ts"));
            let path = Url::parse(&ts).unwrap();
            assert_eq!(
                source.routes.lock().unwrap().touch(path.path()),
                Some(&base.join(&fragment).unwrap())
            );
        }
    }

    /// 只重写受信任的子资源，拒绝跨源分片及凭据 URL。
    #[test]
    fn hls_uses_only_registered_same_origin_urls() {
        let source = RemoteSource {
            primary: Url::parse("https://media.test/video/master.m3u8").unwrap(),
            fetch: Box::new(|_| vec![]),
            size: 0,
            local: Url::parse("http://127.0.0.1:1234/stream/session/master.m3u8").unwrap(),
            routes: Mutex::default(),
        };
        let base = Url::parse("https://media.test/video/master.m3u8").unwrap();
        let body = source
            .rewrite(
                &base,
                b"#EXTM3U\n#EXT-X-MAP:URI=\"header.mp4\"\nchunk.ts?ticket=1",
            )
            .unwrap();
        let text = String::from_utf8(body).unwrap();
        assert_eq!(
            text.matches("http://127.0.0.1:1234/stream/session/")
                .count(),
            2
        );
        assert!(!text.contains("ticket"));
        assert!(
            source
                .rewrite(&base, b"#EXTM3U\n//other.test/chunk.ts")
                .is_none()
        );
        assert!(
            source
                .rewrite(&base, b"#EXTM3U\nhttps://user@media.test/chunk.ts")
                .is_none()
        );
    }
}
