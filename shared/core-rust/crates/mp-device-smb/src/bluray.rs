//! 设备授权的光盘元数据与按列表顺序读取的 MPEG-TS。

use super::{DeviceSmbError, Reply as StreamReply, playback_runtime, stream};
use serde::Serialize;
use std::ffi::{c_int, c_uint, c_void};
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::ptr::NonNull;

const MAX_TITLES: u32 = 1024;
const MAX_CHAPTERS: usize = 4096;

unsafe extern "C" {
    fn mp_bluray_dup_fd(fd: c_int, is_directory: c_int) -> c_int;
    fn mp_bluray_open(fd: *mut c_int, is_directory: c_int, error: *mut c_int) -> *mut c_void;
    fn mp_bluray_list_titles(disc: *mut c_void) -> c_uint;
    fn mp_bluray_title(
        disc: *mut c_void,
        index: c_uint,
        playlist: *mut u32,
        duration_ms: *mut u64,
        chapters_ms: *mut u64,
        max_chapters: c_uint,
    ) -> c_int;
    fn bd_get_main_title(disc: *mut c_void) -> c_int;
    fn bd_select_playlist(disc: *mut c_void, playlist: u32) -> c_int;
    fn bd_get_title_size(disc: *mut c_void) -> u64;
    fn bd_read(disc: *mut c_void, buffer: *mut u8, length: c_int) -> c_int;
    fn bd_tell(disc: *mut c_void) -> u64;
    fn bd_seek(disc: *mut c_void, position: u64) -> i64;
    fn bd_close(disc: *mut c_void);
}

/// 可播放列表的连续时间轴，百分比拖动与章节跳转使用同一时间基准。
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Playlist {
    id: u32,
    duration_ms: u64,
    chapter_positions_ms: Vec<u64>,
}

/// ArkTS 仅收到白名单状态与光盘元数据。
#[derive(Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
enum DiscReply {
    Listed {
        playlists: Vec<Playlist>,
        #[serde(rename = "mainPlaylistID")]
        main_playlist_id: u32,
    },
    Failed {
        code: &'static str,
    },
}

/// 保留独占的光盘句柄与回调的稳定描述符，关闭顺序保证库先释放。
pub(super) struct DiscStream {
    handle: NonNull<c_void>,
    _callback_fd: Box<RawFd>,
    _file: OwnedFd,
}

// 光盘对象由一个 Rust 值独占，HTTP 读取通过同一个 Mutex 串行。
unsafe impl Send for DiscStream {}

impl Drop for DiscStream {
    /// 描述符与回调数据保留到 libbluray 完成关闭。
    fn drop(&mut self) {
        unsafe { bd_close(self.handle.as_ptr()) };
    }
}

