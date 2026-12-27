"""在 TwoClips 的副本中加入两个 HDMV 按钮和独立的菜单播放列表。"""

from pathlib import Path
from struct import pack
import binascii
import gzip
import sys

source = (
    Path(__file__).resolve().parents[5]
    / "apple/MoviePilotNativeCapabilityTests/TwoClips.iso.gz"
)
buf = bytearray(gzip.decompress(source.read_bytes()))
assert len(buf) == 2621440 and buf[765 * 2048 : 765 * 2048 + 8] == b"MPLS0200"
S = 2048


def tag(at):
    """更新测试镜像 UDF 目录的长度校验。"""
    n = int.from_bytes(buf[at + 10 : at + 12], "little")
    buf[at + 8 : at + 10] = pack("<H", binascii.crc_hqx(buf[at + 16 : at + 16 + n], 0))
    buf[at + 4] = 0
    buf[at + 4] = sum(buf[at : at + 16]) & 255


# 原始 UDF 的第 355 扇区为播放列表目录，复用原备份列表的扇区。
base = 355 * S
for i in [56, 64, 216]:
    buf[base + i : base + i + 4] = pack("<I", 144)
tag(base)
base += S
buf[base + 92 : base + 144] = buf[base + 40 : base + 92]
base += 92
buf[base + 43] = 49
buf[base + 24 : base + 28] = pack("<I", 28)
buf[base + 32 : base + 36] = pack("<I", 42)
tag(base)


def u16(n):
    """按盘面大端编码短数字。"""
    return pack(">H", n)


def u24(n):
    """按图形段格式写入三字节长度。"""
    return n.to_bytes(3, "big")


def u32(n):
    """按盘面大端编码长数字。"""
    return pack(">I", n)


def cmd(op, arg):
    """HDMV 的单操作数命令。"""
    return u32(op) + u32(arg) + u32(0)


# 将首次播放和顶层菜单指向独立菜单列表，标题一仍播放正片。
for blk in [758, 759]:
    a = blk * S
    m = u32(0) + u16(3)
    for i in [0, 1, 1]:
        m += u16(0) + u16(1) + cmd(0x22800000, i)
    buf[a + 40 : a + 44 + len(m)] = u32(len(m)) + m
# 仅菜单播放列表声明额外的交互图形轨道，其 PID 为 0x1400。
pl = bytearray(buf[765 * S : 765 * S + 266])
pl[12:16] = u32(166)
pl[58:62] = u32(104)
pl[64:66] = u16(1)
pl[68:70] = u16(96)
pl[102:104] = u16(62)
pl[109] = 1
pl[150:166] = bytes.fromhex("090114000000000000000591656e6700")
pl[166:172] = u32(2) + u16(0)
pl[172:] = bytes(94)
buf[765 * S : 765 * S + 266] = pl


def button(n):
    """可左右移动的两枚按钮，激活右按钮播放正片。"""
    bits = u16(n) + u16(0xFFFF) + bytes([0]) + u16(300 if n == 1 else 800) + u16(350)
    bits += (
        u16(n) * 2
        + u16(1)
        + u16(2)
        + u16(1) * 2
        + bytes([0, 255])
        + u16(2) * 2
        + bytes([0, 255])
        + u16(2) * 2
    )
    return u16(n) + bytes([1]) + bits + u16(1) + cmd(0x21810000, 1)


page = (
    bytes(2 + 8 + 4 + 1) + u16(1) + u16(65535) + bytes([0, 2]) + button(1) + button(2)
)
ic = bytes([128, 0, 0, 0, 1]) + page
ics = u16(1280) + u16(720) + bytes([0x20, 0, 1, 0x80, 0xC0]) + u24(len(ic)) + ic


def obj(idx):
    """两个纯色、无音频内容的矩形按钮图形。"""
    rle = bytes([0, 0xC0, 160, idx, 0, 0]) * 54
    return u16(idx) + bytes([0, 0xC0]) + u24(4 + len(rle)) + u16(160) + u16(54) + rle


def segment(kind, body):
    """一个图形段装入一个独立的 PES。"""
    global counter
    p = bytes([kind]) + u16(len(body)) + body
    pts = 606 * 90000
    stamp = (
        bytes([0x21 | ((pts >> 29) & 14)])
        + u16(((pts >> 14) & 65534) | 1)
        + u16(((pts << 1) & 65534) | 1)
    )
    pes = (
        bytes.fromhex("000001bd") + u16(8 + len(p)) + bytes([0x84, 0x80, 5]) + stamp + p
    )
    first = True
    while pes:
        size = min(len(pes), 184)
        need = 184 - size
        ts = bytes(
            [
                0x47,
                0x54 if first else 0x14,
                0,
                (0x30 if need else 0x10) | (counter & 15),
            ]
        )
        if need:
            ts += bytes([need - 1]) + bytes(need - 1)
        ts += pes[:size]
        assert len(ts) == 188
        start = 576 * S + (1093 + counter) * 192 + 4
        assert (
            buf[start] == 0x47 and buf[start + 1] & 31 == 31 and buf[start + 2] == 255
        )
        buf[start : start + 188] = ts
        counter += 1
        first = False
        pes = pes[size:]


counter = 0
segment(0x18, ics)
segment(0x14, bytes([0, 0, 1, 90, 128, 128, 255, 2, 192, 72, 88, 255]))
segment(0x15, obj(1))
segment(0x15, obj(2))
segment(0x80, b"")
assert counter < 27
sys.stdout.buffer.write(buf)
