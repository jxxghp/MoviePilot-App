//! 原生 HDMV 会话独占一个光盘和 IG 平面。播放中的环回流不参与菜单定位。
use super::{DiscReply, DiscStream, STANDARD, playback_runtime};
use base64::Engine as _;
use serde_json::json;
use std::collections::HashMap;
use std::ffi::{c_int, c_void};
use std::os::fd::OwnedFd;
use std::ptr::NonNull;
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant};
use uuid::Uuid;

unsafe extern "C" {
    fn mp_disc_menu_start(disc: *mut c_void) -> *mut c_void;
    fn mp_disc_menu_close(menu: *mut c_void);
    fn mp_disc_menu_step(
        menu: *mut c_void,
        key: c_int,
        x: c_int,
        y: c_int,
        playlist: *mut u32,
    ) -> c_int;
    fn mp_disc_menu_frame(menu: *mut c_void, width: *mut u32, height: *mut u32) -> *const u32;
}

/// 保证注销回调后再释放文件描述符或远程读盘闭包。
struct Navigation {
    handle: NonNull<c_void>,
    disc: DiscStream,
    titles: Vec<u32>,
}

// SAFETY: 同一时间只有一个后台任务能访问光盘和它的同步图形回调。
unsafe impl Send for Navigation {}

impl Drop for Navigation {
    /// 先取消图层回调，底层光盘由字段自动析构。
    fn drop(&mut self) {
        unsafe { mp_disc_menu_close(self.handle.as_ptr()) };
    }
}

/// 与界面绑定的独立导航状态，超时回收不占用播放读锁。
struct Session {
    menu: Mutex<Navigation>,
    last: Instant,
}

static MENUS: LazyLock<Mutex<HashMap<String, Arc<Session>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
// 每个操作最多发起八秒的网络读取，单次回调另有六秒超时；保持在界面十五秒超时以内。
const FETCH_WINDOW: Duration = Duration::from_secs(8);
const INACTIVITY: Duration = Duration::from_secs(180);

/// 压缩透明区与同色区。每组六个字节，依次为小端长度、红、绿、蓝、透明度。
fn encode(pixels: &[u32]) -> Option<String> {
    let mut encoded = Vec::new();
    let mut begin = 0;
    let mut visible = false;
    while begin < pixels.len() {
        let color = pixels[begin];
        visible |= color >> 24 != 0;
        let mut end = begin + 1;
        let limit = (begin + u16::MAX as usize).min(pixels.len());
        while end < limit && pixels[end] == color {
            end += 1;
        }
        if encoded.len() + 6 > 4 * 1024 * 1024 {
            return None;
        }
        encoded.extend_from_slice(&((end - begin) as u16).to_le_bytes());
        encoded.extend_from_slice(&color.to_le_bytes());
        begin = end;
    }
    visible.then(|| STANDARD.encode(encoded))
}

/// ArkTS 仅能获得图层或通过当前盘标题列表校验的播放列表编号。
enum Reply {
    Frame(String),
    Title(u32),
}

impl Navigation {
    /// 取得一次按键操作后的画面。空白画面或无法辨认的目标由上层回退到标题列表。
    fn step(&mut self, session: &str, key: i32, x: i32, y: i32) -> Option<Reply> {
        if key != 0
            && let Some(reader) = self.disc.remote_reader.as_mut()
        {
            reader.deadline = Some(Instant::now() + FETCH_WINDOW);
        }
        let mut playlist = 0;
        let handle = self.handle.as_ptr();
        match unsafe { mp_disc_menu_step(handle, key, x, y, &mut playlist) } {
            1 if self.titles.contains(&playlist) => return Some(Reply::Title(playlist)),
            0 => {}
            _ => return None,
        }
        let (mut width, mut height) = (0, 0);
        let ptr = unsafe { mp_disc_menu_frame(handle, &mut width, &mut height) };
        if ptr.is_null() || !(1..=1920).contains(&width) || !(1..=1080).contains(&height) {
            return None;
        }
        // SAFETY: 图层分配及大小均在 C 回调中校验，持有独占借用直至压缩完成。
        let pixels = unsafe { std::slice::from_raw_parts(ptr, (width * height) as usize) };
        Some(Reply::Frame(
            json!({"status":"menu","session":session,"width":width,
            "height":height,"pixels":encode(pixels)?})
            .to_string(),
        ))
    }
}

