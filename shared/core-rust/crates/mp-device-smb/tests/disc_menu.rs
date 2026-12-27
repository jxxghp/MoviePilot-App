//! 通过磁盘和远程扇区回调驱动真实 HDMV 指令及 IG 图层。
#![cfg(feature = "bluray")]

use base64::{Engine as _, engine::general_purpose::STANDARD};
use mp_device_smb::{disc_menu_key, local_disc_menu, remote_disc_menu};
use serde_json::Value;
use std::io::Write;
use std::path::Path;
use std::process::Command;
use std::sync::Arc;

/// 只在内存中拼装仓库的自制、未加密测试盘。
fn image() -> Arc<[u8]> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/hdmv_fixture.py");
    let result = Command::new("python3").arg(path).output().unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    result.stdout.into()
}

/// 解析 ArkTS 端实际接收的 JSON 回执。
fn reply(data: String) -> Value {
    serde_json::from_str(&data).unwrap()
}

/// 读取两个按钮中心点并核对完整图层的像素数，避免只依赖非空回执。
fn colors(frame: &Value) -> [[u8; 4]; 2] {
    assert_eq!(frame["status"], "menu");
    assert_eq!(frame["width"], 1280);
    assert_eq!(frame["height"], 720);
    let bytes = STANDARD.decode(frame["pixels"].as_str().unwrap()).unwrap();
    assert_eq!(bytes.len() % 6, 0);
    let mut result = [[0u8; 4]; 2];
    let mut offset = 0;
    for chunk in bytes.chunks_exact(6) {
        let len = u16::from_le_bytes([chunk[0], chunk[1]]) as usize;
        assert_ne!(len, 0);
        for (index, x) in [340, 840].into_iter().enumerate() {
            if (offset..offset + len).contains(&(370 * 1280 + x)) {
                result[index].copy_from_slice(&chunk[2..]);
            }
        }
        offset += len;
    }
    assert_eq!(offset, 1280 * 720);
    assert_ne!(result[0], result[1]);
    assert!(result.iter().all(|pixel| pixel[3] == 255));
    result
}

/// 通过只读的原始扇区接口准备一张菜单盘。
fn remote(data: Arc<[u8]>) -> Value {
    reply(remote_disc_menu(data.len() as u64, move |pos, count| {
        data[pos as usize..pos as usize + count].to_vec()
    }))
}

/// 按键改变实际高亮并进入主片；触摸关闭及两张同时打开的光盘之间互不影响。
#[test]
fn navigate_and_release() {
    let data = image();
    let first = remote(Arc::clone(&data));
    let session = first["session"].as_str().unwrap();
    let left = colors(&first);
    let mut file = tempfile::tempfile().unwrap();
    file.write_all(&data).unwrap();
    let second = reply(local_disc_menu(Some(file.into()), false));
    let token = second["session"].as_str().unwrap();
    assert_ne!(session, token);
    assert_eq!(colors(&second), left);
    let right = reply(disc_menu_key(session, "right", 0, 0));
    assert_eq!(colors(&right), [left[1], left[0]]);
    assert_eq!(colors(&reply(disc_menu_key(session, "left", 0, 0))), left);
    assert_eq!(colors(&reply(disc_menu_key(session, "top", 0, 0))), left);
    let movie = reply(disc_menu_key(session, "enter", 0, 0));
    assert_eq!(movie["status"], "title");
    assert_eq!(movie["playlist"], 0);
    assert_eq!(
        reply(disc_menu_key(session, "enter", 0, 0))["code"],
        "expired"
    );
    assert_eq!(colors(&reply(disc_menu_key(token, "click", 20, 20))), left);
    let movie = reply(disc_menu_key(token, "click", 820, 362));
    assert_eq!(movie["playlist"], 0);
    assert_eq!(
        reply(disc_menu_key(token, "enter", 0, 0))["code"],
        "expired"
    );
    let third = remote(data);
    let id = third["session"].as_str().unwrap();
    for _ in 0..2 {
        assert_eq!(reply(disc_menu_key(id, "close", 0, 0))["status"], "closed");
    }
    assert_eq!(reply(disc_menu_key(id, "left", 0, 0))["code"], "expired");
}

/// 不含 IG 的普通蓝光和截断的网络读盘不得产生空白菜单会话。
#[test]
fn missing_plane_falls_back() {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../apple/MoviePilotNativeCapabilityTests/TwoClips.iso.gz");
    let result = Command::new("gzip").arg("-dc").arg(path).output().unwrap();
    assert!(result.status.success());
    let missing = remote(result.stdout.into());
    assert_eq!(missing["status"], "failed");
    assert!(missing.get("session").is_none());
    assert_eq!(
        reply(remote_disc_menu(5_000_000, |_, _| Vec::new()))["status"],
        "failed"
    );
}
