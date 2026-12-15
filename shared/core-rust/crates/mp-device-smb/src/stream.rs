//! 向本机播放器提供只读 HTTP Range，经有界缓冲区连接 NAS 文件句柄。

use super::{DeviceSmbError, Reply, Result};
use bytes::Bytes;
use futures_util::stream;
use http_body_util::{BodyExt, Full, StreamBody, combinators::UnsyncBoxBody};
use hyper::body::{Frame, Incoming};
use hyper::header::{
    ACCEPT_RANGES, CACHE_CONTROL, CONTENT_LENGTH, CONTENT_RANGE, CONTENT_TYPE, HOST, RANGE,
};
use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper::{Method, Request, Response, StatusCode};
use hyper_util::rt::{TokioIo, TokioTimer};
use smb2::{SmbClient, Tree, client::stream::FileReader};
use std::collections::HashMap;
use std::convert::Infallible;
use std::io;
use std::net::Ipv4Addr;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;
use tokio::net::TcpListener;
use tokio::task::JoinSet;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

const MAX_STREAMS: usize = 4;
const MAX_CONNECTIONS: usize = 8;
const READ_CHUNK: u64 = 512 * 1024;

/// 被本机源拥有的一个随机播放令牌及其撤销信号。
struct ActiveStream {
    source: Uuid,
    cancel: CancellationToken,
}

/// 从开始连接到 NAS 至最后一个播放器请求结束的租约。
pub(super) struct Reservation {
    token: Uuid,
    cancel: CancellationToken,
}

impl Drop for Reservation {
    /// 只回收这一次播放分配的令牌。
    fn drop(&mut self) {
        if let Ok(mut streams) = registry().lock() {
            streams.remove(&self.token);
        }
    }
}

impl Reservation {
    /// 允许源删除或编辑时中止仍在连接的播放请求。
    pub(super) fn cancel_signal(&self) -> CancellationToken {
        self.cancel.clone()
    }
}

/// 共用登记仅用来撤销本机播放，不保存 NAS 连接信息。
fn registry() -> &'static Mutex<HashMap<Uuid, ActiveStream>> {
    static ACTIVE: OnceLock<Mutex<HashMap<Uuid, ActiveStream>>> = OnceLock::new();
    ACTIVE.get_or_init(|| Mutex::new(HashMap::new()))
}

/// 先预留播放资源和源身份，防止并发打开产生无主连接。
pub(super) fn reserve(source: Uuid) -> Result<Reservation> {
    let mut streams = registry().lock().map_err(|_| DeviceSmbError::Unavailable)?;
    if streams.len() >= MAX_STREAMS {
        return Err(DeviceSmbError::Busy);
    }
    let token = Uuid::new_v4();
    let cancel = CancellationToken::new();
    streams.insert(
        token,
        ActiveStream {
            source,
            cancel: cancel.clone(),
        },
    );
    Ok(Reservation { token, cancel })
}

/// 只撤销播放器持有的随机令牌。
pub(super) fn close(token: Uuid) {
    if let Ok(streams) = registry().lock()
        && let Some(stream) = streams.get(&token)
    {
        stream.cancel.cancel();
    }
}

/// 编辑或删除源时撤销该源全部已打开和正在连接的播放器。
pub(super) fn close_source(source: Uuid) {
    if let Ok(streams) = registry().lock() {
        for stream in streams.values().filter(|stream| stream.source == source) {
            stream.cancel.cancel();
        }
    }
}

/// 已核对请求路径、地址以及类型的本机资源。
struct Resource {
    path: String,
    authority: String,
    content_type: &'static str,
    reader: FileReader,
}

type Body = UnsyncBoxBody<Bytes, io::Error>;

/// 播放器请求的一段闭区间，成功时长度至少为 1。
#[derive(PartialEq, Eq, Debug)]
struct ByteRange {
    start: u64,
    end: u64,
}

impl ByteRange {
    /// 当前区间的字节数。
    fn len(&self) -> u64 {
        self.end - self.start + 1
    }