/// 只向客户端报告固定错误码，不传递上游地址与文件路径。
fn failed(code: &str) -> String {
    json!({"status":"failed","code":code}).to_string()
}

/// 即便应用退入后台未回送 close，也在有限时间内释放镜像读取回调。
async fn expire(id: String) {
    loop {
        tokio::time::sleep(INACTIVITY).await;
        let Ok(mut menus) = MENUS.lock() else { return };
        let Some(current) = menus.get(&id) else {
            return;
        };
        if current.last.elapsed() >= INACTIVITY {
            let removed = menus.remove(&id);
            drop(menus);
            drop(removed);
            return;
        }
    }
}

/// 只在成功取得可见菜单后注册实例，避免不支持菜单的光盘占用连接。
fn start(open: Result<DiscStream, &'static str>) -> String {
    let mut disc = match open {
        Ok(disc) => disc,
        Err(code) => return failed(code),
    };
    let Ok(DiscReply::Listed { playlists, .. }) = disc.list(false) else {
        return failed("no_titles");
    };
    let Some(handle) = NonNull::new(unsafe { mp_disc_menu_start(disc.handle.as_ptr()) }) else {
        return failed("no_menu");
    };
    let mut menu = Navigation {
        handle,
        disc,
        titles: playlists.into_iter().map(|item| item.id).collect(),
    };
    let id = Uuid::new_v4().simple().to_string();
    let Some(Reply::Frame(reply)) = menu.step(&id, 0, 0, 0) else {
        return failed("no_graphics");
    };
    let Ok(runtime) = playback_runtime() else {
        return failed("unavailable");
    };
    let Ok(mut menus) = MENUS.lock() else {
        return failed("unavailable");
    };
    if menus.len() >= 2 {
        return failed("busy");
    }
    menus.insert(
        id.clone(),
        Arc::new(Session {
            menu: Mutex::new(menu),
            last: Instant::now(),
        }),
    );
    runtime.spawn(expire(id));
    reply
}

/// 在系统选择器授权的目录或镜像上启动独立导航。
pub fn local_disc_menu(file: Option<OwnedFd>, is_directory: bool) -> String {
    start(
        file.ok_or("unreadable")
            .and_then(|fd| DiscStream::open(fd, is_directory)),
    )
}

/// 使用现有的只读区间回调，不将网络地址与令牌交给导航虚拟机。
pub fn remote_disc_menu(
    size: u64,
    read: impl Fn(u64, usize) -> Vec<u8> + Send + 'static,
) -> String {
    start(DiscStream::remote(
        size,
        Some(Instant::now() + FETCH_WINDOW),
        read,
    ))
}

/// 分发白名单按键与触摸坐标，退出、出错或进入影片后移除会话。
pub fn disc_menu_key(session: &str, key: &str, x: i32, y: i32) -> String {
    let active = {
        let Ok(mut menus) = MENUS.lock() else {
            return failed("unavailable");
        };
        if key == "close" {
            let removed = menus.remove(session);
            drop(menus);
            drop(removed);
            return r#"{"status":"closed"}"#.to_string();
        }
        let Some(current) = menus.get_mut(session) else {
            return failed("expired");
        };
        if let Some(entry) = Arc::get_mut(current) {
            entry.last = Instant::now();
        }
        Arc::clone(current)
    };
    let key = match key {
        "up" => 12,
        "down" => 13,
        "left" => 14,
        "right" => 15,
        "enter" => 16,
        "click" => 17,
        "top" => 10,
        _ => -1,
    };
    let reply = if key < 0 {
        None
    } else {
        active
            .menu
            .lock()
            .ok()
            .and_then(|mut menu| menu.step(session, key, x, y))
    };
    let Ok(mut menus) = MENUS.lock() else {
        return failed("unavailable");
    };
    if !menus.contains_key(session) {
        return failed("expired");
    }
    if let Some(Reply::Frame(frame)) = reply {
        return frame;
    }
    menus.remove(session);
    match reply {
        Some(Reply::Title(id)) => json!({"status":"title","playlist":id}).to_string(),
        _ => failed("navigation"),
    }
}
