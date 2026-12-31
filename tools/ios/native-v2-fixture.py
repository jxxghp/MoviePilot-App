#!/usr/bin/env python3
"""仅提供回环 API 的原生入口夹具；不提供前端、脚本或真实账号数据。"""

import argparse
import base64
import hashlib
from collections import Counter
from datetime import date, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import threading
import time
import zlib
import uuid
from urllib.parse import parse_qs, unquote, urlencode, urlsplit


def agent_audio_fixture():
    """生成十秒低音量方波，验证播放器可持续播放并可手动停止。"""
    pcm = (b"\x81" * 16 + b"\x7f" * 16) * 2500
    return struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", len(pcm) + 36, b"WAVE", b"fmt ", 16,
                       1, 1, 8000, 8000, 1, 8, b"data", len(pcm)) + pcm


def agent_document_fixtures():
    """返回可由系统预览和分享的合成附件。"""
    return {
        "picture": ("image", "示例图片.png", "image/png", base64.b64decode(
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")),
        "document": ("file", "示例文档.txt", "text/plain", b"MoviePilot synthetic attachment\n"),
    }


def agent_history_fixture(rich=False, choice=False, traditional=False, nullable_choice=False):
    """创建独立、完整的后端历史，特殊模式额外保留待替换的附件和选择元数据。"""
    content = "推荐观看《合成电影 101》，评分 8.4。"
    assistant = {
        "id": "m2", "role": "assistant", "createdAt": 1000.5, "status": "done",
        "content": content,
        "tools": [{"id": "tool-history", "tool_name": "search", "message": "已检索 TMDB 评分", "status": "done"}],
        "segments": [{"type": "tool", "toolIndex": 0}, {"type": "text", "content": content}],
        "attachments": [], "choices": [],
    }
    if rich:
        assistant.update({
            "attachments": [{"kind": "file", "url": "message/agent/file/old-fixture",
                             "name": "旧附件.txt", "mime_type": "text/plain", "size": 3,
                             "sha256": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}],
            "choice_selection": {"choice_id": "previous-choice", "selected_label": "原选择"},
            "steering_message_id": "steering-history",
        })
    if choice:
        assistant["choices"] = [{
            "id": "agent-choice-fixture", "title": "合成选择卡", "prompt": "请选择合成后续操作",
            "buttons": [{"label": "合成选项", "callback_data": "synthetic:traditional" if traditional else "agent:choice:agent-choice-fixture:1",
                         "description": "仅执行合成流程"}], "button_rows": [], "status": "pending",
        }]
        if nullable_choice:
            assistant["choices"][0].update({
                "title": "待清除旧标题", "prompt": "待清除旧提示", "selected_value": "待清除旧值",
                "selected_description": "待清除旧说明",
            })
    return [{
        "session_id": "sess-1", "title": "合成科幻推荐", "message_count": 2, "is_processing": False,
        "messages": [
            {"id": "m1", "role": "user", "createdAt": 1000, "status": "done",
             "content": "推荐一部科幻片", "tools": [],
             "segments": [{"type": "text", "content": "推荐一部科幻片"}], "attachments": [], "choices": []},
            assistant,
        ],
    }]


def agent_processing_history(session_id, processing, content=None):
    """构造独立后台详情快照，不借客户端状态填充正文或 processing。"""
    return {"session_id": session_id, "title": "合成科幻推荐", "message_count": int(content is not None),
            "is_processing": processing, "messages": [
        {"id": "processing-result", "role": "assistant", "createdAt": 2000, "status": "done",
         "content": content, "tools": [], "segments": [{"type": "text", "content": content}],
         "attachments": [], "choices": []}
    ] if content is not None else []}


def agent_processing_parallel_history(session_id):
    """完整最终历史保留断流和并行助手各自身份、正文及已完成工具。"""
    value = agent_processing_history(session_id, False, "断流前保留正文")
    value["messages"][0]["id"] = "assistant-server-1"
    parallel = agent_processing_history(session_id, False, "并行流前段并行流后段")["messages"][0]
    parallel.update({"id": "assistant-server-2", "createdAt": 2001,
                     "tools": [{"id": "tool-parallel", "tool_name": "search", "message": "并行检索完成", "status": "done"}],
                     "segments": [{"type": "tool", "toolIndex": 0}, {"type": "text", "content": parallel["content"]}]})
    value["messages"].append(parallel)
    value["message_count"] = 2
    return value


def system_environment():
    """启动和用例重置使用同一份合成配置，每次生成独立的模块开关。"""
    return {
        **site_environment(),
        "DB_TYPE": "postgresql", "DB_WAL_ENABLE": False,
        "MODULE_ENABLE": {"test": True, "old": False},
        "MOVIEPILOT_AUTO_UPDATE": True, "APP_DOMAIN": "https://example.test",
        "RECOGNIZE_SOURCE": "themoviedb", "SCRAP_SOURCE": "themoviedb",
        "SEARCH_SOURCE": "themoviedb",
        "SCRAP_FOLLOW_TMDB": True,
        "SUBSCRIBE_MODE": "spider",
        "SUBSCRIBE_RSS_INTERVAL": 30,
        "SUBSCRIBE_SEARCH": False,
        "SUBSCRIBE_SEARCH_INTERVAL": 24,
        "LOCAL_EXISTS_SEARCH": True,
        "SEARCH_MULTIPLE_NAME": False,
        "DOWNLOAD_SUBTITLE": True,
        "TORRENT_TAG": "MOVIEPILOT",
        "MEDIASERVER_SYNC_INTERVAL": 6,
        "GLOBAL_IMAGE_CACHE": True,
        "AI_AGENT_ENABLE": True,
        "LLM_MODEL": "synthetic-assistant-model",
        "DEBUG": False,
        "LOG_LEVEL": "INFO",
        "TZ": "Asia/Shanghai",
        "VERSION": "v3.0.0-synthetic",
    }


def site_environment():
    """合成站点选项仅用于回环测试，不同步外部服务。"""
    return {
        "SITE_MESSAGE": True, "SITEDATA_REFRESH_INTERVAL": 6, "SEARCH_RESOURCE_PAGES": 3,
        "BROWSER_EMULATION": "cloakbrowser", "FLARESOLVERR_URL": None,
        "SITE_USER_AGENT": None, "OCR_HOST": "https://ocr.example.test",
        "COOKIECLOUD_ENABLE_LOCAL": False, "COOKIECLOUD_HOST": "https://sync.example.test",
        "COOKIECLOUD_KEY": None, "COOKIECLOUD_PASSWORD": None, "COOKIECLOUD_AUTH_HEADER": None,
        "COOKIECLOUD_INTERVAL": 1440, "COOKIECLOUD_BLACKLIST": "",
    }


class NativeFixture(ThreadingHTTPServer):
    """四个部署子路径模拟隔离实例，控制端点只保存合成状态与请求计数。"""

    # 主壳会并发读取多组业务与图片；默认 5 个待接入连接会被突发请求挤满，导致夹具自身重置连接。
    request_queue_size = 128
    # 控制端遗漏释放时明确失败，不让测试服务器或退出流程永久等待。
    agent_bootstrap_timeout = 12
    agent_phase_timeout = 45

    def __init__(self, port):
        """绑定 IPv4 回环；允许测试使用系统分配端口，不暴露局域网服务。"""
        self.lock = threading.Lock()
        self.agent_bootstrap_release = {name: threading.Event() for name in ("a", "b", "new", "slow")}
        self.agent_phase_release = {
            name: {phase: threading.Event() for phase in ("callback", "main", "protected", "ack", "parallel", "processing-check", "processing-done", "processing-stop", "processing-retry", "processing-final")}
            for name in ("a", "b", "new", "slow")
        }
        self.profiles = {
            name: {
                "mode": "new" if name == "new" else "ready",
                "counts": Counter(),
                "media_parent_release": threading.Event(),
                "subscriptions": set(),
                "sub_items": [
                    {
                        "id": 701, "name": "合成订阅电影", "year": "2025", "type": "电影",
                        "season": None, "poster": "https://images.example.test/101/poster.png",
                        "media_source": "themoviedb", "media_id": "101", "state": "R",
                        "vote": 8.4, "best_version": 0,
                    },
                    {
                        "id": 702, "name": "合成追剧", "year": "2025", "type": "电视剧",
                        "season": 1, "poster": "https://images.example.test/111/poster.png",
                        "media_source": "themoviedb", "media_id": "111", "state": "R",
                        "vote": 8.8, "total_episode": 12, "lack_episode": 3,
                        "completed_episode": 9, "best_version": 0,
                    },
                ],
                "downloads": [
                    {
                        "downloader": "Qbittorrent", "hash": "abc123def456",
                        "title": "Synthetic.Show.S01.2160p", "name": "合成追剧", "year": "2025",
                        "season_episode": "S01", "site_name": "合成站", "size": 42_949_672_960.0,
                        "progress": 42.5, "state": "downloading", "upspeed": "512.0K",
                        "dlspeed": "12.4M", "left_time": "18分20秒",
                        "media": {
                            "type": "电视剧", "title": "合成追剧", "season": "S01",
                            "episode": "E09", "backdrop": "https://images.example.test/111/backdrop.png",
                            "poster": "https://images.example.test/111/poster.png",
                            "media_source": "themoviedb", "media_id": "111",
                        },
                    }
                ],
                "history": [
                    {
                        "id": 801, "title": "合成追剧", "type": "电视剧", "year": "2025",
                        "seasons": "S01", "episodes": "E08", "status": True, "mode": "copy",
                        "date": "2026-11-20 21:00:00", "errmsg": None,
                        "src": "/downloads/tv/syn-s01e08.mkv", "dest": "/video/tv/syn-s01e08.mkv",
                        "image": "https://images.example.test/111/poster.png",
                        "media_source": "themoviedb", "media_id": "111",
                    }
                ],
                "files": [
                    {"storage": "local", "type": "dir", "path": "/media/", "name": "media"},
                    {"storage": "local", "type": "file", "path": "/sample.mkv", "name": "sample.mkv", "extension": "mkv", "size": 1_073_741_824},
                ],
                "workflows": [
                    {
                        "id": 31, "definition_revision": 0, "name": "合成自动整理", "description": "定时检查下载目录",
                        "execution_config": {"max_concurrency": 2},
                        "future_policy": {"keep": True},
                        "timer": "*/15 * * * *", "trigger_type": "timer", "state": "P", "run_count": 2, "result": None,
                        "actions": [
                            {
                                "id": "act-scan", "type": "ScanFileAction", "name": "扫描下载目录",
                                "description": "扫描新增媒体文件", "position": {"x": 24, "y": 24},
                                "data": {"source": "/downloads", "loop": False}, "timeout": 60,
                                "inputs": ["context"], "retry": {"max_attempts": 3},
                                "future_node": {"keep": True},
                            },
                            {
                                "id": "act-transfer", "type": "TransferFileAction", "name": "自动整理入库",
                                "description": "按分类转移至媒体库", "position": {"x": 24, "y": 156},
                                "data": {"source": "/downloads", "target": "/video"}, "timeout": 120,
                            },
                        ],
                        "flows": [
                            {"id": "flow-1", "source": "act-scan", "target": "act-transfer", "animated": True,
                             "future_edge": {"keep": True}}
                        ],
                    }
                ],
                "env": system_environment(),
                "users": [
                    {
                        "id": 10, "name": "native-a", "email": "admin@example.test",
                        "is_active": True, "is_superuser": True, "is_otp": True,
                        "permissions": {"discovery": True, "search": True, "subscribe": True, "manage": True},
                    },
                    {
                        "id": 20, "name": "native-b", "email": "member@example.test",
                        "is_active": True, "is_superuser": False, "is_otp": True,
                        "avatar": "synthetic-avatar", "settings": {"theme": "dark", "telegram_userid": 123},
                        "permissions": {"discovery": True, "search": True, "subscribe": True, "manage": False,
                                        "features": {"plugin.demo.main": False}},
                    },
                ],
                "user_configs": {},
                "mediaserver_bindings": {},
                "market_plugins": [
                    {
                        "id": "AutoSignIn", "plugin_name": "站点自动签到", "plugin_desc": "定时执行站点签到与刷流任务",
                        "plugin_version": "2.4.0", "plugin_label": "站点,定时", "plugin_author": "MoviePilot",
                        "installed": False, "has_update": False, "state": False,
                        "repo_url": "https://github.com/jxxghp/MoviePilot-Plugins", "install_count": 3200,
                    }
                ],
                "installed_plugins": [
                    {
                        "id": "DemoPlugin", "plugin_name": "合成演示插件", "plugin_desc": "用于生命周期重置与卸载测试",
                        "plugin_version": "1.0.0", "plugin_label": "工具", "plugin_author": "MoviePilot",
                        "installed": True, "has_update": False, "has_page": True, "state": True,
                        "repo_url": "https://github.com/jxxghp/MoviePilot-Plugins", "install_count": 120,
                    },
                    {
                        "id": "VueCompatDemo", "plugin_name": "合成远程组件插件", "plugin_desc": "用于受控兼容容器隔离验证",
                        "plugin_version": "1.2.0", "plugin_label": "扩展", "plugin_author": "MoviePilot",
                        "installed": True, "has_update": False, "has_page": True, "state": True,
                        "repo_url": "https://github.com/jxxghp/MoviePilot-Plugins", "install_count": 88,
                    },
                ],
                "agent_sessions": agent_history_fixture(),
            }
            for name in ("a", "b", "new", "slow")
        }
        self.unexpected = Counter()
        super().__init__(("127.0.0.1", port), NativeHandler)


class NativeHandler(BaseHTTPRequestHandler):
    """固定 API 契约和受控故障，不把 URL 查询、请求正文或凭据写入日志。"""

    def log_message(self, *_):
        """关闭默认日志，避免以后加入认证字段时意外记录内容。"""

    def do_GET(self):
        """仅处理状态、身份和测试计数读取。"""
        self.dispatch()

    def do_HEAD(self):
        """处理媒体流预检与 Range 探测。"""
        self.dispatch()

    def do_POST(self):
        """处理初始化、登录、媒体状态查询、合成订阅与测试状态控制。"""
        self.dispatch()

    def do_DELETE(self):
        """处理受控合成订阅取消与下载任务删除。"""
        self.dispatch()

    def do_PATCH(self):
        """仅接受合成下载任务的逐项更新。"""
        self.dispatch()

    def do_PUT(self):
        """处理受控合成订阅状态切换。"""
        self.dispatch()

    def reply(self, status, value, headers=None):
        """响应始终是有长度的无缓存 JSON，取消连接不产生包含请求的错误日志。"""
        data = json.dumps(value, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def reply_agent_processing_auth_snapshot(self, name, value):
        """记录旧认证快照是否确实写入本机 HTTP 流，连接失败只暴露整数计数。"""
        data = json.dumps({"success": True, "message": "", "data": value}, ensure_ascii=False).encode()
        try:
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)
        except OSError:
            with self.server.lock:
                self.server.profiles[name]["counts"]["agent-processing-auth-response-disconnected"] += 1
        else:
            with self.server.lock:
                self.server.profiles[name]["counts"]["agent-processing-auth-response-written"] += 1

    @staticmethod
    def png_chunk(kind, data):
        """生成带 CRC 的 PNG 块，夹具不需要图像处理依赖。"""
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    def reply_image(self, reference):
        """生成合成海报渐变，区分不同结果与横幅，不访问外部网络。"""
        if "/animated/" in reference:
            name = reference.rsplit("/", 1)[-1]
            if name not in {"two-frames.gif", "two-frames.png", "two-frames.webp", "static.png"}:
                self.reply(404, {"success": False})
                return
            data = (Path(__file__).resolve().parents[2] / "shared/fixtures/animated-images" / name).read_bytes()
            mime = {"gif": "image/gif", "png": "image/png", "webp": "image/webp"}[name.rsplit(".", 1)[-1]]
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        width, height = (320, 180) if reference.endswith("/backdrop.png") else (128, 192)
        salt = sum(reference.encode())
        rows = bytearray()
        for y in range(height):
            rows.append(0)
            for x in range(width):
                glow = max(0, 80 - abs(x - width // 3) - abs(y - height // 3))
                rows.extend((45 + salt % 65 + glow, 28 + x * 56 // width + glow, 65 + salt % 75 + glow))
        data = (
            b"\x89PNG\r\n\x1a\n"
            + self.png_chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + self.png_chunk(b"IDAT", zlib.compress(rows))
            + self.png_chunk(b"IEND", b"")
        )
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def dispatch(self):
        """按方法和完整子路径白名单分发，未知前端请求计数后返回 404。"""
        path = urlsplit(self.path).path
        length = int(self.headers.get("Content-Length", "0"))
        if not 0 <= length <= 65536:
            self.reply(413, {"success": False})
            return
        body = self.rfile.read(length)
        if path.startswith("/synthetic-emby/"):
            self.emby_quality_endpoint(path.removeprefix("/synthetic-emby/"))
            return
        if path == "/a/synthetic-avatar" and self.command == "GET":
            self.reply_image(path)
            return
        if path == "/__native/stats" and self.command == "GET":
            with self.server.lock:
                value = {
                    name: dict(profile["counts"])
                    for name, profile in self.server.profiles.items()
                }
                value["unexpected"] = dict(self.server.unexpected)
            self.reply(200, value)
            return
        if path == "/__native/agent/release" and self.command == "POST":
            try:
                config = json.loads(body)
                name, phase = config["profile"], config["phase"]
                if name not in self.server.agent_phase_release or phase not in self.server.agent_phase_release[name]:
                    raise ValueError()
            except (KeyError, ValueError, TypeError):
                self.reply(400, {"success": False})
                return
            with self.server.lock:
                self.server.agent_phase_release[name][phase].set()
            self.reply(200, {"success": True})
            return
        if path == "/__native/settings" and self.command == "GET":
            name = parse_qs(urlsplit(self.path).query).get("profile", [""])[0]
            if name not in self.server.profiles:
                self.reply(400, {"success": False})
                return
            with self.server.lock:
                profile = self.server.profiles[name]
                value = {"values": dict(profile.get("setting_values", {})),
                         "writes": list(profile.get("setting_writes", []))}
            self.reply(200, value)
            return
        if path == "/__native/workflows" and self.command == "GET":
            name = parse_qs(urlsplit(self.path).query).get("profile", [""])[0]
            if name not in self.server.profiles:
                self.reply(400, {"success": False})
                return
            with self.server.lock:
                value = list(self.server.profiles[name].get("workflow_writes", []))
            self.reply(200, {"writes": value})
            return
        if path == "/__native/config" and self.command == "POST":
            try:
                config = json.loads(body)
                name, mode = config["profile"], config["mode"]
                if name not in self.server.profiles or mode not in {
                    "task-settings", "ready", "new", "otp", "expired", "unavailable", "slow", "native-passkey",
                    "discovery-only", "resource-search-only", "search-failed", "storage-failed", "downloader-partial",
                    "schedule-updated", "schedule-failed", "message-pages", "calendar-week-pages",
                    "partial-discovery-failed", "subscribe-failed", "subscribe-large-body",
                    "subscribe-share-pages", "subscribe-popular-pages",
                    "mediaserver", "mediaserver-index", "mediaserver-local-index", "mediaserver-parent-delayed", "emby-quality", "multipart",
                    "logs-empty", "logs-failed", "pet-cookie-refresh-once", "animated-images", "plugin-images",
                    "watch-state", "watch-state-refreshed", "vue-no-close", "cookie-artwork", "storage-instances",
                    "file-recognition", "file-recognition-empty", "file-recognition-rejected", "history-pages",
                    "dashboard-mixed", "agent-disabled", "agent-entry-hidden", "resource-search-disabled", "app-policies-disabled", "music-ready", "music-disabled",
                    "music-disabled-refreshed", "music-subscription",
                    "agent-message-replacement", "agent-bootstrap-delayed", "agent-v2-existing", "agent-v2-new",
                    "agent-directory-pages",
                    "agent-v2-reopen", "agent-v2-manual", "agent-v2-audio", "agent-v2-documents",
                    "agent-v2-foreign-first", "agent-v2-continue", "agent-v2-rejected", "agent-v2-http-rejected",
                    "agent-callback-success", "agent-callback-rejected", "agent-callback-malformed",
                    "agent-callback-resume", "agent-callback-claimed",
                    "agent-callback-delayed", "agent-callback-traditional", "agent-callback-traditional-null", "agent-steering-ack",
                    "agent-steering-ack-explicit-done", "agent-steering-ack-explicit-error",
                    "agent-steering-ack-direct-done", "agent-steering-ack-direct-error",
                    "agent-steering-fallback", "agent-protected", "agent-malformed-event",
                    "agent-foreign-done", "agent-foreign-error",
                    "agent-processing-false-eof", "agent-processing-true-eof",
                    "agent-processing-false-malformed", "agent-processing-true-malformed",
                    "agent-processing-false-network", "agent-processing-true-network",
                    "agent-processing-false-eof-bad-http", "agent-processing-false-eof-bad-business",
                    "agent-processing-false-eof-bad-json", "agent-processing-false-eof-bad-dto",
                    "agent-processing-true-stop-failed", "agent-processing-true-stop-malformed",
                    "agent-processing-true-stop-false", "agent-processing-true-stop-true",
                    "agent-processing-true-stop-late-true", "agent-processing-true-stop-late-false",
                    "agent-processing-true-stop-late-failed",
                    "agent-processing-false-eof-stale",
                    "agent-processing-false-eof-callback", "agent-processing-false-eof-manual",
                    "agent-processing-false-eof-nonempty", "agent-processing-false-eof-auth",
                    "agent-processing-false-eof-parallel",
                    "agent-processing-false-eof-ack-explicit-done", "agent-processing-false-eof-ack-explicit-error",
                    "agent-processing-false-eof-ack-direct-done", "agent-processing-false-eof-ack-direct-error",
                    "agent-processing-true-stop-alias",
                    "settings-read-failed", "settings-malformed", "settings-save-failed", "settings-partial-save-failed",
                    "workflow-conflict", "workflow-incomplete", "workflow-malformed", "workflow-duplicate",
                    "workflow-community-pages", "site-duplicate",
                }:
                    raise ValueError()
            except (KeyError, ValueError, TypeError):
                self.reply(400, {"success": False})
                return
            with self.server.lock:
                profile = self.server.profiles[name]
                previous_mode = profile["mode"]
                profile["media_parent_release"].set()
                if mode == "mediaserver-parent-delayed":
                    profile["media_parent_release"] = threading.Event()
                if mode == "agent-bootstrap-delayed" and (previous_mode != mode or config.get("reset")):
                    # 重置先释放先前请求；新一轮使用独立事件，不能继承之前的放行状态。
                    self.server.agent_bootstrap_release[name].set()
                    self.server.agent_bootstrap_release[name] = threading.Event()
                elif mode != "agent-bootstrap-delayed":
                    self.server.agent_bootstrap_release[name].set()
                if config.get("reset"):
                    for event in self.server.agent_phase_release[name].values():
                        event.set()
                    self.server.agent_phase_release[name] = {
                        phase: threading.Event() for phase in ("callback", "main", "protected", "ack", "parallel", "processing-check", "processing-done", "processing-stop", "processing-retry", "processing-final")
                    }
                    profile.pop("github_configured", None)
                    profile.pop("storage_files", None)
                    profile.pop("setting_values", None)
                    profile.pop("setting_writes", None)
                    profile.pop("workflow_writes", None)
                    profile.pop("agent_recovery_stage", None)
                    profile.pop("agent_turn", None)
                    profile.pop("agent_seed", None)
                profile["mode"] = mode
                if config.get("reset"):
                    profile["counts"].clear()
                    if mode == "agent-processing-false-eof-auth":
                        profile["counts"]["agent-processing-auth-response-written"] = 0
                        profile["counts"]["agent-processing-auth-response-disconnected"] = 0
                    profile["pet_fixture_version"] = f"1.2.0-dismissal-{time.time_ns()}"
                    profile["subscriptions"].clear()
                    profile["sub_items"] = [
                        {
                            "id": 701, "name": "合成订阅电影", "year": "2025", "type": "电影",
                            "season": None, "poster": "https://images.example.test/101/poster.png",
                            "media_source": "themoviedb", "media_id": "101", "state": "R",
                            "vote": 8.4, "best_version": 0,
                        },
                        {
                            "id": 702, "name": "合成追剧", "year": "2025", "type": "电视剧",
                            "season": 1, "poster": "https://images.example.test/111/poster.png",
                            "media_source": "themoviedb", "media_id": "111", "state": "R",
                            "vote": 8.8, "total_episode": 12, "lack_episode": 3,
                            "completed_episode": 9, "best_version": 0,
                        },
                    ]
                    if mode == "music-subscription":
                        profile["sub_items"] = [{
                            "id": 703, "name": "合成专辑", "year": "2026", "type": "音乐",
                            "media_source": "musicbrainz", "media_id": "album-703", "state": "R",
                            "music_type": "album", "audio_format": "WMA", "min_sample_rate": 88200,
                        }]
                    profile["downloads"] = [
                        {
                            "downloader": "Qbittorrent", "hash": "abc123def456",
                            "title": "Synthetic.Show.S01.2160p", "name": "合成追剧", "year": "2025",
                            "season_episode": "S01", "site_name": "合成站", "size": 42_949_672_960.0,
                            "progress": 42.5, "state": "downloading", "upspeed": "512.0K",
                            "dlspeed": "12.4M", "left_time": "18分20秒",
                            "media": {
                                "type": "电视剧", "title": "合成追剧", "season": "S01",
                                "episode": "E09", "backdrop": "https://images.example.test/111/backdrop.png",
                                "poster": "https://images.example.test/111/poster.png",
                                "media_source": "themoviedb", "media_id": "111",
                            },
                        }
                    ]
                    if mode == "task-settings":
                        profile["downloads"][0].update(hash="a" * 40, save_path="/old", download_limit=32,
                                                      ratio_limit=-2, seeding_time_limit=-1)
                    profile["history"] = [
                        {
                            "id": 801, "title": "合成追剧", "type": "电视剧", "year": "2025",
                            "seasons": "S01", "episodes": "E08", "status": True, "mode": "copy",
                            "date": "2026-11-20 21:00:00", "errmsg": None,
                            "src": "/downloads/tv/syn-s01e08.mkv", "dest": "/video/tv/syn-s01e08.mkv",
                            "image": "https://images.example.test/111/poster.png",
                            "media_source": "themoviedb", "media_id": "111",
                        }
                    ]
                    profile["files"] = [
                        {"storage": "local", "type": "dir", "path": "/media/", "name": "media"},
                        {"storage": "local", "type": "file", "path": "/sample.mkv", "name": "sample.mkv", "extension": "mkv", "size": 1_073_741_824},
                    ]
                    profile["workflows"] = [
                        {
                            "id": 31, "definition_revision": 0, "name": "合成自动整理", "description": "定时检查下载目录",
                            "execution_config": {"max_concurrency": 2},
                            "future_policy": {"keep": True},
                            "timer": "*/15 * * * *", "trigger_type": "timer", "state": "P", "run_count": 2, "result": None,
                            "actions": [
                                {
                                    "id": "act-scan", "type": "ScanFileAction", "name": "扫描下载目录",
                                    "description": "扫描新增媒体文件", "position": {"x": 24, "y": 24},
                                    "data": {"source": "/downloads", "loop": False}, "timeout": 60,
                                    "inputs": ["context"], "retry": {"max_attempts": 3},
                                    "future_node": {"keep": True},
                                },
                                {
                                    "id": "act-transfer", "type": "TransferFileAction", "name": "自动整理入库",
                                    "description": "按分类转移至媒体库", "position": {"x": 24, "y": 156},
                                    "data": {"source": "/downloads", "target": "/video"}, "timeout": 120,
                                },
                            ],
                            "flows": [
                                {"id": "flow-1", "source": "act-scan", "target": "act-transfer", "animated": True,
                                 "future_edge": {"keep": True}}
                            ],
                        }
                    ]
                    profile["env"] = system_environment()
                    profile["user_configs"] = {}
                    profile["mediaserver_bindings"] = {}
                    profile["market_plugins"] = [
                        {
                            "id": "AutoSignIn", "plugin_name": "站点自动签到", "plugin_desc": "定时执行站点签到与刷流任务",
                            "plugin_version": "2.4.0", "plugin_label": "站点,定时", "plugin_author": "MoviePilot",
                            "installed": False, "has_update": False, "state": False,
                            "repo_url": "https://github.com/jxxghp/MoviePilot-Plugins", "install_count": 3200,
                        }
                    ]
                    profile["installed_plugins"] = [
                        {
                            "id": "DemoPlugin", "plugin_name": "合成演示插件", "plugin_desc": "用于生命周期重置与卸载测试",
                            "plugin_version": "1.0.0", "plugin_label": "工具", "plugin_author": "MoviePilot",
                            "installed": True, "has_update": False, "has_page": True, "state": True,
                            "repo_url": "https://github.com/jxxghp/MoviePilot-Plugins", "install_count": 120,
                        },
                        {
                            "id": "VueCompatDemo", "plugin_name": "合成远程组件插件", "plugin_desc": "用于受控兼容容器隔离验证",
                            "plugin_version": "1.2.0", "plugin_label": "扩展", "plugin_author": "MoviePilot",
                            "installed": True, "has_update": False, "has_page": True, "state": True,
                            "repo_url": "https://github.com/jxxghp/MoviePilot-Plugins", "install_count": 88,
                        },
                    ]
                    profile["agent_sessions"] = agent_history_fixture(
                        rich=mode == "agent-message-replacement",
                        choice=mode.startswith("agent-callback-") or mode == "agent-processing-false-eof-callback",
                        traditional=mode in {"agent-callback-traditional", "agent-callback-traditional-null"},
                        nullable_choice=mode == "agent-callback-traditional-null")
                    if mode == "agent-v2-new":
                        profile["agent_sessions"] = []
                    if mode in {"agent-v2-foreign-first", "agent-v2-continue"}:
                        own = profile["agent_sessions"][0]
                        own.update(user_id="10", channel="WebAgent", title="App 可继续的会话")
                        foreign = agent_history_fixture()[0]
                        foreign.update(session_id="telegram-history", user_id="telegram-user",
                                       channel="Telegram", title="Telegram 只读记录")
                        foreign["messages"][0]["content"] = "Telegram 中已完成的任务"
                        profile["agent_sessions"] = [foreign, own]
                    if mode == "agent-directory-pages":
                        for index in range(2, 62):
                            row = agent_processing_history(f"sess-{index}", False, f"助手旧会话正文 {index}")
                            row["title"] = f"合成历史会话 {index}"
                            profile["agent_sessions"].append(row)
                    if mode == "agent-v2-audio":
                        audio = agent_audio_fixture()
                        profile["agent_sessions"][0]["messages"][1]["attachments"] = [{
                            "kind": "audio", "name": "示例语音.wav", "mime_type": "audio/wav",
                            "url": "message/agent/file/sample", "size": len(audio),
                            "sha256": hashlib.sha256(audio).hexdigest(),
                        }]
                    if mode == "agent-v2-documents":
                        profile["agent_sessions"][0]["messages"][1]["attachments"] = [
                            {"kind": kind, "name": filename, "mime_type": mime, "url": f"message/agent/file/{key}",
                             "size": len(payload), "sha256": hashlib.sha256(payload).hexdigest()}
                            for key, (kind, filename, mime, payload) in agent_document_fixtures().items()
                        ]
                    if mode.startswith("agent-processing-"):
                        profile["agent_sessions"][0]["is_processing"] = "-true-" in mode
                        if "-stop-late-" in mode or mode.endswith("-stop-alias"):
                            second = agent_history_fixture()[0]
                            second.update({"session_id": "sess-2", "title": "另一段合成会话"})
                            profile["agent_sessions"].append(second)
                        if mode.endswith("-stop-alias"):
                            canonical = agent_history_fixture()[0]
                            canonical.update({"session_id": "sess-canonical", "client_session_id": "sess-1",
                                              "title": "已证明别名的合成会话", "is_processing": True})
                            profile["agent_sessions"].append(canonical)
            self.reply(200, {"success": True})
            return
        parts = [unquote(segment) for segment in path.strip("/").split("/") if segment]
        name = parts[0] if parts else ""
        endpoint = "/".join(parts[1:])
        if name in self.server.profiles and endpoint.startswith("api/v1/github/auth/"):
            self.github_authorization_endpoint(name, endpoint, body)
            return
        if name in self.server.profiles and endpoint in {
            "api/v1/notification/channels", "api/v1/notification/channels/probe/connection",
            "api/v1/notification/channels/probe/notification",
            "api/v1/system/setting/NotificationSwitchs", "api/v1/system/setting/NotificationSendTime",
        }:
            self.notice_endpoint(name, endpoint, body)
            return
        if name in self.server.profiles and (self.command, endpoint) == ("GET", "api/v1/media/classification/policy"):
            self.directory_categories_endpoint(name, endpoint)
            return
        if name in self.server.profiles and (self.command, endpoint) in {
            ("GET", "api/v1/site/3"), ("PUT", "api/v1/site"), ("POST", "api/v1/site"),
        }:
            self.site_editor_endpoint(name, endpoint, body)
            return
        if endpoint == "api/v1/site/userdata/3" and self.command in {"GET", "POST"}:
            if name != "a" or self.headers.get("Authorization") != "Bearer synthetic-native-a":
                self.reply(403, {"success": False})
                return
            with self.server.lock:
                profile = self.server.profiles[name]
                profile["counts"][f"{self.command} {endpoint}"] += 1
                accepted = profile["mode"] != "settings-save-failed"
            if self.command == "GET":
                expected = {"page": ["1"], "count": ["90"], "latest_seeding_only": ["true"]}
                if parse_qs(urlsplit(self.path).query) != expected:
                    self.reply(422, {"success": False})
                    return
            row = {"domain": "synthetic.test", "updated_day": "2026-12-01", "updated_time": "09:00:00",
                   "upload": 123456789, "download": 200000, "ratio": 617.28, "seeding": 3}
            self.reply(200, {"success": accepted, "message": "", "data": [row] if self.command == "GET" else row})
            return
        if self.command == "POST" and endpoint in {"api/v1/site/reset", "api/v1/site/cookiecloud"}:
            if name != "a" or self.headers.get("Authorization") != "Bearer synthetic-native-a":
                self.reply(403, {"success": False})
                return
            with self.server.lock:
                profile = self.server.profiles[name]
                profile["counts"][f"POST {endpoint}"] += 1
                allowed = profile["mode"] == "ready"
            self.reply(200, {"success": allowed, "data": None, "message": ""})
            return
        task_path = "api/v1/download/" + "a" * 40
        if name in self.server.profiles and (self.command, endpoint) in {
            ("PATCH", task_path), ("POST", task_path + "/classify-source")
        }:
            self.download_settings_endpoint(name, body)
            return
        if name in self.server.profiles and self.command in {"GET", "HEAD"}:
            if endpoint == "api/v1/mediaserver/stream":
                self.mediaserver_stream_endpoint(name)
                return
            if self.command == "GET" and endpoint == "api/v1/mediaserver/stream-info":
                self.mediaserver_stream_info_endpoint(name)
                return
        if name in self.server.profiles and self.command == "GET":
            if endpoint == "api/v1/search/title/stream" or re.fullmatch(
                r"api/v1/search/media/1[0-9]{2}/stream", endpoint
            ):
                self.search_stream_endpoint(name, endpoint)
                return
            if endpoint == "api/v1/media/recognize_file":
                self.file_recognition_endpoint(name)
                return
            if (
                endpoint in self.business_endpoints()
                or path in {
                    f"/{name}/api/v1/download/",
                    f"/{name}/api/v1/subscribe/",
                    f"/{name}/api/v1/site/",
                    f"/{name}/api/v1/workflow/",
                    f"/{name}/api/v1/user/",
                    f"/{name}/api/v1/authorization/",
                }
                or re.fullmatch(r"api/v1/download/(?:start|stop)/[a-z0-9]+", endpoint)
                or re.fullmatch(r"api/v1/site/(?:test|icon)/[0-9]+", endpoint)
                or re.fullmatch(r"api/v1/search/media/1[0-9]{2}", endpoint)
                or re.fullmatch(r"api/v1/media/(?:[0-9]+|tt[0-9]+)", endpoint)
                or re.fullmatch(r"api/v1/media/groups/[A-Za-z0-9_-]+", endpoint)
                or re.fullmatch(r"api/v1/tmdb/(?:credits|recommend|similar)/[0-9]+/(?:电影|电视剧)", endpoint)
                or re.fullmatch(r"api/v1/tmdb/person(?:/credits)?/[0-9]{3}", endpoint)
                or re.fullmatch(r"api/v1/tmdb/[0-9]+/[0-9]+", endpoint)
                or re.fullmatch(r"api/v1/user/config/[A-Za-z0-9_.-]+", endpoint)
                or re.fullmatch(r"api/v1/subscribe/[0-9]+", endpoint)
                or re.fullmatch(r"api/v1/subscribe/media/[A-Za-z0-9_-]+", endpoint)
                or re.fullmatch(r"api/v1/music/album/[A-Za-z0-9_-]+", endpoint)
                or re.fullmatch(r"api/v1/music/artist/[A-Za-z0-9_-]+(?:/albums)?", endpoint)
                or re.fullmatch(r"api/v1/message/agent/sessions/[A-Za-z0-9_:-]+", endpoint)
            ):
                self.business_endpoint(name, endpoint)
                return
            if path == f"/{name}/api/v1/plugin/":
                self.plugin_list_endpoint(name)
                return
            if endpoint in {"api/v1/plugin/statistic", "api/v1/plugin/rating"}:
                self.plugin_stats_endpoint(name, endpoint)
                return
            if endpoint == "api/v1/site/userdata/latest":
                self.site_userdata_endpoint(name)
                return
            if endpoint == "api/v1/plugin/dashboard/meta":
                self.plugin_dashboard_meta_endpoint(name)
                return
            if re.fullmatch(r"api/v1/plugin/dashboard/[A-Za-z][A-Za-z0-9_]*(?:/[A-Za-z0-9_-]+)?", endpoint):
                self.plugin_dashboard_endpoint(name, endpoint)
                return
            if endpoint == "api/v1/plugin/remotes":
                self.plugin_remotes_endpoint(name)
                return
            if endpoint == "api/v1/plugin/agent_pets":
                self.plugin_agent_pets_endpoint(name)
                return
            if endpoint == "api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js":
                self.plugin_remote_entry_js_endpoint(name)
                return
            if endpoint == "api/v1/plugin/VueCompatDemo/status":
                self.plugin_vue_demo_status_endpoint(name)
                return
            if re.fullmatch(r"api/v1/plugin/page/[A-Za-z][A-Za-z0-9_]*", endpoint):
                self.plugin_page_endpoint(name, endpoint)
                return
            if re.fullmatch(r"api/v1/plugin/(?:install|reset)/[A-Za-z][A-Za-z0-9_]*", endpoint):
                self.plugin_action_endpoint(name, endpoint)
                return
            if endpoint in {"api/v1/workflow/actions", "api/v1/workflow/shares"} or re.fullmatch(r"api/v1/workflow/[0-9]+", endpoint):
                self.workflow_read_endpoint(name, endpoint)
                return
            if endpoint == "api/v1/system/logging":
                self.logging_endpoint(name)
                return
            if endpoint == "api/v1/system/global":
                self.system_global_endpoint(name)
                return
            if endpoint in {
                "api/v1/system/nettest/targets", "api/v1/system/nettest",
                "api/v1/system/modulelist", "api/v1/system/ruletest",
                "api/v1/system/runscheduler",
                "api/v1/system/update/status",
                "api/v1/system/global/user",
                "api/v1/media/recognize",
            } or re.fullmatch(
                r"api/v1/system/(?:setting(?:/public)?|settings/describe|moduletest)/[A-Za-z0-9_]+", endpoint
            ):
                self.system_setting_read_endpoint(name, endpoint)
                return
            if endpoint in {"api/v1/system/img/0", "api/v1/system/img/1", "api/v1/system/cache/image"}:
                self.image_endpoint(name, endpoint)
                return
        if name in self.server.profiles and self.command == "POST":
            if endpoint in {"api/v1/transfer/manual", "api/v1/transfer/manual/target-path", "api/v1/transfer/manual/history"}:
                self.manual_transfer_endpoint(name, endpoint, body)
                return
            if endpoint == "api/v1/media/status":
                self.media_status_endpoint(name, body)
                return
            if endpoint == "api/v1/download/add":
                self.download_add_endpoint(name, body)
                return
            if endpoint in {"api/v1/storage/manage", "api/v1/storage/list", "api/v1/storage/mkdir", "api/v1/storage/delete"}:
                self.storage_endpoint(name, endpoint, body)
                return
            if re.fullmatch(r"api/v1/workflow/[0-9]+/(?:run|start|pause|reset)", endpoint):
                self.workflow_action_endpoint(name, endpoint)
                return
            if endpoint == "api/v1/workflow/fork":
                self.workflow_fork_endpoint(name, body)
                return
            if endpoint == "api/v1/system/env":
                self.system_env_update_endpoint(name, body)
                return
            if re.fullmatch(r"api/v1/system/setting/[A-Za-z0-9_]+", endpoint):
                self.system_setting_update_endpoint(name, endpoint, body)
                return
            if path == f"/{name}/api/v1/user/":
                self.user_mutate_endpoint(name, "POST", body)
                return
            if re.fullmatch(r"api/v1/user/config/[A-Za-z0-9_.-]+", endpoint):
                self.user_config_update_endpoint(name, endpoint, body)
                return
            if path == f"/{name}/api/v1/subscribe/":
                self.subscribe_create_endpoint(name, body)
                return
            if endpoint == "api/v1/subscribe/fork":
                self.subscribe_fork_endpoint(name, body)
                return
            if endpoint == "api/v1/message/agent/sessions/prepare":
                self.agent_history_prepare(name, body)
                return
            if endpoint == "api/v1/message/agent/callback":
                self.agent_callback_endpoint(name, body)
                return
            if endpoint == "api/v1/message/agent/stream":
                self.agent_stream_endpoint(name, body)
                return
            if endpoint == "api/v1/mediaserver/notexists":
                self.media_coverage_endpoint(name, body)
                return
            if endpoint == "api/v1/mediaserver/progress":
                with self.server.lock:
                    self.server.profiles[name]["counts"]["POST api/v1/mediaserver/progress"] += 1
                    if self.server.profiles[name]["mode"] == "emby-quality":
                        payload = json.loads(body)
                        if payload.get("play_method") == "Transcode":
                            self.server.profiles[name]["counts"]["quality-transcode"] += 1
                self.reply(200, {"success": True, "message": "", "data": {"reported": True}})
                return
            if endpoint == "api/v1/mediaserver/account-bindings":
                self.mediaserver_account_bind_endpoint(name, body)
                return
            if endpoint == "api/v1/notification/app":
                with self.server.lock:
                    self.server.profiles[name]["counts"]["POST api/v1/notification/app"] += 1
                self.reply(200, {
                    "success": True, "message": "",
                    "data": {
                        "owner": "0123456789abcdef0123456789abcdef",
                        "devices": [],
                    },
                })
                return
            if re.fullmatch(r"api/v1/message/agent/sessions/[A-Za-z0-9_-]+/stop", endpoint):
                self.agent_stop_endpoint(name, endpoint)
                return
        if name in self.server.profiles and self.command == "PUT":
            if re.fullmatch(r"api/v1/message/agent/sessions/[A-Za-z0-9_-]+/display", endpoint):
                self.agent_display_endpoint(name, endpoint, body)
                return
            if path == f"/{name}/api/v1/subscribe/":
                self.subscribe_update_endpoint(name, body)
                return
            if re.fullmatch(r"api/v1/subscribe/status/[0-9]+", endpoint):
                self.subscribe_status_endpoint(name, endpoint)
                return
            if re.fullmatch(r"api/v1/workflow/[0-9]+", endpoint):
                self.workflow_update_endpoint(name, endpoint, body)
                return
            if path == f"/{name}/api/v1/user/":
                self.user_mutate_endpoint(name, "PUT", body)
                return
        if name in self.server.profiles and self.command == "DELETE":
            if endpoint == "api/v1/history/transfer":
                self.history_delete_endpoint(name, body)
                return
            if endpoint == "api/v1/transfer/queue":
                with self.server.lock:
                    self.server.profiles[name]["counts"]["DELETE api/v1/transfer/queue"] += 1
                self.reply(200, {"success": True, "message": "", "data": None})
                return
            if re.fullmatch(r"api/v1/subscribe/media/[A-Za-z0-9_-]+", endpoint):
                self.subscribe_delete_endpoint(name, endpoint)
                return
            if re.fullmatch(r"api/v1/subscribe/[0-9]+", endpoint):
                self.subscribe_delete_by_id_endpoint(name, endpoint)
                return
            if re.fullmatch(r"api/v1/download/[a-z0-9]+", endpoint):
                self.download_delete_endpoint(name, endpoint)
                return
            if re.fullmatch(r"api/v1/plugin/[A-Za-z][A-Za-z0-9_]*", endpoint):
                self.plugin_delete_endpoint(name, endpoint)
                return
            if re.fullmatch(r"api/v1/message/agent/sessions/[A-Za-z0-9_:-]+", endpoint):
                self.agent_session_delete_endpoint(name, endpoint)
                return
            if re.fullmatch(r"api/v1/mediaserver/account-bindings/[^/]+", endpoint):
                self.mediaserver_account_unbind_endpoint(name, endpoint)
                return
        allowed = {
            ("GET", "api/v1/login/initialization"),
            ("POST", "api/v1/login/initialization"),
            ("POST", "api/v1/login/access-token"),
            ("GET", "api/v1/user/current"),
            ("GET", "api/v1/auth/providers"),
            ("GET", "api/v1/mfa/passkey/native/status"),
        }
        if name not in self.server.profiles or (self.command, endpoint) not in allowed:
            with self.server.lock:
                self.server.unexpected[f"{self.command} {path}"] += 1
            self.reply(404, {"success": False})
            return
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"{self.command} {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "slow":
            time.sleep(3)
        if mode == "unavailable":
            self.reply(503, {"success": False})
        elif endpoint.endswith("initialization"):
            self.initialization(name, mode, body)
        elif endpoint.endswith("access-token"):
            self.login(name, mode, body)
        elif endpoint == "api/v1/mfa/passkey/native/status":
            # 仅用于布局验收，不提供合成成功的系统注册或认证响应。
            enabled = mode == "native-passkey"
            self.reply(200, {"success": True, "data": {"available": enabled, "enabled": enabled}})
        elif endpoint == "api/v1/auth/providers":
            self.reply(
                200,
                {
                    "success": True,
                    "message": "",
                    "data": [
                        {
                            "id": "system:passkey",
                            "type": "system",
                            "method": "passkey",
                            "enabled": True,
                        }
                    ],
                },
            )
        else:
            self.current(name, mode)

    @staticmethod
    def business_endpoints():
        """列出 smoke 验收允许的媒体、来源与管理员仪表盘只读端点。"""
        return {
            "api/v1/discover/source",
            "api/v1/recommend/source",
            "api/v1/discover/tmdb_movies",
            "api/v1/discover/tmdb_tvs",
            "api/v1/discover/douban_movies",
            "api/v1/discover/douban_tvs",
            "api/v1/discover/bangumi",
            "api/v1/recommend/tmdb_trending",
            "api/v1/recommend/douban_showing",
            "api/v1/recommend/douban_movie_top250",
            "api/v1/recommend/music_douban",
            "api/v1/recommend/music_weekly",
            "api/v1/music/explore",
            "api/v1/mediaserver/clients",
            "api/v1/mediaserver/playing",
            "api/v1/mediaserver/favorites",
            "api/v1/mediaserver/latest",
            "api/v1/mediaserver/library",
            "api/v1/mediaserver/browse",
            "api/v1/mediaserver/browse/index",
            "api/v1/mediaserver/filters",
            "api/v1/mediaserver/detail",
            "api/v1/mediaserver/seasons",
            "api/v1/mediaserver/season-episodes",
            "api/v1/mediaserver/search",
            "api/v1/mediaserver/account-bindings",
            "api/v1/danmaku/config",
            "api/v1/media/search",
            "api/v1/media/source",
            "api/v1/media/category",
            "api/v1/rule/groups",
            "api/v1/download/clients",
            "api/v1/download/paths",
            "api/v1/site/rss",
            "api/v1/site/media/music",
            "api/v1/search/last",
            "api/v1/search/title",
            "api/v1/history/transfer",
            "api/v1/transfer/queue",
            "api/v1/widget/context",
            "api/v1/message/web",
            "api/v1/storage/catalog",
            "api/v1/storage/options",
            "api/v1/storage/directories",
            "api/v1/system/env",
            "api/v1/system/module-settings",
            "api/v1/subscribe/calendar",
            "api/v1/subscribe/popular",
            "api/v1/subscribe/shares",
            "api/v1/message/agent/commands",
            "api/v1/message/agent/history-capabilities",
            "api/v1/message/agent/file/sample",
            "api/v1/message/agent/file/picture",
            "api/v1/message/agent/file/document",
            "api/v1/message/agent/sessions",
            "api/v1/dashboard/cpu",
            "api/v1/dashboard/network",
            "api/v1/dashboard/memory",
            "api/v1/dashboard/downloader",
            "api/v1/dashboard/system",
            "api/v1/dashboard/transfer",
            "api/v1/github/community",
            "api/v1/dashboard/statistic",
            "api/v1/dashboard/storage",
            "api/v1/dashboard/schedule",
        }

    def business_endpoint(self, name, endpoint):
        """验证当前服务令牌后回传合成业务数据，并为后台服务刷新回归提供可切换响应。"""
        query = parse_qs(urlsplit(self.path).query)
        page = query.get("page", ["1"])[0]
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            if endpoint == "api/v1/media/search":
                title = query.get("title", [""])[0]
                key = title if title in {"galaxy", "unsubmitted"} else "other"
                profile["counts"][f"search:{key}:{page}"] += 1
            elif endpoint.startswith("api/v1/discover/"):
                profile["counts"][f"discover:{endpoint.rsplit('/', 1)[-1]}:{page}"] += 1
            mode = profile["mode"]
        file_id = endpoint.rsplit("/", 1)[-1]
        agent_resource = None
        if endpoint.startswith("api/v1/message/agent/file/"):
            if mode == "agent-v2-audio" and file_id == "sample":
                agent_resource = ("audio/wav", agent_audio_fixture())
            elif mode == "agent-v2-documents" and file_id in agent_document_fixtures():
                _, _, mime, payload = agent_document_fixtures()[file_id]
                agent_resource = (mime, payload)
        if agent_resource:
            if (self.headers.get("Authorization") or
                    self.headers.get("Cookie") != f"MoviePilot={self.resource_token(name)}"):
                self.reply(401, {"success": False})
                return
            mime, payload = agent_resource
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if endpoint == "api/v1/dashboard/schedule" and mode == "schedule-failed":
            self.reply(503, {"success": False})
            return
        requires_discovery = (
            endpoint.startswith("api/v1/discover/")
            or endpoint.startswith("api/v1/recommend/")
            or (
                endpoint.startswith("api/v1/mediaserver/")
                and endpoint != "api/v1/mediaserver/account-bindings"
            )
            or endpoint.startswith("api/v1/tmdb/")
            or endpoint.startswith("api/v1/music/")
            or endpoint == "api/v1/media/search"
            or re.fullmatch(r"api/v1/media/(?:[0-9]+|tt[0-9]+)", endpoint)
        )
        if requires_discovery and not self.permissions(mode)["discovery"]:
            self.reply(403, {"success": False})
            return
        if (endpoint.startswith("api/v1/dashboard/") or endpoint in {"api/v1/system/env", "api/v1/system/module-settings", "api/v1/user"}) and name != "a":
            self.reply(403, {"success": False})
            return
        if (mode, endpoint) in {
            ("search-failed", "api/v1/media/search"),
            ("storage-failed", "api/v1/dashboard/storage"),
            ("partial-discovery-failed", "api/v1/discover/tmdb_tvs"),
            ("subscribe-failed", "api/v1/subscribe"),
        }:
            self.reply(503, {"success": False})
            return
        if endpoint == "api/v1/recommend/source":
            value = []
        elif endpoint in {"api/v1/discover/tmdb_movies", "api/v1/discover/tmdb_tvs"}:
            is_movie = endpoint.endswith("tmdb_movies")
            first_id = 101 if is_movie else 111
            if mode == "music-disabled-refreshed":
                first_id = 121 if is_movie else 141
            ids = range(first_id, first_id + 12) if page == "1" else [first_id + 12] if page == "2" else []
            value = [self.media(item_id, "电影" if is_movie else "电视剧") for item_id in ids]
        elif endpoint in {
            "api/v1/discover/douban_movies",
            "api/v1/discover/douban_tvs",
            "api/v1/discover/bangumi",
            "api/v1/recommend/douban_showing",
            "api/v1/recommend/douban_movie_top250",
        }:
            is_movie = "movie" in endpoint or "showing" in endpoint
            first_id = 131 if is_movie else 141
            ids = range(first_id, first_id + 6) if page == "1" else []
            value = [self.media(item_id, "电影" if is_movie else "电视剧") for item_id in ids]
        elif endpoint in {
            "api/v1/recommend/music_douban",
            "api/v1/recommend/music_weekly",
            "api/v1/music/explore",
        }:
            value = [{
                "type": "音乐", "music_type": "album",
                "media_source": "musicbrainz", "media_id": "alb-201", "album_id": "alb-201",
                "title": "合成星际原声带", "artist": "合成乐团", "artists": ["合成乐团"],
                "artist_ids": ["art-301"], "year": 2025, "rating": 9.1,
                "cover_url": "https://images.example.test/101/poster.png",
            }]
        elif re.fullmatch(r"api/v1/music/album/[A-Za-z0-9_-]+", endpoint):
            value = {
                "type": "音乐", "music_type": "album",
                "media_source": "musicbrainz", "media_id": "alb-201",
                "title": "合成星际原声带", "artist": "合成乐团", "artists": ["合成乐团"],
                "artist_ids": ["art-301"], "album_type": "Album", "year": 2025,
                "total_tracks": 2, "cover_url": "https://images.example.test/101/poster.png",
                "overview": "面向原生音乐详情验证的合成专辑曲目。",
                "tracks": [
                    {"title": "序曲：星尘启航", "track_number": 1, "duration": 215, "artist": "合成乐团"},
                    {"title": "终章：漫游银河", "track_number": 2, "duration": 268, "artist": "合成乐团"},
                ],
            }
        elif re.fullmatch(r"api/v1/music/artist/[A-Za-z0-9_-]+/albums", endpoint):
            value = [{
                "type": "音乐", "music_type": "album",
                "media_source": "musicbrainz", "media_id": "alb-201", "album_id": "alb-201",
                "title": "合成星际原声带", "artist": "合成乐团", "artist_ids": ["art-301"],
                "year": 2025, "cover_url": "https://images.example.test/101/poster.png",
            }]
        elif re.fullmatch(r"api/v1/music/artist/[A-Za-z0-9_-]+", endpoint):
            value = {
                "type": "音乐", "music_type": "artist",
                "media_source": "musicbrainz", "media_id": "art-301",
                "name": "合成乐团", "country": "CN", "life_span": "2018 - 至今",
                "image_url": "https://images.example.test/111/poster.png",
                "overview": "专注于影视原声与器乐编排的合成艺人。",
            }
        elif endpoint == "api/v1/message/agent/history-capabilities":
            if not mode.startswith("agent-v2-"):
                self.reply(404, {"success": False, "message": "旧服务没有此接口"})
                return
            value = {"history_versions": [2]}
        elif endpoint == "api/v1/message/agent/commands":
            value = [
                {"command": "/search", "description": "搜索影视资源"},
                {"command": "/subscribe", "description": "查看订阅列表"},
            ]
        elif endpoint == "api/v1/message/agent/sessions":
            with self.server.lock:
                value = [
                    {k: v for k, v in row.items() if k != "messages"}
                    for row in self.server.profiles[name]["agent_sessions"]
                ]
                release = self.server.agent_bootstrap_release[name]
                if mode == "agent-directory-pages" and page in {"1", "2", "3"}:
                    key = f"agent-directory:page:{page}"
                    self.server.profiles[name]["counts"][key] += 1
                    fail = page == "2" and self.server.profiles[name]["counts"][key] == 1
            if mode == "agent-directory-pages":
                if query.get("count") != ["30"] or page not in {"1", "2", "3"}:
                    self.reply(422, {"success": False})
                    return
                if fail:
                    self.reply(503, {"success": False})
                    return
                # 中间批次模拟近期目录排序变化时的重复数据。
                begin = 60 if page == "3" else 0
                value = value[begin:begin + 30]
            if mode == "agent-bootstrap-delayed" and not self.wait_for_agent_bootstrap(name, release):
                return
        elif re.fullmatch(r"api/v1/message/agent/sessions/[A-Za-z0-9_:-]+", endpoint):
            sid = endpoint.rsplit("/", 1)[-1]
            with self.server.lock:
                matched = next((row for row in self.server.profiles[name]["agent_sessions"] if row["session_id"] == sid), None)
            if matched is None:
                self.reply(404, {"success": False})
                return
            value = dict(matched)
            if mode.startswith("agent-v2-"):
                self.agent_history_detail(profile, value, query)
                return
            if self.agent_processing_boundary_detail(name, mode, sid):
                return
            if (mode.startswith("agent-processing-") or mode == "agent-malformed-event") and (
                    sid == "sess-1" or mode.endswith("-stop-alias") and sid == "sess-canonical"):
                with self.server.lock:
                    recovering = self.server.profiles[name].get("agent_recovery_stage") == "recovering"
                    releases = self.server.agent_phase_release[name]
                    if recovering:
                        self.server.profiles[name]["counts"]["agent-processing-recovery-read"] += 1
                        read_number = self.server.profiles[name]["counts"]["agent-processing-recovery-read"]
                if recovering:
                    if mode.endswith("-stale") and read_number == 1:
                        # 请求开始时就冻结旧快照；发送新流以后放行也不能把它变成最新权威。
                        value = {"session_id": sid, "is_processing": False, "messages": [
                            {"id": "stale-processing", "role": "assistant", "status": "done", "createdAt": 1999,
                             "content": "过期状态快照不能覆盖新回复", "tools": [], "segments": [], "attachments": [], "choices": []}]}
                    if not self.wait_for_agent_phase(name, "processing-check", releases["processing-check"]):
                        self.reply(504, {"success": False, "message": "合成状态确认未放行", "data": None})
                        return
                    finished = releases["processing-done"].is_set()
                    if "-bad-" in mode and read_number == 1:
                        self.reply_agent_processing_failure(mode)
                        return
                    if ("-bad-" in mode or mode.endswith("-stale")) and read_number == 2:
                        if not self.wait_for_agent_phase(name, "processing-retry", releases["processing-retry"]):
                            self.reply(504, {"success": False, "data": None})
                            return
                    if mode.endswith("-stale") and read_number == 1:
                        self.reply(200, {"success": True, "message": "", "data": value})
                        return
                    result = "新的请求已完成" if mode.endswith("-stale") else "后台任务已完成并保存结果"
                    finished = finished or mode.endswith("-stale")
                    value = {"session_id": sid, "title": "合成科幻推荐", "is_processing": not finished,
                             "messages": [{"id": "processing-result", "role": "assistant", "status": "done", "createdAt": 2000,
                                           "content": result, "tools": [],
                                           "segments": [{"type": "text", "content": result}],
                                           "attachments": [], "choices": []}] if finished else []}
                    if mode.endswith("-stop-alias") and sid == "sess-canonical":
                        value["client_session_id"] = "sess-1"
        elif endpoint in {
            "api/v1/discover/source",
            "api/v1/recommend/tmdb_trending",
            "api/v1/authorization",
        }:
            value = []
        elif endpoint == "api/v1/danmaku/config":
            value = {"enabled": False, "sources": []}
        elif re.fullmatch(r"api/v1/subscribe/media/[A-Za-z0-9_-]+", endpoint):
            value = None
        elif endpoint == "api/v1/mediaserver/account-bindings":
            value = self.list_mediaserver_account_bindings(name)
        elif endpoint.startswith("api/v1/mediaserver/"):
            if mode == "mediaserver-parent-delayed":
                if endpoint == "api/v1/mediaserver/detail" and query.get("itemid") == ["series-100"]:
                    with self.server.lock:
                        profile["counts"]["media-parent-waiting"] += 1
                        release = profile["media_parent_release"]
                    if not release.wait(timeout=25):
                        with self.server.lock:
                            profile["counts"]["media-parent-timeout"] += 1
                        self.reply(504, {"success": False})
                        return
                value = self.mediaserver_fixture(endpoint, query, "mediaserver")
                if endpoint == "api/v1/mediaserver/detail" and query.get("itemid") == ["season-1"]:
                    value.pop("tmdb_id", None)
            else:
                value = self.mediaserver_fixture(endpoint, query, mode)
        elif endpoint.startswith("api/v1/user/config/"):
            cfg_key = endpoint.rsplit("/", 1)[-1]
            with self.server.lock:
                value = {"value": self.server.profiles[name]["user_configs"].get(cfg_key)}
        elif endpoint == "api/v1/media/search":
            if title == "galaxy" and page in {"1", "2"}:
                ids = range(121, 129) if page == "1" else [129]
                value = [self.media(item_id, "电影") for item_id in ids]
            else:
                value = []
        elif endpoint == "api/v1/media/source":
            value = [
                {"name": "TMDB", "media_source": "themoviedb", "media_types": ["电影", "电视剧"]},
                {"name": "豆瓣", "media_source": "douban", "media_types": ["电影", "电视剧"]},
                {"name": "MusicBrainz", "media_source": "musicbrainz", "media_types": ["音乐"]},
            ]
            if mode == "music-ready":
                value.append({"name": "MusicBrainz", "media_source": "musicbrainz", "media_types": ["音乐"]})
        elif endpoint == "api/v1/media/category":
            value = {"电影": ["动画电影", "外语电影"], "电视剧": ["国产剧", "欧美剧", "日韩动漫"]}
        elif re.fullmatch(r"api/v1/media/groups/[A-Za-z0-9_-]+", endpoint):
            value = [{"id": "eg-1", "name": "剧场版与正篇顺序", "group_count": 2, "episode_count": 24}]
        elif endpoint == "api/v1/rule/groups":
            value = {"rule_groups": [{"name": "4K 优先", "rule_string": "", "media_type": "电影"}]}
        elif endpoint == "api/v1/download/clients":
            value = [{"name": "Qbittorrent", "type": "qbittorrent"}]
        elif endpoint == "api/v1/download/paths":
            value = [{"name": "电影库", "save_path": "local:/downloads/movies", "download_path": "/downloads/movies"}]
        elif endpoint in {"api/v1/site", "api/v1/site/rss", "api/v1/site/media/music"}:
            value = [{"id": 3, "name": "合成站", "domain": "syn.example.test", "is_active": True, "pri": 1}]
            if mode == "site-duplicate" and endpoint == "api/v1/site":
                value = value * 2
        elif re.fullmatch(r"api/v1/site/test/[0-9]+", endpoint):
            value = None
        elif re.fullmatch(r"api/v1/site/icon/[0-9]+", endpoint):
            value = {
                "icon": "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
            }
        elif endpoint == "api/v1/history/transfer":
            with self.server.lock:
                rows = list(self.server.profiles[name]["history"])
            if mode == "history-pages":
                rows = [{"id": 1000 + index, "title": f"分页整理记录 {index:03d}", "type": "电影",
                         "status": index <= 90, "src": "/downloads/unique-tail.mkv" if index == 121 else "/downloads/dummy.mkv",
                         "dest": "/library/dummy.mkv", "date": "2026-12-14 10:00:00"}
                        for index in range(1, 122)]
            search = query.get("title", [""])[0].strip()
            status = query.get("status", [""])[0]
            if search:
                rows = [row for row in rows
                        if any(search.lower() in str(row.get(part, "")).lower() for part in ("title", "src", "dest"))]
            if status in {"true", "false"}:
                rows = [row for row in rows if bool(row.get("status")) == (status == "true")]
            size = int(query.get("count", ["30"])[0])
            index = (int(page) - 1) * size
            if mode == "history-pages":
                with self.server.lock:
                    counter = f"history-page:{status or 'all'}:{page}"
                    profile["counts"][counter] += 1
                    first_failed_page = counter == "history-page:false:2" and profile["counts"][counter] == 1
                    if search:
                        profile["counts"]["history-page:search"] += 1
                if first_failed_page:
                    self.reply(503, {"success": False, "message": "合成的第二页读取失败"})
                    return
            value = {"list": rows[index:index + size], "total": len(rows)}
        elif endpoint == "api/v1/transfer/queue":
            value = [
                {
                    "media": {"title": "合成待整理剧集", "title_year": "合成待整理剧集 (2026)"},
                    "season": 1,
                    "tasks": [
                        {
                            "fileitem": {
                                "storage": "local", "type": "file",
                                "path": "/downloads/tv/ep01.mkv", "name": "ep01.mkv",
                            },
                            "state": "waiting",
                        }
                    ],
                }
            ]
        elif endpoint == "api/v1/widget/context":
            value = {
                "version": 1,
                "owner": "0123456789abcdef0123456789abcdef",
                "availableContents": ["overview", "downloads", "imports", "subscriptions"],
            }
        elif endpoint == "api/v1/storage/catalog":
            value = [
                {"type": "local", "name": "本地", "icon": "mdi-harddisk", "remote": False},
                {"type": "smb", "name": "SMB", "icon": "mdi-folder-network", "remote": True},
            ]
        elif endpoint == "api/v1/storage/options":
            value = self.storage_options(mode)
        elif endpoint == "api/v1/storage/directories":
            value = []
        elif endpoint == "api/v1/workflow":
            with self.server.lock:
                value = list(self.server.profiles[name]["workflows"])
        elif endpoint == "api/v1/system/module-settings":
            with self.server.lock:
                enabled = self.server.profiles[name]["env"]["MODULE_ENABLE"].get("test", True)
            value = {"modules": [{"id": "test", "name": "合成模块", "enabled": enabled}]}
        elif endpoint == "api/v1/system/env":
            with self.server.lock:
                value = dict(self.server.profiles[name]["env"])
        elif endpoint == "api/v1/user":
            with self.server.lock:
                value = list(self.server.profiles[name]["users"])
        elif endpoint == "api/v1/message/web":
            if mode == "message-pages":
                if query.get("count") != ["20"] or page not in {"1", "2", "3"}:
                    self.reply(422, {"success": False})
                    return
                with self.server.lock:
                    counts = self.server.profiles[name]["counts"]
                    key = f"messages:page:{page}"
                    counts[key] += 1
                    unavailable = page == "2" and counts[key] == 1
                if unavailable:
                    self.reply(503, {"success": False})
                    return
                if page == "3":
                    value = [
                        {"id": 980, "mtype": "订阅", "title": "第三页的合成订阅", "text": "此前两页均无订阅通知"},
                        {"id": 981, "mtype": "整理", "title": "第三页的合成整理"},
                    ]
                else:
                    # 第二页模拟新近记录变动造成的整页重叠。
                    value = [{"id": 1000 - i, "mtype": "整理", "title": f"合成整理 {i:02d}"} for i in range(20)]
                self.reply(200, {"success": True, "message": "", "data": value})
                return
            value = [
                {
                    "id": 901, "mtype": "订阅", "title": "合成追剧 S01 已开始下载",
                    "text": "已匹配 2160p 中字版本并提交至 Qbittorrent。",
                    "image": "https://images.example.test/111/backdrop.png",
                    "reg_time": "2026-11-20 22:00:00",
                }
            ]
        elif endpoint in {"api/v1/search/last", "api/v1/search/title"} or endpoint.startswith("api/v1/search/media/"):
            if not self.permissions(mode)["search"]:
                self.reply(403, {"success": False})
                return
            value = [
                {
                    "torrent_info": {
                        "site": 3, "site_name": "合成站",
                        "title": "Synthetic.Movie.2025.2160p.WEB-DL.H265-SYN",
                        "description": "合成资源 4K 中字免费种",
                        "enclosure": "https://tracker.example.test/download/9001",
                        "size": 12_884_901_888.0, "seeders": 64, "peers": 5, "grabs": 120,
                        "downloadvolumefactor": 0.0, "uploadvolumefactor": 2.0,
                        "date_elapsed": "2小时", "labels": ["中字", "官方"], "pri_order": 99,
                        "media_source": "themoviedb", "media_id": "113",
                    },
                    "meta_info": {
                        "resource_pix": "2160p", "video_encode": "H265",
                        "edition": "WEB-DL", "season_episode": "",
                    },
                }
            ]
        elif endpoint == "api/v1/download":
            with self.server.lock:
                value = list(self.server.profiles[name]["downloads"])
        elif re.fullmatch(r"api/v1/download/(?:start|stop)/[a-z0-9]+", endpoint):
            parts_ep = endpoint.split("/")
            action, task_hash = parts_ep[3], parts_ep[4]
            with self.server.lock:
                for row in self.server.profiles[name]["downloads"]:
                    if row["hash"] == task_hash:
                        row["state"] = "downloading" if action == "start" else "unavailable"
            value = None
        elif endpoint == "api/v1/subscribe":
            with self.server.lock:
                value = list(self.server.profiles[name]["sub_items"])
            if mode == "subscribe-large-body":
                # 超过旧版 4 MiB 上限的有效信封，保持同样两条数据避免回归依赖大量卡片渲染。
                self.reply(200, {
                    "success": True, "message": "", "data": value,
                    "padding": "x" * (5 * 1024 * 1024),
                })
                return
        elif re.fullmatch(r"api/v1/subscribe/[0-9]+", endpoint):
            sub_id = int(endpoint.rsplit("/", 1)[-1])
            with self.server.lock:
                matched = next((row for row in self.server.profiles[name]["sub_items"] if row["id"] == sub_id), None)
            if matched is None:
                self.reply(404, {"success": False})
                return
            value = dict(matched)
        elif endpoint == "api/v1/subscribe/popular":
            if mode == "subscribe-popular-pages":
                self.subscribe_popular_fixture(name, query)
                return
            stype = query.get("stype", ["电影"])[0]
            item = self.media(101 if stype == "电影" else 111, stype)
            item["popularity"] = 420
            value = [item] if page == "1" else []
        elif endpoint == "api/v1/subscribe/shares":
            if mode == "subscribe-share-pages" and query.get("name"):
                if query.get("name") != ["galaxy"] or query.get("count") != ["30"] or page not in {"1", "2", "3"}:
                    self.reply(422, {"success": False})
                    return
                with self.server.lock:
                    counts = self.server.profiles[name]["counts"]
                    key = f"share-search:page:{page}"
                    counts[key] += 1
                    fail = page == "2" and counts[key] == 1
                if fail:
                    self.reply(503, {"success": False})
                    return
                indexes = range(1, 31) if page != "3" else [61]
                value = [
                    {"id": 1000 + i, "name": f"galaxy media {i}", "share_title": f"合成分享规则 {i:02d}",
                     "type": "电影", "media_source": "themoviedb", "media_id": str(9000 + i)}
                    for i in indexes
                ]
                self.reply(200, {"success": True, "message": "", "data": value})
                return
            value = [{
                "id": 601, "subscribe_id": 702, "share_title": "合成 4K 杜比洗版",
                "share_comment": "仅保留中字与杜比视界高码率版本", "share_user": "社区影迷",
                "share_uid": "uid-601", "name": "合成追剧", "year": "2025", "type": "电视剧",
                "media_source": "themoviedb", "media_id": "111", "season": 1,
                "poster": "https://images.example.test/111/poster.png", "vote": 8.8,
                "quality": "WEB-DL", "resolution": "4k", "effect": "杜比视界",
                "include": "中字", "total_episode": 12, "count": 18,
            }]
        elif endpoint == "api/v1/subscribe/calendar":
            if not query.get("start") or not query.get("end"):
                self.reply(422, {"detail": "start/end required"})
                return
            start = query["start"][0]
            if mode == "calendar-week-pages":
                try:
                    start_date = date.fromisoformat(start)
                    end_date = date.fromisoformat(query["end"][0])
                except ValueError:
                    self.reply(422, {"success": False})
                    return
                if (start_date.weekday() != 6 or end_date - start_date != timedelta(days=7)
                        or query.get("count") != ["100"] or page not in {"1", "2"}):
                    self.reply(422, {"success": False})
                    return
                with self.server.lock:
                    counts = self.server.profiles[name]["counts"]
                    key = f"calendar-week:page:{page}"
                    counts[key] += 1
                    fail = page == "2" and counts[key] == 1
                if fail:
                    self.reply(503, {"success": False})
                    return
                rows = range(1, 101) if page == "1" else [101]
                later_in_week = (start_date + timedelta(days=4)).isoformat()
                payload = {"items": [
                    {"date": start if index == 101 else later_in_week, "episodes": [],
                     "subscribe": {"id": 9700 + index, "name": f"合成日历第 {index} 条", "type": "电影",
                                   "media_source": "themoviedb", "media_id": str(9700 + index)}}
                    for index in rows
                ], "total": 101}
                self.reply(200, {"success": True, "message": "", "data": payload})
                return
            value = {
                "items": [{
                    "date": start,
                    "episodes": [{"episode_number": 10, "name": "合成首播集"}],
                    "runtime": 45,
                    "subscribe": {
                        "id": 702, "name": "合成追剧", "season": 1,
                        "poster": "https://images.example.test/111/poster.png",
                        "total_episode": 12, "completed_episode": 9,
                    },
                }],
                "total": 1,
            }
        elif endpoint == "api/v1/dashboard/cpu":
            value = 23.5
        elif endpoint == "api/v1/dashboard/network":
            value = [1024.0, 2048.0]
        elif endpoint == "api/v1/dashboard/memory":
            value = {"total": 8_589_934_592, "used": 4_294_967_296, "cached": 0, "available": 4_294_967_296}
        elif endpoint == "api/v1/dashboard/downloader":
            value = {"download_speed": 1024, "upload_speed": 512, "download_size": 4096, "upload_size": 8192, "free_space": 1_073_741_824}
            if mode == "downloader-partial":
                value = {"download_speed": False, "upload_speed": 0}
        elif endpoint == "api/v1/dashboard/system":
            value = {"hostname": "synthetic", "operating_system": "Fixture", "runtime": 600, "version": "v3-synthetic"}
        elif endpoint == "api/v1/dashboard/transfer":
            value = [1, 2, 0, 3, 1, 4, 2]
        elif endpoint == "api/v1/github/community":
            if os.environ.get("MOVIEPILOT_FIXTURE_MEDALS") == "1":
                value = {
                    "login": "jxxghp",
                    "medals": [
                        {"key": "maintainer", "at": "2024-06-01"},
                        {"key": "code", "tier": 4, "at": "2025-11-28"},
                        {"key": "pioneer", "at": "2024-05-01"},
                    ],
                }
            else:
                value = {"login": "synthetic", "medals": []}
        elif endpoint == "api/v1/dashboard/statistic":
            value = {
                "movie_count": 12, "tv_count": 8, "episode_count": None,
                "music_count": 5, "user_count": 1, "movie_count_month": 2,
                "tv_count_month": 1, "episode_count_month": 4, "music_count_month": 0,
            }
        elif endpoint == "api/v1/dashboard/storage":
            value = {"total_storage": 1_073_741_824, "used_storage": 536_870_912}
        elif endpoint == "api/v1/dashboard/schedule":
            schedule_name = (
                "合成媒体库扫描（已更新）" if mode == "schedule-updated" else "合成媒体库扫描"
            )
            value = [{
                "id": "fixture-library-scan", "name": schedule_name, "provider": "MoviePilot",
                "progress_enable": True, "progress": 37.5, "progress_text_i18n": "正在检查",
                "next_run_i18n": "明天 03:00",
            }]
        elif endpoint.startswith("api/v1/tmdb/credits/"):
            value = [self.person(501, "合成主演", "主角"), self.person(502, "合成配角", "配角")]
        elif endpoint.startswith("api/v1/tmdb/recommend/") or endpoint.startswith("api/v1/tmdb/similar/"):
            value = [self.media(102, "电影"), self.media(111, "电视剧")]
        elif re.fullmatch(r"api/v1/tmdb/person/[0-9]{3}", endpoint):
            person_id = int(endpoint.rsplit("/", 1)[-1])
            value = self.person(person_id, "合成主演" if person_id == 501 else f"合成人物 {person_id}", None)
        elif re.fullmatch(r"api/v1/tmdb/person/credits/[0-9]{3}", endpoint):
            value = [self.media(101, "电影"), self.media(111, "电视剧")]
        elif re.fullmatch(r"api/v1/tmdb/[0-9]+/[0-9]+", endpoint):
            # 固定目标第十集为三天后，列表同时覆盖已上映电影与即将播出的剧集。
            value = [{"episode_number": number, "air_date": (date.today() + timedelta(days=number - 7)).isoformat()}
                     for number in range(1, 13)]
        else:
            raw_id = endpoint.rsplit("/", 1)[-1]
            media_src = query.get("media_source", [""])[0]
            media_type = query.get("type_name", [""])[0]
            if media_src not in {"themoviedb", "imdb", "douban", "bangumi"} or media_type not in {"电影", "电视剧"}:
                self.reply(422, {"success": False})
                return
            digits = "".join(ch for ch in raw_id if ch.isdigit()) or "101"
            item_id = int(digits[-3:]) if len(digits) > 3 else int(digits)
            value = self.media(item_id, media_type, media_source=media_src, raw_id=raw_id)
        self.reply(200, {"success": True, "message": "", "data": value}, self.resource_headers(name))

    def subscribe_popular_fixture(self, name, query):
        """验证推荐分区、服务端条件和原页重试，保留业务路由的统一响应包络。"""
        scenarios = {
            ("电影", "count", "", ""): "movie-default",
            ("电影", "time", "", ""): "movie-latest",
            ("电视剧", "count", "", ""): "tv-default",
            ("电视剧", "rating", "", ""): "tv-rating",
            ("电视剧", "rating", "16", ""): "tv-animation",
            ("电视剧", "rating", "16", "8"): "tv-filtered",
        }
        stype, order, genre, rating = (query.get(key, [""])[0]
                                       for key in ("stype", "sort_type", "genre_id", "min_rating"))
        scenario = scenarios.get((stype, order, genre, rating))
        page = query.get("page", [""])[0]
        if (not scenario or query.get("count") != ["30"] or page not in {"1", "2", "3", "4"}
                or set(query) - {"stype", "sort_type", "genre_id", "min_rating", "count", "page"}):
            self.reply(422, {"success": False})
            return
        with self.server.lock:
            counts = self.server.profiles[name]["counts"]
            key = f"popular:{scenario}:page:{page}"
            counts[key] += 1
            failing = scenario == "tv-filtered" and page == "2" and counts[key] == 1
        if failing:
            self.reply(503, {"success": False})
            return
        if scenario == "tv-filtered":
            first = dict(self.media(111, stype), title="合成榜单第 1 季", season=1, popularity=420)
            second = dict(first, title="合成榜单第 2 季", season=2, popularity=320)
            third = dict(self.media(112, stype), title="合成榜单第三页", season=1, popularity=125)
            initial = [first] + [
                dict(self.media(1200 + i, stype), title=f"合成榜单首批 {i:02d}", season=1, popularity=200)
                for i in range(1, 30)
            ]
            value = {"1": initial, "2": [first, second], "3": [third], "4": []}[page]
        elif page == "1":
            titles = {
                "movie-default": "合成热门电影", "movie-latest": "合成最新电影",
                "tv-default": "合成热门剧集", "tv-rating": "合成高分剧集", "tv-animation": "合成动画剧集",
            }
            value = [dict(self.media(101 if stype == "电影" else 111, stype), title=titles[scenario], popularity=25)]
        else:
            value = []
        self.reply(200, {"success": True, "message": "", "data": value}, self.resource_headers(name))

    def media_coverage_endpoint(self, name, body):
        """核对原生剧、季、集详情的缺集查询，返回已完整入库的清单。"""
        with self.server.lock:
            mode = self.server.profiles[name]["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        try:
            data = json.loads(body)
        except (ValueError, TypeError):
            data = None
        if (not isinstance(data, dict) or data.get("media_source") != "themoviedb"
                or data.get("media_id") != "103516" or data.get("type") != "电视剧"
                or data.get("season") != 1 or not data.get("title")):
            self.reply(422, {"success": False})
            return
        with self.server.lock:
            self.server.profiles[name]["counts"]["POST api/v1/mediaserver/notexists"] += 1
        self.reply(200, {"success": True, "message": "", "data": []})

    def media_status_endpoint(self, name, body):
        """按当前实例内存订阅集合回传轻量入库与订阅状态，不访问外部服务。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/media/status"] += 1
            mode = profile["mode"]
            subscriptions = set(profile["subscriptions"])
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["discovery"]:
            self.reply(403, {"success": False})
            return
        try:
            items = json.loads(body)
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        results = []
        for item in items:
            media_id = str(item.get("media_id", ""))
            mtype = item.get("mtype")
            seasons = {
                str(season): "normal"
                for (sub_id, season) in subscriptions
                if sub_id == media_id and season is not None
            }
            subscribed = (media_id, None) in subscriptions if mtype == "电影" else bool(seasons)
            results.append({
                "item_id": f"emby-{media_id}" if media_id == "113" else None,
                "server": "Emby" if media_id == "113" else None,
                "subscribed": subscribed,
                "seasons": seasons,
            })
        self.reply(200, {"success": True, "message": "", "data": results}, self.resource_headers(name))

    def subscribe_create_endpoint(self, name, body):
        """单次记录合成订阅，测试确认与错误保留而不产生真实副作用。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/subscribe/"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["subscribe"]:
            self.reply(403, {"success": False})
            return
        if mode == "subscribe-failed":
            self.reply(503, {"success": False})
            return
        try:
            payload = json.loads(body)
            media_id = str(payload["media_id"])
            season = payload.get("season")
        except (KeyError, ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        with self.server.lock:
            self.server.profiles[name]["subscriptions"].add((media_id, season))
        self.reply(200, {"success": True, "message": "", "data": {"id": 9001}})

    def subscribe_update_endpoint(self, name, body):
        """单次更新合成订阅的高级过滤与洗版字段。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["PUT api/v1/subscribe/"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["subscribe"]:
            self.reply(403, {"success": False})
            return
        try:
            payload = json.loads(body)
            sub_id = int(payload["id"])
        except (KeyError, ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        with self.server.lock:
            for item in self.server.profiles[name]["sub_items"]:
                if item["id"] == sub_id:
                    for key, val in payload.items():
                        if key != "id":
                            item[key] = val
        self.reply(200, {"success": True, "message": "", "data": None})

    def subscribe_fork_endpoint(self, name, body):
        """单次响应分享订阅复用请求。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/subscribe/fork"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["subscribe"]:
            self.reply(403, {"success": False})
            return
        try:
            payload = json.loads(body)
            if not isinstance(payload, dict) or not payload.get("name"):
                raise ValueError()
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        self.reply(200, {"success": True, "message": "", "data": {"id": 9002}})

    def subscribe_delete_endpoint(self, name, endpoint):
        """单次移除合成订阅。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"DELETE {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["subscribe"]:
            self.reply(403, {"success": False})
            return
        if mode == "subscribe-failed":
            self.reply(503, {"success": False})
            return
        query = parse_qs(urlsplit(self.path).query)
        media_id = endpoint.rsplit("/", 1)[-1]
        raw_season = query.get("season", [None])[0]
        season = int(raw_season) if raw_season and raw_season.isdigit() else None
        with self.server.lock:
            self.server.profiles[name]["subscriptions"].discard((media_id, season))
        self.reply(200, {"success": True, "message": "", "data": None})

    def subscribe_status_endpoint(self, name, endpoint):
        """单次切换合成订阅暂停或恢复状态。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"PUT {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["subscribe"]:
            self.reply(403, {"success": False})
            return
        sub_id = int(endpoint.rsplit("/", 1)[-1])
        next_state = parse_qs(urlsplit(self.path).query).get("state", ["R"])[0]
        with self.server.lock:
            for item in self.server.profiles[name]["sub_items"]:
                if item["id"] == sub_id:
                    item["state"] = next_state
        self.reply(200, {"success": True, "message": "", "data": None})

    def subscribe_delete_by_id_endpoint(self, name, endpoint):
        """单次按 ID 删除合成订阅。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"DELETE {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["subscribe"]:
            self.reply(403, {"success": False})
            return
        sub_id = int(endpoint.rsplit("/", 1)[-1])
        with self.server.lock:
            self.server.profiles[name]["sub_items"] = [
                item for item in self.server.profiles[name]["sub_items"] if item["id"] != sub_id
            ]
        self.reply(200, {"success": True, "message": "", "data": None})

    def download_settings_endpoint(self, name, body):
        """校验表单部分失败重试及归类确认的四项快照，拒绝多发字段和重复执行。"""
        if name != "a" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(403, {"success": False})
            return
        try:
            data = json.loads(body)
        except ValueError:
            self.reply(400, {"success": False})
            return
        with self.server.lock:
            profile = self.server.profiles[name]
            counts = profile["counts"]
            result = {"downloader": "Qbittorrent", "hash": "a" * 40}
            valid = profile["mode"] == "task-settings" and bool(profile["downloads"])
            success = True
            if self.command == "PATCH":
                counts["task.patch"] += 1
                first = counts["task.patch"] == 1
                expected = {"downloader": "Qbittorrent", "upload_limit": 48}
                if first:
                    expected["category"] = "Drama"
                valid = valid and counts["task.patch"] <= 2 and expected == data
                success = not first
                result["results"] = [{"operation": "limits", "success": success, "message": ""}]
                if first:
                    result["results"].append({"operation": "category", "success": True, "message": ""})
                if valid:
                    profile["downloads"][0].update({"category": "Drama"} if first else {"upload_limit": 48})
            else:
                execute = data.get("execute") is True
                key = "task.execute" if execute else "task.preview"
                counts[key] += 1
                expected = {"downloader": "Qbittorrent", "smart_rename": False, "execute": execute}
                if execute:
                    expected.update(expected_current_path="/old", expected_target_path="/tv",
                                    expected_content_path="/old/series", expected_root_name=None)
                valid = valid and counts["task.preview"] == 1 and counts[key] == 1 and data == expected
                result.update(changed=True, executed=execute, current_save_path="/old", target_save_path="/tv",
                              current_content_path="/old/series", proposed_root_name=None, category="剧集")
                if valid and execute:
                    profile["downloads"][0]["save_path"] = "/tv"
            if not valid:
                counts["task.invalid"] += 1
        self.reply(200 if valid else 422, {"success": valid and success, "message": "", "data": result if valid else None})

    def download_delete_endpoint(self, name, endpoint):
        """单次删除合成下载任务。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"DELETE {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not self.permissions(mode)["manage"]:
            self.reply(403, {"success": False})
            return
        task_hash = endpoint.rsplit("/", 1)[-1]
        with self.server.lock:
            self.server.profiles[name]["downloads"] = [
                row for row in self.server.profiles[name]["downloads"] if row["hash"] != task_hash
            ]
        self.reply(200, {"success": True, "message": "", "data": None})

    def download_add_endpoint(self, name, body):
        """单次记录合成添加下载动作，严格校验搜索权限与请求体格式。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/download/add"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["search"]:
            self.reply(403, {"success": False})
            return
        try:
            payload = json.loads(body)
            if not isinstance(payload.get("torrent_in"), dict) or not payload["torrent_in"].get("title"):
                raise ValueError()
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        self.reply(200, {"success": True, "message": "", "data": {"download_id": "syn-dl-9001"}})

    def manual_transfer_endpoint(self, name, endpoint, body):
        """验证实际请求的音乐枚举与预览/后台参数，绝不操作文件。"""
        if name != "a" or self.headers.get("Authorization") != "Bearer synthetic-native-a":
            self.reply(403, {"success": False})
            return
        payload = json.loads(body)
        music = payload.get("music_type")
        match = payload.get("music_track_match", "strict")
        preview = payload.get("preview", False)
        query = parse_qs(urlsplit(self.path).query)
        valid = (
            isinstance(payload.get("fileitem"), dict) or isinstance(payload.get("fileitems"), list)
            or isinstance(payload.get("logid"), int)
        ) and (
            "overwrite_mode" not in payload and music in (None, "recording", "album")
            and match in ("strict", "ignore_duration", "sequential")
            and (match == "strict" or music == "album")
            and (not preview or query.get("background") == ["false"])
        )
        with self.server.lock:
            counts = self.server.profiles[name]["counts"]
            counts[f"POST {endpoint}"] += 1
            counts[f"manual:{'preview' if preview else 'submit'}:{music}:{match}"] += 1
        if not valid:
            self.reply(422, {"success": False, "message": "Invalid synthetic transfer request"})
        elif endpoint.endswith("/target-path"):
            self.reply(200, {"success": True, "data": {"target_storage": "local", "target_path": "/media/fixture"}})
        elif endpoint.endswith("/history"):
            self.reply(200, {"success": True, "data": {"history_count": 0}})
        elif preview:
            self.reply(200, {"success": True, "message": None, "data": {"items": [
                {"source": "/downloads/synthetic.flac", "target": "/media/fixture/synthetic.flac",
                 "success": True, "title": "原始预览标题", "type": "音乐"},
                {"source": "/downloads/missing.flac", "success": False, "message": "Synthetic source is unavailable"},
            ]}})
        else:
            self.reply(200, {"success": True, "message": None, "data": {"items": []}})

    def github_authorization_endpoint(self, name, endpoint, body):
        """合成授权服务只验证客户端合同与状态，没有外部 GitHub 请求。"""
        if name != "a" or self.headers.get("Authorization") != "Bearer synthetic-native-a":
            self.reply(403, {"success": False})
            return
        action = endpoint.rsplit("/", 1)[-1]
        with self.server.lock:
            profile = self.server.profiles[name]
            counts = profile["counts"]
            counts[f"{self.command} {endpoint}"] += 1
            configured = profile.get("github_configured", False)
            if (self.command, action) == ("POST", "manual"):
                payload = json.loads(body)
                if payload != {"token": "synthetic-github-input"}:
                    self.reply(400, {"success": False})
                    return
                configured = profile["github_configured"] = True
            elif (self.command, action) == ("DELETE", "token"):
                profile["github_configured"] = False
                self.reply(200, {"success": True, "message": "", "data": None})
                return
            elif (self.command, action) == ("POST", "start"):
                self.reply(200, {"success": True, "message": "", "data": {
                    "session_id": "fixture-device-code", "verification_uri": "https://github.com/login/device",
                    "user_code": "TEST-CODE", "expires_in": 60, "interval_seconds": 1,
                }})
                return
            elif (self.command, action) == ("POST", "poll"):
                if json.loads(body) != {"session_id": "fixture-device-code"}:
                    self.reply(400, {"success": False})
                    return
                state = "slow_down" if counts[f"{self.command} {endpoint}"] == 1 else "authorized"
                if state == "authorized":
                    profile["github_configured"] = True
                self.reply(200, {"success": True, "message": "", "data": {
                    "state": state, "message": "", "retry_after": 2, "status": None,
                }})
                return
            elif (self.command, action) != ("GET", "status"):
                self.reply(404, {"success": False})
                return
        self.reply(200, {"success": True, "message": "", "data": {
            "configured": configured, "valid": True if configured else None,
            "login": "fixture-github-user" if configured else None, "needs_reauthorization": False,
        }})

    def history_delete_endpoint(self, name, body):
        """单次删除合成整理历史记录。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["DELETE api/v1/history/transfer"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not self.permissions(mode)["manage"]:
            self.reply(403, {"success": False})
            return
        try:
            record_id = int(json.loads(body)["id"])
        except (KeyError, ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        with self.server.lock:
            self.server.profiles[name]["history"] = [
                row for row in self.server.profiles[name]["history"] if row["id"] != record_id
            ]
        self.reply(200, {"success": True, "message": "", "data": None})

    def file_recognition_endpoint(self, name):
        """提供正式识别信封，区分匹配成功、合法空上下文与 HTTP 200 业务拒绝。"""
        query = parse_qs(urlsplit(self.path).query)
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/media/recognize_file"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False, "message": "识别请求未认证", "data": None})
            return
        if not query.get("path"):
            self.reply(422, {"success": False, "message": "文件路径不能为空", "data": None})
            return
        if mode == "file-recognition-rejected":
            self.reply(200, {"success": False, "message": "合成识别请求被拒绝", "data": None})
            return
        context = {"meta_info": None, "media_info": None, "torrent_info": None}
        if mode != "file-recognition-empty":
            context.update({
                "meta_info": {
                    "name": "Synthetic Show", "title": "Synthetic.Show.S01E08.2160p.WEB-DL.H.265-TEST.mkv",
                    "type": "电视剧", "year": "2025", "begin_season": 1, "begin_episode": 8,
                    "season_episode": "S01E08", "resource_pix": "2160p", "resource_type": "WEB-DL",
                    "resource_team": "TEST", "video_encode": "H.265", "audio_encode": "DDP5.1",
                    "web_source": "NF", "media_source": "themoviedb", "media_id": "111",
                },
                "media_info": {
                    "title": "合成识别剧集", "original_title": "Synthetic Show", "type": "电视剧",
                    "year": "2025", "season": 1, "library_category": "合成剧集",
                    "media_source": "themoviedb", "media_id": "111", "overview": "用于验证文件识别结果的合成简介。",
                },
            })
        self.reply(200, {"success": True, "message": "", "data": context})

    def storage_endpoint(self, name, endpoint, body):
        """受控合成多存储目录列表、建目录与删除操作。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"POST {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not self.permissions(mode)["manage"]:
            self.reply(403, {"success": False})
            return
        try:
            payload = json.loads(body)
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        if endpoint == "api/v1/storage/manage":
            targets = {"local", "account-SMB-A", "account-SMB-a"} if mode == "storage-instances" else {"local"}
            target = payload.get("target")
            if name == "a" and target in targets and payload == {"target": target, "action": "support_transtype", "params": {}}:
                with self.server.lock:
                    self.server.profiles[name]["counts"][f"TRANSFERS {target}"] += 1
                choices = {"copy": "复制", "link": "硬链接"}
                if target != "account-SMB-a":
                    choices["move"] = "移动"
                self.reply(200, {"success": True, "message": "", "data": {"transtype": choices}})
                return
            # 仅本地实例已配置容量查询。
            if name != "a" or payload != {"target": "local", "action": "usage", "params": {}}:
                with self.server.lock:
                    self.server.unexpected["POST storage/manage unexpected operation"] += 1
                self.reply(422, {"success": False})
                return
            self.reply(200, {"success": True, "data": {"total": 1073741824, "available": 268435456}})
            return
        if mode == "storage-instances":
            self.storage_instance_endpoint(name, endpoint, payload)
            return
        if endpoint == "api/v1/storage/list":
            path_val = payload.get("path", "/")
            with self.server.lock:
                self.server.profiles[name]["counts"][f"STORAGE PATH {payload.get('storage', 'local')} {path_val}"] += 1
            if path_val == "/media/":
                items = [{"storage": payload.get("storage", "local"), "type": "file", "path": "/media/clip.mkv", "name": "clip.mkv", "extension": "mkv", "size": 524_288_000}]
            else:
                with self.server.lock:
                    items = list(self.server.profiles[name]["files"])
            self.reply(200, {"success": True, "message": "", "data": items})
        elif endpoint == "api/v1/storage/mkdir":
            folder = parse_qs(urlsplit(self.path).query).get("name", [""])[0]
            with self.server.lock:
                self.server.profiles[name]["files"].append({
                    "storage": payload.get("storage", "local"), "type": "dir",
                    "path": f"/{folder}/", "name": folder,
                })
            self.reply(200, {"success": True, "message": "", "data": None})
        else:
            target_path = payload.get("path")
            with self.server.lock:
                self.server.profiles[name]["files"] = [
                    item for item in self.server.profiles[name]["files"] if item["path"] != target_path
                ]
            self.reply(200, {"success": True, "message": "", "data": None})

    @staticmethod
    def storage_options(mode):
        """双 SMB 的身份仅大小写不同，配置首项故意放在家庭账号以检查旧别名。"""
        if mode == "storage-instances":
            return [
                {"id": "local", "type": "local", "name": "本地"},
                {"id": "account-SMB-a", "type": "smb", "name": "家庭 SMB"},
                {"id": "account-SMB-A", "type": "smb", "name": "工作 SMB"},
            ]
        return [{"type": "local", "name": "本地"}, {"type": "smb", "name": "SMB网络共享"}]

    def storage_instance_endpoint(self, name, endpoint, payload):
        """按实例隔离同路径与同 fileid；未知 ID 拒绝，不帮客户端选择另一个账号。"""
        reference = payload.get("storage", "local")
        reference = "account-SMB-a" if reference == "smb" else reference
        if reference not in {"local", "account-SMB-a", "account-SMB-A"}:
            self.reply(422, {"success": False, "message": "未知存储实例"})
            return
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"STORAGE {endpoint} {reference}"] += 1
            if endpoint == "api/v1/storage/list":
                profile["counts"][f"STORAGE PATH {reference} {payload.get('path', '/')}"] += 1
            files = profile.setdefault("storage_files", {}).setdefault(reference, [
                {"storage": reference, "type": "dir", "path": "/media/", "name": "media", "fileid": "shared-folder"},
                {"storage": reference, "type": "file", "path": "/sample.mkv", "name": "sample.mkv", "fileid": "shared-file", "extension": "mkv", "size": 1024},
            ])
            if endpoint == "api/v1/storage/list":
                data = [{"storage": reference, "type": "file", "path": "/media/clip.mkv", "name": "clip.mkv", "fileid": "shared-child", "extension": "mkv"}] if payload.get("path") == "/media/" else list(files)
            elif endpoint == "api/v1/storage/delete":
                files[:] = [item for item in files if item["path"] != payload.get("path")]
                data = None
            else:
                folder = parse_qs(urlsplit(self.path).query).get("name", [""])[0]
                files.append({"storage": reference, "type": "dir", "path": f"/{folder}/", "name": folder})
                data = None
        self.reply(200, {"success": True, "message": "", "data": data})

    def workflow_action_endpoint(self, name, endpoint):
        """单次响应工作流运行、启停与重置请求。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"POST {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not self.permissions(mode)["manage"]:
            self.reply(403, {"success": False})
            return
        parts_ep = endpoint.split("/")
        wf_id, action = int(parts_ep[3]), parts_ep[4]
        with self.server.lock:
            for wf in self.server.profiles[name]["workflows"]:
                if wf["id"] == wf_id:
                    if action == "run":
                        wf["run_count"] += 1
                        wf["state"] = "S"
                    elif action == "start":
                        wf["state"] = "W"
                    elif action == "pause":
                        wf["state"] = "P"
                    elif action == "reset":
                        wf["state"] = "W"
                        wf["result"] = None
        self.reply(200, {"success": True, "message": "", "data": None})

    def workflow_read_endpoint(self, name, endpoint):
        """返回工作流详情（含 actions/flows）、动作目录或社区分享列表。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not self.permissions(mode)["manage"]:
            self.reply(403, {"success": False})
            return
        if endpoint == "api/v1/workflow/actions":
            catalog = [
                {
                    "type": "ScanFileAction",
                    "name": "扫描目录",
                    "description": "扫描指定目录并输出媒体文件列表",
                    "data": {"source": "/downloads", "loop": False},
                },
                {
                    "type": "TransferFileAction",
                    "name": "整理文件",
                    "description": "识别并整理文件至目标媒体库",
                    "data": {"source": "/downloads", "target": "/video"},
                },
                {
                    "type": "SendMessageAction",
                    "name": "发送通知",
                    "description": "将执行结果推送至消息渠道",
                    "data": {"title": "工作流完成", "channel": "default"},
                },
            ]
            self.reply(200, {"success": True, "message": "", "data": catalog})
            return
        if endpoint == "api/v1/workflow/shares":
            query = parse_qs(urlsplit(self.path).query)
            if mode == "workflow-community-pages" and query.get("name"):
                page = query.get("page", ["1"])[0]
                if query["name"] != ["galaxy"] or query.get("count") != ["30"] or page not in {"1", "2", "3"}:
                    self.reply(422, {"success": False})
                    return
                with self.server.lock:
                    counts = self.server.profiles[name]["counts"]
                    key = f"workflow-share:page:{page}"
                    counts[key] += 1
                    fail = page == "2" and counts[key] == 1
                if fail:
                    self.reply(503, {"success": False})
                    return
                indexes = [61] if page == "3" else range(1, 31)
                shares = [
                    {"id": 1100 + index, "name": f"galaxy workflow {index}", "share_title": f"合成社区工作流 {index:02d}",
                     "share_user": "社区影迷", "count": index, "actions": "[]", "flows": "[]"}
                    for index in indexes
                ]
                self.reply(200, {"success": True, "message": "", "data": shares})
                return
            shares = [
                {
                    "id": 901,
                    "share_title": "每日热门榜单自动订阅",
                    "share_comment": "定时抓取热门榜单并按评分过滤自动加入订阅",
                    "share_user": "MoviePilot",
                    "name": "每日热门榜单自动订阅",
                    "description": "定时抓取热门榜单",
                    "timer": "0 8 * * *",
                    "trigger_type": "timer",
                    "actions": "[]",
                    "flows": "[]",
                    "count": 128,
                }
            ]
            self.reply(200, {"success": True, "message": "", "data": shares})
            return
        wf_id = int(endpoint.rsplit("/", 1)[-1])
        with self.server.lock:
            match = next((wf for wf in self.server.profiles[name]["workflows"] if wf["id"] == wf_id), None)
        if not match:
            self.reply(404, {"success": False})
            return
        match = json.loads(json.dumps(match))
        if mode == "workflow-incomplete":
            match.pop("flows", None)
        elif mode == "workflow-malformed":
            match["actions"][0]["data"] = "invalid-node-data"
        elif mode == "workflow-duplicate":
            match["actions"][1]["id"] = match["actions"][0]["id"]
        self.reply(200, {"success": True, "message": "", "data": match})

    def workflow_update_endpoint(self, name, endpoint, body):
        """单次保存画布编辑后的工作流节点与连线。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"PUT {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not self.permissions(mode)["manage"]:
            self.reply(403, {"success": False})
            return
        try:
            payload = json.loads(body)
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        wf_id = int(endpoint.rsplit("/", 1)[-1])
        with self.server.lock:
            profile.setdefault("workflow_writes", []).append({
                "payload_keys": sorted(payload),
                "expected_definition_revision": payload.get("expected_definition_revision"),
                "state_present": "state" in payload,
                "future_policy": payload.get("future_policy"),
                "node_inputs": payload.get("actions", [{}])[0].get("inputs") if payload.get("actions") else None,
                "node_retry": payload.get("actions", [{}])[0].get("retry") if payload.get("actions") else None,
                "node_future": payload.get("actions", [{}])[0].get("future_node") if payload.get("actions") else None,
                "flow_future": payload.get("flows", [{}])[0].get("future_edge") if payload.get("flows") else None,
            })
            for wf in self.server.profiles[name]["workflows"]:
                if wf["id"] == wf_id:
                    revision = wf.get("definition_revision")
                    expected = payload.get("expected_definition_revision")
                    if not isinstance(expected, int) or isinstance(expected, bool):
                        self.reply(428, {"success": False, "message": "expected_definition_revision is required"})
                        return
                    if mode == "workflow-conflict" or expected != revision:
                        self.reply(409, {"success": False, "message": "workflow definition changed"})
                        return
                    for key in ("name", "description", "timer", "trigger_type", "event_type",
                                "event_conditions", "execution_config", "actions", "flows"):
                        if key in payload:
                            wf[key] = payload[key]
                    wf["definition_revision"] = revision + 1
                    break
            else:
                self.reply(404, {"success": False})
                return
        self.reply(200, {"success": True, "message": "", "data": None})

    def workflow_fork_endpoint(self, name, body):
        """单次复用社区工作流分享至本地清单。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/workflow/fork"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not self.permissions(mode)["manage"]:
            self.reply(403, {"success": False})
            return
        try:
            payload = json.loads(body)
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        with self.server.lock:
            self.server.profiles[name]["workflows"].append({
                "id": 32,
                "name": payload.get("share_title") or payload.get("name") or "复用工作流",
                "description": payload.get("share_comment") or "",
                "timer": payload.get("timer") or "0 8 * * *",
                "trigger_type": "timer",
                "state": "W",
                "run_count": 0,
                "result": None,
                "actions": [],
                "flows": [],
            })
        self.reply(200, {"success": True, "message": "", "data": None})

    def system_env_update_endpoint(self, name, body):
        """单次更新受控白名单系统设置项，仅管理员可调用。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/system/env"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        if mode == "settings-save-failed":
            self.reply(200, {"success": False, "message": "合成配置保存失败"})
            return
        try:
            updates = json.loads(body)
            if not isinstance(updates, dict) or not updates:
                raise ValueError()
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        with self.server.lock:
            self.server.profiles[name]["env"].update(updates)
            for key in updates:
                self.server.profiles[name]["counts"][f"ENV {key}"] += 1
        self.reply(200, {"success": True, "message": "", "data": None})

    def system_setting_read_endpoint(self, name, endpoint):
        """按管理员权限返回八类专项系统设置与网络连通性测试结果。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not endpoint.startswith("api/v1/system/setting/public/"):
            self.reply(403, {"success": False})
            return
        if endpoint == "api/v1/system/update/status":
            self.reply(200, {
                "success": True, "message": "",
                "data": {"state": "idle", "current_version": "v3.0.0", "can_update": False,
                         "can_install": False, "updates": []},
            })
            return
        if endpoint == "api/v1/system/nettest/targets":
            targets = [
                {"id": "tmdb", "name": "TMDB API", "address": "api.themoviedb.org"},
                {"id": "github", "name": "GitHub", "address": "github.com"},
            ]
            self.reply(200, {"success": True, "message": "", "data": targets})
            return
        if endpoint == "api/v1/system/nettest":
            self.reply(200, {"success": True, "message": "", "data": {"time": 42.0}})
            return
        if endpoint == "api/v1/system/modulelist":
            self.reply(200, {
                "success": True, "message": "",
                "data": {"modules": [
                    {"id": "TheMovieDbModule", "name": "TMDB 元数据", "name_i18n": "TMDB 元数据"},
                    {"id": "QbittorrentModule", "name": "Qbittorrent 下载器", "name_i18n": "Qbittorrent 下载器"},
                ] + ([
                    {"id": "IndexerModule", "name": "站点索引", "name_i18n": "站点索引"},
                    {"id": "SubtitleModule", "name": "站点字幕", "name_i18n": "站点字幕"},
                ] if mode == "app-policies-disabled" else [])},
            })
            return
        if endpoint.startswith("api/v1/system/moduletest/"):
            self.reply(200, {"success": True, "message": "", "data": None})
            return
        if endpoint == "api/v1/media/recognize":
            self.reply(200, {
                "success": True, "message": "",
                "data": {
                    "meta_info": {
                        "name": "黑客帝国", "type": "电影", "resource_pix": "2160p",
                        "edition": "BluRay", "resource_team": "SYN",
                    },
                    "media_info": {
                        "title": "黑客帝国", "title_year": "黑客帝国 (1999)",
                        "type": "电影", "overview": "合成名称识别测试返回结果。",
                    },
                },
            })
            return
        if endpoint == "api/v1/system/ruletest":
            self.reply(200, {
                "success": True, "message": "",
                "data": {
                    "matched": True, "priority": 98, "rulegroup_name": "4K 优先",
                    "meta_info": {"name": "黑客帝国", "resource_pix": "2160p", "resource_team": "SYN"},
                    "media_info": {"title": "黑客帝国", "title_year": "黑客帝国 (1999)", "type": "电影"},
                },
            })
            return
        if endpoint == "api/v1/system/runscheduler":
            self.reply(200, {"success": True, "message": "", "data": None})
            return
        if endpoint == "api/v1/system/global/user":
            self.reply(
                200,
                {
                    "success": True,
                    "message": "",
                    "data": {
                        "AI_AGENT_ENABLE": mode != "agent-disabled",
                        "AI_AGENT_HIDE_ENTRY": mode == "agent-entry-hidden",
                        "AI_AGENT_PET": "",
                        "APP_AGENT_ENABLE": mode != "app-policies-disabled",
                        "APP_RESOURCE_SEARCH_ENABLE": mode not in {"resource-search-disabled", "app-policies-disabled"},
                        **({"MUSIC_ENABLE": False} if mode in {"music-disabled", "music-disabled-refreshed"} else {}),
                    },
                },
            )
            return
        key = endpoint.rsplit("/", 1)[-1]
        if mode == "settings-read-failed" and key in {"RssSites", "SEARCH_SOURCE", "Downloaders", "MediaServers"}:
            self.reply(403 if key == "SEARCH_SOURCE" else 500, {"success": False, "message": "合成配置读取失败"})
            return
        if mode == "settings-malformed" and key == "DefaultMusicSubscribeConfig":
            self.reply(200, {"success": True, "message": "", "data": {"value": []}})
            return
        if mode == "settings-malformed" and key in {"RssSites", "SEARCH_SOURCE"}:
            data = {"value": "invalid-array"} if key == "RssSites" else {}
            self.reply(200, {"success": True, "data": data})
            return
        defaults = {
            "Directories": [
                {
                    "name": "默认电影目录", "storage": "local", "download_path": "/downloads/movies",
                    "library_path": "/media/movies", "media_type": "电影", "media_category": "院线",
                    "extension": {"size": 9007199254740993},
                    "transfer_type": "link", "monitor_type": "downloader",
                }
            ],
            "Storages": self.storage_options(mode) if mode == "storage-instances" else [{"name": "本地存储", "type": "local"}],
            "Downloaders": [{
                "name": "Qbittorrent", "type": "qbittorrent", "enabled": True, "default": True,
                "config": {"host": "http://fixture.test", "custom": "keep", "incomplete_files_ext": True},
                "path_mapping": [["smb:/data:a", "D:/movies"]], "extension": 17,
            }],
            "MediaServers": [{
                "name": "Emby 主库", "type": "emby", "enabled": True, "default": True, "extension": 17,
                "config": {"host": "https://fixture.test", "play_host": "https://play.test", "custom": "keep"},
                "sync_interval": 0, "sync_libraries": ["all"],
            }],
            "Notifications": [{"name": "合成推送", "type": "wechat", "enabled": True, "switchs": ["整理入库", "订阅通知"]}],
            "UserFilterRuleGroups": [{"name": "4K 优先", "media_type": "电影", "rule_string": "4K > 1080P"}],
            "CustomIdentifiers": ["合成剧集 => 合成追剧"],
            "ScrapingSwitchs": {"movie_nfo": True, "movie_poster": "always", "tv_nfo": False, "extension": True},
            "IndexerSites": [3],
            "DefaultMusicSubscribeConfig": {
                "audio_format": "CUSTOM", "min_sample_rate": 88200, "sites": [3],
                "show_edit_dialog": 1, "extension": {"keep": True},
            },
            "MusicIndexerSites": [],
            "MusicRssSites": [],
            "RssSites": [3],
            "SubscribeFilterRuleGroups": ["4K 优先"],
            "BestVersionFilterRuleGroups": ["4K 优先"],
            "SearchFilterRuleGroups": ["4K 优先"],
            "SEARCH_SOURCE": "themoviedb,musicbrainz,douban",
        }
        with self.server.lock:
            value = self.server.profiles[name].get("setting_values", {}).get(key, defaults.get(key))
        self.reply(200, {"success": True, "message": "", "data": {"value": value}})

    def system_setting_update_endpoint(self, name, endpoint, body):
        """单次保存管理员专项系统配置项。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"POST {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        try:
            value = json.loads(body)
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        key = endpoint.rsplit("/", 1)[-1]
        if mode == "settings-save-failed" or (mode == "settings-partial-save-failed" and key == "IndexerSites"):
            self.reply(200, {"success": False, "message": "合成配置保存失败"})
            return
        with self.server.lock:
            profile = self.server.profiles[name]
            profile.setdefault("setting_values", {})[key] = value
            profile.setdefault("setting_writes", []).append({"key": key, "value": value})
        if mode == "storage-instances" and endpoint.endswith("/Directories") and isinstance(value, list):
            with self.server.lock:
                for row in value:
                    key = f"DIRECTORY {row.get('storage')}|{row.get('library_storage')}|{row.get('transfer_type')}"
                    self.server.profiles[name]["counts"][key] += 1
        self.reply(200, {"success": True, "message": "", "data": None})

    def user_mutate_endpoint(self, name, method, body):
        """单次创建或更新非敏感用户资料与权限配置。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"{method} api/v1/user/"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        try:
            payload = json.loads(body)
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        with self.server.lock:
            users = self.server.profiles[name]["users"]
            if method == "POST":
                users.append({
                    "id": 30, "name": payload.get("name", "new-user"),
                    "email": payload.get("email"),
                    "is_active": bool(payload.get("is_active", True)),
                    "is_superuser": bool(payload.get("is_superuser", False)),
                    "is_otp": False,
                    "permissions": payload.get("permissions") or {},
                })
            else:
                uid = payload.get("id")
                for row in users:
                    if row["id"] == uid:
                        row["email"] = payload.get("email")
                        row["is_active"] = bool(payload.get("is_active", True))
                        row["is_otp"] = bool(payload.get("is_otp", False))
                        row["avatar"] = payload.get("avatar")
                        row["settings"] = payload.get("settings") or {}
                        row["permissions"] = payload.get("permissions") or {}
        self.reply(200, {"success": True, "message": "", "data": None})

    def user_config_update_endpoint(self, name, endpoint, body):
        """单次持久化当前用户的界面模块编排配置。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"POST {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        try:
            payload = json.loads(body) if body else None
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        cfg_key = endpoint.rsplit("/", 1)[-1]
        with self.server.lock:
            self.server.profiles[name]["user_configs"][cfg_key] = payload
        self.reply(200, {"success": True, "message": "", "data": None})

    def logging_endpoint(self, name):
        """还原资源 Cookie、管理员、倒序快照与正数 length 持续 SSE 的真实日志协议。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/system/logging"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Cookie") != f"MoviePilot={self.resource_token(name)}":
            return self.reply(401, {"detail": "Not authenticated"})
        if name != "a":
            return self.reply(403, {"detail": "用户权限不足"})
        query = parse_qs(urlsplit(self.path).query)
        logfile = query.get("logfile", ["moviepilot.log"])[0]
        if logfile not in {"moviepilot.log", "plugins/demoplugin.log"}:
            return self.reply(404, {"detail": "Not Found"})
        if mode == "logs-failed":
            return self.reply(503, {"detail": "合成日志服务暂不可用"})
        title = "合成插件日志" if logfile.startswith("plugins/") else "合成系统日志"
        lines = [] if mode == "logs-empty" else [
            f"INFO 2026-11-21 09:50:01 {title} {number:03d}"
            for number in range(450, 0, -1)
        ]
        if lines and logfile.startswith("plugins/"):
            lines[:4] = [
                "INFO:     [MoviePilot] 2026-11-21 09:50:01,123 [-] demoplugin.py - 合成插件日志 450",
                "【WARNING】2026-11-21 09:50:01,123 demoplugin.py - 合成插件日志 449",
                "2026-11-21 09:50:01,123 [ERROR] [-] - demoplugin.py - 合成插件日志 448",
                "[DEBUG] 2026-11-21 09:50:01,123 [-] - demoplugin.py - 合成插件日志 447",
            ]
        if query.get("length") == ["-1"]:
            with self.server.lock:
                profile["counts"]["log-snapshot"] += 1
            raw = ("\n" + "\n\n".join(lines) if lines else "").encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(raw)
            return
        with self.server.lock:
            profile["counts"]["log-stream"] += 1
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            for line in lines[:50][::-1]:
                self.wfile.write(f"data: {line}\n\n".encode())
            while True:
                self.wfile.write(b": keepalive\n\n")
                self.wfile.flush()
                time.sleep(0.5)
        except OSError:
            pass  # 客户端主动取消流后结束本连接，不污染测试输出。

    def search_stream_endpoint(self, name, endpoint):
        """还原后端资源搜索 SSE 流协议：仅校验资源 Cookie，按序输出 append、replace 与 done 事件。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Cookie") != f"MoviePilot={self.resource_token(name)}":
            return self.reply(401, {"detail": "Not authenticated"})
        if not self.permissions(mode)["search"]:
            return self.reply(403, {"detail": "用户权限不足"})
        items = [
            {
                "torrent_info": {
                    "site": 3, "site_name": "合成站",
                    "title": "Synthetic.Movie.2025.2160p.WEB-DL.H265-SYN",
                    "description": "合成资源 4K 中字免费种",
                    "enclosure": "https://tracker.example.test/download/9001",
                    "size": 12_884_901_888.0, "seeders": 64, "peers": 5, "grabs": 120,
                    "downloadvolumefactor": 0.0, "uploadvolumefactor": 2.0,
                    "date_elapsed": "2小时", "labels": ["中字", "官方"], "pri_order": 99,
                    "media_source": "themoviedb", "media_id": "113",
                },
                "meta_info": {
                    "resource_pix": "2160p", "video_encode": "H265",
                    "edition": "WEB-DL", "season_episode": "",
                },
            }
        ]
        events = [
            {"type": "append", "stage": "searching", "value": 50, "text": "正在搜索 合成站 ...", "items": items, "total_items": 1},
            {"type": "replace", "stage": "filtered", "value": 100, "text": "过滤匹配完成，共 1 个资源", "items": items, "total_items": 1},
            {"type": "done", "stage": "done", "text": "搜索完成，共 1 个资源", "total_items": 1},
        ]
        body = "".join(f"data: {json.dumps(ev, ensure_ascii=False)}\n\n" for ev in events).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def plugin_list_endpoint(self, name):
        """按管理员权限返回插件市场或已安装原始数组载荷。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/plugin/"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        state = parse_qs(urlsplit(self.path).query).get("state", ["installed"])[0]
        with self.server.lock:
            rows = list(
                self.server.profiles[name]["market_plugins"]
                if state == "market"
                else self.server.profiles[name]["installed_plugins"]
            )
        self.reply(200, {"success": True, "message": "", "data": rows})

    def plugin_stats_endpoint(self, name, endpoint):
        """返回插件安装统计或评分映射，供插件卡片展示下载量与评分。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        if endpoint == "api/v1/plugin/statistic":
            self.reply(200, {"success": True, "message": "", "data": {"AutoSignIn": 3200, "DemoPlugin": 120}})
        else:
            self.reply(
                200,
                {
                    "success": True,
                    "message": "",
                    "data": {
                        "AutoSignIn": {"average_rating": 4.8, "rating_count": 42},
                        "DemoPlugin": {"average_rating": 4.9, "rating_count": 15},
                    },
                },
            )

    def notice_endpoint(self, name, endpoint, body):
        """模拟渠道回执错位与全局通知设置的部分失败。"""
        if name != "a" or self.headers.get("Authorization") != "Bearer synthetic-native-a":
            self.reply(403, {"success": False, "message": "请求不匹配"})
            return
        request = json.loads(body) if body else {}
        command = (self.command, endpoint.removeprefix("api/v1/"))
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"{self.command} {endpoint}"] += 1
            connection = {"id": "probe", "name": "合成渠道", "provider": "telegram", "mode": "standard",
                          "identity_namespace": "test:1", "enabled": True, "revision": 3}
            route = profile.setdefault("probe_route", {"connection_id": "probe", "identity_namespace": "test:1",
                                                       "enabled": True, "message_types": ["订阅", "扩展事件"], "revision": 4})
            if command == ("GET", "notification/channels"):
                value = {"connections": [connection], "notifications": [route], "interactions": [], "admission_modes": {}}
            elif command == ("GET", "notification/channels/probe/connection"):
                value = {"revision": 3, "values": {}, "editable_fields": []}
            elif command == ("PUT", "notification/channels/probe/notification"):
                if request != {"enabled": False, "message_types": ["订阅", "扩展事件"], "expected_revision": 4}:
                    self.reply(400, {"success": False, "message": "范围或版本不符"})
                    return
                attempt = profile["counts"][f"PUT {endpoint}"]
                if attempt == 1:
                    value = dict(route, connection_id="other", revision=5, enabled=False)
                elif attempt == 2:
                    value = dict(route, revision=2, enabled=False)
                else:
                    route.update(revision=5, enabled=False)
                    value = route
            elif command == ("GET", "system/setting/NotificationSwitchs"):
                value = {"value": profile.get("notice_switches")}
            elif command == ("GET", "system/setting/NotificationSendTime"):
                if profile["counts"][f"GET {endpoint}"] == 1:
                    self.reply(200, {"success": False, "message": "读取失败"})
                    return
                value = {"value": profile.get("notice_time", [{"start": "08:30", "end": "07:00"}, {"start": "12:00:30", "end": "13:00"}])}
            elif command == ("POST", "system/setting/NotificationSwitchs"):
                if len(request) != 9 or request[0] != {"type": "资源下载", "action": "user,admin", "missing_user": "admin"}:
                    self.reply(400, {"success": False, "message": "范围不匹配"})
                    return
                profile["notice_switches"] = request
                value = None
            elif command == ("POST", "system/setting/NotificationSendTime"):
                if profile["counts"][f"POST {endpoint}"] == 1 or request != [{"start": "22:00", "end": "07:00"}, {"start": "12:00:30", "end": "13:00"}]:
                    self.reply(200, {"success": False, "message": "写入失败"})
                    return
                profile["notice_time"] = request
                value = None
            else:
                self.reply(400, {"success": False, "message": "请求不匹配"})
                return
            self.reply(200, {"success": True, "message": "", "data": value})

    def directory_categories_endpoint(self, name, endpoint):
        """为目录编辑器提供服务端分类及旧路径迁移数据。"""
        if name != "a" or self.headers.get("Authorization") != "Bearer synthetic-native-a":
            self.reply(403, {"success": False})
            return
        with self.server.lock:
            self.server.profiles[name]["counts"][f"GET {endpoint}"] += 1
        value = {
            "schema_version": 2,
            "categories": [
                {"id": "Movie.Main", "name": "院线", "path": ["院线"], "enabled": True, "media_type": "电影"},
                {"id": "Movie.Off", "name": "已停用", "path": ["已停用"], "enabled": False, "media_type": "电影"},
                {"id": "TV.Chinese", "name": "国产剧", "path": ["国产剧"], "enabled": True, "media_type": "电视剧"},
            ],
        }
        self.reply(200, {"success": True, "message": "", "data": value})

    def site_editor_endpoint(self, name, endpoint, body):
        """站点列表只含摘要，编辑必须先读完整详情且按业务回执确认保存。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"{self.command} {endpoint}"] += 1
            mode = profile["mode"]
            row = profile.setdefault("setting_values", {}).get("SiteDetail", {
                "id": 3, "name": "合成站", "url": "https://syn.example.test", "domain": "syn.example.test",
                "pri": 1, "is_active": True, "timeout": 0, "cookie": "fixture", "ua": "demo", "apikey": "demo",
                "filter": "custom", "proxy": 1, "render": 0, "public": 1,
                "note": {"id": 9007199254740993}, "limit_interval": 60, "limit_count": 3, "limit_seconds": 0,
                "downloader": "Offline", "extension": 42,
            })
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if self.command == "GET":
            if mode == "settings-read-failed":
                self.reply(503, {"success": False})
                return
            # 对齐 v3 的直接详情响应，服务端省略空值。
            self.reply(200, row)
            return
        if mode == "settings-save-failed":
            self.reply(200, {"success": False, "message": "合成保存失败", "data": None})
            return
        try:
            value = json.loads(body)
            if not isinstance(value, dict) or not value.get("url") or not urlsplit(self.path).path.endswith("/"):
                raise ValueError()
            if self.command == "PUT" and (value.get("id") != 3 or not row.keys() <= value.keys()):
                raise ValueError()
            if self.command == "POST" and any(key in value for key in ("name", "id", "domain")):
                raise ValueError()
        except (ValueError, TypeError):
            self.reply(422, {"success": False})
            return
        key = "SiteDetail" if self.command == "PUT" else "SiteNew"
        with self.server.lock:
            profile.setdefault("setting_values", {})[key] = value
            profile.setdefault("setting_writes", []).append({"key": key, "value": value})
        self.reply(200, {"success": True, "message": "", "data": None})

    def site_userdata_endpoint(self, name):
        """返回站点最新非敏感上/下载量与做种数，供站点卡片展示流量比例图示。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/site/userdata/latest"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a" and not self.permissions(mode)["manage"]:
            self.reply(403, {"success": False})
            return
        rows = [
            {
                "domain": "synthetic.test",
                "name": "合成主站",
                "upload": 12_884_901_888_000,
                "download": 3_221_225_472_000,
                "ratio": 4.0,
                "seeding": 48,
            }
        ]
        self.reply(200, {"success": True, "message": "", "data": rows})

    def plugin_action_endpoint(self, name, endpoint):
        """单次响应管理员插件安装或重置请求。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        parts_ep = endpoint.split("/")
        action, plugin_id = parts_ep[3], parts_ep[4]
        if action == "install":
            with self.server.lock:
                for row in self.server.profiles[name]["market_plugins"]:
                    if row["id"] == plugin_id:
                        row["installed"] = True
                        row["has_update"] = False
        self.reply(200, {"success": True, "message": "", "data": {"restart_required": False}})

    def plugin_delete_endpoint(self, name, endpoint):
        """单次响应管理员卸载插件请求。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"DELETE {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        plugin_id = endpoint.rsplit("/", 1)[-1]
        with self.server.lock:
            self.server.profiles[name]["installed_plugins"] = [
                row for row in self.server.profiles[name]["installed_plugins"] if row["id"] != plugin_id
            ]
        self.reply(200, {"success": True, "message": "", "data": None})

    def plugin_agent_pets_endpoint(self, name):
        """返回已启用插件声明的 Agent 助手形象清单。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/plugin/agent_pets"] += 1
            mode = profile["mode"]
            version = profile.setdefault("pet_fixture_version", f"1.2.0-dismissal-{time.time_ns()}")
        if mode == "expired":
            self.reply(401, {"success": False})
            return
        self.reply(
            200,
            [
                {
                    "plugin_id": "VueCompatDemo",
                    "plugin_name": "测试助手形象",
                    "key": "dismissal-renderer",
                    "name": "测试渲染助手",
                    "description": "弹窗关闭回归用例",
                    "mode": "renderer",
                    "api_version": 1,
                    "remote_url": "/api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js",
                    "plugin_version": version,
                },
                {
                    "plugin_id": "VueCompatDemo",
                    "plugin_name": "测试助手形象",
                    "key": "dismissal-stage",
                    "name": "测试舞台助手",
                    "description": "全屏舞台弹窗关闭回归用例",
                    "mode": "stage",
                    "api_version": 1,
                    "remote_url": "/api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js",
                    "plugin_version": version,
                },
            ],
        )

    def plugin_remotes_endpoint(self, name):
        """返回合成 Vue 联邦插件远程入口清单（完全无前端 HTML / 3000 端口依赖）。"""
        query = parse_qs(urlsplit(self.path).query)
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/plugin/remotes"] += 1
            mode = profile["mode"]
        if mode == "expired":
            self.reply(401, {"success": False})
            return
        if query.get("token", [""])[0] != "moviepilot":
            self.reply(403, {"detail": "Forbidden"})
            return
        self.reply(
            200,
            [
                {
                    "id": "VueCompatDemo",
                    "url": "/api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js?v=1.2.0",
                    "name": "合成远程组件插件",
                    "version": "1.2.0",
                    "bundle_hash": "a1b2c3d4e5f6",
                }
            ],
        )

    def plugin_remote_entry_js_endpoint(self, name):
        """返回可被 @module-federation/enhanced/runtime 加载的 ESM 合成联邦插件容器。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js"] += 1
            mode = profile["mode"]
        if (mode == "expired"
                or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}"
                or self.headers.get("Cookie") != f"MoviePilot={self.resource_token(name)}"):
            self.reply(401, {"success": False})
            return
        with self.server.lock:
            simulate_expiry = mode == "pet-cookie-refresh-once" and not profile["counts"]["pet-resource-first-401"]
            if simulate_expiry:
                profile["counts"]["pet-resource-first-401"] += 1
        if simulate_expiry:
            self.reply(401, {"detail": "Synthetic resource cookie expired"})
            return
        js_body = r"""
let sharedScope = null;

export function init(scope) {
  sharedScope = scope;
}

async function resolveSharedVue(scope) {
  const pkg = scope && scope.vue;
  if (!pkg) throw new Error('Shared vue not found in federation shareScope');
  const versions = Object.values(pkg);
  if (!versions.length) throw new Error('Shared vue version map is empty');
  const entry = versions[0];
  if (typeof entry.lib === 'function') return entry.lib();
  if (typeof entry.get === 'function') {
    const factory = await entry.get();
    return typeof factory === 'function' ? factory() : factory;
  }
  return entry;
}

function createDemoComponent(Vue, mode) {
  const { defineComponent, h, ref, onMounted, resolveComponent } = Vue;
  return defineComponent({
    name: mode === 'Config' ? 'VueCompatDemoConfig' : 'VueCompatDemoPage',
    emits: ['close', 'switch', 'save', 'action'],
    props: {
      api: { type: Object, required: true },
      hostSdk: { type: Object, default: null },
      initialConfig: { type: Object, default: () => ({}) },
      pluginId: { type: String, default: 'VueCompatDemo' },
    },
    setup(props, { emit }) {
      const apiStatus = ref('正在经 Native Bridge 请求状态…');
      const tokenAudit = ref('校验中…');
      const confirmResult = ref('尚未触发确认框');
      const nativeCapResult = ref('尚未校验本地能力');
      const refreshCount = ref(0);

      function buildTinyWavBase64() {
        const sampleRate = 8000;
        const numSamples = 1600;
        const dataSize = numSamples * 2;
        const buf = new ArrayBuffer(44 + dataSize);
        const view = new DataView(buf);
        const writeStr = (off, str) => {
          for (let i = 0; i < str.length; i++) view.setUint8(off + i, str.charCodeAt(i));
        };
        writeStr(0, 'RIFF');
        view.setUint32(4, 36 + dataSize, true);
        writeStr(8, 'WAVE');
        writeStr(12, 'fmt ');
        view.setUint32(16, 16, true);
        view.setUint16(20, 1, true);
        view.setUint16(22, 1, true);
        view.setUint32(24, sampleRate, true);
        view.setUint32(28, sampleRate * 2, true);
        view.setUint16(32, 2, true);
        view.setUint16(34, 16, true);
        writeStr(36, 'data');
        view.setUint32(40, dataSize, true);
        for (let i = 0; i < numSamples; i++) {
          const sample = Math.round(Math.sin((2 * Math.PI * 440 * i) / sampleRate) * 6000);
          view.setInt16(44 + i * 2, sample, true);
        }
        let bin = '';
        const bytes = new Uint8Array(buf);
        for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
        return btoa(bin);
      }

      async function onVerifyNativeCaps() {
        try {
          const native = props.hostSdk && props.hostSdk.native;
          if (!native) {
            nativeCapResult.value = '本地能力失败：缺少 hostSdk.native';
            return;
          }
          const caps = await native.device.getCapabilities();
          const hasAudioRec = Array.isArray(caps.capabilities) && caps.capabilities.includes('audio.record');
          const hasAudioPlay = Array.isArray(caps.capabilities) && caps.capabilities.includes('audio.play');
          const hasPlayNative = Array.isArray(caps.capabilities) && caps.capabilities.includes('media.playNative');
          await native.device.copyText('mp-native-cap-ok');
          const clip = await native.device.readClipboard();
          const awakeOn = await native.device.keepAwake(true);
          const awakeOff = await native.device.keepAwake(false);
          const recStatus = await native.audio.getRecordStatus();
          const wavB64 = buildTinyWavBase64();
          const playRes = await native.audio.play({ base64: wavB64, mimeType: 'audio/wav', volume: 0.2 });
          const stopRes = await native.audio.stop();
          if (
            caps.platform === 'ios' &&
            hasAudioRec &&
            hasAudioPlay &&
            hasPlayNative &&
            clip.text === 'mp-native-cap-ok' &&
            awakeOn.enabled === true &&
            awakeOff.enabled === false &&
            recStatus.state === 'idle' &&
            playRes.playbackId &&
            stopRes.stopped === true
          ) {
            nativeCapResult.value = '本地能力与音频播放自检通过 (' + caps.capabilities.length + ' 项)';
          } else {
            nativeCapResult.value = '本地能力校验不完整：' + JSON.stringify({ caps: caps.platform, clip: clip.text, rec: recStatus.state });
          }
        } catch (err) {
          nativeCapResult.value = '本地能力异常：' + (err && err.message ? err.message : String(err));
        }
      }

      async function loadStatus() {
        try {
          const res = await props.api.get('plugin/VueCompatDemo/status');
          const msg = (res && res.message) ? res.message : JSON.stringify(res);
          const count = (res && res.data && res.data.items) ? res.data.items : 0;
          apiStatus.value = 'API 代理返回：' + msg + ' · 条目 ' + count;
        } catch (err) {
          apiStatus.value = 'API 代理失败：' + (err && err.message ? err.message : String(err));
        }
      }

      onMounted(() => {
        let hasAuth = false;
        try {
          hasAuth = window.localStorage.getItem('auth') !== null;
        } catch (_) {}
        tokenAudit.value = hasAuth ? '检测到 auth 残留' : '零令牌安全校验通过';
        loadStatus();
        if (props.hostSdk && props.hostSdk.shell && typeof props.hostSdk.shell.registerButton === 'function') {
          props.hostSdk.shell.registerButton({
            title: '刷新状态',
            icon: 'mdi-refresh',
            action: () => {
              refreshCount.value += 1;
              loadStatus();
            },
          });
        }
      });

      function onTriggerToast() {
        if (props.hostSdk && props.hostSdk.ui && props.hostSdk.ui.toast) {
          props.hostSdk.ui.toast.success('原生 Toast 桥接成功');
        }
      }

      async function onTriggerConfirm() {
        if (props.hostSdk && props.hostSdk.ui && typeof props.hostSdk.ui.confirm === 'function') {
          const ok = await props.hostSdk.ui.confirm({
            title: '原生确认测试',
            content: '来自联邦插件的原生确认弹窗',
            confirmText: '确定',
            cancelText: '取消',
          });
          confirmResult.value = ok ? '原生确认结果：已确认' : '原生确认结果：已取消';
        }
      }

      return () => {
        const VCard = resolveComponent('VCard');
        const VCardTitle = resolveComponent('VCardTitle');
        const VCardText = resolveComponent('VCardText');
        const VBtn = resolveComponent('VBtn');
        const VChip = resolveComponent('VChip');

        // 故意包裹一层全宽白色不透明根容器，用于验证 Layer 3 视觉融合自动将其洗净为透明
        return h(
          'div',
          {
            class: 'demo-opaque-wrapper',
            style: {
              width: '100%',
              minHeight: '460px',
              backgroundColor: 'rgb(255, 255, 255)',
              padding: '16px',
              boxSizing: 'border-box',
            },
          },
          [
            h(
              VCard,
              { class: 'mb-4', variant: 'flat' },
              {
                default: () => [
                  h(
                    'div',
                    {
                      style: {
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        padding: '12px 16px 4px',
                        gap: '8px',
                      },
                    },
                    [
                      h(VCardTitle, { class: 'pa-0' }, () => '合成联邦插件运行正常'),
                      h('div', { style: { display: 'flex', alignItems: 'center', gap: '8px' } }, [
                        h(
                          VBtn,
                          {
                            size: 'small',
                            variant: 'tonal',
                            color: 'primary',
                            onClick: () => {
                              refreshCount.value += 1;
                              loadStatus();
                            },
                          },
                          () => '刷新状态'
                        ),
                        h(
                          VBtn,
                          {
                            size: 'small',
                            variant: 'tonal',
                            color: 'secondary',
                            'aria-label': '关闭插件',
                            style: { display: __NATIVE_SHOW_CLOSE__ ? '' : 'none' },
                            onClick: () => emit('close'),
                          },
                          () => '关闭插件'
                        ),
                      ]),
                    ]
                  ),
                  h(VCardText, null, () => [
                    h('div', { style: { marginBottom: '10px', fontSize: '14px' } }, apiStatus.value),
                    h(
                      'div',
                      { style: { display: 'flex', flexWrap: 'wrap', gap: '8px', marginBottom: '12px' } },
                      [
                        h(VChip, { color: 'success', size: 'small', variant: 'tonal' }, () => tokenAudit.value),
                        h(VChip, { color: 'primary', size: 'small', variant: 'tonal' }, () => '本地预热联邦运行时 v2'),
                        h(VChip, { color: 'info', size: 'small', variant: 'tonal' }, () => '刷新次数 ' + refreshCount.value),
                      ]
                    ),
                    h('div', { style: { fontSize: '13px', opacity: '0.85' } }, confirmResult.value),
                    h('div', { style: { fontSize: '13px', opacity: '0.9', marginTop: '6px' } }, nativeCapResult.value),
                  ]),
                ],
              }
            ),
            h(
              VCard,
              { variant: 'flat' },
              {
                default: () => [
                  h(VCardTitle, null, () => '原生能力桥接验证'),
                  h(VCardText, null, () => [
                    h(
                      'div',
                      { style: { display: 'flex', flexWrap: 'wrap', gap: '12px' } },
                      [
                        h(
                          VBtn,
                          { color: 'primary', variant: 'flat', onClick: onTriggerToast },
                          () => '触发原生 Toast'
                        ),
                        h(
                          VBtn,
                          { color: 'secondary', variant: 'tonal', onClick: onTriggerConfirm },
                          () => '触发原生确认框'
                        ),
                        h(
                          VBtn,
                          { color: 'success', variant: 'tonal', onClick: onVerifyNativeCaps },
                          () => '自检原生音频与硬件能力'
                        ),
                      ]
                    ),
                  ]),
                ],
              }
            ),
          ]
        );
      };
    },
  });
}

/** 创建实际挂载到独立窗口的插件形象，验证桥接状态与弹窗往返。 */
function createPetComponent(Vue) {
  const { defineComponent, h, ref, onMounted, onBeforeUnmount } = Vue;
  return defineComponent({
    name: 'DismissalRegressionPet',
    props: { agent: Object, pet: Object },
    setup(props) {
      const visible = ref(false);
      const position = ref({ x: 0, y: 0 });
      const stage = props.pet.mode === 'stage';
      let unsubscribe;
      onMounted(() => {
        unsubscribe = props.agent.subscribe(state => {
          visible.value = state.pageVisible && !state.panelOpen;
          const viewport = state.viewport;
          position.value = {
            x: Math.max(0, viewport.width - 104),
            y: Math.max(0, viewport.height - 240),
          };
          if (stage) {
            props.pet.setBubbleAnchor(visible.value
              ? { ...position.value, width: 86, height: 96 } : null);
          }
        });
      });
      onBeforeUnmount(() => { if (unsubscribe) unsubscribe(); });
      return () => h('button', {
        type: 'button',
        'aria-label': stage ? '测试舞台助手' : '测试渲染助手',
        style: {
          position: stage ? 'fixed' : 'relative',
          left: stage ? position.value.x + 'px' : '0',
          top: stage ? position.value.y + 'px' : '0',
          width: '86px', height: '96px', borderRadius: '16px',
          border: 'none', color: 'white', background: '#3478f6',
          visibility: visible.value ? 'visible' : 'hidden',
        },
        onClick: () => props.agent.open(),
      }, stage ? '测试舞台助手' : '测试渲染助手');
    },
  });
}

/** 按请求的联邦暴露名称返回测试组件。 */
export async function get(moduleName) {
  const Vue = await resolveSharedVue(sharedScope);
  if (moduleName === './AgentPet' || moduleName === 'AgentPet') {
    return () => ({ __esModule: true, default: createPetComponent(Vue) });
  }
  if (moduleName === './Config' || moduleName === 'Config') {
    const comp = createDemoComponent(Vue, 'Config');
    return () => ({ __esModule: true, default: comp });
  }
  const comp = createDemoComponent(Vue, 'Page');
  return () => ({ __esModule: true, default: comp });
}
"""
        data = js_body.replace("__NATIVE_SHOW_CLOSE__", "false" if mode == "vue-no-close" else "true").encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/javascript; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def plugin_vue_demo_status_endpoint(self, name):
        """校验 Native Bridge 代发的鉴权 API 请求并返回状态数据。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/plugin/VueCompatDemo/status"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        self.reply(
            200,
            {
                "success": True,
                "message": "本地预热运行时直通成功 (v1.2.0)",
                "data": {"items": 42, "engine": "local-shell-v2"},
            },
        )

    def plugin_page_endpoint(self, name, endpoint):
        """返回插件原生 Vuetify JSON 页面或 Vue 远程组件声明。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        plugin_id = endpoint.rsplit("/", 1)[-1]
        if mode == "plugin-images" and plugin_id == "DemoPlugin":
            page = json.loads((Path(__file__).resolve().parents[2] / "shared/fixtures/plugin-dashboard-images.json").read_text())["page"]
            self.reply(200, {"success": True, "message": "", "data": {"page": page}})
            return
        if mode == "animated-images" and plugin_id == "DemoPlugin":
            page = [
                {"component": "VImg", "props": {"src": f"https://images.example.test/animated/{filename}", "alt": label}}
                for filename, label in [("two-frames.gif", "GIF"), ("two-frames.png", "APNG"),
                                        ("two-frames.webp", "WebP"), ("static.png", "PNG")]
            ]
            self.reply(200, {"success": True, "message": "", "data": {"page": page}})
            return
        if plugin_id == "VueCompatDemo":
            self.reply(200, {"success": True, "message": "", "data": {"render_mode": "vue", "page": []}})
            return
        page = [
            {
                "component": "VAlert",
                "props": {"type": "info", "text": "嵌套进度条", "title": "进度适配回归"},
                "content": [
                    {"component": "VProgressLinear", "props": {"model-value": 1, "height": "8px", "rounded": False}},
                    {
                        "component": "div",
                        "props": {"style": "position: relative; height: 10px; border-radius: 5px; overflow: hidden"},
                        "content": [
                            {"component": "VProgressLinear", "props": {"model-value": 120, "height": 10, "color": "error"}},
                            {"component": "VProgressLinear", "props": {"modelValue": "42", "height": 10, "color": "success", "bg-opacity": 0}},
                        ],
                    },
                ],
            },
            {
                "component": "VRow",
                "content": [
                    {
                        "component": "VAlert",
                        "props": {"type": "success"},
                        "text": "合成插件运行正常，今日已整理 12 项资源。",
                    },
                    {
                        "component": "VApexChart",
                        "props": {
                            "options": {
                                "chart": {"type": "pie"},
                                "title": {"text": "今日站点上传占比 (GB)"},
                                "labels": ["合成站 A", "合成站 B", "合成站 C"],
                            },
                            "series": [42.5, 28.0, 14.5],
                        },
                    },
                    {
                        "component": "VTable",
                        "content": [
                            {
                                "component": "thead",
                                "content": [
                                    {
                                        "component": "tr",
                                        "content": [
                                            {"component": "th", "text": "站点"},
                                            {"component": "th", "text": "状态"},
                                            {"component": "th", "text": "今日上传"},
                                        ],
                                    }
                                ],
                            },
                            {
                                "component": "tbody",
                                "content": [
                                    {
                                        "component": "tr",
                                        "content": [
                                            {"component": "td", "text": "合成站 A"},
                                            {"component": "td", "text": "正常"},
                                            {"component": "td", "text": "42.5 GB"},
                                        ],
                                    },
                                    {
                                        "component": "tr",
                                        "content": [
                                            {"component": "td", "text": "合成站 B"},
                                            {"component": "td", "text": "正常"},
                                            {"component": "td", "text": "28.0 GB"},
                                        ],
                                    },
                                ],
                            },
                        ],
                    },
                ],
            }
        ]
        self.reply(200, {"success": True, "message": "", "data": {"render_mode": "vuetify", "page": page}})

    def plugin_dashboard_meta_endpoint(self, name):
        """返回插件仪表板元信息清单。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/plugin/dashboard/meta"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        cards = [{"id": "DemoPlugin", "name": "合成插件统计", "key": ""}]
        if mode == "dashboard-mixed":
            cards[:0] = [
                {"id": "VueCompatDemo", "name": "远程空卡", "key": ""},
                {"id": "VueCompatDemo", "name": "远程参数卡", "key": "extra"},
            ]
        self.reply(200, {"success": True, "message": "", "data": cards})

    def plugin_dashboard_endpoint(self, name, endpoint):
        """返回原生 Vuetify 图表格式的插件仪表板卡片。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if name != "a":
            self.reply(403, {"success": False})
            return
        if mode == "dashboard-mixed" and "/VueCompatDemo" in endpoint:
            extra = endpoint.endswith("/extra")
            self.reply(200, {"success": True, "data": {
                "id": "VueCompatDemo", "key": "extra" if extra else "",
                "name": "远程参数卡" if extra else "远程空卡",
                "render_mode": " Vue " if extra else "vue",
                "elements": [{"component": "VChip", "text": "远程参数"}] if extra else [],
            }})
            return
        if mode == "plugin-images":
            page = json.loads((Path(__file__).resolve().parents[2] / "shared/fixtures/plugin-dashboard-images.json").read_text())["page"]
            self.reply(200, {"success": True, "data": {"id": "DemoPlugin", "name": "图片回归", "key": "", "render_mode": "vuetify", "elements": page}})
            return
        self.reply(
            200,
            {
                "success": True,
                "message": "",
                "data": {
                    "id": "DemoPlugin",
                    "name": "合成插件统计",
                    "key": "",
                    "render_mode": "vuetify",
                    "elements": [
                        {
                            "component": "VApexChart",
                            "props": {
                                "options": {
                                    "chart": {"type": "donut"},
                                    "title": {"text": "近 7 日任务分布"},
                                    "labels": ["自动整理", "站点签到", "字幕刮削"],
                                },
                                "series": [18, 12, 6],
                            },
                        }
                    ],
                },
            },
        )

    def wait_for_agent_bootstrap(self, name, release):
        """目录请求已计数后等待控制端放行；等待不持有状态锁，超时返回明确的 504。"""
        with self.server.lock:
            self.server.profiles[name]["counts"]["agent-bootstrap-delayed-waiting"] += 1
        released = release.wait(timeout=self.server.agent_bootstrap_timeout)
        with self.server.lock:
            outcome = "released" if released else "timeout"
            self.server.profiles[name]["counts"][f"agent-bootstrap-delayed-{outcome}"] += 1
        if not released:
            self.reply(504, {"success": False, "message": "合成 Agent 目录未收到释放指令", "data": None})
        return released

    def wait_for_agent_phase(self, name, phase, release):
        """挂起指定响应阶段，控制端显式放行；超时必须留下失败计数。"""
        with self.server.lock:
            self.server.profiles[name]["counts"][f"agent-{phase}-waiting"] += 1
        released = release.wait(timeout=self.server.agent_phase_timeout)
        with self.server.lock:
            self.server.profiles[name]["counts"][f"agent-{phase}-{'released' if released else 'timeout'}"] += 1
        return released

    def agent_processing_boundary_detail(self, name, mode, session_id):
        """新边界各自冻结原 GET 和事件，不重置认证前在途请求或代替 Store 决定提交。"""
        if mode not in {
            "agent-processing-false-eof-callback", "agent-processing-false-eof-manual",
            "agent-processing-false-eof-nonempty", "agent-processing-false-eof-auth",
            "agent-processing-false-eof-parallel",
            "agent-processing-false-eof-ack-explicit-done", "agent-processing-false-eof-ack-explicit-error",
            "agent-processing-false-eof-ack-direct-done", "agent-processing-false-eof-ack-direct-error",
        } or session_id != "sess-1":
            return False
        with self.server.lock:
            profile = self.server.profiles[name]
            if profile.get("agent_recovery_stage") != "recovering":
                return False
            profile["counts"]["agent-processing-recovery-read"] += 1
            ordinal = profile["counts"]["agent-processing-recovery-read"]
            releases = self.server.agent_phase_release[name]
            if mode.endswith("-manual"):
                phase = "processing-check" if ordinal == 1 else "processing-retry" if ordinal == 2 else "processing-final"
            elif mode.endswith("-callback") or "-eof-ack-" in mode:
                phase = "processing-check" if ordinal == 1 else "processing-retry"
            else:
                phase = "processing-check"
            release = releases[phase]
        if mode.endswith("-auth"):
            value = agent_processing_history(session_id, False, "旧认证状态快照不能覆盖新会话")
        elif mode.endswith("-manual"):
            value = agent_processing_history(session_id, ordinal == 2,
                "旧quiet状态快照不能覆盖手动读取" if ordinal == 1 else
                "手动读取仍在运行" if ordinal == 2 else "后台任务已完成并保存结果")
        elif mode.endswith("-callback"):
            value = agent_processing_history(session_id, ordinal == 1,
                None if ordinal == 1 else "已收到「合成后续命令」，推荐观看《合成电影 101》。")
        elif "-eof-ack-" in mode:
            value = agent_processing_history(session_id, ordinal == 1,
                None if ordinal == 1 else "后台任务已完成并保存结果")
        else:
            value = None
        if not self.wait_for_agent_phase(name, phase, release):
            self.reply(504, {"success": False, "message": "合成状态确认未放行", "data": None})
            return True
        if value is None:
            finished = releases["processing-done"].is_set()
            if mode.endswith("-parallel"):
                value = (agent_processing_parallel_history(session_id) if finished else
                         agent_processing_history(session_id, True))
            else:
                value = agent_processing_history(session_id, not finished,
                    "后台任务已完成并保存结果" if finished else "后台已保存的中间结果")
        if mode.endswith("-auth") and ordinal == 1:
            self.reply_agent_processing_auth_snapshot(name, value)
            return True
        self.reply(200, {"success": True, "message": "", "data": value})
        return True

    def agent_callback_endpoint(self, name, body):
        """返回业务拒绝、畸形或完整选择回执；重复成功仍为 false，检验客户端单次续发。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/message/agent/callback"] += 1
            mode = profile["mode"]
            release = self.server.agent_phase_release[name]["callback"]
        if self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False, "message": "", "data": None})
            return
        try:
            payload = json.loads(body)
            expected_callback = "synthetic:traditional" if mode in {"agent-callback-traditional", "agent-callback-traditional-null"} else "agent:choice:agent-choice-fixture:1"
            if (payload.get("session_id") != "sess-1" or payload.get("original_message_id") != "m2"
                    or payload.get("callback_data") != expected_callback):
                raise ValueError()
        except (ValueError, TypeError, AttributeError):
            self.reply(422, {"success": False, "message": "合成选择归属不匹配", "data": None})
            return
        if mode in {"agent-callback-delayed", "agent-processing-false-eof-callback"} and not self.wait_for_agent_phase(name, "callback", release):
            self.reply(504, {"success": False, "message": "合成回调未放行", "data": None})
            return
        if mode == "agent-callback-rejected":
            self.reply(200, {"success": False, "message": "合成选择被拒绝", "data": None})
            return
        if mode == "agent-callback-malformed":
            self.reply(200, {"success": True, "message": "", "data": {
                "message": "合成后续命令", "already_selected": "false", "display_message": "合成选项", "traditional": False,
            }})
            return
        traditional = mode in {"agent-callback-traditional", "agent-callback-traditional-null"}
        selection = {
            "choice_id": "agent-choice-fixture", "title": "合成选择卡", "prompt": "请选择合成后续操作",
            "selected_label": "合成选项", "selected_value": "合成后续命令",
            "selected_description": "仅执行合成流程", "buttons": [], "button_rows": [],
        }
        feedback = {key: value for key, value in selection.items() if key != "choice_id"}
        feedback["request_id"] = "agent-choice-fixture"
        data = {
            "message": "CALLBACK:synthetic-traditional" if traditional else "合成后续命令",
            "already_selected": False, "display_message": "仅执行合成流程", "session_id": None if traditional else "sess-1",
            "traditional": traditional, "original_message_id": "m2",
            "original_chat_id": "traditional-chat-fixture" if traditional else None,
            "choice_selection": None if traditional else selection, "feedback": None if traditional else feedback,
        }
        if mode in {"agent-callback-resume", "agent-callback-claimed"}:
            with self.server.lock:
                # 选择反馈已落库，客户端重新读取时收到不再包含按钮的原卡片。
                card = profile["agent_sessions"][0]["messages"][1]["choices"][0]
                card.update({key: value for key, value in feedback.items() if key != "request_id"})
                card["status"] = "selected"
                if profile["counts"]["POST api/v1/message/agent/callback"] > 1:
                    data["already_selected"] = mode == "agent-callback-claimed"
                    profile["counts"]["agent-rechecked"] += 1
        if mode == "agent-callback-traditional-null":
            # 传统来源可显式清空，不能被客户端缺省来源和旧卡片展示值补回。
            data.update({
                "original_message_id": None, "original_chat_id": None,
                "choice_selection": {
                    "choice_id": "agent-choice-fixture", "title": None, "prompt": "",
                    "selected_label": None, "selected_value": None, "selected_description": None,
                    "buttons": [], "button_rows": [],
                },
            })
        self.reply(200, {"success": True, "message": "", "data": data})

    def agent_controlled_stream(self, name, mode, payload, ordinal):
        """真实响应头与逐帧刷新覆盖 ACK、完整流回退及离页后的保护交付，不替代客户端归约。"""
        sid = payload["session_id"]
        assistant_id = f"assistant-server-{ordinal}"
        is_ack = mode.startswith("agent-steering-ack") and ordinal > 1
        phase = "protected" if mode == "agent-protected" else "main"
        with self.server.lock:
            release = self.server.agent_phase_release[name][phase]
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        if is_ack:
            self.send_header("X-MoviePilot-Agent-Control", "steering")
        self.end_headers()
        self.close_connection = True
        try:
            if is_ack:
                explicit = mode != "agent-steering-ack"
                if "-direct-" not in mode:
                    start = {"type": "start", "session_id": sid}
                    if explicit:
                        start["assistant_message_id"] = assistant_id
                    self.write_agent_frame(start)
                    self.write_agent_frame({"type": "steering", "status": "queued", "message_id": "steering-fixture",
                                            "content": payload["text"]})
                terminal = {"type": "error" if mode.endswith("-error") else "done"}
                if explicit:
                    terminal["assistant_message_id"] = assistant_id
                if terminal["type"] == "error":
                    terminal["message"] = "合成补充指令未被接受，主任务继续。"
                self.write_agent_frame(terminal)
                with self.server.lock:
                    self.server.profiles[name]["counts"]["agent-ack-terminal-sent"] += 1
                    ack_release = self.server.agent_phase_release[name]["ack"]
                if explicit:
                    # 终态后保持 HTTP 打开；页面必须先消费显式终态，不能靠 EOF 或 [DONE] 收口。
                    self.wait_for_agent_phase(name, "ack", ack_release)
                return
            self.write_agent_frame({"type": "start", "session_id": sid, "assistant_message_id": assistant_id})
            if ordinal > 1:
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "回退完整回复"})
                self.write_agent_frame({"type": "done", "assistant_message_id": assistant_id})
                return
            self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "普通正文前段" if mode == "agent-protected" else "主流前段"})
            if mode == "agent-steering-fallback":
                self.write_agent_frame({"type": "tool", "assistant_message_id": assistant_id,
                                        "tool_id": "tool-finished", "tool_name": "search",
                                        "message": "已完成合成检索", "status": "running"})
                self.write_agent_frame({"type": "tool", "assistant_message_id": assistant_id,
                                        "tool_id": "tool-finished", "tool_name": "search",
                                        "message": "已完成合成检索", "status": "done"})
                self.write_agent_frame({"type": "tool", "assistant_message_id": assistant_id,
                                        "tool_id": "tool-pending", "tool_name": "search",
                                        "message": "等待合成检索", "status": "running"})
                self.write_agent_frame({"type": "thinking", "assistant_message_id": assistant_id,
                                        "status": "running", "started_at": 3100})
            if mode in {"agent-foreign-done", "agent-foreign-error"}:
                self.write_agent_frame({"type": "tool", "assistant_message_id": assistant_id,
                                        "tool_id": "tool-foreign-pending", "tool_name": "search",
                                        "message": "当前请求仍在执行", "status": "running"})
                foreign = {"type": "done" if mode == "agent-foreign-done" else "error", "assistant_message_id": "m2"}
                if mode == "agent-foreign-error":
                    foreign["message"] = "不应显示的外来错误"
                self.write_agent_frame(foreign)
                with self.server.lock:
                    self.server.profiles[name]["counts"]["agent-foreign-terminal-sent"] += 1
            if mode == "agent-protected":
                self.write_agent_frame({"content": "合成敏感凭据"}, event="interaction-protected")
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "普通正文后段"})
            if not self.wait_for_agent_phase(name, phase, release):
                self.write_agent_frame({"type": "error", "message": "合成阶段未放行"})
                return
            with self.server.lock:
                self.server.profiles[name]["counts"]["agent-controlled-tail-attempted"] += 1
            if mode == "agent-protected":
                self.write_agent_frame({"content": "迟到合成敏感凭据"}, event="interaction-protected")
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "普通正文尾段"})
            elif mode in {"agent-foreign-done", "agent-foreign-error"}:
                self.write_agent_frame({"type": "tool", "assistant_message_id": assistant_id,
                                        "tool_id": "tool-foreign-pending", "status": "done"})
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "自有终态前的后段"})
            elif mode in {"agent-steering-ack", "agent-steering-ack-explicit-done"}:
                display = {"id": "user-steering", "role": "user", "createdAt": 3000, "status": "done",
                           "content": "实时补充", "tools": [], "segments": [{"type": "text", "content": "实时补充"}],
                           "attachments": [], "choices": [], "steering_message_id": "steering-fixture"}
                self.write_agent_frame({"type": "steering", "status": "applied", "message_id": "steering-fixture",
                                        "content": "实时补充", "display_message": display,
                                        "assistant_message_id": assistant_id, "continuation_message_id": "assistant-continuation"})
                assistant_id = "assistant-continuation"
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "主流后段"})
            elif mode == "agent-malformed-event":
                # 已知事件的嵌套数据故意畸形，客户端必须先完整校验，再推进 timeline。
                with self.server.lock:
                    self.server.profiles[name]["agent_recovery_stage"] = "recovering"
                display = {"id": "malformed-user", "role": "user", "createdAt": "invalid-time", "status": "done",
                           "content": "不应插入的用户", "tools": [], "segments": [{"type": "text", "content": "不应插入的用户"}],
                           "attachments": [], "choices": [], "steering_message_id": "malformed-steering"}
                self.write_agent_frame({"type": "steering", "status": "applied", "message_id": "malformed-steering",
                                        "content": "不应插入的用户", "display_message": display,
                                        "assistant_message_id": assistant_id, "continuation_message_id": "malformed-continuation"})
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "不应接收的尾帧"})
            else:
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "主流后段"})
            self.write_agent_frame({"type": "done", "assistant_message_id": assistant_id})
        except (BrokenPipeError, ConnectionResetError):
            with self.server.lock:
                self.server.profiles[name]["counts"]["agent-controlled-client-disconnected"] += 1
        finally:
            try:
                self.write_agent_frame("[DONE]")
            except (BrokenPipeError, ConnectionResetError):
                pass

    def agent_processing_concurrent_stream(self, name, mode, payload, ordinal):
        """恢复需求与第二条真实连接并存；普通并行和 steering ACK 分别受独立业务屏障控制。"""
        parallel = mode == "agent-processing-false-eof-parallel"
        acknowledgment = mode.startswith("agent-processing-false-eof-ack-")
        if ordinal < 2 or not (parallel or acknowledgment):
            return False
        sid = payload.get("session_id") or "sess-live"
        assistant_id = f"assistant-server-{ordinal}"
        phase = "parallel" if parallel else "ack"
        with self.server.lock:
            release = self.server.agent_phase_release[name][phase]
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        if acknowledgment:
            self.send_header("X-MoviePilot-Agent-Control", "steering")
        self.end_headers()
        self.close_connection = True
        try:
            if parallel:
                self.write_agent_frame({"type": "start", "session_id": sid, "assistant_message_id": assistant_id})
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "并行流前段"})
            elif "-explicit-" in mode:
                self.write_agent_frame({"type": "start", "session_id": sid, "assistant_message_id": assistant_id})
                self.write_agent_frame({"type": "steering", "status": "queued", "message_id": "steering-fixture",
                                        "content": payload.get("text") or ""})
            if not self.wait_for_agent_phase(name, phase, release):
                self.write_agent_frame({"type": "error", "assistant_message_id": assistant_id, "message": "合成并发阶段未放行"})
                return True
            if parallel:
                for status in ("running", "done"):
                    self.write_agent_frame({"type": "tool", "assistant_message_id": assistant_id,
                                            "tool_id": "tool-parallel", "tool_name": "search",
                                            "message": "并行检索完成", "status": status})
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "并行流后段"})
            terminal = {"type": "error" if acknowledgment and mode.endswith("-error") else "done",
                        "assistant_message_id": assistant_id}
            if terminal["type"] == "error":
                terminal["message"] = "合成补充指令未被接受，后台状态仍需确认。"
            self.write_agent_frame(terminal)
            with self.server.lock:
                self.server.profiles[name]["counts"]["agent-parallel-terminal-sent" if parallel else "agent-ack-terminal-sent"] += 1
        except (BrokenPipeError, ConnectionResetError):
            with self.server.lock:
                self.server.profiles[name]["counts"]["agent-processing-concurrent-client-disconnected"] += 1
        finally:
            try:
                self.write_agent_frame("[DONE]")
            except (BrokenPipeError, ConnectionResetError):
                pass
            with self.server.lock:
                self.server.profiles[name]["counts"]["agent-parallel-http-finished" if parallel else "agent-processing-ack-http-finished"] += 1
        return True

    def agent_processing_stream(self, name, mode, sid, ordinal):
        """主动断开未完成 SSE；后台状态独立通过详情 GET 确认，不伪造 done 或运输哨兵。"""
        assistant_id = f"assistant-server-{ordinal}"
        with self.server.lock:
            release = self.server.agent_phase_release[name]["main"]
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        if mode.endswith("-network"):
            # 声明未发完的响应体，制造真实 URLSession 运输失败而非正常 EOF。
            self.send_header("Content-Length", "1048576")
        self.end_headers()
        self.close_connection = True
        try:
            self.write_agent_frame({"type": "start", "session_id": sid, "assistant_message_id": assistant_id})
            if mode.endswith("-stale") and ordinal == 2:
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "新的请求已完成"})
                self.write_agent_frame({"type": "done", "assistant_message_id": assistant_id})
                return
            self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": "断流前保留正文"})
            if not self.wait_for_agent_phase(name, "main", release):
                return
            with self.server.lock:
                self.server.profiles[name]["agent_recovery_stage"] = "recovering"
                self.server.profiles[name]["counts"]["agent-processing-stream-interrupted"] += 1
            if "-malformed" in mode:
                self.write_agent_frame({"type": "delta", "assistant_message_id": assistant_id, "content": {"invalid": True}})
        except (BrokenPipeError, ConnectionResetError):
            with self.server.lock:
                self.server.profiles[name]["counts"]["agent-processing-client-disconnected"] += 1

    def write_agent_frame(self, value, event=None):
        """每帧立即刷新到真实网络，named 保护事件故意不附 type 或 assistant 身份。"""
        if event:
            self.wfile.write(f"event: {event}\n".encode())
        self.wfile.write((f"data: {json.dumps(value, ensure_ascii=False)}\n\n" if value != "[DONE]"
                          else "data: [DONE]\n\n").encode())
        self.wfile.flush()

    history_header = "X-MoviePilot-Agent-History"
    telegram_epoch = "00000000-0000-4000-8000-000000000003"
    history_epoch = "00000000-0000-4000-8000-000000000001"
    history_server = "00000000-0000-4000-8000-000000000003"

    def agent_history_prepare(self, name, body):
        """只允许全新首发或使用准确的渠道快照创建独立会话。"""
        profile = self.server.profiles[name]
        profile["counts"]["POST api/v1/message/agent/sessions/prepare"] += 1
        payload = json.loads(body)
        continuing = profile["mode"] == "agent-v2-continue"
        if continuing and payload.pop("continue_from", None) != {
                "session_id": "telegram-history", "display_epoch": self.telegram_epoch, "display_revision": "10"}:
            self.reply(409, {"success": False}, {self.history_header: "2"})
            return
        if (profile["mode"] not in {"agent-v2-new", "agent-v2-continue"} or self.headers.get(self.history_header) != "2"
                or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}"
                or set(payload) != {"session_id"} or not payload["session_id"].startswith("ios-")):
            self.reply(400, {"success": False})
            return
        with self.server.lock:
            profile["agent_seed"] = payload["session_id"]
            row = agent_processing_history("canonical", False)
            row.update(user_id="10", channel="WebAgent")
            row["client_session_id"] = profile["agent_seed"]
            if continuing:
                row["session_id"] = "web-agent:10:canonical"
                row["messages"] = [{"id": "copied", "role": "user", "createdAt": 1,
                                    "content": "Telegram 中已完成的任务"}]
                row["message_count"] = 1
                profile["agent_sessions"].insert(0, row)
            else:
                profile["agent_sessions"] = [row]
        self.agent_history_detail(profile, dict(row), {})

    def agent_history_detail(self, profile, row, query):
        """断线首查保留旧快照，下一次按原轮次查询才交付已提交的两条消息。"""
        turn = profile.get("agent_turn")
        expected = {"client_turn_id": [turn]} if turn else {}
        if self.headers.get(self.history_header) != "2" or query != expected:
            self.reply(400, {"success": False})
            return
        receipts = []
        version = "10"
        if profile["mode"] == "agent-v2-manual":
            with self.server.lock:
                profile["counts"]["agent-history-queries"] += 1
                count = profile["counts"]["agent-history-queries"]
            if count == 1:
                row["is_processing"] = True
            elif count <= 5:
                self.reply(503, {"success": False}, {self.history_header: "2"})
                return
            else:
                version = "11"
                row = agent_processing_history(row["session_id"], False, "会话已恢复")
        if turn:
            with self.server.lock:
                profile["counts"]["agent-history-queries"] += 1
                count = profile["counts"]["agent-history-queries"]
            receipt = {"client_turn_id": turn, "display_state": "accepted", "server_turn_id": self.history_server,
                       "commit_revision": None, "message_ids": []}
            # 交替返回运行中快照与临时故障，第四次故障后仍应自动取得最终回复。
            if profile["mode"] == "agent-v2-reopen" and count <= 8:
                if count % 2 == 0:
                    self.reply(503, {"success": False}, {self.history_header: "2"})
                    return
                row["is_processing"] = True
            elif count == 1 and profile["mode"] == "agent-v2-new":
                receipt = {"client_turn_id": turn, "display_state": "unknown"}
            elif count >= 2:
                version = "11"
                receipt.update(display_state="committed", commit_revision=version, message_ids=["u", "a"])
                row["messages"] = row["messages"] + [
                    {"id": "u", "role": "user", "content": "history-test", "createdAt": 2},
                    {"id": "a", "role": "assistant", "content": "版本回执已确认", "createdAt": 3}]
                row["message_count"] = len(row["messages"])
            receipts.append(receipt)
        row["history_meta"] = {"version": 2, "display_epoch": self.history_epoch, "display_revision": version,
                               "turn_receipts": receipts}
        headers = {self.history_header: "2"}
        if profile["mode"] == "agent-v2-continue" and row["session_id"] == "telegram-history":
            headers["X-MoviePilot-Agent-Continue"] = "1"
            row["history_meta"]["display_epoch"] = self.telegram_epoch
        self.reply(200, {"success": True, "message": "", "data": row}, headers)

    def agent_history_stream(self, name, payload):
        """核对协商头、规范身份及实例，按场景在首帧前、正文中或切换会话后断开。"""
        profile = self.server.profiles[name]
        turn = payload.get("client_turn_id", "")
        sid = next((row["session_id"] for row in profile["agent_sessions"]
                    if row.get("user_id") in {None, "10"}), None)
        if (self.headers.get(self.history_header) != "2" or self.headers.get("X-MoviePilot-Agent-Interaction") != "1"
                or payload.get("session_id") != sid or payload.get("text") != "history-test"
                or payload.get("expected_display_epoch") != self.history_epoch
                or not re.fullmatch(r"[0-9a-f-]{36}", turn) or str(uuid.UUID(turn)) != turn):
            self.reply(400, {"success": False})
            return
        if profile["mode"] in {"agent-v2-rejected", "agent-v2-http-rejected"}:
            # 对照生产 API：准入前的 SSE 业务拒绝或 HTTP 拒绝都没有轮次回执。
            if profile["mode"] == "agent-v2-http-rejected":
                self.reply(404, {"success": False, "message": "会话不存在或无权访问"},
                           {self.history_header: "2"})
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header(self.history_header, "2")
            self.send_header("Connection", "close")
            self.end_headers()
            self.write_agent_frame({"type": "error", "message": "合成服务明确拒绝本次输入"})
            self.close_connection = True
            return
        with self.server.lock:
            profile["agent_turn"] = turn
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header(self.history_header, "2")
        self.send_header("Connection", "close")
        self.end_headers()
        if profile["mode"] in {"agent-v2-existing", "agent-v2-reopen"}:
            self.write_agent_frame({"type": "start", "session_id": sid, "assistant_message_id": "a", "turn": {
                "client_turn_id": turn, "display_state": "accepted", "server_turn_id": self.history_server,
                "display_epoch": self.history_epoch, "display_revision": "10", "input_message_id": "u",
                "commit_revision": None, "message_ids": [], "replayed": False}})
            self.write_agent_frame({"type": "delta", "assistant_message_id": "a", "content": "断流前的正文"})
            if profile["mode"] == "agent-v2-reopen":
                self.wait_for_agent_phase(name, "main", self.server.agent_phase_release[name]["main"])
        self.close_connection = True

    def agent_stream_endpoint(self, name, body):
        """以服务端身份发送真实事件形状，结束后由夹具自行持久化，禁止依赖客户端整段回写。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/message/agent/stream"] += 1
            ordinal = profile["counts"]["POST api/v1/message/agent/stream"]
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        try:
            payload = json.loads(body)
            sid = payload.get("session_id") or "sess-live"
            text = payload.get("text") or ""
            if not isinstance(sid, str) or not isinstance(text, str):
                raise ValueError("invalid stream input")
        except (ValueError, TypeError, AttributeError):
            self.reply(422, {"success": False})
            return
        if mode.startswith("agent-v2-"):
            self.agent_history_stream(name, payload)
            return
        if self.agent_processing_concurrent_stream(name, mode, payload, ordinal):
            return
        if mode.startswith("agent-processing-") and not (mode == "agent-processing-false-eof-callback" and ordinal > 1):
            self.agent_processing_stream(name, mode, sid, ordinal)
            return
        if mode.startswith("agent-callback-") or mode == "agent-processing-false-eof-callback":
            with self.server.lock:
                counts = profile["counts"]
                counts["agent-followup-echo-false"] += payload.get("echo_user") is False
                counts["agent-followup-original-m2"] += payload.get("original_message_id") == "m2"
                counts["agent-followup-session-sess-1"] += sid == "sess-1"
                selection = payload.get("choice_selection")
                counts["agent-followup-selection-complete"] += isinstance(selection, dict) and all(
                    selection.get(key) == value for key, value in {
                        "choice_id": "agent-choice-fixture", "selected_label": "合成选项",
                        "selected_value": "合成后续命令", "selected_description": "仅执行合成流程",
                    }.items()
                )
                counts["agent-followup-original-chat"] += payload.get("original_chat_id") == "traditional-chat-fixture"
                if mode == "agent-callback-traditional-null":
                    counts["agent-followup-original-message-null"] += "original_message_id" in payload and payload["original_message_id"] is None
                    counts["agent-followup-original-chat-null"] += "original_chat_id" in payload and payload["original_chat_id"] is None
                    counts["agent-followup-selection-null-exact"] += selection == {
                        "choice_id": "agent-choice-fixture", "title": None, "prompt": "",
                        "selected_label": None, "selected_value": None, "selected_description": None,
                        "buttons": [], "button_rows": [],
                    }
            if mode in {"agent-callback-resume", "agent-callback-claimed"} and ordinal == 1:
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream; charset=utf-8")
                self.send_header("Connection", "close")
                self.end_headers()
                self.close_connection = True
                return
            # 继续使用普通真实 SSE，断言由 UI 请求计数负责，夹具不会替客户端构造正确载荷。
        if mode.startswith("agent-steering-ack") or mode in {"agent-steering-fallback", "agent-protected", "agent-malformed-event",
                    "agent-foreign-done", "agent-foreign-error"}:
            self.agent_controlled_stream(name, mode, payload, ordinal)
            return
        assistant_id = f"assistant-server-{ordinal}"
        target = None
        tools = []
        if mode == "agent-message-replacement":
            # 测试须先打开 sess-1，才能证明旧卡片被实时替换而不是新历史读取掩盖错误。
            sid = "sess-1"
            assistant_id = "assistant-server-fixture" if ordinal == 1 else f"assistant-server-fixture-{ordinal}"
            content = "当前回复保留"
            target = {
                "id": "m2", "content": "", "status": "done", "tools": [], "segments": [], "attachments": [],
                "choices": [{
                    "id": "replacement-choice", "title": "已更新的合成选择", "prompt": "请选择后续动作",
                    "buttons": [{"label": "继续合成流程", "callback_data": "synthetic:continue", "description": "仅供夹具使用"}],
                    "button_rows": [], "status": "pending",
                }],
            }
            events = [
                {"type": "start", "session_id": sid, "assistant_message_id": assistant_id},
                {"type": "message_update", "assistant_message_id": assistant_id, "target_message": target},
                {"type": "delta", "assistant_message_id": assistant_id, "content": content},
                {"type": "done", "assistant_message_id": assistant_id},
            ]
        else:
            first_delta = f"已收到「{text}」，"
            second_delta = "推荐观看《合成电影 101》。"
            content = first_delta + second_delta
            tools = [{"id": f"tool-stream-{ordinal}", "tool_name": "search", "message": "已检索本地媒体库与订阅", "status": "done"}]
            events = [
                {"type": "start", "session_id": sid, "assistant_message_id": assistant_id},
                {"type": "tool", "assistant_message_id": assistant_id, "tool_id": tools[0]["id"],
                 "tool_name": tools[0]["tool_name"], "message": tools[0]["message"], "status": "running"},
                {"type": "tool", "assistant_message_id": assistant_id, "tool_id": tools[0]["id"],
                 "tool_name": tools[0]["tool_name"], "message": tools[0]["message"], "status": "done"},
                {"type": "delta", "assistant_message_id": assistant_id, "content": first_delta},
                {"type": "delta", "assistant_message_id": assistant_id, "content": second_delta},
                {"type": "done", "assistant_message_id": assistant_id},
            ]
        with self.server.lock:
            row = next((row for row in profile["agent_sessions"] if row["session_id"] == sid), None)
            if row is None:
                row = {"session_id": sid, "title": "合成流式会话", "messages": [], "message_count": 0}
                profile["agent_sessions"].append(row)
            row["is_processing"] = True
        frames = [f'data: {json.dumps(event, ensure_ascii=False)}\n\n' for event in events]
        frames.append("data: [DONE]\n\n")
        raw = "".join(frames).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(raw)
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass
        finally:
            # 与真实后台相同，发出终态后仍由服务端落历史；客户端断开不会取消这次保存。
            with self.server.lock:
                if target is not None:
                    historical = next((message for message in row["messages"] if message["id"] == target["id"]), None)
                    if historical is not None:
                        historical.update(target)
                user_content = payload.get("display_text") or text
                if payload.get("echo_user", True):
                    row["messages"].append(
                        {"id": f"user-server-{ordinal}", "role": "user", "createdAt": 2000 + ordinal,
                         "status": "done", "content": user_content, "tools": [],
                         "segments": [{"type": "text", "content": user_content}], "attachments": [], "choices": []})
                row["messages"].extend([
                    {"id": assistant_id, "role": "assistant", "createdAt": 2000.5 + ordinal,
                     "status": "done", "content": content, "tools": tools,
                     "segments": ([{"type": "tool", "toolIndex": 0}] if tools else []) + [{"type": "text", "content": content}],
                     "attachments": [], "choices": []},
                ])
                row["message_count"] = len(row["messages"])
                row["is_processing"] = False

    def agent_display_endpoint(self, name, endpoint, body):
        """保存真实 Agent 展示消息合同，后续详情必须返回客户端提交的完整快照。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"PUT {endpoint}"] += 1
            expired = profile["mode"] == "expired"
        if expired or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        try:
            payload = json.loads(body)
            messages = payload.get("messages", [])
            if not isinstance(messages, list) or any(
                not isinstance(message, dict) or message.get("role") not in {"user", "assistant", "system", "tool"}
                for message in messages
            ):
                raise ValueError("invalid display messages")
        except (ValueError, TypeError, AttributeError):
            self.reply(422, {"success": False})
            return
        sid = endpoint.split("/")[-2]
        with self.server.lock:
            row = next((row for row in profile["agent_sessions"] if row["session_id"] == sid), None)
            if row is None:
                row = {"session_id": sid}
                profile["agent_sessions"].append(row)
            row["messages"] = messages
            row["message_count"] = len(messages)
            row["title"] = payload.get("title") or "新会话"
            summary = {key: value for key, value in row.items() if key != "messages"}
        self.reply(200, {"success": True, "message": "", "data": summary})

    def agent_stop_endpoint(self, name, endpoint):
        """停止回执与本地断流独立；合成延迟、失败和严格 Bool 回执供实际页面验收。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"POST {endpoint}"] += 1
            mode = profile["mode"]
            release = self.server.agent_phase_release[name]["processing-stop"]
            if "-stop-" in mode:
                profile["agent_recovery_stage"] = "recovering"
        if mode.startswith("agent-processing-") and "-stop-" in mode:
            if not self.wait_for_agent_phase(name, "processing-stop", release):
                self.reply(504, {"success": False, "message": "合成停止未放行", "data": None})
                return
            if mode.endswith("-failed"):
                self.reply(503, {"success": False, "message": "合成停止失败", "data": None})
            else:
                stopped = "true" if mode.endswith("-malformed") else mode.endswith("-true")
                self.reply(200, {"success": True, "message": "", "data": {"stopped": stopped, "metadata": "保留扩展字段"}})
            return
        self.reply(200, {"success": True, "message": "已停止", "data": {"stopped": True}})

    def reply_agent_processing_failure(self, mode):
        """只让首次状态确认失败，后续真实 GET 仍由独立完成屏障给出 true 或 false。"""
        if mode.endswith("-bad-http"):
            self.reply(503, {"success": False, "message": "合成确认暂不可用", "data": None})
        elif mode.endswith("-bad-business"):
            self.reply(200, {"success": False, "message": "合成确认被拒绝", "data": None})
        elif mode.endswith("-bad-dto"):
            self.reply(200, {"success": True, "message": "", "data": {"session_id": "sess-1", "messages": [], "is_processing": "false"}})
        else:
            data = b'{"success":true,"data":'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def agent_session_delete_endpoint(self, name, endpoint):
        """单次删除指定 Agent 历史会话。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"DELETE {endpoint}"] += 1
        sid = endpoint.rsplit("/", 1)[-1]
        with self.server.lock:
            self.server.profiles[name]["agent_sessions"] = [
                row for row in self.server.profiles[name]["agent_sessions"] if row["session_id"] != sid
            ]
        self.reply(200, {"success": True, "message": "", "data": None})

    @staticmethod
    def resource_token(name):
        """构造仅供夹具验证的独立资源令牌，与生产 JWT 和主登录令牌无关。"""
        claims = json.dumps({"purpose": "resource", "exp": 4_102_444_800, "sub": name}).encode()
        return "fixture." + base64.urlsafe_b64encode(claims).decode().rstrip("=") + ".synthetic"

    def resource_headers(self, name):
        """模拟当前后端在带主令牌请求上签发短效同源 HttpOnly Cookie。"""
        return {"Set-Cookie": f"MoviePilot={self.resource_token(name)}; Path=/; HttpOnly; SameSite=Lax"}

    def system_global_endpoint(self, name):
        """返回客户端启动时查询的非敏感全局图片与域名开关（对齐 /api/v1/system/global?token=moviepilot）。"""
        query = parse_qs(urlsplit(self.path).query)
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/system/global"] += 1
            mode = profile["mode"]
            env = dict(profile["env"])
        if mode == "unavailable":
            self.reply(503, {"success": False})
            return
        if query.get("token", [""])[0] != "moviepilot":
            self.reply(403, {"success": False})
            return
        self.reply(200, {
            "success": True,
            "message": "",
            "data": {
                "GLOBAL_IMAGE_CACHE": bool(env.get("GLOBAL_IMAGE_CACHE", False)),
                "TMDB_IMAGE_DOMAIN": env.get("TMDB_IMAGE_DOMAIN", "image.tmdb.org"),
                "BANGUMI_PROXY_ENABLE": bool(env.get("BANGUMI_PROXY_ENABLE", False)),
                "BANGUMI_IMAGE_DOMAIN": env.get("BANGUMI_IMAGE_DOMAIN", ""),
            },
        })

    def image_endpoint(self, name, endpoint="api/v1/system/img/0"):
        """仅接受同一实例的资源 Cookie，并确认客户端没有转发主令牌。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"GET {endpoint}"] += 1
            if endpoint != "api/v1/system/img/0":
                profile["counts"]["GET api/v1/system/img/0"] += 1
            mode = profile["mode"]
        query = parse_qs(urlsplit(self.path).query)
        reference = (query.get("imgurl") or query.get("url") or [""])[0]
        if (
            mode == "expired" or self.headers.get("Authorization") is not None
            or self.headers.get("Cookie") != f"MoviePilot={self.resource_token(name)}"
        ):
            with self.server.lock:
                profile["counts"]["image-auth-rejected"] += 1
            self.reply(401, {"success": False})
        elif reference.startswith("https://trimemedia.example.test:5666/v/api/v1/sys/img/"):
            if endpoint != "api/v1/system/img/0" or query.get("use_cookies") != ["true"]:
                with self.server.lock:
                    profile["counts"]["cookie-artwork-rejected"] += 1
                self.reply(403, {"msg": "Auth Failed", "code": -2, "data": None})
                return
            with self.server.lock:
                profile["counts"][f"cookie-artwork:{reference.rsplit('/', 1)[-1]}"] += 1
            self.reply_image(reference)
        elif re.fullmatch(r"https://images\.example\.test/animated/(?:two-frames\.(?:gif|png|webp)|static\.png)", reference):
            with self.server.lock:
                profile["counts"]["image-served"] += 1
                profile["counts"][f"image:{reference.rsplit('/', 1)[-1]}"] += 1
            self.reply_image(reference)
        elif not re.fullmatch(
            r"https://images\.example\.test/(?:1[0-9]{2}|3[0-9]{2}|5[0-9]{2})/(?:poster|backdrop)\.png",
            reference,
        ):
            self.reply(400, {"success": False})
        else:
            with self.server.lock:
                profile["counts"]["image-served"] += 1
            self.reply_image(reference)

    def list_mediaserver_account_bindings(self, name):
        """返回当前登录账号的个人媒体服务器绑定列表（对齐后端 verify_token 语义，无需超管或发现权限）。"""
        with self.server.lock:
            saved = dict(self.server.profiles[name]["mediaserver_bindings"].get("Emby") or {})
        bound = bool(saved.get("bound"))
        return [
            {
                "server": "Emby",
                "server_type": "emby",
                "sync_mode": "session" if bound else "userdata",
                "supports_binding": True,
                "bound": bound,
                "status": "bound" if bound else "unbound",
                "remote_username": saved.get("remote_username") if bound else None,
                "source": "manual" if bound else None,
                "updated_at": saved.get("updated_at") if bound else None,
            }
        ]

    def mediaserver_account_bind_endpoint(self, name, body):
        """验证当前登录令牌并记录个人媒体服务器绑定，不要求超级管理员或特定业务权限。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["POST api/v1/mediaserver/account-bindings"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        try:
            payload = json.loads(body)
            server = str(payload.get("server") or "").strip()
            username = str(payload.get("username") or "").strip()
            password = str(payload.get("password") or "")
            token = str(payload.get("token") or "").strip()
        except (ValueError, TypeError, AttributeError):
            self.reply(422, {"detail": "invalid payload"})
            return
        if server != "Emby":
            self.reply(404, {"detail": "未找到对应的已启用媒体服务器"})
            return
        if not token and not username:
            self.reply(422, {"detail": "请填写媒体服务器用户名"})
            return
        remote_user = username or f"native-{name}"
        with self.server.lock:
            self.server.profiles[name]["mediaserver_bindings"]["Emby"] = {
                "bound": True,
                "remote_username": remote_user,
                "updated_at": 1795827600,
            }
        updated = self.list_mediaserver_account_bindings(name)[0]
        self.reply(200, {"success": True, "message": "媒体服务器账号绑定成功", "data": updated})

    def mediaserver_account_unbind_endpoint(self, name, endpoint):
        """解除当前登录账号在指定媒体服务器上的个人同步令牌绑定。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"DELETE {endpoint}"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        server = endpoint.rsplit("/", 1)[-1]
        with self.server.lock:
            removed = self.server.profiles[name]["mediaserver_bindings"].pop(server, None) is not None
        self.reply(
            200,
            {
                "success": True,
                "message": "已解除媒体服务器账号绑定" if removed else "当前服务器未绑定账号",
                "data": None,
            },
        )

    @staticmethod
    def media_library_index_fixture(endpoint, query, local=False):
        """模拟跨 280 条记录的索引，本地剧集库的首字母覆盖页尾、相邻字母和末项。"""
        server = "MoviePilot Local" if local else "Jellyfin"
        server_type = "local" if local else "jellyfin"
        library = (query.get("library_id") or ["lib-tv"])[0]
        collections = library == "lib-tv"
        is_science_fiction = query.get("genre") == ["科幻"]
        is_played = query.get("played_filter") == ["played"]
        if endpoint == "api/v1/mediaserver/clients":
            return [{"name": server, "type": server_type}]
        if endpoint == "api/v1/mediaserver/library":
            if local:
                return [{"id": "lib-tv", "server": server, "server_type": server_type,
                         "name": "本地剧集", "type": "电视剧", "item_count": 280}]
            return [
                {"id": "lib-tv", "server": server, "server_type": "jellyfin",
                 "name": "测试合集", "type": "合集", "item_count": 280},
                {"id": "lib-movies", "server": server, "server_type": "jellyfin",
                 "name": "精选电影", "type": "电影", "item_count": 2},
            ]
        if endpoint == "api/v1/mediaserver/filters":
            return {"genres": ["科幻", "喜剧"], "sort_options": ["date_created", "name"]}
        if endpoint not in {"api/v1/mediaserver/browse", "api/v1/mediaserver/browse/index"}:
            return []
        if local:
            if query.get("item_type") != ["Series"] or query.get("server") != [server]:
                return []
            rows = [(f"tv-{pos}", f"{letter} 系列 {pos:03}", letter)
                    for letter, start, end in [("A", 0, 239), ("M", 239, 249), ("X", 249, 279), ("Z", 279, 280)]
                    for pos in range(start, end)]
        elif not collections:
            rows = [("film-a", "Avatar", "A"), ("film-b", "霸王别姬", "B")]
        elif query.get("item_type") != ["BoxSet"]:
            rows = []
        else:
            rows = [
                ("box-007", "007 Collection", "#"),
                ("box-bw", "《霸王别姬》合集", "B"),
                *[(f"box-{pos}", f"Movie Collection {pos:03}", "M") for pos in range(2, 280)],
            ]
            rows[243] = ("box-traditional", "重慶森林 合集", "C")
            rows[269] = ("box-mixed", "星際迷航 Star Trek", "X")
            if query.get("genre") == ["喜剧"] or is_played:
                rows = []
            elif is_science_fiction:
                rows = rows[1:]
        if query.get("sort_order") == ["desc"]:
            rows.reverse()
        if endpoint.endswith("/index"):
            positions = {}
            for offset, (item_id, _, letter) in enumerate(rows):
                positions.setdefault(letter, {"item_id": item_id, "letter": letter, "offset": offset})
            return {"entries": [positions[key] for key in sorted(positions)]}
        limit = int((query.get("limit") or ["30"])[0])
        start = int((query.get("start_index") or ["0"])[0])
        stop = min(start + limit, len(rows))
        items = [
            {"item_id": item_id, "title": title, "server": server, "server_type": server_type,
             "item_type": "Series" if local else "BoxSet" if collections else "Movie", "year": 2000}
            for item_id, title, _ in rows[start:stop]
        ]
        return {"items": items, "total_count": len(rows), "start_index": start, "limit": limit,
                "next_start_index": stop, "has_more": stop < len(rows)}

    @staticmethod
    def mediaserver_fixture(endpoint, query, mode):
        """在 mediaserver 验收模式下返回多维 Emby 风格媒体库浏览、三层详情与播前选轨夹具。"""
        if endpoint == "api/v1/mediaserver/favorites":
            return []
        if mode in {"mediaserver-index", "mediaserver-local-index"}:
            return NativeHandler.media_library_index_fixture(endpoint, query, local=mode == "mediaserver-local-index")
        if endpoint == "api/v1/mediaserver/library" and query.get("server") == ["Emby 主库"]:
            return [{"id": "lib-tv", "item_id": "browser-tv", "name": "电视剧集"},
                    {"id": 71, "item_id": "browser-movies", "name": "精选电影"}]
        if mode == "multipart":
            if endpoint == "api/v1/mediaserver/clients":
                return [{"name": "Emby", "type": "emby"}]
            if endpoint == "api/v1/mediaserver/latest":
                return [{"id": "multi-main", "item_id": "multi-main", "server": "Emby",
                         "title": "合成分卷电影", "type": "Movie",
                         "image": "https://images.example.test/302/poster.png"}]
            if endpoint == "api/v1/mediaserver/detail":
                item_id = (query.get("itemid") or ["multi-main"])[0]
                prefix = "multi-alt" if item_id.startswith("multi-alt") else "multi-main"
                parts = [{"item_id": prefix, "index": 1, "name": "CD1", "duration_ms": 40000,
                          "media_source_id": prefix},
                         {"item_id": prefix + "-cd2", "index": 2, "name": "CD2", "duration_ms": 40000,
                          "media_source_id": prefix + "-source2"}]
                sources = [{"id": "multi-main", "name": "主版本", "streams": []},
                           {"id": "multi-alt", "name": "另一版本", "streams": []}]
                return {"item_id": item_id, "server": "Emby", "server_type": "emby", "item_type": "Movie",
                        "title": "合成分卷电影", "duration_ms": 40000, "media_sources": sources,
                        "part_count": 2, "parts": parts, "can_play": True}
            return []
        if mode == "cookie-artwork":
            image_base = "https://trimemedia.example.test:5666/v/api/v1/sys/img/"
            if endpoint == "api/v1/mediaserver/clients":
                return [{"name": "飞牛", "type": "trimemedia"}]
            if endpoint == "api/v1/mediaserver/library":
                return [
                    {"id": "main", "name": "主图媒体库", "use_cookies": True,
                     "image": image_base + "library-main.png"},
                    {"id": "list", "name": "封面组媒体库", "use_cookies": True,
                     "image_list": [image_base + "library-list.png"]},
                ]
            if endpoint in {"api/v1/mediaserver/latest", "api/v1/mediaserver/playing"}:
                kind = endpoint.rsplit("/", 1)[-1]
                return [{"id": kind, "title": "飞牛鉴权封面", "type": "Movie", "percent": 42,
                         "image": image_base + kind + ".png", "use_cookies": True}]
        if mode not in {"mediaserver", "emby-quality", "watch-state", "watch-state-refreshed"}:
            if endpoint == "api/v1/mediaserver/browse":
                return {"items": [], "total_count": 0, "start_index": 0, "limit": 30, "has_more": False}
            if endpoint == "api/v1/mediaserver/filters":
                return {"genres": [], "years": []}
            return [] if endpoint != "api/v1/mediaserver/detail" else None

        server = query.get("server", ["Emby"])[0] or "Emby"
        if endpoint == "api/v1/mediaserver/clients":
            return [{"name": "Emby", "type": "emby"}]
        if endpoint == "api/v1/mediaserver/library":
            return [
                {
                    "id": "lib-tv", "item_id": "lib-tv", "server": "Emby", "server_type": "emby",
                    "name": "电视剧集", "type": "电视剧", "item_count": 24,
                    "image": "https://images.example.test/301/backdrop.png",
                    "link": "https://emby.example.test/web/index.html#!/videos?parentId=lib-tv",
                },
                {
                    "id": "lib-movies", "item_id": "lib-movies", "server": "Emby", "server_type": "emby",
                    "name": "精选电影", "type": "电影", "item_count": 68,
                    "image": "https://images.example.test/302/backdrop.png",
                    "link": "https://emby.example.test/web/index.html#!/videos?parentId=lib-movies",
                },
            ]
        if endpoint == "api/v1/mediaserver/playing":
            return [
                {
                    "id": "ep-101", "item_id": "ep-101", "server": "Emby", "type": "Episode",
                    "title": "星际迷航：新世界", "subtitle": "S01E01 陌生新世界",
                    "year": "2025", "percent": 42.0,
                    "image": "https://images.example.test/311/backdrop.png",
                }
            ]
        if endpoint == "api/v1/mediaserver/latest":
            if mode in {"watch-state", "watch-state-refreshed"}:
                count = 8 if mode == "watch-state" else 7
                return [
                    {"id": "series-100", "item_id": "series-100", "server": server,
                     "type": "电视剧", "item_type": "Series", "title": "待看剧集",
                     "played": False, "unplayed_count": count,
                     "image": "https://images.example.test/301/poster.png"},
                    {"id": "done", "item_id": "done", "server": server,
                     "type": "电视剧", "item_type": "Season", "title": "已看完的季",
                     "played": True, "unplayed_count": 0},
                    {"id": "unknown", "item_id": "unknown", "server": server,
                     "type": "电视剧", "item_type": "Series", "title": "未知观看状态"},
                ]
            return [
                {
                    "id": "series-100", "item_id": "series-100", "server": "Emby", "type": "Series",
                    "title": "星际迷航：新世界", "subtitle": "第 2 季", "year": "2025",
                    "image": "https://images.example.test/301/poster.png",
                },
                {
                    "id": "movie-200", "item_id": "movie-200", "server": "Emby", "type": "Movie",
                    "title": "深空回响", "subtitle": "4K HDR", "year": "2025",
                    "image": "https://images.example.test/302/poster.png",
                },
            ]
        if endpoint == "api/v1/mediaserver/filters":
            return {
                "genres": ["科幻", "冒险", "剧情"],
                "years": [2025, 2024, 2023],
                "item_types": ["Movie", "Series"],
                "sort_options": ["date_created", "title", "premiere_date", "rating", "date_played"],
            }
        if endpoint == "api/v1/mediaserver/browse":
            if mode in {"watch-state", "watch-state-refreshed"}:
                count = 8 if mode == "watch-state" else 7
                items = [
                    {"item_id": "series-100", "server": server, "item_type": "Series", "title": "待看剧集",
                     "played": True, "unplayed_count": count, "child_count": 99},
                    {"item_id": "season-pending", "server": server, "item_type": "Season", "title": "待看的季",
                     "played": False, "unplayed_count": 3},
                    {"item_id": "done", "server": server, "item_type": "Season", "title": "已看完的季",
                     "played": True, "unplayed_count": 0},
                    {"item_id": "unknown", "server": server, "item_type": "Series", "title": "未知观看状态"},
                ]
                return {"items": items, "total_count": len(items), "has_more": False}
            items = [
                {
                    "item_id": "series-100", "server": server, "server_type": "emby",
                    "item_type": "Series", "media_type": "电视剧", "title": "星际迷航：新世界",
                    "subtitle": "2 季", "year": "2025", "rating": 8.9, "child_count": 2,
                    "poster": "https://images.example.test/301/poster.png",
                    "backdrop": "https://images.example.test/301/backdrop.png",
                    "played": False, "played_percentage": 35.0,
                },
                {
                    "item_id": "movie-200", "server": server, "server_type": "emby",
                    "item_type": "Movie", "media_type": "电影", "title": "深空回响",
                    "subtitle": "2025", "year": "2025", "rating": 8.4, "duration_ms": 7440000,
                    "poster": "https://images.example.test/302/poster.png",
                    "backdrop": "https://images.example.test/302/backdrop.png",
                    "played": True, "played_percentage": 100.0,
                },
            ]
            search = (query.get("search", [""])[0] or "").strip()
            if search:
                items = [it for it in items if search in it["title"]]
            played = query.get("played", [""])[0]
            if played == "true":
                items = [it for it in items if it.get("played")]
            elif played == "false":
                items = [it for it in items if not it.get("played")]
            return {
                "items": items, "total_count": len(items),
                "start_index": 0, "limit": 30, "has_more": False,
            }
        if endpoint == "api/v1/mediaserver/seasons":
            return [
                {
                    "item_id": "season-1", "server": server, "server_type": "emby",
                    "item_type": "Season", "media_type": "电视剧", "title": "第 1 季",
                    "subtitle": "共 3 集", "year": "2024", "season_number": 1, "child_count": 3,
                    "series_id": "series-100", "series_name": "星际迷航：新世界",
                    "poster": "https://images.example.test/303/poster.png",
                },
                {
                    "item_id": "season-2", "server": server, "server_type": "emby",
                    "item_type": "Season", "media_type": "电视剧", "title": "第 2 季",
                    "subtitle": "共 2 集", "year": "2025", "season_number": 2, "child_count": 2,
                    "series_id": "series-100", "series_name": "星际迷航：新世界",
                    "poster": "https://images.example.test/304/poster.png",
                },
            ]
        if endpoint == "api/v1/mediaserver/season-episodes":
            return [
                {
                    "item_id": "ep-101", "server": server, "server_type": "emby",
                    "item_type": "Episode", "media_type": "电视剧", "title": "陌生新世界",
                    "subtitle": "S01E01", "overview": "进取号在未知星系收到神秘求救信号，开启全新航程。",
                    "year": "2024", "duration_ms": 3120000, "season_number": 1, "episode_number": 1,
                    "series_id": "series-100", "series_name": "星际迷航：新世界", "season_id": "season-1",
                    "thumb": "https://images.example.test/311/backdrop.png",
                    "played": False, "played_percentage": 42.0, "resume_position_ms": 1310000,
                },
                {
                    "item_id": "ep-102", "server": server, "server_type": "emby",
                    "item_type": "Episode", "media_type": "电视剧", "title": "彗星之子",
                    "subtitle": "S01E02", "overview": "船员试图改变一颗古老彗星的轨道以拯救行星文明。",
                    "year": "2024", "duration_ms": 3000000, "season_number": 1, "episode_number": 2,
                    "series_id": "series-100", "series_name": "星际迷航：新世界", "season_id": "season-1",
                    "thumb": "https://images.example.test/312/backdrop.png",
                    "played": False, "played_percentage": 0.0,
                },
                {
                    "item_id": "ep-103", "server": server, "server_type": "emby",
                    "item_type": "Episode", "media_type": "电视剧", "title": "伊利里亚的幽灵",
                    "subtitle": "S01E03", "overview": "一场离子风暴席卷星舰，引发船员间的光敏异变。",
                    "year": "2024", "duration_ms": 2940000, "season_number": 1, "episode_number": 3,
                    "series_id": "series-100", "series_name": "星际迷航：新世界", "season_id": "season-1",
                    "thumb": "https://images.example.test/313/backdrop.png",
                    "played": True, "played_percentage": 100.0,
                },
            ]
        if endpoint == "api/v1/mediaserver/search":
            return [
                {
                    "id": "series-100", "item_id": "series-100", "server": server, "server_type": "emby",
                    "title": "星际迷航：新世界", "subtitle": "科幻 / 冒险", "year": "2025",
                    "type": "电视剧", "image": "https://images.example.test/301/poster.png",
                },
                {
                    "id": "movie-200", "item_id": "movie-200", "server": server, "server_type": "emby",
                    "title": "深空回响", "subtitle": "科幻", "year": "2025",
                    "type": "电影", "image": "https://images.example.test/302/poster.png",
                },
            ]
        if endpoint == "api/v1/mediaserver/detail":
            item_id = (query.get("itemid") or query.get("item_id") or [""])[0]
            sources = [
                {
                    "id": "src-4k",
                    "name": "2160p HDR10 · HEVC · 18.4 GB",
                    "container": "mkv",
                    "size": 19756849561,
                    "bitrate": 24500000,
                    "duration_ms": 3120000,
                    "streams": [
                        {
                            "index": 0, "type": "video", "codec": "hevc",
                            "width": 3840, "height": 2160, "video_range": "HDR10",
                            "display_title": "4K HEVC HDR10",
                        },
                        {
                            "index": 1, "type": "audio", "codec": "dts",
                            "language": "chi", "display_title": "中文 (DTS-HD MA 5.1)",
                            "channels": 6, "channel_layout": "5.1", "is_default": True,
                        },
                        {
                            "index": 2, "type": "audio", "codec": "truehd",
                            "language": "eng", "display_title": "English (Dolby Atmos 7.1)",
                            "channels": 8, "channel_layout": "7.1", "is_default": False,
                        },
                        {
                            "index": 3, "type": "subtitle", "codec": "ass",
                            "language": "chi", "display_title": "简繁双语特效 (ASS)",
                            "is_default": True, "is_external": True,
                            "subtitle_id": "ms:src-4k:3.ass",
                        },
                        {
                            "index": 4, "type": "subtitle", "codec": "subrip",
                            "language": "eng", "display_title": "English (SRT)",
                            "is_default": False, "is_external": False,
                        },
                    ],
                },
                {
                    "id": "src-1080p",
                    "name": "1080p WEB-DL · H264 · 4.2 GB",
                    "container": "mp4",
                    "size": 4509715660,
                    "bitrate": 6200000,
                    "duration_ms": 3120000,
                    "streams": [
                        {
                            "index": 0, "type": "video", "codec": "h264",
                            "width": 1920, "height": 1080, "video_range": "SDR",
                            "display_title": "1080P H264",
                        },
                        {
                            "index": 1, "type": "audio", "codec": "aac",
                            "language": "chi", "display_title": "中文 (AAC 2.0)",
                            "channels": 2, "channel_layout": "2.0", "is_default": True,
                        },
                    ],
                },
            ]
            people = [
                {"id": "p1", "name": "安松·蒙特", "role": "饰 克里斯托弗·派克", "type": "Actor", "image": "https://images.example.test/501/poster.png"},
                {"id": "p2", "name": "丽贝卡·罗梅恩", "role": "饰 一号大副", "type": "Actor", "image": "https://images.example.test/502/poster.png"},
            ]
            if item_id == "series-100":
                return {
                    "item_id": "series-100", "server": server, "server_type": "emby",
                    "item_type": "Series", "media_type": "电视剧",
                    "title": "星际迷航：新世界", "original_title": "Star Trek: Strange New Worlds",
                    "tagline": "探索未知星海的壮丽航程",
                    "overview": "讲述派克船长带领进取号探索银河系中全新世界的经典科幻剧集，每集呈现独立而震撼的星际冒险。",
                    "year": "2025", "premiere_date": "2024-05-05", "rating": 8.9, "critic_rating": 98.0,
                    "ratings": [
                        {"source": "imdb", "value": 8.9, "scale": "ten"},
                        {"source": "rottentomatoes", "value": 98.0, "scale": "percent"},
                    ],
                    "genres": ["科幻", "冒险", "剧情"], "studios": ["Paramount+"],
                    "poster": "https://images.example.test/301/poster.png",
                    "backdrop": "https://images.example.test/301/backdrop.png",
                    "child_count": 2, "season_count": 2, "episode_count": 5, "tmdb_id": "103516",
                    "play_url": "https://emby.example.test/web/index.html#!/item?id=series-100",
                    "people": people, "media_sources": [], "can_play": False,
                }
            if item_id == "season-1":
                return {
                    "item_id": "season-1", "server": server, "server_type": "emby",
                    "item_type": "Season", "media_type": "电视剧",
                    "title": "第 1 季", "series_id": "series-100", "series_name": "星际迷航：新世界",
                    "season_number": 1, "child_count": 3, "episode_count": 3, "year": "2024", "rating": 8.8,
                    "overview": "第一季共 3 集，进取号重返星际舰队执行首轮深空探索任务。",
                    "genres": ["科幻", "冒险"], "tmdb_id": "103516",
                    "poster": "https://images.example.test/303/poster.png",
                    "backdrop": "https://images.example.test/301/backdrop.png",
                    "play_url": "https://emby.example.test/web/index.html#!/item?id=season-1",
                    "people": people, "media_sources": [], "can_play": False,
                }
            return {
                "item_id": item_id or "ep-101", "server": server, "server_type": "emby",
                "item_type": "Episode", "media_type": "电视剧",
                "title": "陌生新世界", "series_id": "series-100", "series_name": "星际迷航：新世界",
                "season_id": "season-1", "season_name": "第 1 季",
                "season_number": 1, "episode_number": 1,
                "year": "2024", "premiere_date": "2024-05-05", "rating": 9.1, "critic_rating": 96.0,
                "ratings": [
                    {"source": "imdb", "value": 9.1, "scale": "ten"},
                    {"source": "rottentomatoes", "value": 96.0, "scale": "percent"},
                ],
                "duration_ms": 3120000, "resume_position_ms": 1310000, "played_percentage": 42.0,
                "overview": "进取号在未知星系收到神秘求救信号，派克船长必须决定是否介入这颗行星的首次接触事件。",
                "genres": ["科幻", "冒险"], "tmdb_id": "103516",
                "poster": "https://images.example.test/301/poster.png",
                "backdrop": "https://images.example.test/311/backdrop.png",
                "thumb": "https://images.example.test/311/backdrop.png",
                "play_url": "https://emby.example.test/web/index.html#!/item?id=ep-101",
                "people": people, "media_sources": sources, "can_play": True,
            }
        return []

    _SAMPLE_MP4_CACHE = None

    @classmethod
    def _sample_mp4_bytes(cls):
        if cls._SAMPLE_MP4_CACHE is None:
            cls._SAMPLE_MP4_CACHE = (
                Path(__file__).resolve().with_name("synthetic-sample.mp4").read_bytes()
            )
        return cls._SAMPLE_MP4_CACHE

    def mediaserver_stream_info_endpoint(self, name):
        """返回受控媒体播放清单并签发同源流 Cookie，供多内核实机播放验收使用。"""
        query = parse_qs(urlsplit(self.path).query)
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"]["GET api/v1/mediaserver/stream-info"] += 1
            mode = profile["mode"]
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
            return
        if not self.permissions(mode)["discovery"]:
            self.reply(403, {"success": False})
            return
        item_id = (query.get("itemid") or query.get("item_id") or ["ep-101"])[0]
        server = (query.get("server") or ["Emby"])[0]
        media_source_id = (query.get("media_source_id") or [""])[0]
        with self.server.lock:
            profile["counts"][f"stream-info:{item_id}:{media_source_id}"] += 1
        params = [("itemid", item_id), ("server", server)]
        if media_source_id:
            params.append(("media_source_id", media_source_id))
        content_url = (
            f"http://127.0.0.1:{self.server.server_port}/{name}/api/v1/mediaserver/stream?"
            + urlencode(params)
        )
        session_id = f"sess-{item_id}"
        routes = []
        if mode == "emby-quality":
            with self.server.lock:
                count = profile["counts"]["GET api/v1/mediaserver/stream-info"]
            session_id = f"quality-{count}"
            root = f"http://127.0.0.1:{self.server.server_port}/synthetic-emby"
            routes = [{"kind": "server_lan", "priority": 20, "probe_url": f"{root}/probe",
                       "url": f"{root}/Videos/fixture/stream?MediaSourceId={media_source_id or 'src-1080p'}&PlaySessionId={session_id}",
                       "headers": {"X-Emby-Token": "synthetic-emby"}}]
        self.reply(
            200,
            {
                "success": True,
                "message": "",
                "data": {
                    "item_id": item_id,
                    "server": server,
                    "server_type": "emby",
                    "title": "陌生新世界",
                    "content_url": content_url,
                    "media_type": "video",
                    "media_source_id": media_source_id or "src-1080p",
                    "play_session_id": session_id, "playback_routes": routes,
                    "progress_sync_mode": "proxy",
                    "duration_ms": 40000,
                    "resume_position_ms": 0,
                    "subtitles": [],
                    "chapters": ([
                        {"start_ms": 0, "title": "片头", "image_url": None},
                        {"start_ms": 10000, "title": "正片", "image_url": None},
                        {"start_ms": 25000, "title": "片尾", "image_url": None},
                    ] if item_id == "ep-101" else []),
                },
            },
            headers={
                "Set-Cookie": f"mp_media_token=synthetic-stream-{name}; Path=/; HttpOnly",
            },
        )

    def emby_quality_endpoint(self, path):
        """合成直连和 HLS，验证同源媒体头、分片、重申请会话与精确结束。"""
        with self.server.lock:
            profile = self.server.profiles["a"]
            if profile["mode"] != "emby-quality":
                self.reply(404, {})
                return
        with self.server.lock:
            if path in {"probe", "Videos/fixture/stream", "Videos/fixture/master.m3u8", "Videos/fixture/sample.ts", "Videos/ActiveEncodings"}:
                profile["counts"]["quality-request-" + path.split("/")[-1]] += 1
        if path == "probe":
            self.reply(200, {})
            return
        query = parse_qs(urlsplit(self.path).query)
        if self.headers.get("X-Emby-Token") != "synthetic-emby" and query.get("api_key") != ["synthetic-emby"]:
            self.reply(403, {})
            return
        if path == "Videos/fixture/stream":
            self.serve_sample_video()
            return
        if self.headers.get("Authorization") or self.headers.get("Cookie"):
            with self.server.lock:
                profile["counts"]["quality-unexpected-headers"] += 1
            self.reply(403, {})
            return
        if path == "Videos/ActiveEncodings" and self.command == "DELETE":
            with self.server.lock:
                if set(query) == {"DeviceId", "PlaySessionId"} and query["PlaySessionId"][0] in profile.get("quality_sessions", set()):
                    profile["counts"]["quality-stop"] += 1
                    profile["quality_sessions"].remove(query["PlaySessionId"][0])
                    self.reply(200, {})
                    return
            self.reply(400, {})
            return
        if path == "Videos/fixture/master.m3u8":
            height = query.get("MaxHeight", [""])[0]
            with self.server.lock:
                profile.setdefault("quality_sessions", set()).add(query["PlaySessionId"][0])
                profile["counts"]["quality-" + height] += 1
            if height == "480":
                self.reply(400, {})
                return
            data = b"#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:40\n#EXTINF:40,\nsample.ts\n#EXT-X-ENDLIST\n"
            mime = "application/vnd.apple.mpegurl"
        elif path == "Videos/fixture/sample.ts":
            with self.server.lock:
                profile["counts"]["quality-segment"] += 1
            data = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", "pipe:0", "-vf", "scale=256:144",
                                   "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "copy", "-f", "mpegts", "pipe:1"],
                                  input=self._sample_mp4_bytes(), capture_output=True, check=True, timeout=10).stdout
            mime = "video/mp2t"
        else:
            self.reply(404, {})
            return
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command == "GET":
            self.wfile.write(data)

    def mediaserver_stream_endpoint(self, name):
        """按同源令牌或签发 Cookie 提供支持 HTTP Range 的合成 MP4 测试视频流。"""
        with self.server.lock:
            profile = self.server.profiles[name]
            profile["counts"][f"{self.command} api/v1/mediaserver/stream"] += 1
            mode = profile["mode"]
        expected_auth = f"Bearer synthetic-native-{name}"
        expected_cookie = f"mp_media_token=synthetic-stream-{name}"
        auth_ok = self.headers.get("Authorization") == expected_auth
        cookie_ok = expected_cookie in (self.headers.get("Cookie") or "")
        if mode == "expired" or not (auth_ok or cookie_ok):
            self.reply(401, {"success": False})
            return
        self.serve_sample_video()

    def serve_sample_video(self):
        """向已校验的合成直连或中转请求返回相同的测试视频。"""
        payload = self._sample_mp4_bytes()
        total = len(payload)
        range_header = self.headers.get("Range")
        start = 0
        end = total - 1
        status = 200
        if range_header and range_header.startswith("bytes="):
            spec = range_header[6:].split(",", 1)[0].strip()
            if "-" in spec:
                raw_start, raw_end = spec.split("-", 1)
                try:
                    if raw_start == "":
                        suffix = int(raw_end)
                        start = max(0, total - suffix)
                    else:
                        start = int(raw_start)
                        if raw_end != "":
                            end = min(total - 1, int(raw_end))
                    if 0 <= start <= end < total:
                        status = 206
                    else:
                        self.send_response(416)
                        self.send_header("Content-Range", f"bytes */{total}")
                        self.end_headers()
                        return
                except ValueError:
                    status = 200
                    start, end = 0, total - 1
        chunk = payload[start : end + 1]
        self.send_response(status)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Cache-Control", "no-store")
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
        self.send_header("Content-Length", str(len(chunk)))
        self.end_headers()
        if self.command == "GET":
            try:
                self.wfile.write(chunk)
            except (BrokenPipeError, ConnectionResetError):
                pass

    @staticmethod
    def media(item_id, media_type, media_source="themoviedb", raw_id=None):
        """提供显式标记的合成记录，编号区分搜索、发现与详情请求，并附带多来源评分字段。"""
        vote_by_source = {"imdb": 8.5, "douban": 8.6, "bangumi": 8.4}
        base = {
            "media_source": media_source, "media_id": str(raw_id or item_id), "tmdb_id": item_id,
            "imdb_id": f"tt0000{item_id}", "douban_id": f"3000{item_id}",
            "type": media_type, "title": f"合成{media_type} {item_id}", "year": "2025",
            "release_date": "2025-07-15",
            "tagline": "跨越边界的原生体验",
            "runtime": 124 if media_type == "电影" else None,
            "number_of_seasons": 2 if media_type == "电视剧" else None,
            "genres": [{"name": "科幻"}, {"name": "冒险"}],
            "directors": [{"id": 503, "name": "合成导演", "source": "themoviedb"}],
            "poster_path": f"https://images.example.test/{item_id}/poster.png",
            "backdrop_path": f"https://images.example.test/{item_id}/backdrop.png",
            "overview": "本条记录用于验证原生客户端的检索与详情直连。",
            "vote_average": vote_by_source.get(media_source, 8.3),
        }
        if media_type == "电视剧":
            base["season_info"] = [
                {
                    "season_number": 1, "name": "第 1 季", "air_date": "2024-01-10",
                    "episode_count": 12, "overview": "第一季合成简介。",
                    "poster_path": f"https://images.example.test/{item_id}/poster.png",
                },
                {
                    "season_number": 2, "name": "第 2 季", "air_date": "2025-03-18",
                    "episode_count": 10, "overview": "第二季合成简介。",
                    "poster_path": f"https://images.example.test/{item_id}/poster.png",
                },
            ]
        return base

    @staticmethod
    def person(person_id, name, character):
        """提供合成演职员与人物资料，用于验证原生演职员横栏与人物详情跳钻。"""
        return {
            "source": "themoviedb", "id": person_id, "name": name, "character": character,
            "known_for_department": "Acting", "birthday": "1985-06-12",
            "place_of_birth": "上海",
            "biography": "用于验证原生人物详情页与参演作品网格的合成简介。",
            "profile_path": f"https://images.example.test/{person_id}/poster.png",
        }

    def initialization(self, name, mode, body):
        """重现固定管理员名与完整确认字段，创建成功也不返回登录令牌。"""
        if self.command == "GET":
            self.reply(200, {"initialized": mode != "new", "configured_username": f"native-{name}" if mode == "new" else None})
            return
        if mode != "new":
            self.reply(409, {"success": False})
            return
        try:
            value = json.loads(body)
            valid = (
                set(value) == {"username", "password", "confirm_password", "api_key"}
                and value["username"] == f"native-{name}"
                and value["password"] == value["confirm_password"] == f"fixture-{name}123"
                and 16 <= len(value["api_key"]) <= 256
                and "application/json" in self.headers.get("Content-Type", "")
                and self.headers.get("Authorization") is None
            )
        except (ValueError, TypeError):
            valid = False
        if not valid:
            self.reply(400, {"success": False})
            return
        with self.server.lock:
            self.server.profiles[name]["mode"] = "ready"
        self.reply(200, {"success": True, "data": None})

    def login(self, name, mode, body):
        """合成账号的 OTP 挑战与失败不会返回成功身份，不接受 JSON 登录捷径。"""
        fields = parse_qs(body.decode(), keep_blank_values=True)
        valid = (
            fields.get("username") == [f"native-{name}"]
            and fields.get("password") == [f"fixture-{name}123"]
            and "application/x-www-form-urlencoded" in self.headers.get("Content-Type", "")
            and self.headers.get("Authorization") is None
        )
        if not valid or (mode == "otp" and fields.get("otp_password") not in [[""], ["012345"]]):
            self.reply(401, {"success": False})
        elif mode == "otp" and fields.get("otp_password") != ["012345"]:
            self.reply(401, {"success": False, "data": {"mfa_methods": ["otp"]}}, {"X-MFA-Required": "true"})
        else:
            if mode == "agent-processing-false-eof-auth":
                with self.server.lock:
                    profile = self.server.profiles[name]
                    profile["counts"]["agent-processing-auth-login"] += 1
                    if profile["counts"]["agent-processing-auth-login"] >= 2:
                        # 同值令牌的新认证仅替换新读取快照，旧事件与旧响应保持在途等待。
                        profile.pop("agent_recovery_stage", None)
                        profile["agent_sessions"] = [agent_processing_history(
                            "sess-1", False, "新认证会话独立历史")]
            self.reply(200, {
                "access_token": f"synthetic-native-{name}", "token_type": "bearer",
                "user_id": 10 if name == "a" else 20, "user_name": f"native-{name}",
                "super_user": name == "a", "permissions": self.permissions(mode),
            })

    def current(self, name, mode):
        """严格匹配当前实例令牌；其它实例的令牌即使格式合法也拒绝。"""
        if mode == "expired" or self.headers.get("Authorization") != f"Bearer synthetic-native-{name}":
            self.reply(401, {"success": False})
        else:
            self.reply(200, {"success": True, "data": {
                "id": 10 if name == "a" else 20, "name": f"native-{name}",
                "is_superuser": name == "a", "is_active": True,
                "permissions": self.permissions(mode),
            }})

    @staticmethod
    def permissions(mode):
        """刻意把影视发现和 PT 资源权限分开，验证客户端沿用各自的门禁。"""
        permissions = {
            "discovery": True,
            "search": True,
            "subscribe": True,
            "manage": False,
        }
        if mode == "resource-search-only":
            permissions["discovery"] = False
            permissions["subscribe"] = False
        elif mode == "discovery-only":
            permissions["search"] = False
        return permissions


def agent_phase_timeout_argument(value):
    """阶段超时只接受大于零且不超过 180 秒的有限值，防止夹具无限等待。"""
    try:
        timeout = float(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("阶段超时必须是 (0, 180] 内的秒数") from error
    if not 0 < timeout <= 180:
        raise argparse.ArgumentTypeError("阶段超时必须是 (0, 180] 内的秒数")
    return timeout


def parse_arguments(argv=None):
    """解析回环端口与有上限的阶段超时，默认保持已有 45 秒等待合同。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=5330)
    parser.add_argument("--agent-phase-timeout", type=agent_phase_timeout_argument, default=45)
    return parser.parse_args(argv)


def main():
    """显式命令启动回环服务，退出不保存任何认证输入。"""
    args = parse_arguments()
    server = NativeFixture(args.port)
    server.agent_phase_timeout = args.agent_phase_timeout
    print(f"Native API-only fixture: 127.0.0.1:{server.server_port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