    /// 解析播放器发送的单区间，处理开放区间、尾部和超出 EOF 的范围。
    fn parse(value: &str, size: u64) -> Option<Self> {
        let (start, end) = value.strip_prefix("bytes=")?.split_once('-')?;
        if size == 0 || end.contains(',') {
            return None;
        }
        let number = |value: &str| {
            if value.is_empty() || !value.bytes().all(|byte| byte.is_ascii_digit()) {
                return None;
            }
            value.parse::<u64>().ok()
        };
        if start.is_empty() {
            let suffix = number(end)?;
            return (suffix > 0).then(|| Self {
                start: size.saturating_sub(suffix),
                end: size - 1,
            });
        }
        let start = number(start)?;
        let end = if end.is_empty() {
            size - 1
        } else {
            number(end)?.min(size - 1)
        };
        (start <= end).then_some(Self { start, end })
    }
}

/// 启动只接受回环请求的临时流入口。播放器关闭后显式回收远端句柄。
pub(super) async fn open(
    reservation: Reservation,
    mut client: SmbClient,
    tree: Tree,
    reader: FileReader,
    name: &str,
) -> Result<Reply> {
    let (listener, authority) = match TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await {
        Ok(listener) => {
            let addr = listener
                .local_addr()
                .map_err(|_| DeviceSmbError::Unavailable)?;
            (listener, addr.to_string())
        }
        Err(_) => {
            let _ = reader.close().await;
            return Err(DeviceSmbError::Unavailable);
        }
    };
    let mut url =
        url::Url::parse(&format!("http://{authority}")).map_err(|_| DeviceSmbError::Unavailable)?;
    let token = reservation.token.to_string();
    url.path_segments_mut()
        .map_err(|_| DeviceSmbError::Unavailable)?
        .extend(["stream", &token, name]);
    let resource = Arc::new(Resource {
        path: url.path().to_owned(),
        authority,
        content_type: mime_guess::from_path(name)
            .first_raw()
            .unwrap_or("application/octet-stream"),
        reader,
    });
    tokio::spawn(async move {
        listen(listener, resource.clone(), &reservation.cancel).await;
        if let Some(resource) = Arc::into_inner(resource) {
            let _ = resource.reader.close().await;
        }
        let _ = client.disconnect_share(&tree).await;
        drop(reservation);
    });
    Ok(Reply::Playing {
        url: url.into(),
        token,
    })
}

/// 监听有界的本机连接，清理时先停止请求，再关闭 NAS 文件。
async fn listen(listener: TcpListener, resource: Arc<Resource>, cancel: &CancellationToken) {
    let mut connections = JoinSet::new();
    loop {
        tokio::select! {
            biased;
            _ = cancel.cancelled() => break,
            _ = connections.join_next(), if !connections.is_empty() => {}
            accepted = listener.accept(), if connections.len() < MAX_CONNECTIONS => {
                let Ok((socket, remote)) = accepted else {
                    break;
                };
                if !remote.ip().is_loopback() {
                    continue;
                }
                let resource = resource.clone();
                connections.spawn(async move {
                    let service = service_fn(move |request| {
                        let resource = resource.clone();
                        async move { Ok::<_, Infallible>(respond(request, resource)) }
                    });
                    let _ = http1::Builder::new()
                        .keep_alive(false)
                        .timer(TokioTimer::new())
                        .header_read_timeout(Duration::from_secs(8))
                        .serve_connection(TokioIo::new(socket), service)
                        .await;
                });
            }
        }
    }
    connections.shutdown().await;
}

