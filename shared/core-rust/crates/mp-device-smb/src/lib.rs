//! 设备端 SMB2/3 共享访问与本机播放器传输。

mod stream;
#[cfg(feature = "bluray")]
pub use stream::remote_media_json;

#[cfg(target_os = "ios")]
mod apple;

#[cfg(feature = "bluray")]
mod bluray;

#[cfg(feature = "bluray")]
pub use bluray::{
    disc_menu_key, duplicate_bluray_source, handle_bluray_json, local_disc_menu,
    remote_bluray_json, remote_bluray_title_json, remote_disc_menu,
};

use serde::{Deserialize, Serialize};
use smb2::{ClientConfig, ErrorKind, SmbClient, Tree};
use std::net::IpAddr;
use std::sync::OnceLock;
use std::time::Duration;
use thiserror::Error;
use tokio::runtime::{Builder, Runtime};
use url::Host;
use uuid::Uuid;

/// 平台传入的设备共享连接信息，明文密码仅用于本次原生调用。
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Source {
    id: String,
    host: String,
    port: u16,
    share: String,
    #[serde(default)]
    root: String,
    #[serde(default)]
    domain: String,
    #[serde(default)]
    username: String,
    #[serde(default)]
    password: String,
}

/// 与页面来回传输的共享目录项。
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Entry {
    name: String,
    path: String,
    is_directory: bool,
    size: u64,
}

/// 设备共享只暴露读取、播放和释放操作。
#[derive(Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case")]
enum Request {
    List { source: Source, path: String },
    Play { source: Source, path: String },
    Close { token: String },
    CloseSource { source_id: String },
}

/// 不含密码、请求地址和远端错误原文的共享结果。
#[derive(Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
enum Reply {
    Listed { entries: Vec<Entry> },
    Playing { url: String, token: String },
    Closed,
    Failed { code: String },
}

/// 平台以错误码显示本地化错误，不透传网络协议或认证的数据。
#[derive(Error, Debug)]
enum DeviceSmbError {
    #[error("invalid_source")]
    Source,
    #[error("invalid_path")]
    Path,
    #[error("authentication")]
    Authentication,
    #[error("not_found")]
    NotFound,
    #[error("unreachable")]
    Unreachable,
    #[error("unavailable")]
    Unavailable,
    #[error("busy")]
    Busy,
}

impl From<smb2::Error> for DeviceSmbError {
    /// 将依赖中错误归为稳定的设备端错误，详情留在原生连接内。
    fn from(value: smb2::Error) -> Self {
        match value.kind() {
            ErrorKind::AuthRequired
            | ErrorKind::AccessDenied
            | ErrorKind::GuestSessionRefused
            | ErrorKind::SigningRequired => Self::Authentication,
            ErrorKind::NotFound | ErrorKind::NotADirectory => Self::NotFound,
            ErrorKind::ConnectionLost | ErrorKind::TimedOut | ErrorKind::SessionExpired => {
                Self::Unreachable
            }
            _ => Self::Unavailable,
        }
    }
}

type Result<T> = std::result::Result<T, DeviceSmbError>;

impl Source {
    /// 验证稳定 UUID、主机、共享名和两个路径层级，构造明确的只读连接。
    fn config(self, path: &str) -> Result<(Uuid, ClientConfig, String, String)> {
        let id = self.id.parse().map_err(|_| DeviceSmbError::Source)?;
        let addr = endpoint(&self.host, self.port)?;
        let share = self.share.trim().to_owned();
        if !valid_component(&share) || share.contains(':') {
            return Err(DeviceSmbError::Source);
        }
        let path = join_path(self.root.trim_matches('/'), path)?;
        let config = ClientConfig {
            addr,
            username: self.username.trim().to_owned(),
            domain: self.domain.trim().to_owned(),
            password: self.password,
            timeout: Duration::from_secs(5),
            response_timeout: Some(Duration::from_secs(10)),
            dfs_enabled: false,
            compression: false,
            ..ClientConfig::default()
        };
        Ok((id, config, share, path))
    }
}

/// 将裸主机名和端口规范化为 TCP 地址，并拒绝 URL、路径和内嵌凭据。
fn endpoint(host: &str, port: u16) -> Result<String> {
    let host = host.trim();
    if port == 0 || host.is_empty() || host.contains(['/', '\\', '@', '?', '#', '%']) {
        return Err(DeviceSmbError::Source);
    }
    if let Ok(ip) = host.parse::<IpAddr>() {
        return Ok(std::net::SocketAddr::new(ip, port).to_string());
    }
    let host = Host::parse(host).map_err(|_| DeviceSmbError::Source)?;
    Ok(format!("{host}:{port}"))
}

/// 验证共享内单个名称，保留服务器原样返回的 Unicode 字符。
fn valid_component(name: &str) -> bool {
    !name.is_empty()
        && name != "."
        && name != ".."
        && !name.contains(['/', '\\'])
        && !name.chars().any(char::is_control)
        && name.encode_utf16().count() <= 255
}

