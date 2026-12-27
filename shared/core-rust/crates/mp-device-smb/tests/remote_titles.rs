//! 从已有的未加密合成测试盘构造双标题镜像，使用真实扇区回调和 HTTP 回环流验收。
#![cfg(feature = "bluray")]

use mp_device_smb::{handle_json, remote_bluray_json, remote_bluray_title_json};
use serde_json::{Value, json};
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::path::Path;
use std::process::Command;
use std::sync::Arc;
use std::time::{Duration, Instant};
use url::Url;

const SECTOR: usize = 2048;
const CLIP1: usize = 576 * SECTOR;
const CLIP2: usize = 681 * SECTOR;
const CLIP_END: usize = 756 * SECTOR;

/// 更新测试镜像中发生改动的 UDF 描述符校验字节。
fn refresh_tag(tag: &mut [u8]) {
    let len = u16::from_le_bytes([tag[10], tag[11]]) as usize;
    let mut crc = 0_u16;
    for &byte in &tag[16..16 + len] {
        crc ^= u16::from(byte) << 8;
        for _ in 0..8 {
            crc = (crc << 1) ^ if crc & 0x8000 != 0 { 0x1021 } else { 0 };
        }
    }
    tag[8..10].copy_from_slice(&crc.to_le_bytes());
    tag[4] = 0;
    tag[4] = tag[..16].iter().copied().fold(0, u8::wrapping_add);
}

/// TwoClips 固定布局。复用备份列表的空间，仅在内存中为第二段生成独立标题。
fn two_titles() -> Arc<[u8]> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../apple/MoviePilotNativeCapabilityTests/TwoClips.iso.gz");
    let output = Command::new("gzip").arg("-dc").arg(path).output().unwrap();
    assert!(output.status.success());
    let mut image = output.stdout;
    // 主播放列表目录第 35 个元数据块，原有父目录项 40 字节、文件项 52 字节。
    let directory = &mut image[(320 + 35) * SECTOR..];
    assert_eq!(&directory[56..60], &92_u32.to_le_bytes());
    for field in [56, 64, 216] {
        directory[field..field + 4].copy_from_slice(&144_u32.to_le_bytes());
    }
    refresh_tag(directory);
    let entries = &mut directory[SECTOR..];
    assert_eq!(&entries[79..89], b"00000.mpls");
    entries.copy_within(40..92, 92);
    let entry = &mut entries[92..144];
    entry[43] = b'1';
    entry[24..28].copy_from_slice(&28_u32.to_le_bytes());
    entry[32..36].copy_from_slice(&42_u32.to_le_bytes());
    refresh_tag(entry);

    // MPLS 播放项每条 82 字节，保留第二段并将对应章节调整为第一条目的时间轴。
    let playlist = &mut image[765 * SECTOR..][..266];
    assert_eq!(&playlist[..8], b"MPLS0200");
    assert_eq!(&playlist[152..161], b"00001M2TS");
    playlist.copy_within(150..232, 68);
    playlist[80] = 1;
    playlist[58..62].copy_from_slice(&88_u32.to_be_bytes());
    playlist[64..66].copy_from_slice(&1_u16.to_be_bytes());
    playlist[12..16].copy_from_slice(&150_u32.to_be_bytes());
    playlist[150..154].copy_from_slice(&16_u32.to_be_bytes());
    playlist[154..156].copy_from_slice(&1_u16.to_be_bytes());
    playlist.copy_within(252..266, 156);
    playlist[158..160].copy_from_slice(&0_u16.to_be_bytes());
    playlist[170..].fill(0);
    image.into()
}

/// 只从本次测试的合成盘读取指定区间，默认请求走原来的公开接口。
fn open(image: &Arc<[u8]>, selection: Option<u32>) -> Value {
    let data = Arc::clone(image);
    let read = move |offset: u64, count: usize| {
        let start = offset as usize;
        data.get(start..start.saturating_add(count))
            .unwrap_or_default()
            .to_vec()
    };
    let size = image.len() as u64;
    let reply = match selection {
        Some(id) => remote_bluray_title_json(size, Some(id), read),
        None => remote_bluray_json(size, read),
    };
    serde_json::from_str(&reply).unwrap()
}

/// 将回环 URL 限定到本机再建立连接。
fn endpoint(url: &Url) -> SocketAddr {
    assert_eq!(url.host_str(), Some("127.0.0.1"));
    ([127, 0, 0, 1], url.port().unwrap()).into()
}

