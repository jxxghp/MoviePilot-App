//! 只读取当前播放源的轨道目录，不创建第二个播放会话。

use serde_json::json;
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::os::fd::AsRawFd;

#[link(name = "native_media_avsource")]
#[link(name = "native_media_codecbase")]
#[link(name = "native_media_core")]
unsafe extern "C" {
    /// 用正在播放的 URL 创建轨道查询源。
    fn OH_AVSource_CreateWithURI(uri: *mut c_char) -> *mut c_void;
    /// 用单独持有的只读文件描述符查询轨道。
    fn OH_AVSource_CreateWithFD(fd: c_int, offset: i64, size: i64) -> *mut c_void;
    /// 读取包含轨道总数的容器格式。
    fn OH_AVSource_GetSourceFormat(source: *mut c_void) -> *mut c_void;
    /// 按原始序号查询轨道格式。
    fn OH_AVSource_GetTrackFormat(source: *mut c_void, index: u32) -> *mut c_void;
    /// 释放媒体源。
    fn OH_AVSource_Destroy(source: *mut c_void) -> c_int;
    /// 释放调用方持有的格式对象。
    fn OH_AVFormat_Destroy(format: *mut c_void);
    /// 读取整数类型的轨道属性。
    fn OH_AVFormat_GetIntValue(format: *mut c_void, key: *const c_char, out: *mut c_int) -> bool;
    /// 借用格式对象内的字符串，调用者须及时复制。
    fn OH_AVFormat_GetStringValue(
        format: *mut c_void,
        key: *const c_char,
        out: *mut *const c_char,
    ) -> bool;
    static OH_MD_KEY_TRACK_COUNT: *const c_char;
    static OH_MD_KEY_TRACK_TYPE: *const c_char;
    static OH_MD_KEY_CODEC_MIME: *const c_char;
    static OH_MD_KEY_LANGUAGE: *const c_char;
    static OH_MD_KEY_TITLE: *const c_char;
}

/// 独占一次元数据查询，所有格式在来源之前释放。
struct Source(*mut c_void);
impl Drop for Source {
    /// 释放元数据来源，文件描述符仍由打开方保管。
    fn drop(&mut self) {
        unsafe {
            OH_AVSource_Destroy(self.0);
        }
    }
}

/// 拥有一条轨道或文件头的格式信息。
struct Format(*mut c_void);
impl Drop for Format {
    /// 释放系统格式对象。
    fn drop(&mut self) {
        unsafe {
            OH_AVFormat_Destroy(self.0);
        }
    }
}
impl Format {
    /// 缺失的整数不应被当成索引为零的音轨。
    fn number(&self, key: *const c_char) -> Option<i32> {
        let mut value = 0;
        unsafe { OH_AVFormat_GetIntValue(self.0, key, &mut value) }.then_some(value)
    }
    /// 字符串由格式对象托管，返回独立副本。
    fn text(&self, key: *const c_char) -> String {
        let mut value = std::ptr::null();
        if unsafe { OH_AVFormat_GetStringValue(self.0, key, &mut value) } && !value.is_null() {
            unsafe { CStr::from_ptr(value) }
                .to_string_lossy()
                .into_owned()
        } else {
            String::new()
        }
    }
}

/// 保留视频在内的原始流序号，供 IJK 切换音轨和字幕。
pub fn inspect(url: &str, file: Option<std::fs::File>) -> Option<String> {
    let raw = if let Some(file) = file.as_ref() {
        let size = i64::try_from(file.metadata().ok()?.len()).ok()?;
        unsafe { OH_AVSource_CreateWithFD(file.as_raw_fd(), 0, size) }
    } else {
        if !(url.starts_with("http://") || url.starts_with("https://")) {
            return None;
        }
        let mut address = CString::new(url).ok()?.into_bytes_with_nul();
        unsafe { OH_AVSource_CreateWithURI(address.as_mut_ptr().cast()) }
    };
    if raw.is_null() {
        return None;
    }
    let source = Source(raw);
    let head = unsafe { OH_AVSource_GetSourceFormat(source.0) };
    if head.is_null() {
        return None;
    }
    let count = Format(head).number(unsafe { OH_MD_KEY_TRACK_COUNT })?;
    let mut tracks = Vec::new();
    for index in 0..count.clamp(0, 256) {
        let ptr = unsafe { OH_AVSource_GetTrackFormat(source.0, index as u32) };
        if ptr.is_null() {
            continue;
        }
        let track = Format(ptr);
        let kind = match track.number(unsafe { OH_MD_KEY_TRACK_TYPE }) {
            Some(0) => "audio",
            Some(2) => "subtitle",
            _ => continue,
        };
        tracks.push(json!({
            "index": index, "type": kind,
            "codec_name": track.text(unsafe { OH_MD_KEY_CODEC_MIME }),
            "language": track.text(unsafe { OH_MD_KEY_LANGUAGE }),
            "track_name": track.text(unsafe { OH_MD_KEY_TITLE }),
        }));
    }
    serde_json::to_string(&tracks).ok()
}
