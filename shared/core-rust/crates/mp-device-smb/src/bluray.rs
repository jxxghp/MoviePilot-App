//! 设备授权的光盘元数据与按列表顺序读取的 MPEG-TS。

use super::{DeviceSmbError, Reply as StreamReply, playback_runtime, stream};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use rustix::fs::{Dir, Mode, OFlags, openat};
use serde::Serialize;
use std::collections::VecDeque;
use std::ffi::{c_int, c_uint, c_void};
use std::fs::File;
use std::io::{self, Read};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::path::Path;
use std::ptr::NonNull;

#[path = "disc_menu.rs"]
mod menu;
pub use menu::{disc_menu_key, local_disc_menu, remote_disc_menu};

const MAX_TITLES: u32 = 1024;
const MAX_CHAPTERS: usize = 4096;
const MAX_SUBTITLES: usize = 12;
const MAX_SUBTITLE_BYTES: u64 = 2 * 1024 * 1024;
const MAX_SUBTITLE_TOTAL_BYTES: u64 = 8 * 1024 * 1024;
const MAX_DIRECTORY_ENTRIES: usize = 4096;
const SUBTITLE_FOLDERS: &[&str] = &["sub", "subs", "subtitle", "subtitles", "字幕", "字幕文件"];
const SUBTITLE_EXTENSIONS: &[&str] = &["srt", "ass", "ssa", "vtt"];

unsafe extern "C" {
    fn mp_bluray_dup_fd(fd: c_int, is_directory: c_int) -> c_int;
    fn mp_bluray_open(fd: *mut c_int, is_directory: c_int, error: *mut c_int) -> *mut c_void;
    /// 由调用方提供远程扇区读取回调。
    fn mp_bluray_open_remote(
        context: *mut c_void,
        reader: unsafe extern "C" fn(*mut c_void, *mut c_void, c_int, c_int) -> c_int,
        error: *mut c_int,
    ) -> *mut c_void;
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

/// 描述符范围内的外挂字幕，由客户端按字幕编码解码。
#[derive(Serialize)]
struct SidecarSubtitle {
    name: String,
    format: String,
    base64: String,
}

/// ArkTS 仅收到白名单状态与光盘元数据。
#[derive(Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
enum DiscReply {
    Listed {
        playlists: Vec<Playlist>,
        #[serde(rename = "mainPlaylistID")]
        main_playlist_id: u32,
        #[serde(skip_serializing_if = "Vec::is_empty")]
        subtitles: Vec<SidecarSubtitle>,
    },
    Failed {
        code: &'static str,
    },
}

/// 在 UDF 目录和正片之间跳读时，复用最近八个区间，最多保留 8 MiB。
struct RemoteReader {
    read: Box<dyn Fn(u64, usize) -> Vec<u8> + Send>,
    size: u64,
    windows: VecDeque<(u64, Vec<u8>)>,
    deadline: Option<std::time::Instant>,
}

impl RemoteReader {
    /// 仅接受完整的预期区间，避免上游忽略 Range 后重复读取镜像开头。
    fn copy_at(&mut self, offset: u64, output: &mut [u8]) -> bool {
        if offset >= self.size || output.len() as u64 > self.size - offset {
            return false;
        }
        let mut done = 0;
        while done < output.len() {
            let pos = offset + done as u64;
            let cached = self
                .windows
                .iter()
                .position(|(start, bytes)| (*start..*start + bytes.len() as u64).contains(&pos));
            if let Some(index) = cached {
                self.windows.make_contiguous()[..=index].rotate_right(1);
            } else {
                if self
                    .deadline
                    .is_some_and(|limit| std::time::Instant::now() >= limit)
                {
                    return false;
                }
                let chunk = if output.len() <= 4096 {
                    65536
                } else {
                    1024 * 1024
                };
                let count = (self.size - pos).min(chunk) as usize;
                let bytes = (self.read)(pos, count);
                if bytes.len() != count {
                    return false;
                }
                if self.windows.len() == 8 {
                    self.windows.pop_back();
                }
                self.windows.push_front((pos, bytes));
            }
            let (start, data) = &self.windows[0];
            let index = (pos - start) as usize;
            let n = (output.len() - done).min(data.len() - index);
            output[done..done + n].copy_from_slice(&data[index..index + n]);
            done += n;
        }
        true
    }
}

/// libbluray 始终通过当前独占的 DiscStream 进入，返回值以完整的 2048 字节扇区计。
unsafe extern "C" fn remote_blocks(
    context: *mut c_void,
    buffer: *mut c_void,
    block: c_int,
    count: c_int,
) -> c_int {
    if context.is_null() || buffer.is_null() || block < 0 || !(1..=i32::MAX / 2048).contains(&count)
    {
        return -1;
    }
    // SAFETY: 调用者为 count 个扇区提供可写缓冲区，回调对象在 bd_close 返回前一直有效。
    let reader = unsafe { &mut *context.cast::<RemoteReader>() };
    let out = unsafe { std::slice::from_raw_parts_mut(buffer.cast::<u8>(), count as usize * 2048) };
    if reader.copy_at(block as u64 * 2048, out) {
        count
    } else {
        -1
    }
}

/// 保留独占的光盘句柄与回调的稳定描述符，关闭顺序保证库先释放。
pub(super) struct DiscStream {
    handle: NonNull<c_void>,
    _callback_fd: Option<Box<RawFd>>,
    file: Option<OwnedFd>,
    remote_reader: Option<Box<RemoteReader>>,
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
            _callback_fd: Some(callback_fd),
            file: Some(file),
            remote_reader: None,
        })
    }

    /// 独立打开远程镜像，普通流和菜单共用保护状态与扇区范围检查。
    fn remote(
        size: u64,
        deadline: Option<std::time::Instant>,
        read: impl Fn(u64, usize) -> Vec<u8> + Send + 'static,
    ) -> Result<Self, &'static str> {
        let mut source = Box::new(RemoteReader {
            size,
            read: Box::new(read),
            windows: VecDeque::new(),
            deadline,
        });
        let mut error = 0;
        let ptr = (&mut *source as *mut RemoteReader).cast();
        // SAFETY: 堆上回调对象的所有权随成功打开的光盘转移；失败时 C 层已完成关闭。
        let handle = unsafe { mp_bluray_open_remote(ptr, remote_blocks, &mut error) };
        Ok(Self {
            handle: NonNull::new(handle).ok_or(if error == 2 {
                "protected"
            } else {
                "unreadable"
            })?,
            _callback_fd: None,
            file: None,
            remote_reader: Some(source),
        })
    }

    /// 枚举相关标题，保留正片身份，并按实际时长显示其他列表。
    fn list(&mut self, is_directory: bool) -> Result<DiscReply, &'static str> {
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
            subtitles: if is_directory {
                sidecar_subtitles(self.file.as_ref().ok_or("unreadable")?)
            } else {
                Vec::new()
            },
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