/// 校验 HTTP 206、实际区间、完整文件长度及合成片源原始字节。
fn assert_range(url: &Url, expected: &[u8], offset: usize, count: usize) {
    let timeout = Duration::from_secs(5);
    let mut stream = TcpStream::connect_timeout(&endpoint(url), timeout).unwrap();
    stream.set_read_timeout(Some(timeout)).unwrap();
    let end = offset + count - 1;
    write!(
        stream,
        "GET {} HTTP/1.1\r\nHost: {}\r\nRange: bytes={offset}-{end}\r\nConnection: close\r\n\r\n",
        url.path(),
        url.authority()
    )
    .unwrap();
    let mut bytes = Vec::new();
    stream.read_to_end(&mut bytes).unwrap();
    let boundary = bytes
        .windows(4)
        .position(|part| part == b"\r\n\r\n")
        .unwrap();
    let header = String::from_utf8_lossy(&bytes[..boundary]).to_lowercase();
    assert!(header.starts_with("http/1.1 206 "), "未返回 HTTP 206");
    assert!(
        header.contains(&format!(
            "content-range: bytes {offset}-{end}/{}",
            expected.len()
        )),
        "Content-Range 未与当前标题和请求范围对齐"
    );
    assert_eq!(bytes.len() - boundary - 4, count);
    // libbluray 在片段边缘可能把范围外的包改为填充 PID，实际载荷和其它字节仍须相同。
    let actual = &mut bytes[boundary + 4..];
    if offset.is_multiple_of(192) {
        for (i, packet) in actual.chunks_exact_mut(192).enumerate() {
            if packet[4] == 0x47 && packet[5] & 0x1f == 0x1f && packet[6] == 0xff {
                let index = offset + 192 * i + 5;
                packet[5] = (packet[5] & 0xe0) | (expected[index] & 0x1f);
                packet[6] = expected[index + 1];
            }
        }
    }
    assert!(
        actual == &expected[offset..=end],
        "读取的媒体字节与选中标题不符"
    );
}

/// 等待异步释放完成，关闭后的原地址不能继续监听。
fn close(reply: &Value, url: &Url) {
    let request = json!({"operation":"close","token":reply["stream"]["token"]});
    let response: Value = serde_json::from_str(&handle_json(&request.to_string())).unwrap();
    assert_eq!(response["status"], "closed");
    let deadline = Instant::now() + Duration::from_secs(3);
    while TcpStream::connect_timeout(&endpoint(url), Duration::from_millis(100)).is_ok() {
        assert!(Instant::now() < deadline, "关闭后回环端口仍在监听");
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// 正片跨两个片段，附加标题从第二段起播。验证选择、跨边界拖动、向前回退和流独立关闭。
#[test]
fn remote_iso_preserves_the_requested_timeline() {
    let disc = two_titles();
    let main = open(&disc, None);
    assert_eq!(main["mainPlaylistID"], 0);
    assert_eq!(
        main["playlist"],
        json!({"id":0, "durationMs":12000, "chapterPositionsMs":[4000,8000]})
    );
    assert_eq!(
        main["playlists"],
        json!([{"id":0,"durationMs":12000},{"id":1,"durationMs":5000}])
    );
    let main_url = Url::parse(main["stream"]["url"].as_str().unwrap()).unwrap();
    assert_range(&main_url, &disc[CLIP1..CLIP_END], 0, CLIP_END - CLIP1);
    assert_range(&main_url, &disc[CLIP1..CLIP_END], CLIP2 - CLIP1 - 192, 384);
    let extra = open(&disc, Some(1));
    assert_eq!(extra["mainPlaylistID"], 0);
    assert_eq!(
        extra["playlist"],
        json!({"id":1, "durationMs":5000, "chapterPositionsMs":[1000]})
    );
    let extra_url = Url::parse(extra["stream"]["url"].as_str().unwrap()).unwrap();
    assert!(main_url != extra_url, "独立标题不能共用播放地址");
    close(&main, &main_url);
    let expected = &disc[CLIP2..CLIP_END];
    assert_ne!(&disc[CLIP1..CLIP1 + 256], &expected[..256]);
    assert_range(&extra_url, expected, 0, expected.len());
    assert_range(&extra_url, expected, expected.len() - 500, 500);
    assert_range(&extra_url, expected, 123, 422);
    close(&extra, &extra_url);
}

/// 不存在和越界的标题必须明确拒绝，不分配正片回环地址。
#[test]
fn remote_iso_rejects_unknown_title() {
    let image = two_titles();
    for id in [2, 100000] {
        let response = open(&image, Some(id));
        assert!(
            response == json!({"status":"failed","code":"invalid_title"}),
            "无效标题未被拒绝或意外返回播放信息"
        );
    }
}