/// 拼接相对路径且禁止父目录片段，确保查询在用户配置的共享目录内。
fn join_path(root: &str, path: &str) -> Result<String> {
    let paths = [root, path];
    if paths.iter().any(|value| {
        !value.is_empty() && (value.len() > 4096 || !value.split('/').all(valid_component))
    }) {
        return Err(DeviceSmbError::Path);
    }
    Ok(paths
        .into_iter()
        .filter(|value| !value.is_empty())
        .collect::<Vec<_>>()
        .join("/"))
}

/// 登录用户填写的共享，且按终端操作约束总用时。
async fn connect(config: ClientConfig, share: &str) -> Result<(SmbClient, Tree)> {
    let mut client = SmbClient::connect(config).await?;
    let tree = client.connect_share(share).await?;
    Ok((client, tree))
}

/// 获取真实共享目录并过滤系统伪目录和远程链接。
async fn list(source: Source, path: String) -> Result<Reply> {
    let (_, config, share, actual_path) = source.config(&path)?;
    let (mut client, mut tree) = connect(config, &share).await?;
    let listed = client.list_directory(&mut tree, &actual_path).await;
    let _ = client.disconnect_share(&tree).await;
    let mut entries: Vec<Entry> = listed?
        .into_iter()
        .filter(|entry| valid_component(&entry.name) && !entry.is_link())
        .map(|entry| Entry {
            path: if path.is_empty() {
                entry.name.clone()
            } else {
                format!("{path}/{}", entry.name)
            },
            name: entry.name,
            is_directory: entry.is_directory,
            size: entry.size,
        })
        .collect();
    entries.sort_by(|a, b| {
        b.is_directory
            .cmp(&a.is_directory)
            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
            .then_with(|| a.name.cmp(&b.name))
    });
    Ok(Reply::Listed { entries })
}

/// 为播放器打开远端文件一次，后续按偏移读取同一只读句柄。
async fn play(source: Source, path: String) -> Result<Reply> {
    let name = path.rsplit('/').next().filter(|name| valid_component(name));
    let name = name.ok_or(DeviceSmbError::Path)?;
    let (id, config, share, actual_path) = source.config(&path)?;
    let lease = stream::reserve(id)?;
    let cancel = lease.cancel_signal();
    tokio::select! {
        biased;
        _ = cancel.cancelled() => Err(DeviceSmbError::Unavailable),
        result = async {
            let (mut client, tree) = connect(config, &share).await?;
            let reader = client.open_file_reader(&tree, &actual_path).await?;
            if reader.info().is_directory || reader.size() == 0 {
                let _ = reader.close().await;
                return Err(DeviceSmbError::Path);
            }
            stream::open(lease, client, tree, reader, name).await
        } => result
    }
}

/// 共用运行时绑定本机播放器端口与连接任务。
fn playback_runtime() -> &'static std::io::Result<Runtime> {
    static RUNTIME: OnceLock<std::io::Result<Runtime>> = OnceLock::new();
    RUNTIME.get_or_init(|| {
        Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("moviepilot-local-media")
            .enable_all()
            .build()
    })
}

/// 执行原生入口的一次命令；运行时共享但连接独立，后台线程不触碰 UI。
pub fn handle_json(input: &str) -> String {
    let request = serde_json::from_str::<Request>(input);
    let result = match (playback_runtime(), request) {
        (Ok(runtime), Ok(request)) => runtime.block_on(async {
            match request {
                Request::Close { token } => {
                    stream::close(token.parse().map_err(|_| DeviceSmbError::Path)?);
                    Ok(Reply::Closed)
                }
                Request::CloseSource { source_id } => {
                    stream::close_source(source_id.parse().map_err(|_| DeviceSmbError::Source)?);
                    Ok(Reply::Closed)
                }
                other => tokio::time::timeout(Duration::from_secs(22), async {
                    match other {
                        Request::List { source, path } => list(source, path).await,
                        Request::Play { source, path } => play(source, path).await,
                        _ => unreachable!(),
                    }
                })
                .await
                .unwrap_or(Err(DeviceSmbError::Unreachable)),
            }
        }),
        (_, Err(_)) => Err(DeviceSmbError::Source),
        (Err(_), _) => Err(DeviceSmbError::Unavailable),
    };
    let reply = result.unwrap_or_else(|error| Reply::Failed {
        code: error.to_string(),
    });
    serde_json::to_string(&reply)
        .unwrap_or_else(|_| r#"{"status":"failed","code":"unavailable"}"#.into())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Share 名和相对路径在 Swift 与 ArkTS 调用前后使用同一验证。
    #[test]
    fn isolates_paths_and_hosts() {
        assert_eq!(join_path("影片", "TV/一").unwrap(), "影片/TV/一");
        for path in [
            "../outside",
            "/outside",
            "sub//file",
            "folder\\file",
            "a/./b",
        ] {
            assert!(join_path("local", path).is_err());
        }
        for host in ["x:9", "smb://server", "user@server", "server/a", "bad#host"] {
            assert!(endpoint(host, 445).is_err());
        }
        assert_eq!(endpoint("2001:db8::1", 445).unwrap(), "[2001:db8::1]:445");
        assert_eq!(endpoint("nas.local", 1445).unwrap(), "nas.local:1445");
    }
}