/// 枚举盘根和一层字幕目录，不解析用户授权之外的路径。
fn sidecar_subtitles(root: &OwnedFd) -> Vec<SidecarSubtitle> {
    let roots = subtitle_entry_names(root);
    let mut subtitles = Vec::new();
    let mut remaining = MAX_SUBTITLE_TOTAL_BYTES;
    collect_sidecar_subtitles(root, &roots, &mut subtitles, &mut remaining);
    let directory_flags = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC;
    for name in roots {
        if subtitles.len() == MAX_SUBTITLES || remaining == 0 {
            break;
        }
        if SUBTITLE_FOLDERS.contains(&name.to_ascii_lowercase().as_str())
            && let Ok(directory) = openat(root, name.as_str(), directory_flags, Mode::empty())
        {
            let children = subtitle_entry_names(&directory);
            collect_sidecar_subtitles(&directory, &children, &mut subtitles, &mut remaining);
        }
    }
    subtitles
}

/// 只返回有限数量的稳定文件名，跳过隐藏项和无法作为字幕标签显示的路径。
fn subtitle_entry_names(directory: &OwnedFd) -> Vec<String> {
    let Ok(entries) = Dir::read_from(directory) else {
        return Vec::new();
    };
    let mut names: Vec<String> = entries
        .take(MAX_DIRECTORY_ENTRIES)
        .filter_map(Result::ok)
        .filter_map(|entry| {
            let name = entry.file_name().to_str().ok()?;
            (!name.starts_with('.')).then(|| name.to_owned())
        })
        .collect();
    names.sort_unstable();
    names
}

/// 通过目录描述符读取普通文件，校验单文件与本次扫描的总大小。
fn collect_sidecar_subtitles(
    directory: &OwnedFd,
    names: &[String],
    subtitles: &mut Vec<SidecarSubtitle>,
    remaining: &mut u64,
) {
    let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC;
    for name in names {
        if subtitles.len() == MAX_SUBTITLES || *remaining == 0 {
            return;
        }
        let Some(format) = Path::new(name).extension().and_then(|value| value.to_str()) else {
            continue;
        };
        let format = format.to_ascii_lowercase();
        if !SUBTITLE_EXTENSIONS.contains(&format.as_str()) {
            continue;
        }
        let Ok(fd) = openat(directory, name.as_str(), flags, Mode::empty()) else {
            continue;
        };
        let file = File::from(fd);
        let Ok(metadata) = file.metadata() else {
            continue;
        };
        let size = metadata.len();
        if !metadata.is_file() || !(1..=MAX_SUBTITLE_BYTES.min(*remaining)).contains(&size) {
            continue;
        }
        let mut data = Vec::with_capacity(size as usize);
        if file.take(size + 1).read_to_end(&mut data).is_ok() && data.len() == size as usize {
            *remaining -= size;
            subtitles.push(SidecarSubtitle {
                name: name.clone(),
                format,
                base64: STANDARD.encode(data),
            });
        }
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
            serde_json::to_string(&disc.list(is_directory)?).map_err(|_| "unavailable")
        }
    };
    run().unwrap_or_else(|code| {
        serde_json::to_string(&DiscReply::Failed { code })
            .unwrap_or_else(|_| r#"{"status":"failed","code":"unavailable"}"#.into())
    })
}