impl DiscStream {
    /// 解析已授权的镜像或光盘目录。
    fn open(file: OwnedFd, is_directory: bool) -> Result<Self, &'static str> {
        let mut callback_fd = Box::new(file.as_raw_fd());
        let mut error = 0;
        // 回调指针指向堆上的描述符，因此移动 DiscStream 不改变其地址。
        let handle = unsafe { mp_bluray_open(&mut *callback_fd, is_directory.into(), &mut error) };
        let handle = NonNull::new(handle).ok_or(if error == 2 {
            "protected"
        } else {
            "unreadable"
        })?;
        Ok(Self {
            handle,
            _callback_fd: callback_fd,
            _file: file,
        })
    }

    /// 枚举相关标题，保留正片身份，并按实际时长显示其他列表。
    fn list(&mut self) -> Result<DiscReply, &'static str> {
        let handle = self.handle.as_ptr();
        let count = unsafe { mp_bluray_list_titles(handle) };
        let main_index = unsafe { bd_get_main_title(handle) };
        let mut playlists = Vec::new();
        let mut chapter_buffer = vec![0; MAX_CHAPTERS];
        let mut main_playlist_id = None;
        for index in 0..count.min(MAX_TITLES) {
            let mut id = 0;
            let mut duration_ms = 0;
            let count = unsafe {
                mp_bluray_title(
                    handle,
                    index,
                    &mut id,
                    &mut duration_ms,
                    chapter_buffer.as_mut_ptr(),
                    MAX_CHAPTERS as u32,
                )
            };
            if count < 0 || id > 99_999 || duration_ms == 0 {
                continue;
            }
            let mut chapters = chapter_buffer[..count as usize].to_vec();
            chapters.retain(|start| *start < duration_ms);
            chapters.sort_unstable();
            chapters.dedup();
            if index as i32 == main_index {
                main_playlist_id = Some(id);
            }
            playlists.push(Playlist {
                id,
                duration_ms,
                chapter_positions_ms: chapters,
            });
        }
        playlists.sort_unstable_by_key(|p| (std::cmp::Reverse(p.duration_ms), p.id));
        let longest = playlists.first().ok_or("no_titles")?;
        Ok(DiscReply::Listed {
            main_playlist_id: main_playlist_id.unwrap_or(longest.id),
            playlists,
        })
    }

    /// 使用同一光盘时钟选片，拒绝不存在的或空播放列表。
    fn select(&mut self, playlist: u32) -> Result<u64, &'static str> {
        let handle = self.handle.as_ptr();
        if playlist > 99_999 || unsafe { bd_select_playlist(handle, playlist) } == 0 {
            return Err("no_titles");
        }
        let size = unsafe { bd_get_title_size(handle) };
        (size > 0).then_some(size).ok_or("no_titles")
    }

    /// libbluray 从前一个访问点开始，跳过前导数据后再交付请求的精确字节。
    pub(super) fn read_at(&mut self, offset: u64, length: usize) -> io::Result<Vec<u8>> {
        let handle = self.handle.as_ptr();
        let current = unsafe { bd_tell(handle) };
        if current != offset && unsafe { bd_seek(handle, offset) } < 0 {
            return Err(io::Error::other("disc seek failed"));
        }
        let mut buffer = vec![0; length.min(64 * 1024)];
        let mut result = Vec::with_capacity(length);
        while result.len() < length {
            let wanted = offset + result.len() as u64;
            let current = unsafe { bd_tell(handle) };
            if current > wanted {
                return Err(io::Error::other("disc seek passed the requested position"));
            }
            let gap = wanted - current;
            let request = (gap + (length - result.len()) as u64).min(buffer.len() as u64);
            let count = unsafe { bd_read(handle, buffer.as_mut_ptr(), request as i32) };
            if count <= 0 {
                break;
            }
            // 读首包时 libbluray 还可能前移到紧邻的 PAT/PMT，以下界实际响应为准。
            let end = unsafe { bd_tell(handle) };
            let start = end.saturating_sub(count as u64);
            if start > wanted || end <= current && current < wanted {
                return Err(io::Error::other("disc position did not advance"));
            }
            if end > wanted {
                result.extend_from_slice(&buffer[(wanted - start) as usize..count as usize]);
            }
        }
        Ok(result)
    }
}

/// 在后台任务入队前复制系统选择器的描述符，防止页面关闭后复用到其他文件。
pub fn duplicate_bluray_source(fd: RawFd, is_directory: bool) -> Option<OwnedFd> {
    let value = unsafe { mp_bluray_dup_fd(fd, is_directory.into()) };
    (value >= 0).then(|| unsafe { OwnedFd::from_raw_fd(value) })
}

/// 扫描或播放同一已授权的原盘，IO 与用户界面分离。
pub fn handle_bluray_json(
    file: Option<OwnedFd>,
    is_directory: bool,
    playlist: Option<u32>,
) -> String {
    let run = || -> Result<String, &'static str> {
        let mut disc = DiscStream::open(file.ok_or("unreadable")?, is_directory)?;
        if let Some(playlist) = playlist {
            let size = disc.select(playlist)?;
            let runtime = playback_runtime().as_ref().map_err(|_| "unavailable")?;
            let reply = runtime
                .block_on(stream::open_bluray(disc, size))
                .map_err(|error| {
                    if matches!(error, DeviceSmbError::Busy) {
                        "busy"
                    } else {
                        "unavailable"
                    }
                })?;
            serde_json::to_string::<StreamReply>(&reply).map_err(|_| "unavailable")
        } else {
            serde_json::to_string(&disc.list()?).map_err(|_| "unavailable")
        }
    };
    run().unwrap_or_else(|code| {
        serde_json::to_string(&DiscReply::Failed { code })
            .unwrap_or_else(|_| r#"{"status":"failed","code":"unavailable"}"#.into())
    })
}