/// 校验本机地址和随机资源路径后，根据 HEAD 或 GET 返回标准 Range 语义。
fn respond(request: Request<Incoming>, resource: Arc<Resource>) -> Response<Body> {
    let blank = |status| {
        Response::builder()
            .status(status)
            .header(CACHE_CONTROL, "no-store")
            .body(empty_body())
            .expect("static response")
    };
    if request.uri().path_and_query().map(|value| value.as_str()) != Some(resource.path.as_str())
        || request.uri().scheme().is_some()
        || request
            .headers()
            .get(HOST)
            .and_then(|host| host.to_str().ok())
            != Some(resource.authority.as_str())
    {
        return blank(StatusCode::NOT_FOUND);
    }
    if request.method() != Method::GET && request.method() != Method::HEAD {
        let mut response = blank(StatusCode::METHOD_NOT_ALLOWED);
        response.headers_mut().insert(
            hyper::header::ALLOW,
            hyper::header::HeaderValue::from_static("GET, HEAD"),
        );
        return response;
    }
    let size = resource.reader.size();
    let mut response = Response::builder()
        .header(ACCEPT_RANGES, "bytes")
        .header(CACHE_CONTROL, "no-store")
        .header(CONTENT_TYPE, resource.content_type);
    let ranges = request.headers().get_all(RANGE);
    let mut range_headers = ranges.iter();
    let header = range_headers.next();
    let (range, body) = if request.method() == Method::HEAD {
        response = response.header(CONTENT_LENGTH, size);
        (None, empty_body())
    } else if let Some(header) = header {
        let range = header
            .to_str()
            .ok()
            .and_then(|value| ByteRange::parse(value, size))
            .filter(|_| range_headers.next().is_none());
        let Some(range) = range else {
            return response
                .status(StatusCode::RANGE_NOT_SATISFIABLE)
                .header(CONTENT_RANGE, format!("bytes */{size}"))
                .body(empty_body())
                .expect("bounded range length");
        };
        response = response.header(CONTENT_LENGTH, range.len());
        let body = file_body(resource, range.start, range.len());
        (Some(range), body)
    } else {
        response = response.header(CONTENT_LENGTH, size);
        (None, file_body(resource, 0, size))
    };
    if let Some(range) = range {
        response = response.status(StatusCode::PARTIAL_CONTENT).header(
            CONTENT_RANGE,
            format!("bytes {}-{}/{size}", range.start, range.end),
        );
    }
    response.body(body).expect("validated media response")
}

/// 构造用于 HEAD 或拒绝请求的空响应体。
fn empty_body() -> Body {
    Full::new(Bytes::new())
        .map_err(|impossible| match impossible {})
        .boxed_unsync()
}

/// 由 Hyper 的背压驱动 NAS 范围读取，短读或断连时中止当前响应。
fn file_body(resource: Arc<Resource>, start: u64, length: u64) -> Body {
    let chunks = stream::unfold(
        (resource, start, length),
        |(resource, offset, remaining)| async move {
            if remaining == 0 {
                return None;
            }
            let len = remaining.min(READ_CHUNK);
            let chunk = resource.reader.read_at(offset, len).await;
            match chunk {
                Ok(bytes) if bytes.len() as u64 == len => Some((
                    Ok(Frame::data(Bytes::from(bytes))),
                    (resource, offset + len, remaining - len),
                )),
                _ => Some((
                    Err(io::Error::other("device SMB stream interrupted")),
                    (resource, offset, 0),
                )),
            }
        },
    );
    StreamBody::new(chunks).boxed_unsync()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// HTTP 区间必须匹配最终文件边界，且无法溢出系统偏移。
    #[test]
    fn validates_single_http_ranges() {
        for (input, expected) in [
            ("bytes=0-9", Some(ByteRange { start: 0, end: 9 })),
            ("bytes=1-999", Some(ByteRange { start: 1, end: 9 })),
            ("bytes=8-", Some(ByteRange { start: 8, end: 9 })),
            ("bytes=-3", Some(ByteRange { start: 7, end: 9 })),
            ("bytes=-999", Some(ByteRange { start: 0, end: 9 })),
            ("bytes=-0", None),
            ("bytes=10-", None),
            ("bytes=5-0", None),
            ("bytes=0-2,5-6", None),
            ("bytes=+1-7", None),
            ("bytes=18446744073709551616-", None),
        ] {
            assert_eq!(ByteRange::parse(input, 10), expected);
        }
    }
}