/// 兼容默认播放正片的调用方。
pub fn remote_bluray_json(
    size: u64,
    read: impl Fn(u64, usize) -> Vec<u8> + Send + 'static,
) -> String {
    remote_bluray_title_json(size, None, read)
}

/// 校验镜像中的播放列表编号。指定的标题消失时不能静默播放另一个标题。
fn selected_title(
    titles: &[Playlist],
    main: u32,
    selected: Option<u32>,
) -> Result<&Playlist, &'static str> {
    let id = selected.unwrap_or(main);
    titles
        .iter()
        .find(|p| p.id == id)
        .ok_or(if selected.is_some() {
            "invalid_title"
        } else {
            "no_titles"
        })
}

/// 为已授权的远程镜像打开原生流，选择前验证标题归属，只返回当前标题的章节和其余标题摘要。
pub fn remote_bluray_title_json(
    size: u64,
    playlist: Option<u32>,
    read: impl Fn(u64, usize) -> Vec<u8> + Send + 'static,
) -> String {
    if playlist.is_some_and(|id| id > 99_999) {
        return r#"{"status":"failed","code":"invalid_title"}"#.to_owned();
    }
    let open = || -> Result<String, &'static str> {
        let mut disc = DiscStream::remote(size, None, read)?;
        let DiscReply::Listed {
            playlists,
            main_playlist_id,
            ..
        } = disc.list(false)?
        else {
            return Err("no_titles");
        };
        let selected = selected_title(&playlists, main_playlist_id, playlist)?;
        let length = disc.select(selected.id)?;
        let titles: Vec<_> = playlists
            .iter()
            .map(|item| serde_json::json!({"id": item.id, "durationMs": item.duration_ms}))
            .collect();
        let runtime = playback_runtime().as_ref().map_err(|_| "unavailable")?;
        let stream = runtime
            .block_on(stream::open_bluray(disc, length))
            .map_err(|_| "unavailable")?;
        Ok(serde_json::json!({
            "stream": stream, "playlist": selected, "mainPlaylistID": main_playlist_id, "playlists": titles,
        }).to_string())
    };
    open().unwrap_or_else(|code| serde_json::json!({"status":"failed","code":code}).to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::os::unix::fs::symlink;

    /// 元数据跳读不应清掉视频缓存，跨 32 位边界的偏移仍须准确。
    #[test]
    fn remote_reader_reuses_disjoint_ranges() {
        let calls = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let count = calls.clone();
        let mut reader = RemoteReader {
            size: 90_470_000_000,
            read: Box::new(move |offset, length| {
                count.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                vec![(offset >> 32) as u8; length]
            }),
            windows: VecDeque::new(),
            deadline: None,
        };
        let mut bytes = [0; 2048];
        for offset in [0, 1_u64 << 33, 2048, (1_u64 << 33) + 2048] {
            assert!(reader.copy_at(offset, &mut bytes));
            assert_eq!(bytes[0], (offset >> 32) as u8);
        }
        assert_eq!(calls.load(std::sync::atomic::Ordering::Relaxed), 2);
        for i in 1..=10 {
            assert!(reader.copy_at(i * 65536, &mut bytes));
        }
        assert_eq!(reader.windows.len(), 8);
    }

    /// 测试盘根和字幕目录，拒绝越界链接、深层目录、空文件和超限文件。
    #[test]
    fn collects_only_bounded_subtitles_inside_selected_disc() {
        let root = tempfile::tempdir().unwrap();
        let disc = root.path().join("disc");
        let subs = disc.join("字幕");
        fs::create_dir_all(subs.join("nested")).unwrap();
        let outside = root.path().join("outside");
        fs::create_dir(&outside).unwrap();
        fs::write(outside.join("outside.srt"), b"outside").unwrap();
        fs::write(disc.join("episode.SRT"), b"subtitle").unwrap();
        fs::write(subs.join("繁體.ass"), b"\xfe\xff").unwrap();
        fs::write(subs.join("empty.vtt"), b"").unwrap();
        fs::write(subs.join("preview.txt"), b"ignored").unwrap();
        fs::write(subs.join("nested").join("hidden.ssa"), b"ignored").unwrap();
        File::create(subs.join("oversize.vtt"))
            .unwrap()
            .set_len(MAX_SUBTITLE_BYTES + 1)
            .unwrap();
        symlink(outside.join("outside.srt"), disc.join("alias.srt")).unwrap();
        symlink(outside, disc.join("subs")).unwrap();
        let file = File::open(disc).unwrap().into();
        let result = sidecar_subtitles(&file);
        assert_eq!(result.len(), 2);
        assert_eq!(result[0].name, "episode.SRT");
        assert_eq!(result[0].format, "srt");
        assert_eq!(STANDARD.decode(&result[0].base64).unwrap(), b"subtitle");
        assert_eq!(result[1].name, "繁體.ass");
        assert_eq!(STANDARD.decode(&result[1].base64).unwrap(), b"\xfe\xff");
    }
}
