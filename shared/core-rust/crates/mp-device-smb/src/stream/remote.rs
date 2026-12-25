//! 鸿蒙播放器的同源媒体代理。HTTP 和鉴权只在平台会话内执行。

use super::*;
use url::Url;

/// 原始文件按区间读取，HLS 只允许访问清单登记的同源资源。
pub(super) struct RemoteSource {
    pub(super) fetch: Box<dyn Fn(String) -> Vec<u8> + Send + Sync>,
    pub(super) size: u64,
    local: Url,
    routes: Mutex<HashMap<String, Url>>,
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
        let ext = target
            .path()
            .rsplit_once('.')
            .map(|(_, ext)| ext)
            .filter(|s| s.len() <= 8 && s.bytes().all(|b| b.is_ascii_alphanumeric()))
            .unwrap_or("ts");
        let url = self
            .local
            .join(&format!("{}.{}", Uuid::new_v4(), ext))
            .ok()?;
        let mut routes = self.routes.lock().ok()?;
        if routes.len() >= 32_768 {
            return None;
        }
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
        let target = self.routes.lock().ok()?.get(path)?.clone();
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
        let routes = HashMap::from([(local.path().to_owned(), target)]);
        let source = RemoteSource {
            fetch: Box::new(fetch),
            size,
            local: local.clone(),
            routes: Mutex::new(routes),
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

    /// 只重写受信任的子资源，拒绝跨源分片及凭据 URL。
    #[test]
    fn hls_uses_only_registered_same_origin_urls() {
        let source = RemoteSource {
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
