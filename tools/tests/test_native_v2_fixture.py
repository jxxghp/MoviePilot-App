"""用真实回环 HTTP 验证夹具没有前端兜底、跨实例令牌或自动初始化捷径。"""

import importlib.util
from contextlib import redirect_stderr, redirect_stdout
from http.client import IncompleteRead
import io
import json
from pathlib import Path
import socket
import struct
import threading
import time
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from jsonschema import Draft202012Validator

SPEC = importlib.util.spec_from_file_location(
    "native_fixture", Path(__file__).resolve().parents[1] / "ios/native-v2-fixture.py"
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class NativeFixtureTests(unittest.TestCase):
    """每个案例独立端口、状态与合成账号，不访问真实后端或磁盘认证信息。"""

    def setUp(self):
        """启动线程化夹具，以真实 HTTP 检验响应和计数。"""
        self.server = MODULE.NativeFixture(0)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        """等待夹具关闭，避免测试之间遗留监听端口。"""
        for phases in self.server.agent_phase_release.values():
            for release in phases.values():
                release.set()
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def request(self, path, body=None, content="application/json", token=None, method=None):
        """只收集状态和 JSON；不将认证输入输出到日志。"""
        headers = {"Content-Type": content}
        if token:
            headers["Authorization"] = "Bearer " + token
        request = Request(self.base + path, data=body, headers=headers, method=method)
        try:
            response = urlopen(request, timeout=5)
        except HTTPError as error:
            response = error
        with response:
            return response.status, json.load(response)

    def test_workflow_share_fixture_search_and_next_page(self):
        """工作流广场夹具记录服务端搜索，重复批次之后仍能读取较旧页。"""
        config = b'{"profile":"a","mode":"workflow-community-pages","reset":true}'
        self.assertEqual(self.request("/__native/config", config)[0], 200)
        endpoint = "/a/api/v1/workflow/shares?name=galaxy&count=30&page="
        token = "synthetic-native-a"
        status, first = self.request(endpoint + "1", token=token)
        self.assertEqual((status, len(first["data"])), (200, 30))
        self.assertEqual(self.request(endpoint + "2", token=token)[0], 503)
        self.assertEqual(self.request(endpoint + "2", token=token)[1]["data"], first["data"])
        status, final = self.request(endpoint + "3", token=token)
        self.assertEqual((status, final["data"][0]["id"]), (200, 1161))

    def test_plugin_image_page_and_dashboard_share_synthetic_nodes(self):
        """页面和仪表盘提供同一份合成图片树，读取不会隐式执行按钮 API。"""
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"plugin-images","reset":true}')[0], 200)
        status, page = self.request("/a/api/v1/plugin/page/DemoPlugin", token="synthetic-native-a")
        self.assertEqual(status, 200)
        status, dashboard = self.request("/a/api/v1/plugin/dashboard/DemoPlugin", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(page["data"]["page"], dashboard["data"]["elements"])
        self.assertEqual(page["data"]["page"][0]["content"][0]["component"], "VBtn")
        self.assertEqual(page["data"]["page"][0]["content"][0]["content"][0]["props"]["height"], 33)
        self.assertNotIn("GET api/v1/plugin/reset/DemoPlugin", self.server.profiles["a"]["counts"])

    def test_latest_watch_state_distinguishes_counts_and_unknown(self):
        """观看状态夹具允许真实 HTTP 刷新，不把未知值补成零或勾选。"""
        for mode, expected in [("watch-state", 8), ("watch-state-refreshed", 7)]:
            with self.server.lock:
                self.server.profiles["a"]["mode"] = mode
            status, response = self.request("/a/api/v1/mediaserver/latest?server=Emby", token="synthetic-native-a")
            self.assertEqual(status, 200)
            rows = response["data"]
            self.assertEqual(rows[0]["unplayed_count"], expected)
            self.assertTrue(rows[1]["played"])
            self.assertNotIn("unplayed_count", rows[2])
            self.assertNotIn("played", rows[2])
            status, browse = self.request("/a/api/v1/mediaserver/browse?server=Emby&library_id=lib-tv", token="synthetic-native-a")
            self.assertEqual(status, 200)
            cards = browse["data"]["items"]
            self.assertEqual(cards[0]["unplayed_count"], expected)
            self.assertTrue(cards[0]["played"])
            self.assertEqual(cards[1]["unplayed_count"], 3)
            self.assertTrue(cards[2]["played"])
            self.assertNotIn("unplayed_count", cards[3])
            self.assertNotIn("played", cards[3])
        self.assertEqual(self.request("/a/api/v1/mediaserver/latest?server=Emby", token="synthetic-native-b")[0], 401)

    def test_music_disabled_refresh_changes_movies_without_removing_discovery(self):
        """关闭策略后的新影视身份区分真实刷新与旧缓存，普通关闭场景仍保留原合成数据。"""
        for mode, first_id in [("music-ready", "101"), ("music-disabled", "101"),
                               ("music-disabled-refreshed", "121")]:
            config = json.dumps({"profile": "a", "mode": mode, "reset": True}).encode()
            self.assertEqual(self.request("/__native/config", config)[0], 200)
            status, policy = self.request("/a/api/v1/system/global/user", token="synthetic-native-a")
            self.assertEqual(status, 200)
            self.assertEqual(policy["data"].get("MUSIC_ENABLE", True), mode == "music-ready")
            status, movies = self.request("/a/api/v1/discover/tmdb_movies?page=1", token="synthetic-native-a")
            self.assertEqual(status, 200)
            self.assertEqual(movies["data"][0]["media_id"], first_id)
            self.assertEqual(movies["data"][0]["type"], "电影")

    def test_file_recognition_returns_formal_context_envelope(self):
        """成功识别通过真实 HTTP 返回统一信封，季集与媒体字段不能被展平。"""
        config = b'{"profile":"a","mode":"file-recognition","reset":true}'
        self.assertEqual(self.request("/__native/config", config)[0], 200)
        path = "/a/api/v1/media/recognize_file?path=/sample.mkv"
        status, response = self.request(path, token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(set(response), {"success", "message", "data"})
        self.assertTrue(response["success"])
        self.assertEqual(response["message"], "")
        self.assertEqual(response["data"]["media_info"]["title"], "合成识别剧集")
        self.assertEqual(response["data"]["media_info"]["media_id"], "111")
        self.assertEqual(response["data"]["meta_info"]["begin_season"], 1)
        self.assertEqual(response["data"]["meta_info"]["begin_episode"], 8)
        self.assertEqual(response["data"]["meta_info"]["season_episode"], "S01E08")
        self.assertIsNone(response["data"]["torrent_info"])
        self.assertNotIn("meta_info", response)
        self.assertEqual(self.request(path, token="synthetic-native-b")[0], 401)
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["GET api/v1/media/recognize_file"], 2)
        self.assertEqual(counts["unexpected"], {})

    def test_file_recognition_distinguishes_empty_and_business_failure(self):
        """合法空详情与 HTTP 200 业务失败使用不同信封，不替客户端伪造识别结果。"""
        path = "/a/api/v1/media/recognize_file?path=/sample.mkv"
        config = {"profile": "a", "mode": "file-recognition-empty", "reset": True}
        self.assertEqual(self.request("/__native/config", json.dumps(config).encode())[0], 200)
        status, response = self.request(path, token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(response, {"success": True, "message": "", "data": {
            "meta_info": None, "media_info": None, "torrent_info": None,
        }})
        config["mode"] = "file-recognition-rejected"
        self.assertEqual(self.request("/__native/config", json.dumps(config).encode())[0], 200)
        status, response = self.request(path, token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(response, {"success": False, "message": "合成识别请求被拒绝", "data": None})

    def test_file_recognition_requires_path_query(self):
        """识别路径为必需参数，缺省请求不能被夹具伪装为识别成功。"""
        status, response = self.request("/a/api/v1/media/recognize_file", token="synthetic-native-a")
        self.assertEqual(status, 422)
        self.assertFalse(response["success"])
        self.assertIsNone(response["data"])

    def test_storage_instances_keep_identity_case_paths_and_legacy_first(self):
        """真实回环验证同路径删除不跨账号、类型别名取首项且未知 ID 不回退。"""
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"storage-instances","reset":true}')[0], 200)
        _, response = self.request("/a/api/v1/storage/options", token="synthetic-native-a")
        self.assertEqual([row.get("id") for row in response["data"]], ["local", "account-SMB-a", "account-SMB-A"])
        _, setting = self.request("/a/api/v1/system/setting/Storages", token="synthetic-native-a")
        self.assertEqual(setting["data"]["value"], response["data"])
        self.assertEqual(self.request("/a/api/v1/system/setting/Directories", json.dumps([{
            "storage": "account-SMB-A", "library_storage": "account-SMB-a", "transfer_type": "copy",
        }]).encode(), token="synthetic-native-a")[0], 200)
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["DIRECTORY account-SMB-A|account-SMB-a|copy"], 1)

        def storage(action, reference):
            """用与原生客户端相同的 JSON 结构调用存储端点。"""
            return self.request("/a/api/v1/storage/" + action, json.dumps({
                "storage": reference, "type": "file", "path": "/sample.mkv", "fileid": "shared-file",
            }).encode(), token="synthetic-native-a")

        self.assertEqual(storage("delete", "account-SMB-A")[0], 200)
        _, work = storage("list", "account-SMB-A")
        _, home = storage("list", "account-SMB-a")
        _, legacy = storage("list", "smb")
        self.assertFalse(any(row["fileid"] == "shared-file" for row in work["data"]))
        self.assertTrue(any(row["fileid"] == "shared-file" for row in home["data"]))
        self.assertEqual(home["data"], legacy["data"])
        self.assertEqual(storage("delete", "missing-id")[0], 422)
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"storage-instances","reset":true}')[0], 200)
        self.assertTrue(any(row["fileid"] == "shared-file" for row in storage("list", "account-SMB-A")[1]["data"]))

    def test_agent_and_dashboard_use_current_routes(self):
        """当前 Agent 命名空间和首页遥测均有显式夹具，旧接口不能悄悄继续成功。"""
        for endpoint in ("message/agent/commands", "message/agent/sessions", "dashboard/cpu",
                         "dashboard/memory", "dashboard/network", "dashboard/downloader",
                         "dashboard/system", "dashboard/transfer", "github/community", "rule/groups"):
            self.assertEqual(self.request("/a/api/v1/" + endpoint, token="synthetic-native-a")[0], 200)
        self.assertEqual(self.request("/a/api/v1/agent/commands", token="synthetic-native-a")[0], 404)

    def test_settings_update_status_is_explicit_and_admin_only(self):
        """设置页附带的只读更新状态有明确合同，不静默忽略未声明请求。"""
        path = "/a/api/v1/system/update/status"
        status, response = self.request(path, token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(response["data"]["state"], "idle")
        self.assertFalse(response["data"]["can_install"])
        self.assertEqual(self.request(path, token="synthetic-native-b")[0], 401)
        self.assertEqual(self.request("/b/api/v1/system/update/status", token="synthetic-native-b")[0], 403)
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["unexpected"], {})

    def test_settings_read_faults_are_distinct_from_unconfigured_values(self):
        """单项读取的网络、权限和结构错误不能被夹具伪装成合法空配置。"""
        for mode in ("settings-read-failed", "settings-malformed"):
            with self.subTest(mode=mode):
                config = json.dumps({"profile": "a", "mode": mode, "reset": True}).encode()
                self.assertEqual(self.request("/__native/config", config)[0], 200)
                rss_status, rss = self.request("/a/api/v1/system/setting/RssSites", token="synthetic-native-a")
                source_status, source = self.request("/a/api/v1/system/setting/SEARCH_SOURCE", token="synthetic-native-a")
                if mode == "settings-read-failed":
                    self.assertEqual((rss_status, source_status), (500, 403))
                else:
                    self.assertEqual((rss_status, source_status), (200, 200))
                    self.assertIsInstance(rss["data"]["value"], str)
                    self.assertNotIn("value", source["data"])
                _, unaffected = self.request("/a/api/v1/system/setting/IndexerSites", token="synthetic-native-a")
                self.assertEqual(unaffected["data"]["value"], [3])
                self.assertEqual(self.request("/__native/settings?profile=a")[1]["writes"], [])

    def test_settings_partial_save_preserves_success_and_failed_key_for_retry(self):
        """真实 HTTP 业务失败不落盘，已成功字段跨模式保留，重试可验证实际写入次数。"""
        config = b'{"profile":"a","mode":"settings-partial-save-failed","reset":true}'
        self.assertEqual(self.request("/__native/config", config)[0], 200)
        rss_path = "/a/api/v1/system/setting/RssSites"
        index_path = "/a/api/v1/system/setting/IndexerSites"
        self.assertTrue(self.request(rss_path, b"[]", token="synthetic-native-a")[1]["success"])
        status, failed = self.request(index_path, b"[]", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertFalse(failed["success"])
        _, stored = self.request("/__native/settings?profile=a")
        self.assertEqual(stored, {"values": {"RssSites": []}, "writes": [{"key": "RssSites", "value": []}]})
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"ready"}')[0], 200)
        self.assertEqual(self.request(rss_path, token="synthetic-native-a")[1]["data"]["value"], [])
        self.assertEqual(self.request(index_path, token="synthetic-native-a")[1]["data"]["value"], [3])
        self.assertTrue(self.request(index_path, b"[]", token="synthetic-native-a")[1]["success"])
        _, stored = self.request("/__native/settings?profile=a")
        self.assertEqual([write["key"] for write in stored["writes"]], ["RssSites", "IndexerSites"])
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"ready","reset":true}')[0], 200)
        self.assertEqual(self.request("/__native/settings?profile=a")[1], {"values": {}, "writes": []})

    def test_settings_rejected_save_does_not_modify_stored_value(self):
        """HTTP 200 的业务失败也必须保留原值，系统变量和专项设置均不可假成功。"""
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"settings-save-failed","reset":true}')[0], 200)
        path = "/a/api/v1/system/setting/SEARCH_SOURCE"
        status, response = self.request(path, b'"douban"', token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertFalse(response["success"])
        _, current = self.request(path, token="synthetic-native-a")
        self.assertEqual(current["data"]["value"], "themoviedb,musicbrainz,douban")
        _, env_response = self.request("/a/api/v1/system/env", b'{"SUBSCRIBE_MODE":"rss"}', token="synthetic-native-a")
        self.assertFalse(env_response["success"])
        self.assertEqual(self.server.profiles["a"]["env"]["SUBSCRIBE_MODE"], "spider")
        self.assertEqual(self.request("/__native/settings?profile=a")[1]["writes"], [])

    def test_calendar_requires_window_and_search_only_has_no_subscription(self):
        """夹具保持真实日期必填合同，搜索专用账号不隐式授予订阅。"""
        path = "/a/api/v1/subscribe/calendar"
        self.assertEqual(self.request(path, token="synthetic-native-a")[0], 422)
        status, result = self.request(path + "?start=2026-11-01&end=2026-11-08", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(result["data"]["items"][0]["date"], "2026-11-01")
        with self.server.lock:
            self.server.profiles["b"]["mode"] = "resource-search-only"
        _, result = self.request("/b/api/v1/user/current", token="synthetic-native-b")
        self.assertTrue(result["data"]["permissions"]["search"])
        self.assertFalse(result["data"]["permissions"]["subscribe"])
        self.assertFalse(result["data"]["permissions"]["discovery"])

    def test_calendar_week_fixture_retries_second_page(self):
        """周历场景校验本地周窗口，并在第二页重试后交付第 101 条排期。"""
        config = b'{"profile":"a","mode":"calendar-week-pages","reset":true}'
        self.assertEqual(self.request("/__native/config", config)[0], 200)
        path = "/a/api/v1/subscribe/calendar"
        window = "?start=2026-12-27&end=2027-01-03&count=100"
        token = "synthetic-native-a"
        self.assertEqual(self.request(path + "?start=2026-12-28&end=2027-01-04&count=100", token=token)[0], 422)
        status, result = self.request(path + window + "&page=1", token=token)
        page = result["data"]
        self.assertEqual((status, len(page["items"]), page["total"]), (200, 100, 101))
        self.assertEqual(self.request(path + window + "&page=2", token=token)[0], 503)
        status, result = self.request(path + window + "&page=2", token=token)
        page = result["data"]
        self.assertEqual((status, len(page["items"]), page["total"]), (200, 1, 101))
        self.assertEqual(page["items"][0]["date"], "2026-12-27")
        self.assertEqual(page["items"][0]["subscribe"]["id"], 9801)

    def test_subscription_schedule_and_editor_groups_are_reachable(self):
        """排期与规则编辑使用真实 HTTP 路由，不能因处理器未登记而静默返回 404。"""
        status, season = self.request("/a/api/v1/tmdb/111/1", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual([item["episode_number"] for item in season["data"]], list(range(1, 13)))
        self.assertTrue(all(item["air_date"] for item in season["data"]))
        status, groups = self.request("/a/api/v1/media/groups/111", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(groups["data"][0]["id"], "eg-1")
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["unexpected"], {})

    def test_agent_display_snapshot_round_trips_and_checks_token(self):
        """展示快照更新必须实际保存且保持实例鉴权，不能用成功空响应掩盖陈旧夹具。"""
        path = "/a/api/v1/message/agent/sessions/sess-1/display"
        payload = {"title": "合成展示", "messages": [{"role": "user", "content": "合成消息"}]}
        body = json.dumps(payload).encode()
        self.assertEqual(self.request(path, body, token="synthetic-native-b", method="PUT")[0], 401)
        status, summary = self.request(path, body, token="synthetic-native-a", method="PUT")
        self.assertEqual(status, 200)
        self.assertEqual(summary["data"]["message_count"], 1)
        _, detail = self.request(path.removesuffix("/display"), token="synthetic-native-a")
        self.assertEqual(detail["data"]["messages"], payload["messages"])
        self.assertEqual(detail["data"]["title"], payload["title"])
        _, stats = self.request("/__native/stats")
        self.assertEqual(stats["unexpected"], {})

    def assert_agent_contract(self, definition, value):
        """使用共享 Schema 检查实际 HTTP 输出，不复制原生适配器的归一化规则。"""
        schema_path = Path(__file__).resolve().parents[2] / "shared/contracts/agent-conversation-v1.schema.json"
        definitions = json.loads(schema_path.read_text(encoding="utf-8"))["$defs"]
        Draft202012Validator({"$defs": definitions, "$ref": f"#/$defs/{definition}"}).validate(value)

    def read_agent_history(self, sid="sess-1"):
        """等待已发送终态的服务端写入结束，只读取历史，不替客户端补发保存。"""
        for _ in range(40):
            status, response = self.request(f"/a/api/v1/message/agent/sessions/{sid}", token="synthetic-native-a")
            self.assertEqual(status, 200)
            if not response["data"]["is_processing"]:
                return response["data"]
            time.sleep(0.005)
        self.fail("合成后台未完成历史保存")

    def agent_stream_events(self, body):
        """通过真实 SSE 端点读取有序 JSON 帧，完成哨兵单独校验而不伪造成事件。"""
        request = Request(self.base + "/a/api/v1/message/agent/stream", data=json.dumps(body).encode(),
                          headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
        with urlopen(request, timeout=5) as response:
            self.assertEqual(response.headers.get_content_type(), "text/event-stream")
            frames = [line.removeprefix("data: ") for line in response.read().decode().splitlines() if line.startswith("data: ")]
        self.assertEqual(frames[-1], "[DONE]")
        events = [json.loads(frame) for frame in frames[:-1]]
        for event in events:
            self.assert_agent_contract("Event", event)
        return events

    def test_agent_history_is_complete_and_reset_does_not_share_mutable_messages(self):
        """初始与重置历史满足真实合同，实例间不能共享可变工具、附件和消息列表。"""
        original = self.read_agent_history()
        self.assert_agent_contract("SessionDetail", original)
        self.assertEqual(original["messages"][1]["createdAt"], 1000.5)
        self.assertEqual(original["messages"][1]["tools"][0]["id"], "tool-history")
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"agent-message-replacement","reset":true}')[0], 200)
        rich = self.read_agent_history()
        self.assert_agent_contract("SessionDetail", rich)
        self.assertTrue(rich["messages"][1]["attachments"])
        self.assertIn("choice_selection", rich["messages"][1])
        _, other = self.request("/b/api/v1/message/agent/sessions/sess-1", token="synthetic-native-b")
        self.assertEqual(other["data"], original)
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"ready","reset":true}')[0], 200)
        self.assertEqual(self.read_agent_history(), original)

    def test_agent_stream_binds_server_identity_and_persists_without_client_put(self):
        """标准流由服务端落完整历史，现有历史工具和服务端助手身份都可重新读取。"""
        events = self.agent_stream_events({"session_id": "sess-1", "text": "推荐电影"})
        self.assertEqual([event["type"] for event in events], ["start", "tool", "tool", "delta", "delta", "done"])
        self.assertEqual([event["status"] for event in events[1:3]], ["running", "done"])
        for key in ("tool_id", "tool_name", "message"):
            self.assertEqual(events[1][key], events[2][key])
        assistant_id = events[0]["assistant_message_id"]
        self.assertTrue(all(event["assistant_message_id"] == assistant_id for event in events))
        history = self.read_agent_history()
        self.assert_agent_contract("SessionDetail", history)
        self.assertEqual(history["message_count"], 4)
        self.assertEqual(history["messages"][1]["tools"][0]["message"], "已检索 TMDB 评分")
        self.assertEqual(history["messages"][-1]["id"], assistant_id)
        self.assertEqual(history["messages"][-1]["content"], "已收到「推荐电影」，推荐观看《合成电影 101》。")
        self.assertEqual(history["messages"][-1]["tools"][0]["id"], events[1]["tool_id"])
        self.assertEqual(history["messages"][-1]["tools"][0]["status"], "done")
        self.assertEqual(self.request("/a/api/v1/message/agent/stream", b'{}', token="synthetic-native-b")[0], 401)
        self.assertEqual(self.read_agent_history(), history)
        _, counts = self.request("/__native/stats")
        self.assertFalse(any(key.startswith("PUT ") for key in counts["a"]))
        self.assertEqual(counts["unexpected"], {})

    def test_agent_replacement_targets_history_and_keeps_current_reply_and_metadata(self):
        """替换帧清除旧历史集合但保留原时间与关联，当前回复单独保存且无需客户端 PUT。"""
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"agent-message-replacement","reset":true}')[0], 200)
        original = self.read_agent_history()["messages"][1]
        events = self.agent_stream_events({"session_id": "sess-1", "text": "继续推荐"})
        self.assertEqual([event["type"] for event in events], ["start", "message_update", "delta", "done"])
        self.assertEqual(events[0]["assistant_message_id"], "assistant-server-fixture")
        target = events[1]["target_message"]
        self.assertEqual(target["id"], "m2")
        self.assertEqual(target["content"], "")
        for key in ("tools", "segments", "attachments"):
            self.assertEqual(target[key], [])
        self.assertEqual(target["choices"][0]["title"], "已更新的合成选择")
        history = self.read_agent_history()
        self.assert_agent_contract("SessionDetail", history)
        historical = history["messages"][1]
        for key, value in target.items():
            self.assertEqual(historical[key], value)
        for key in ("role", "createdAt", "choice_selection", "steering_message_id"):
            self.assertEqual(historical[key], original[key])
        current = history["messages"][-1]
        self.assertEqual(current["id"], events[0]["assistant_message_id"])
        self.assertEqual(current["content"], "当前回复保留")
        self.assertEqual(current["choices"], [])
        self.assertEqual(len({message["id"] for message in history["messages"]}), 4)
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["POST api/v1/message/agent/stream"], 1)
        self.assertFalse(any(key.startswith("PUT ") for key in counts["a"]))
        self.assertEqual(counts["unexpected"], {})

    def configure_agent_mode(self, mode):
        """重置单个合成实例的 Agent 场景与屏障，不读取真实账号。"""
        status, _ = self.request("/__native/config", json.dumps({"profile": "a", "mode": mode, "reset": True}).encode())
        self.assertEqual(status, 200)

    def callback_request(self):
        """发送生产按钮提交的原会话与服务端消息身份。"""
        with self.server.lock:
            traditional = self.server.profiles["a"]["mode"] in {"agent-callback-traditional", "agent-callback-traditional-null"}
        return self.request("/a/api/v1/message/agent/callback", json.dumps({
            "session_id": "sess-1", "original_message_id": "m2",
            "callback_data": "synthetic:traditional" if traditional else "agent:choice:agent-choice-fixture:1",
        }).encode(), token="synthetic-native-a")

    def wait_for_agent_count(self, key):
        """等到真实处理线程经过屏障，再发出下一条控制请求。"""
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            _, counts = self.request("/__native/stats")
            if counts["a"].get(key, 0) > 0:
                return counts
            time.sleep(0.005)
        self.fail("合成 Agent 屏障未到达：" + key)

    def release_agent_phase(self, phase):
        """仅放行本场景指定阶段，不能顺带解除其他并发请求。"""
        self.assertEqual(self.request("/__native/agent/release", json.dumps({"profile": "a", "phase": phase}).encode())[0], 200)

    def test_agent_callback_modes_do_not_forge_followup_and_success_replays_remain_unclaimed(self):
        """HTTP200 拒绝、坏类型与重复未领取回执保持不同；夹具从不替客户端发送下一请求。"""
        for mode in ("agent-callback-success", "agent-callback-rejected", "agent-callback-malformed", "agent-callback-traditional"):
            with self.subTest(mode=mode):
                self.configure_agent_mode(mode)
                history = self.read_agent_history()
                self.assert_agent_contract("SessionDetail", history)
                self.assertEqual(history["messages"][1]["choices"][0]["status"], "pending")
                status, response = self.callback_request()
                self.assertEqual(status, 200)
                if mode == "agent-callback-malformed":
                    self.assertIsInstance(response["data"]["already_selected"], str)
                else:
                    self.assert_agent_contract("CallbackResponse", response)
                    if mode == "agent-callback-rejected":
                        self.assertFalse(response["success"])
                    else:
                        self.assertFalse(response["data"]["already_selected"])
                        _, replay = self.callback_request()
                        self.assertFalse(replay["data"]["already_selected"])
                        self.assertEqual(replay, response)
                        self.assertEqual(response["data"]["traditional"], mode.endswith("traditional"))
                _, counts = self.request("/__native/stats")
                self.assertNotIn("POST api/v1/message/agent/stream", counts["a"])
                if mode in {"agent-callback-rejected", "agent-callback-malformed"}:
                    self.assertEqual(self.read_agent_history(), history)
        self.assertEqual(self.request("/a/api/v1/message/agent/callback", b"{}", token="synthetic-native-b")[0], 401)
        self.assertEqual(self.request("/a/api/v1/message/agent/callback", b"{}", token="synthetic-native-a")[0], 422)

    def test_agent_callback_followup_records_actual_payload_without_repairing_it(self):
        """计数反映真正提交字段，缺失 echo/selection 不由服务器补正；false echo 不重复保存用户。"""
        self.configure_agent_mode("agent-callback-success")
        self.agent_stream_events({"session_id": "sess-1", "text": "合成后续命令"})
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["agent-followup-echo-false"], 0)
        self.assertEqual(counts["a"]["agent-followup-selection-complete"], 0)
        _, callback = self.callback_request()
        data = callback["data"]
        before = len(self.read_agent_history()["messages"])
        self.agent_stream_events({"session_id": "sess-1", "text": data["message"], "echo_user": False,
                                  "original_message_id": "m2", "choice_selection": data["choice_selection"]})
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["agent-followup-echo-false"], 1)
        self.assertEqual(counts["a"]["agent-followup-original-m2"], 1)
        self.assertEqual(counts["a"]["agent-followup-selection-complete"], 1)
        self.assertEqual(len(self.read_agent_history()["messages"]), before + 1)

    def test_agent_traditional_callback_nulls_remain_explicit_in_real_receipt_and_followup(self):
        """传统回执清除旧可空字段，只有实际提交的 null 来源和完整选择才记为正确续发。"""
        self.configure_agent_mode("agent-callback-traditional-null")
        history = self.read_agent_history()
        self.assert_agent_contract("SessionDetail", history)
        card = history["messages"][1]["choices"][0]
        self.assertEqual(card["title"], "待清除旧标题")
        self.assertEqual(card["selected_value"], "待清除旧值")
        self.assertEqual(card["selected_description"], "待清除旧说明")
        self.assertNotIn("selected_label", card)
        status, response = self.callback_request()
        self.assertEqual(status, 200)
        self.assert_agent_contract("CallbackResponse", response)
        data = response["data"]
        self.assertTrue(data["traditional"])
        self.assertIsNone(data["feedback"])
        self.assertIsNone(data["original_message_id"])
        self.assertIsNone(data["original_chat_id"])
        expected_selection = {
            "choice_id": "agent-choice-fixture", "title": None, "prompt": "",
            "selected_label": None, "selected_value": None, "selected_description": None,
            "buttons": [], "button_rows": [],
        }
        self.assertEqual(data["choice_selection"], expected_selection)
        self.assertEqual(self.read_agent_history(), history)
        _, initial_counts = self.request("/__native/stats")
        self.assertNotIn("POST api/v1/message/agent/stream", initial_counts["a"])
        # 错误省略和错误还原旧值都经过网络；服务端只能记录，不能替客户端补正确字段。
        self.agent_stream_events({"session_id": "sess-1", "text": data["message"], "echo_user": False})
        self.agent_stream_events({"session_id": "sess-1", "text": data["message"], "echo_user": False,
                                  "original_message_id": "m2", "original_chat_id": "old-chat",
                                  "choice_selection": {"choice_id": "agent-choice-fixture", "title": "old"}})
        _, wrong_counts = self.request("/__native/stats")
        for key in ("agent-followup-original-message-null", "agent-followup-original-chat-null", "agent-followup-selection-null-exact"):
            self.assertEqual(wrong_counts["a"][key], 0)
        before = len(self.read_agent_history()["messages"])
        self.agent_stream_events({"session_id": "sess-1", "text": data["message"], "echo_user": False,
                                  "original_message_id": None, "original_chat_id": None,
                                  "choice_selection": data["choice_selection"]})
        _, counts = self.request("/__native/stats")
        for key in ("agent-followup-original-message-null", "agent-followup-original-chat-null", "agent-followup-selection-null-exact"):
            self.assertEqual(counts["a"][key], 1)
        self.assertEqual(counts["a"]["POST api/v1/message/agent/callback"], 1)
        self.assertEqual(len(self.read_agent_history()["messages"]), before + 1)
        self.assertEqual(counts["unexpected"], {})

    def test_agent_foreign_terminals_arrive_before_controlled_owned_tail(self):
        """外来 done 无正文、error 合法带消息；网络仍保持开放并只在放行后发送自有工具和终态。"""
        for terminal in ("done", "error"):
            with self.subTest(terminal=terminal):
                self.configure_agent_mode("agent-foreign-" + terminal)
                history = self.read_agent_history()
                request = Request(self.base + "/a/api/v1/message/agent/stream", data=b'{"session_id":"sess-1","text":"foreign terminal"}',
                                  headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
                with urlopen(request, timeout=5) as response:
                    initial = []
                    while len(initial) < 4:
                        line = response.readline().decode()
                        if line.startswith("data: "):
                            event = json.loads(line.removeprefix("data: "))
                            self.assert_agent_contract("Event", event)
                            initial.append(event)
                    self.assertEqual([event["type"] for event in initial], ["start", "delta", "tool", terminal])
                    self.assertEqual(initial[-1]["assistant_message_id"], "m2")
                    self.assertNotEqual(initial[0]["assistant_message_id"], initial[-1]["assistant_message_id"])
                    if terminal == "done":
                        self.assertEqual(set(initial[-1]), {"type", "assistant_message_id"})
                    else:
                        self.assertEqual(initial[-1]["message"], "不应显示的外来错误")
                    self.assertEqual(initial[2]["status"], "running")
                    counts = self.wait_for_agent_count("agent-main-waiting")
                    self.assertEqual(counts["a"]["agent-foreign-terminal-sent"], 1)
                    self.assertNotIn("agent-controlled-tail-attempted", counts["a"])
                    self.assertEqual(self.read_agent_history(), history)
                    self.release_agent_phase("main")
                    frames = [line.removeprefix("data: ") for line in response.read().decode().splitlines() if line.startswith("data: ")]
                self.assertEqual(frames[-1], "[DONE]")
                tail = [json.loads(frame) for frame in frames[:-1]]
                for event in tail:
                    self.assert_agent_contract("Event", event)
                    self.assertEqual(event["assistant_message_id"], initial[0]["assistant_message_id"])
                self.assertEqual([event["type"] for event in tail], ["tool", "delta", "done"])
                self.assertEqual(tail[0]["status"], "done")
                self.assertEqual(tail[1]["content"], "自有终态前的后段")
                _, counts = self.request("/__native/stats")
                self.assertEqual(counts["a"]["POST api/v1/message/agent/stream"], 1)
                self.assertEqual(counts["a"]["agent-main-released"], 1)
                self.assertNotIn("agent-main-timeout", counts["a"])
                self.assertEqual(counts["unexpected"], {})

    def test_agent_delayed_callback_waits_for_its_own_control_and_has_bounded_timeout(self):
        """迟到回执可精确安排在新建会话之后，无关放行不让回执提前返回。"""
        self.configure_agent_mode("agent-callback-delayed")
        result = []
        reader = threading.Thread(target=lambda: result.append(self.callback_request()), daemon=True)
        reader.start()
        self.wait_for_agent_count("agent-callback-waiting")
        self.release_agent_phase("main")
        self.assertTrue(reader.is_alive())
        self.release_agent_phase("callback")
        reader.join(timeout=2)
        self.assertFalse(reader.is_alive())
        self.assertTrue(result[0][1]["success"])
        self.configure_agent_mode("agent-callback-delayed")
        self.server.agent_phase_timeout = 0.01
        self.assertEqual(self.callback_request()[0], 504)
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["agent-callback-timeout"], 1)

    def test_agent_steering_ack_uses_real_header_and_does_not_finish_waiting_main(self):
        """两个真实 HTTP 请求交错，ACK 只结束自己的响应，主流按控制点继续发送 applied 与新助手。"""
        self.configure_agent_mode("agent-steering-ack")
        result = []
        reader = threading.Thread(target=lambda: result.extend(self.agent_stream_events({"session_id": "sess-1", "text": "开始任务"})), daemon=True)
        reader.start()
        self.wait_for_agent_count("agent-main-waiting")
        request = Request(self.base + "/a/api/v1/message/agent/stream", data=b'{"session_id":"sess-1","text":"followup"}',
                          headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
        with urlopen(request, timeout=5) as response:
            self.assertEqual(response.headers.get("X-MoviePilot-Agent-Control"), "steering")
            frames = [line.removeprefix("data: ") for line in response.read().decode().splitlines() if line.startswith("data: ")]
        self.assertEqual([json.loads(frame)["type"] for frame in frames[:-1]], ["start", "steering", "done"])
        self.assertEqual(json.loads(frames[1])["message_id"], "steering-fixture")
        self.assertTrue(reader.is_alive())
        self.release_agent_phase("main")
        reader.join(timeout=2)
        self.assertFalse(reader.is_alive())
        self.assertEqual([event["type"] for event in result], ["start", "delta", "steering", "delta", "done"])
        self.assertEqual(result[2]["continuation_message_id"], "assistant-continuation")
        self.assertEqual(result[-1]["assistant_message_id"], "assistant-continuation")

    def test_agent_processing_recovery_uses_independent_authority_after_incomplete_stream(self):
        """四种断流场景无终态和哨兵；只有独立 GET 屏障能给出 true 到 false 的权威状态。"""
        for initial in ("false", "true"):
            for ending in ("eof", "malformed"):
                with self.subTest(initial=initial, ending=ending):
                    self.configure_agent_mode(f"agent-processing-{initial}-{ending}")
                    _, before = self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a")
                    self.assertEqual(before["data"]["is_processing"], initial == "true")
                    chunks, failures, detail = [], [], []

                    def read_stream():
                        """仅记录真实网络字节，不把 EOF 伪装成完成事件。"""
                        try:
                            request = Request(self.base + "/a/api/v1/message/agent/stream", data=b'{"session_id":"sess-1","text":"test"}',
                                              headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
                            with urlopen(request, timeout=5) as response:
                                chunks.append(response.read().decode())
                        except Exception as error:
                            failures.append(error)

                    def read_detail():
                        """使用独立连接读取被确认屏障扣住的后台状态。"""
                        try:
                            detail.append(self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a"))
                        except Exception as error:
                            failures.append(error)

                    stream = threading.Thread(target=read_stream, daemon=True)
                    query = threading.Thread(target=read_detail, daemon=True)
                    stream.start()
                    try:
                        self.wait_for_agent_count("agent-main-waiting")
                        self.release_agent_phase("main")
                        stream.join(timeout=2)
                        self.assertFalse(stream.is_alive())
                        self.assertEqual(failures, [])
                        self.assertNotIn("[DONE]", chunks[0])
                        events = [json.loads(line[6:]) for line in chunks[0].splitlines() if line.startswith("data: ")]
                        self.assertEqual([event["type"] for event in events],
                                         ["start", "delta"] + (["delta"] if ending == "malformed" else []))
                        self.assertEqual(events[1]["content"], "断流前保留正文")
                        query.start()
                        self.wait_for_agent_count("agent-processing-check-waiting")
                        self.assertTrue(query.is_alive())
                        self.assertEqual(detail, [])
                        self.release_agent_phase("processing-check")
                        query.join(timeout=2)
                        self.assertFalse(query.is_alive())
                        self.assertEqual(failures, [])
                        self.assertTrue(detail[0][1]["data"]["is_processing"])
                        self.assertEqual(detail[0][1]["data"]["messages"], [])
                        self.release_agent_phase("processing-done")
                        _, final = self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a")
                        self.assertFalse(final["data"]["is_processing"])
                        self.assertEqual(final["data"]["messages"][0]["content"], "后台任务已完成并保存结果")
                        self.assert_agent_contract("SessionDetail", final["data"])
                    finally:
                        self.release_agent_phase("main")
                        self.release_agent_phase("processing-check")
                        self.release_agent_phase("processing-done")
                        stream.join(timeout=2)
                        if query.ident is not None:
                            query.join(timeout=2)

    def interrupt_agent_processing_eof_fixture(self, mode):
        """经真实主连接进入恢复阶段；保留合法初始历史，不用控制端直接伪造断流状态。"""
        self.configure_agent_mode(mode)
        status, initial = self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assert_agent_contract("SessionDetail", initial["data"])
        self.assertIs(initial["data"]["is_processing"], False)
        chunks, failures = [], []

        def read_stream():
            """读取未完成 HTTP SSE 的原字节，异常单独交回主测试线程。"""
            try:
                request = Request(self.base + "/a/api/v1/message/agent/stream",
                                  data=b'{"session_id":"sess-1","text":"test"}',
                                  headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
                with urlopen(request, timeout=5) as response:
                    chunks.append(response.read().decode())
            except Exception as error:
                failures.append(error)

        worker = threading.Thread(target=read_stream, daemon=True)
        worker.start()
        try:
            self.wait_for_agent_count("agent-main-waiting")
            self.assertTrue(worker.is_alive())
            self.assertEqual(chunks, [])
            self.release_agent_phase("main")
            worker.join(timeout=2)
            self.assertFalse(worker.is_alive())
            self.assertEqual(failures, [])
            self.assertEqual(len(chunks), 1)
            self.assertNotIn("[DONE]", chunks[0])
            events = [json.loads(line[6:]) for line in chunks[0].splitlines() if line.startswith("data: ")]
            self.assertEqual([event["type"] for event in events], ["start", "delta"])
            for event in events:
                self.assert_agent_contract("Event", event)
            self.assertEqual(events[1]["content"], "断流前保留正文")
        finally:
            self.release_agent_phase("main")
            worker.join(timeout=2)
        return initial["data"]

    def start_agent_processing_detail(self):
        """启动独立真实详情连接，保留结果和运输异常以验证阶段握手。"""
        responses, failures = [], []

        def read_detail():
            """详情线程不提交任何客户端状态，只记录服务端实际返回值。"""
            try:
                responses.append(self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a"))
            except Exception as error:
                failures.append(error)

        worker = threading.Thread(target=read_detail, daemon=True)
        worker.start()
        return worker, responses, failures

    def finish_agent_processing_detail(self, read):
        """仅在显式释放之后等待响应，校验其严格详情合同并返回完整快照。"""
        worker, responses, failures = read
        worker.join(timeout=2)
        self.assertFalse(worker.is_alive())
        self.assertEqual(failures, [])
        self.assertEqual(len(responses), 1)
        status, response = responses[0]
        self.assertEqual(status, 200)
        self.assertTrue(response["success"])
        self.assert_agent_contract("SessionDetail", response["data"])
        return response["data"]

    def test_agent_processing_callback_keeps_old_query_and_receipt_independent(self):
        """旧 quiet GET 可跨越真实回调和完成续流；新确认必须等待独立 retry 屏障。"""
        initial = self.interrupt_agent_processing_eof_fixture("agent-processing-false-eof-callback")
        self.assertEqual(initial["messages"][1]["choices"][0]["status"], "pending")
        old = self.start_agent_processing_detail()
        self.wait_for_agent_count("agent-processing-check-waiting")
        receipts, failures = [], []

        def read_callback():
            """沿生产选择端点取得严格回执，不让夹具替客户端发起续流。"""
            try:
                receipts.append(self.callback_request())
            except Exception as error:
                failures.append(error)

        callback = threading.Thread(target=read_callback, daemon=True)
        callback.start()
        self.wait_for_agent_count("agent-callback-waiting")
        self.assertTrue(old[0].is_alive())
        self.assertTrue(callback.is_alive())
        _, before = self.request("/__native/stats")
        self.assertEqual(before["a"]["POST api/v1/message/agent/stream"], 1)
        self.release_agent_phase("callback")
        callback.join(timeout=2)
        self.assertFalse(callback.is_alive())
        self.assertEqual(failures, [])
        self.assertEqual(receipts[0][0], 200)
        self.assert_agent_contract("CallbackResponse", receipts[0][1])
        receipt = receipts[0][1]["data"]
        self.assertFalse(receipt["already_selected"])
        events = self.agent_stream_events({
            "session_id": receipt["session_id"], "text": receipt["message"], "echo_user": False,
            "original_message_id": receipt["original_message_id"], "choice_selection": receipt["choice_selection"],
        })
        self.assertEqual([event["type"] for event in events], ["start", "tool", "tool", "delta", "delta", "done"])
        self.assertEqual(events[-1]["assistant_message_id"], "assistant-server-2")
        self.assertTrue(old[0].is_alive())
        self.assertEqual(old[1], [])
        self.release_agent_phase("processing-check")
        stale = self.finish_agent_processing_detail(old)
        self.assertIs(stale["is_processing"], True)
        self.assertEqual(stale["messages"], [])
        fresh = self.start_agent_processing_detail()
        self.wait_for_agent_count("agent-processing-retry-waiting")
        self.release_agent_phase("processing-check")
        self.assertTrue(fresh[0].is_alive())
        self.assertEqual(fresh[1], [])
        self.release_agent_phase("processing-retry")
        final = self.finish_agent_processing_detail(fresh)
        self.assertIs(final["is_processing"], False)
        self.assertEqual(final["messages"][0]["content"], "已收到「合成后续命令」，推荐观看《合成电影 101》。")
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["POST api/v1/message/agent/callback"], 1)
        self.assertEqual(counts["a"]["POST api/v1/message/agent/stream"], 2)
        self.assertEqual(counts["a"]["agent-processing-recovery-read"], 2)
        for key in ("agent-followup-echo-false", "agent-followup-original-m2", "agent-followup-session-sess-1",
                    "agent-followup-selection-complete"):
            self.assertEqual(counts["a"][key], 1)
        self.assertEqual(counts["unexpected"], {})

    def test_agent_processing_manual_reads_use_three_independent_phases(self):
        """手动读取可先于旧 quiet GET 完成，随后第三次确认只能由 final 放行。"""
        self.interrupt_agent_processing_eof_fixture("agent-processing-false-eof-manual")
        old = self.start_agent_processing_detail()
        self.wait_for_agent_count("agent-processing-check-waiting")
        manual = self.start_agent_processing_detail()
        self.wait_for_agent_count("agent-processing-retry-waiting")
        self.assertTrue(old[0].is_alive())
        self.assertTrue(manual[0].is_alive())
        self.release_agent_phase("processing-retry")
        current = self.finish_agent_processing_detail(manual)
        self.assertIs(current["is_processing"], True)
        self.assertEqual(current["messages"][0]["content"], "手动读取仍在运行")
        self.assertTrue(old[0].is_alive())
        self.assertEqual(old[1], [])
        self.release_agent_phase("processing-check")
        stale = self.finish_agent_processing_detail(old)
        self.assertIs(stale["is_processing"], False)
        self.assertEqual(stale["messages"][0]["content"], "旧quiet状态快照不能覆盖手动读取")
        fresh = self.start_agent_processing_detail()
        self.wait_for_agent_count("agent-processing-final-waiting")
        self.release_agent_phase("processing-retry")
        self.assertTrue(fresh[0].is_alive())
        self.assertEqual(fresh[1], [])
        self.release_agent_phase("processing-final")
        final = self.finish_agent_processing_detail(fresh)
        self.assertIs(final["is_processing"], False)
        self.assertEqual(final["messages"][0]["content"], "后台任务已完成并保存结果")
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["agent-processing-recovery-read"], 3)
        self.assertEqual(counts["a"]["POST api/v1/message/agent/stream"], 1)
        for phase in ("processing-check", "processing-retry", "processing-final"):
            self.assertEqual(counts["a"][f"agent-{phase}-waiting"], 1)

    def test_agent_processing_nonempty_true_snapshot_precedes_final_false(self):
        """独立 true GET 本身携带完整中间正文，完成屏障只影响后续 false 快照。"""
        self.interrupt_agent_processing_eof_fixture("agent-processing-false-eof-nonempty")
        query = self.start_agent_processing_detail()
        self.wait_for_agent_count("agent-processing-check-waiting")
        self.assertTrue(query[0].is_alive())
        self.assertEqual(query[1], [])
        self.release_agent_phase("processing-check")
        current = self.finish_agent_processing_detail(query)
        self.assertIs(current["is_processing"], True)
        self.assertEqual(current["messages"][0]["content"], "后台已保存的中间结果")
        self.release_agent_phase("processing-done")
        final = self.finish_agent_processing_detail(self.start_agent_processing_detail())
        self.assertIs(final["is_processing"], False)
        self.assertEqual(final["messages"][0]["content"], "后台任务已完成并保存结果")
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["agent-processing-recovery-read"], 2)
        self.assertEqual(counts["a"]["POST api/v1/message/agent/stream"], 1)

    def test_agent_processing_same_token_relogin_preserves_old_inflight_response(self):
        """同值令牌的新登录更新后续历史，旧 GET 保持阻塞且放行后仍返回冻结旧快照。"""
        self.configure_agent_mode("agent-processing-false-eof-auth")
        login_path = "/a/api/v1/login/access-token"
        login_body = b"username=native-a&password=fixture-a123&otp_password="
        form = "application/x-www-form-urlencoded"
        status, first_login = self.request(login_path, login_body, content=form)
        self.assertEqual(status, 200)
        # 本用例不能调用会重置配置的通用启动 helper，否则第一次登录计数会丢失。
        stream = Request(self.base + "/a/api/v1/message/agent/stream",
                         data=b'{"session_id":"sess-1","text":"auth"}',
                         headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
        self.release_agent_phase("main")
        with urlopen(stream, timeout=5) as response:
            raw = response.read().decode()
        self.assertNotIn("[DONE]", raw)
        events = [json.loads(line[6:]) for line in raw.splitlines() if line.startswith("data: ")]
        self.assertEqual([event["type"] for event in events], ["start", "delta"])
        for event in events:
            self.assert_agent_contract("Event", event)
        old = self.start_agent_processing_detail()
        self.wait_for_agent_count("agent-processing-check-waiting")
        old_release = self.server.agent_phase_release["a"]["processing-check"]
        self.assertFalse(old_release.is_set())
        status, next_login = self.request(login_path, login_body, content=form)
        self.assertEqual(status, 200)
        self.assertEqual(first_login["access_token"], next_login["access_token"])
        self.assertIs(self.server.agent_phase_release["a"]["processing-check"], old_release)
        self.assertFalse(old_release.is_set())
        self.assertTrue(old[0].is_alive())
        self.assertEqual(old[1], [])
        status, sessions = self.request("/a/api/v1/message/agent/sessions", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual([row["session_id"] for row in sessions["data"]], ["sess-1"])
        current = self.finish_agent_processing_detail(self.start_agent_processing_detail())
        self.assertEqual(current["messages"][0]["content"], "新认证会话独立历史")
        self.assertIs(current["is_processing"], False)
        self.assertTrue(old[0].is_alive())
        _, held = self.request("/__native/stats")
        self.assertEqual(held["a"]["agent-processing-auth-login"], 2)
        self.assertEqual(held["a"]["agent-processing-recovery-read"], 1)
        self.assertNotIn("agent-processing-check-released", held["a"])
        self.release_agent_phase("processing-check")
        stale = self.finish_agent_processing_detail(old)
        self.assertIs(stale["is_processing"], False)
        self.assertEqual(stale["messages"][0]["content"], "旧认证状态快照不能覆盖新会话")
        _, delivered = self.request("/__native/stats")
        self.assertEqual(delivered["a"]["agent-processing-auth-response-written"], 1)
        self.assertEqual(delivered["a"]["agent-processing-auth-response-disconnected"], 0)
        self.assertIs(type(delivered["a"]["agent-processing-auth-response-written"]), int)
        self.assertIs(type(delivered["a"]["agent-processing-auth-response-disconnected"]), int)
        after = self.finish_agent_processing_detail(self.start_agent_processing_detail())
        self.assertEqual(after, current)
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["POST api/v1/login/access-token"], 2)
        self.assertEqual(counts["a"]["agent-processing-recovery-read"], 1)
        self.assertEqual(counts["a"]["POST api/v1/message/agent/stream"], 1)
        self.assertEqual(counts["unexpected"], {})

    def test_agent_processing_auth_snapshot_counts_reset_client_connection(self):
        """真回环 GET 已进入旧认证屏障后主动 RST，只增加断连整数而绝不记作写成。"""
        self.interrupt_agent_processing_eof_fixture("agent-processing-false-eof-auth")
        client = socket.create_connection(("127.0.0.1", self.server.server_port), timeout=5)
        client.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
        client.sendall(
            b"GET /a/api/v1/message/agent/sessions/sess-1 HTTP/1.1\r\n"
            b"Host: 127.0.0.1\r\n"
            b"Authorization: Bearer synthetic-native-a\r\n"
            b"Connection: keep-alive\r\n\r\n"
        )
        self.wait_for_agent_count("agent-processing-check-waiting")
        client.close()
        self.release_agent_phase("processing-check")
        counts = self.wait_for_agent_count("agent-processing-auth-response-disconnected")
        self.assertEqual(counts["a"]["agent-processing-auth-response-disconnected"], 1)
        self.assertEqual(counts["a"].get("agent-processing-auth-response-written", 0), 0)
        self.assertIs(type(counts["a"]["agent-processing-auth-response-disconnected"]), int)
        self.assertIs(type(counts["a"]["agent-processing-auth-response-written"]), int)

    def open_agent_processing_response(self, body):
        """打开真实 SSE 并立即交回响应，允许测试分批消费与控制并发 HTTP 生命周期。"""
        request = Request(self.base + "/a/api/v1/message/agent/stream", data=json.dumps(body).encode(),
                          headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
        response = urlopen(request, timeout=5)
        self.assertEqual(response.headers.get_content_type(), "text/event-stream")
        return response

    def read_agent_contract_frame(self, response):
        """逐帧读取已刷新网络字节；哨兵单列，普通事件必须符合共享 schema。"""
        while True:
            line = response.readline()
            self.assertNotEqual(line, b"", "期望 SSE 帧时出现提前 EOF")
            if line.startswith(b"data: "):
                value = line[6:].decode().strip()
                self.assertEqual(response.readline(), b"\n", "合成 SSE 单行帧必须以空行分隔")
                if value == "[DONE]":
                    return value
                event = json.loads(value)
                self.assert_agent_contract("Event", event)
                return event

    def test_agent_processing_parallel_stream_finishes_before_independent_confirmation(self):
        """A 断流后 B 的真实连接仍开放；B 完成工具和正文后才独立查询最终完整历史。"""
        self.configure_agent_mode("agent-processing-false-eof-parallel")
        status, initial = self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertIs(initial["data"]["is_processing"], False)
        self.assert_agent_contract("SessionDetail", initial["data"])
        with self.open_agent_processing_response({"session_id": "sess-1", "text": "main"}) as main:
            main_events = [self.read_agent_contract_frame(main), self.read_agent_contract_frame(main)]
            self.assertEqual([event["type"] for event in main_events], ["start", "delta"])
            self.assertEqual(main_events[1]["content"], "断流前保留正文")
            self.wait_for_agent_count("agent-main-waiting")
            with self.open_agent_processing_response({"session_id": "sess-1", "text": "parallel"}) as parallel:
                before = [self.read_agent_contract_frame(parallel), self.read_agent_contract_frame(parallel)]
                self.assertEqual([event["type"] for event in before], ["start", "delta"])
                self.assertEqual(before[1]["content"], "并行流前段")
                self.assertEqual(before[0]["assistant_message_id"], "assistant-server-2")
                self.wait_for_agent_count("agent-parallel-waiting")
                self.release_agent_phase("main")
                self.assertNotIn("[DONE]", main.read().decode())
                held = self.wait_for_agent_count("agent-processing-stream-interrupted")
                self.assertEqual(held["a"].get("agent-processing-recovery-read", 0), 0)
                self.assertNotIn("agent-parallel-terminal-sent", held["a"])
                self.assertNotIn("agent-parallel-http-finished", held["a"])
                self.assertEqual(held["a"]["POST api/v1/message/agent/stream"], 2)
                self.release_agent_phase("parallel")
                tail = [self.read_agent_contract_frame(parallel) for _ in range(4)]
                self.assertEqual([event["type"] for event in tail], ["tool", "tool", "delta", "done"])
                self.assertEqual([tail[index]["status"] for index in (0, 1)], ["running", "done"])
                self.assertEqual(tail[2]["content"], "并行流后段")
                self.assertTrue(all(event["assistant_message_id"] == "assistant-server-2" for event in tail))
                self.assertEqual(self.read_agent_contract_frame(parallel), "[DONE]")
                self.assertEqual(parallel.read(), b"")
        settled = self.wait_for_agent_count("agent-parallel-http-finished")
        self.assertEqual(settled["a"].get("agent-processing-recovery-read", 0), 0)
        query = self.start_agent_processing_detail()
        self.wait_for_agent_count("agent-processing-check-waiting")
        self.assertTrue(query[0].is_alive())
        self.release_agent_phase("processing-check")
        current = self.finish_agent_processing_detail(query)
        self.assertIs(current["is_processing"], True)
        self.assertEqual(current["messages"], [])
        self.release_agent_phase("processing-done")
        final = self.finish_agent_processing_detail(self.start_agent_processing_detail())
        self.assertIs(final["is_processing"], False)
        self.assertEqual([message["id"] for message in final["messages"]], ["assistant-server-1", "assistant-server-2"])
        self.assertEqual([message["content"] for message in final["messages"]],
                         ["断流前保留正文", "并行流前段并行流后段"])
        self.assertEqual(final["messages"][1]["tools"][0]["status"], "done")
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["agent-processing-recovery-read"], 2)
        self.assertEqual(counts["a"]["agent-parallel-terminal-sent"], 1)
        self.assertEqual(counts["a"]["agent-parallel-http-finished"], 1)
        self.assertEqual(counts["unexpected"], {})

    def test_agent_processing_ack_preserves_held_query_until_explicit_terminal(self):
        """四种 steering ACK 在终态前扣住，旧确认可先返回；终态之后还需独立 retry 权威。"""
        for kind in ("explicit", "direct"):
            for terminal in ("done", "error"):
                with self.subTest(kind=kind, terminal=terminal):
                    self.interrupt_agent_processing_eof_fixture(f"agent-processing-false-eof-ack-{kind}-{terminal}")
                    old = self.start_agent_processing_detail()
                    self.wait_for_agent_count("agent-processing-check-waiting")
                    with self.open_agent_processing_response({"session_id": "sess-1", "text": "补充指令"}) as acknowledgment:
                        self.assertEqual(acknowledgment.headers.get("X-MoviePilot-Agent-Control"), "steering")
                        if kind == "explicit":
                            start = self.read_agent_contract_frame(acknowledgment)
                            queued = self.read_agent_contract_frame(acknowledgment)
                            self.assertEqual(start, {"type": "start", "session_id": "sess-1", "assistant_message_id": "assistant-server-2"})
                            self.assertEqual(queued["type"], "steering")
                            self.assertEqual(queued["status"], "queued")
                        held = self.wait_for_agent_count("agent-ack-waiting")
                        self.assertTrue(old[0].is_alive())
                        self.assertEqual(old[1], [])
                        self.assertNotIn("agent-ack-terminal-sent", held["a"])
                        self.assertNotIn("agent-processing-ack-http-finished", held["a"])
                        self.release_agent_phase("processing-check")
                        stale = self.finish_agent_processing_detail(old)
                        self.assertIs(stale["is_processing"], True)
                        self.assertEqual(stale["messages"], [])
                        _, pending = self.request("/__native/stats")
                        self.assertEqual(pending["a"]["agent-processing-recovery-read"], 1)
                        self.assertNotIn("agent-ack-terminal-sent", pending["a"])
                        self.release_agent_phase("ack")
                        outcome = self.read_agent_contract_frame(acknowledgment)
                        self.assertEqual(outcome["type"], terminal)
                        self.assertEqual(outcome["assistant_message_id"], "assistant-server-2")
                        if terminal == "error":
                            self.assertEqual(outcome["message"], "合成补充指令未被接受，后台状态仍需确认。")
                        self.assertEqual(self.read_agent_contract_frame(acknowledgment), "[DONE]")
                        self.assertEqual(acknowledgment.read(), b"")
                    settled = self.wait_for_agent_count("agent-processing-ack-http-finished")
                    self.assertEqual(settled["a"]["agent-processing-recovery-read"], 1)
                    query = self.start_agent_processing_detail()
                    self.wait_for_agent_count("agent-processing-retry-waiting")
                    self.assertTrue(query[0].is_alive())
                    self.assertEqual(query[1], [])
                    self.release_agent_phase("processing-retry")
                    final = self.finish_agent_processing_detail(query)
                    self.assertIs(final["is_processing"], False)
                    self.assertEqual(final["messages"][0]["content"], "后台任务已完成并保存结果")
                    _, counts = self.request("/__native/stats")
                    self.assertEqual(counts["a"]["POST api/v1/message/agent/stream"], 2)
                    self.assertEqual(counts["a"]["agent-processing-recovery-read"], 2)
                    self.assertEqual(counts["a"]["agent-ack-terminal-sent"], 1)
                    self.assertEqual(counts["a"]["agent-processing-ack-http-finished"], 1)
                    self.assertEqual(counts["unexpected"], {})

    def test_agent_phase_timeout_cli_default_bounds_and_server_wiring(self):
        """CLI 默认 45 秒，UI 可显式选 90 秒；零、负值、非有限及超上限值必须失败。"""
        self.assertEqual(MODULE.parse_arguments([]).agent_phase_timeout, 45)
        self.assertEqual(MODULE.parse_arguments(["--agent-phase-timeout", "90"]).agent_phase_timeout, 90)
        self.assertEqual(MODULE.parse_arguments(["--agent-phase-timeout", "180"]).agent_phase_timeout, 180)
        self.assertEqual(MODULE.parse_arguments(["--agent-phase-timeout", "0.01"]).agent_phase_timeout, 0.01)
        for invalid in ("0", "-1", "180.1", "nan", "inf", "text"):
            with self.subTest(invalid=invalid), redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as caught:
                    MODULE.parse_arguments(["--agent-phase-timeout", invalid])
                self.assertEqual(caught.exception.code, 2)
        with patch.object(MODULE, "NativeFixture") as factory, patch("sys.argv", ["native-v2-fixture.py", "--port", "0", "--agent-phase-timeout", "90"]), redirect_stdout(io.StringIO()):
            factory.return_value.serve_forever.side_effect = KeyboardInterrupt
            MODULE.main()
            factory.assert_called_once_with(0)
            self.assertEqual(factory.return_value.agent_phase_timeout, 90)
            factory.return_value.server_close.assert_called_once_with()

    def test_agent_processing_network_failure_is_truncated_transport(self):
        """声明大于实际字节数的真实 HTTP SSE 必须抛运输异常，不能冒充正常 EOF 或 done。"""
        for initial in ("false", "true"):
            with self.subTest(initial=initial):
                self.configure_agent_mode(f"agent-processing-{initial}-network")
                self.release_agent_phase("main")
                request = Request(self.base + "/a/api/v1/message/agent/stream", data=b'{"session_id":"sess-1","text":"network"}',
                                  headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
                with urlopen(request, timeout=5) as response:
                    with self.assertRaises(IncompleteRead) as caught:
                        response.read()
                partial = caught.exception.partial.decode()
                self.assertIn("断流前保留正文", partial)
                self.assertNotIn("[DONE]", partial)
                events = [json.loads(line[6:]) for line in partial.splitlines() if line.startswith("data: ")]
                self.assertEqual([event["type"] for event in events], ["start", "delta"])
                with self.server.lock:
                    self.assertEqual(self.server.profiles["a"]["counts"]["agent-processing-stream-interrupted"], 1)

    def test_agent_processing_failure_modes_do_not_forge_false_authority(self):
        """首次失败响应保持原错误形状；后续 GET 受独立屏障控制，不能补成 false。"""
        for kind in ("http", "business", "json", "dto"):
            with self.subTest(kind=kind):
                self.configure_agent_mode(f"agent-processing-false-eof-bad-{kind}")
                with self.server.lock:
                    self.server.profiles["a"]["agent_recovery_stage"] = "recovering"
                self.release_agent_phase("processing-check")
                if kind == "json":
                    with self.assertRaises(json.JSONDecodeError):
                        self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a")
                else:
                    status, first = self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a")
                    if kind == "http":
                        self.assertEqual(status, 503)
                    elif kind == "business":
                        self.assertEqual(status, 200)
                        self.assertFalse(first["success"])
                    else:
                        self.assertEqual(first["data"]["is_processing"], "false")
                self.release_agent_phase("processing-retry")
                _, second = self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a")
                self.assertIs(second["data"]["is_processing"], True)
                self.release_agent_phase("processing-done")
                _, final = self.request("/a/api/v1/message/agent/sessions/sess-1", token="synthetic-native-a")
                self.assertIs(final["data"]["is_processing"], False)
                self.assert_agent_contract("SessionDetail", final["data"])

    def test_agent_processing_stop_receipts_are_independent_and_preserve_bad_dto(self):
        """停止必须被单独释放，true、false、HTTP 失败和坏 Bool 均忠实返回真实网络。"""
        for ending in ("true", "false", "failed", "malformed", "late-true", "late-false", "late-failed"):
            with self.subTest(ending=ending):
                self.configure_agent_mode(f"agent-processing-true-stop-{ending}")
                responses = []

                def stop():
                    """只收集真实停止响应，不替客户端触发任何恢复读取。"""
                    responses.append(self.request("/a/api/v1/message/agent/sessions/sess-1/stop", b"{}", token="synthetic-native-a"))

                worker = threading.Thread(target=stop, daemon=True)
                worker.start()
                try:
                    self.wait_for_agent_count("agent-processing-stop-waiting")
                    self.assertTrue(worker.is_alive())
                    self.assertEqual(responses, [])
                    self.release_agent_phase("processing-stop")
                    worker.join(timeout=2)
                    self.assertFalse(worker.is_alive())
                    status, response = responses[0]
                    if ending.endswith("failed"):
                        self.assertEqual(status, 503)
                    else:
                        stopped = response["data"]["stopped"]
                        if ending == "malformed":
                            self.assertEqual(stopped, "true")
                        else:
                            self.assertIs(stopped, ending.endswith("true"))
                        self.assertEqual(response["data"]["metadata"], "保留扩展字段")
                    with self.server.lock:
                        counts = self.server.profiles["a"]["counts"]
                        self.assertEqual(counts["agent-processing-recovery-read"], 0)
                        self.assertEqual(counts["POST api/v1/message/agent/stream"], 0)
                finally:
                    self.release_agent_phase("processing-stop")
                    worker.join(timeout=2)

    def test_agent_explicit_ack_variants_only_close_their_own_http_response(self):
        """四种真实头与帧序列保持独立主连接；夹具不替客户端建立助手归属或处理 ACK。"""
        for kind in ("explicit", "direct"):
            for terminal in ("done", "error"):
                with self.subTest(kind=kind, terminal=terminal):
                    self.configure_agent_mode(f"agent-steering-ack-{kind}-{terminal}")
                    result = []
                    reader = threading.Thread(target=lambda: result.extend(self.agent_stream_events(
                        {"session_id": "sess-1", "text": "开始任务"})), daemon=True)
                    reader.start()
                    try:
                        self.wait_for_agent_count("agent-main-waiting")
                        request = Request(self.base + "/a/api/v1/message/agent/stream",
                                          data=b'{"session_id":"sess-1","text":"followup"}',
                                          headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
                        with urlopen(request, timeout=5) as response:
                            self.assertEqual(response.headers.get("X-MoviePilot-Agent-Control"), "steering")
                            frames = []
                            while len(frames) < (3 if kind == "explicit" else 1):
                                raw_line = response.readline()
                                self.assertNotEqual(raw_line, b"", "ACK 终态前不允许提前 EOF")
                                line = raw_line.decode().rstrip("\n")
                                if line.startswith("data: "):
                                    frames.append(json.loads(line.removeprefix("data: ")))
                            self.wait_for_agent_count("agent-ack-waiting")
                            _, held = self.request("/__native/stats")
                            self.assertNotIn("agent-ack-released", held["a"])
                            self.assertNotIn("agent-ack-timeout", held["a"])
                            self.release_agent_phase("ack")
                            self.assertIn("data: [DONE]", response.read().decode())
                        self.assertEqual([frame["type"] for frame in frames],
                                         ["start", "steering", terminal] if kind == "explicit" else [terminal])
                        self.assertEqual(frames[-1]["assistant_message_id"], "assistant-server-2")
                        if kind == "explicit":
                            self.assertEqual(frames[0]["assistant_message_id"], "assistant-server-2")
                        if terminal == "error":
                            self.assertEqual(frames[-1]["message"], "合成补充指令未被接受，主任务继续。")
                        self.assertTrue(reader.is_alive())
                        _, counts = self.request("/__native/stats")
                        self.assertEqual(counts["a"]["agent-ack-terminal-sent"], 1)
                        self.assertNotIn("agent-controlled-tail-attempted", counts["a"])
                    finally:
                        self.release_agent_phase("ack")
                        self.release_agent_phase("main")
                        reader.join(timeout=2)
                    self.assertFalse(reader.is_alive())
                    self.assertEqual(result[-1]["type"], "done")
                    self.assertEqual(result[-1]["assistant_message_id"],
                                     "assistant-continuation" if kind == "explicit" and terminal == "done"
                                     else "assistant-server-1")

    def test_agent_steering_fallback_keeps_two_main_responses_independent(self):
        """第二请求不带 ACK 控制头时返回完整流，第一请求仍能在它完成之后继续。"""
        self.configure_agent_mode("agent-steering-fallback")
        result = []
        reader = threading.Thread(target=lambda: result.extend(self.agent_stream_events({"session_id": "sess-1", "text": "开始任务"})), daemon=True)
        reader.start()
        self.wait_for_agent_count("agent-main-waiting")
        followup = self.agent_stream_events({"session_id": "sess-1", "text": "第二请求"})
        self.assertEqual(followup[1]["content"], "回退完整回复")
        self.assertTrue(reader.is_alive())
        self.release_agent_phase("main")
        reader.join(timeout=2)
        self.assertFalse(reader.is_alive())
        self.assertEqual(result[-2]["content"], "主流后段")
        self.assertNotEqual(result[0]["assistant_message_id"], followup[0]["assistant_message_id"])

    def test_agent_malformed_known_event_preserves_initial_valid_frames_and_sends_invalid_nested_type(self):
        """真实 SSE 先展示合法正文，再发送已知 steering 的坏时间类型；不能把它当未知事件忽略。"""
        self.configure_agent_mode("agent-malformed-event")
        request = Request(self.base + "/a/api/v1/message/agent/stream", data=b'{"session_id":"sess-1","text":"malformed"}',
                          headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
        with urlopen(request, timeout=5) as response:
            initial = []
            while len(initial) < 2:
                line = response.readline().decode()
                if line.startswith("data: "):
                    initial.append(json.loads(line.removeprefix("data: ")))
            self.wait_for_agent_count("agent-main-waiting")
            self.assertEqual([event["type"] for event in initial], ["start", "delta"])
            for event in initial:
                self.assert_agent_contract("Event", event)
            self.assertEqual(initial[-1]["content"], "主流前段")
            self.release_agent_phase("main")
            tail = [line.removeprefix("data: ") for line in response.read().decode().splitlines() if line.startswith("data: ")]
        self.assertEqual(tail[-1], "[DONE]")
        events = [json.loads(line) for line in tail[:-1]]
        self.assertEqual([event["type"] for event in events], ["steering", "delta", "done"])
        self.assertEqual(events[0]["display_message"]["createdAt"], "invalid-time")
        self.assertEqual(events[0]["continuation_message_id"], "malformed-continuation")
        self.assertEqual(events[1]["content"], "不应接收的尾帧")
        self.release_agent_phase("processing-check")
        self.release_agent_phase("processing-done")
        self.assertNotIn("malformed-user", json.dumps(self.read_agent_history(), ensure_ascii=False))

    def test_agent_stop_fixture_keeps_terminal_and_pending_tools_before_late_tail(self):
        """Stop 端点不替客户端终结工具；原连接放行后仍尝试发尾帧，便于验收取消归约。"""
        self.configure_agent_mode("agent-steering-fallback")
        request = Request(self.base + "/a/api/v1/message/agent/stream", data=b'{"session_id":"sess-1","text":"stop"}',
                          headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
        with urlopen(request, timeout=5) as response:
            initial = []
            while True:
                line = response.readline().decode()
                if line.startswith("data: "):
                    event = json.loads(line.removeprefix("data: "))
                    initial.append(event)
                    if event["type"] == "thinking":
                        break
            self.wait_for_agent_count("agent-main-waiting")
            self.assertEqual([(event.get("tool_id"), event.get("status")) for event in initial if event["type"] == "tool"],
                             [("tool-finished", "running"), ("tool-finished", "done"), ("tool-pending", "running")])
            self.assertEqual(initial[-1]["status"], "running")
            self.assertEqual(self.request("/a/api/v1/message/agent/sessions/sess-1/stop", b"{}", token="synthetic-native-a")[0], 200)
            self.release_agent_phase("main")
            tail = response.read().decode()
        self.assertIn("主流后段", tail)
        counts = self.wait_for_agent_count("agent-controlled-tail-attempted")
        self.assertEqual(counts["a"]["POST api/v1/message/agent/sessions/sess-1/stop"], 1)
        self.assertEqual(counts["a"]["agent-controlled-tail-attempted"], 1)

    def test_agent_named_protected_delivery_is_separate_and_has_late_network_phase(self):
        """命名敏感事件没有助手身份；普通正文与迟到保护事件仍可在同一真实连接交错。"""
        self.configure_agent_mode("agent-protected")
        request = Request(self.base + "/a/api/v1/message/agent/stream", data=b'{"session_id":"sess-1","text":"secret"}',
                          headers={"Authorization": "Bearer synthetic-native-a", "Content-Type": "application/json"})
        with urlopen(request, timeout=5) as response:
            initial = []
            while True:
                line = response.readline().decode()
                initial.append(line)
                if "普通正文后段" in line:
                    break
            self.wait_for_agent_count("agent-protected-waiting")
            self.assertIn("event: interaction-protected\n", initial)
            secret = next(json.loads(line.removeprefix("data: ")) for line in initial if "合成敏感凭据" in line)
            self.assertEqual(secret, {"content": "合成敏感凭据"})
            self.release_agent_phase("protected")
            tail = response.read().decode()
        self.assertIn("迟到合成敏感凭据", tail)
        self.assertIn("普通正文尾段", tail)
        self.assertTrue(tail.endswith("data: [DONE]\n\n"))
        self.assertNotIn("合成敏感凭据", json.dumps(self.read_agent_history(), ensure_ascii=False))

    def test_agent_bootstrap_waits_after_counting_and_control_releases_original_directory(self):
        """启动目录可在新建会话后由控制端放行；统计与配置均不被等待线程持锁阻塞。"""
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"agent-bootstrap-delayed","reset":true}')[0], 200)
        result = []
        errors = []
        completed = threading.Event()

        def read_directory():
            """在独立 HTTP 线程保留待返回目录，向主测试报告异常而不是静默丢失。"""
            try:
                result.append(self.request("/a/api/v1/message/agent/sessions", token="synthetic-native-a"))
            except Exception as error:
                errors.append(error)
            finally:
                completed.set()

        reader = threading.Thread(target=read_directory, daemon=True)
        reader.start()
        try:
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline:
                _, counts = self.request("/__native/stats")
                if counts["a"].get("agent-bootstrap-delayed-waiting") == 1:
                    break
                completed.wait(0.005)
            self.assertEqual(counts["a"].get("GET api/v1/message/agent/sessions"), 1)
            self.assertEqual(counts["a"].get("agent-bootstrap-delayed-waiting"), 1)
            self.assertFalse(completed.is_set(), "目录在控制端放行前意外返回")
            self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"ready"}')[0], 200)
            self.assertTrue(completed.wait(timeout=2), "配置切换未能释放目录请求")
        finally:
            # 任意断言失败也释放请求，避免测试退出留下挂起的请求线程。
            self.server.agent_bootstrap_release["a"].set()
            reader.join(timeout=2)
        self.assertFalse(reader.is_alive())
        self.assertEqual(errors, [])
        self.assertEqual(result[0][0], 200)
        self.assertEqual([row["session_id"] for row in result[0][1]["data"]], ["sess-1"])
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["agent-bootstrap-delayed-released"], 1)
        self.assertNotIn("agent-bootstrap-delayed-timeout", counts["a"])
        self.assertEqual(counts["unexpected"], {})

    def test_agent_bootstrap_unreleased_directory_has_bounded_failure(self):
        """遗漏控制指令明确返回 504，不能把超时伪造成空目录或成功读取。"""
        self.server.agent_bootstrap_timeout = 0.01
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"agent-bootstrap-delayed","reset":true}')[0], 200)
        status, response = self.request("/a/api/v1/message/agent/sessions", token="synthetic-native-a")
        self.assertEqual(status, 504)
        self.assertFalse(response["success"])
        self.assertIsNone(response["data"])
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["GET api/v1/message/agent/sessions"], 1)
        self.assertEqual(counts["a"]["agent-bootstrap-delayed-waiting"], 1)
        self.assertEqual(counts["a"]["agent-bootstrap-delayed-timeout"], 1)
        self.assertNotIn("agent-bootstrap-delayed-released", counts["a"])
        self.assertEqual(counts["unexpected"], {})

    def test_user_fixture_does_not_preserve_omitted_fields_for_client(self):
        """完整替换语义与后端一致，禁止夹具替客户端保留 OTP 而掩盖丢字段回归。"""
        status, _ = self.request("/a/api/v1/user/", body=json.dumps({
            "id": 20, "name": "native-b", "email": "edited@example.test"
        }).encode(), token="synthetic-native-a", method="PUT")
        self.assertEqual(status, 200)
        _, result = self.request("/a/api/v1/user/", token="synthetic-native-a")
        member = next(row for row in result["data"] if row["id"] == 20)
        self.assertFalse(member["is_otp"])
        self.assertIsNone(member["avatar"])
        self.assertEqual(member["settings"], {})

    def test_frontend_is_unavailable_and_recorded(self):
        """HTML、JS 和未声明路径只能返回 404，不能靠假前端使 UI 测试通过。"""
        for path in ("/a/", "/a/index.html", "/a/assets/app.js"):
            self.assertEqual(self.request(path)[0], 404)
        _, stats = self.request("/__native/stats")
        self.assertEqual(sum(stats["unexpected"].values()), 3)

    def test_current_user_rejects_another_instances_token(self):
        """同一主机的不同部署子路径仍必须使用各自令牌。"""
        self.assertEqual(self.request("/a/api/v1/user/current", token="synthetic-native-b")[0], 401)
        status, identity = self.request("/a/api/v1/user/current", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(identity["data"]["name"], "native-a")

    def test_media_permissions_pagination_and_null_dashboard_count(self):
        """影视发现权限不等于 PT 搜索权限，分页与未报告统计保留后端语义。"""
        _, ready_identity = self.request("/b/api/v1/user/current", token="synthetic-native-b")
        self.assertTrue(ready_identity["data"]["permissions"]["discovery"])
        self.assertTrue(ready_identity["data"]["permissions"]["search"])

        self.request("/__native/config", b'{"profile":"b","mode":"search-failed"}')
        _, failed_identity = self.request("/b/api/v1/user/current", token="synthetic-native-b")
        self.assertTrue(failed_identity["data"]["permissions"]["discovery"])
        self.assertEqual(
            self.request(
                "/b/api/v1/media/search?title=galaxy&type=media&count=8&page=1",
                token="synthetic-native-b",
            )[0],
            503,
        )

        self.request("/__native/config", b'{"profile":"b","mode":"discovery-only"}')
        status, identity = self.request("/b/api/v1/user/current", token="synthetic-native-b")
        self.assertEqual(status, 200)
        self.assertTrue(identity["data"]["permissions"]["discovery"])
        self.assertFalse(identity["data"]["permissions"]["search"])

        base = "/b/api/v1/"
        search = "media/search?title=galaxy&type=media&count=8&page="
        status, first = self.request(base + search + "1", token="synthetic-native-b")
        self.assertEqual((status, len(first["data"])), (200, 8))
        status, second = self.request(base + search + "2", token="synthetic-native-b")
        self.assertEqual((status, len(second["data"])), (200, 1))
        status, discovered = self.request(
            base + "discover/tmdb_movies?page=2", token="synthetic-native-b"
        )
        self.assertEqual((status, len(discovered["data"])), (200, 1))

        self.request("/__native/config", b'{"profile":"b","mode":"resource-search-only"}')
        _, restricted = self.request("/b/api/v1/user/current", token="synthetic-native-b")
        self.assertFalse(restricted["data"]["permissions"]["discovery"])
        self.assertTrue(restricted["data"]["permissions"]["search"])
        self.assertEqual(
            self.request(base + "discover/tmdb_movies?page=1", token="synthetic-native-b")[0],
            403,
        )
        self.assertEqual(
            self.request(base + "recommend/tmdb_trending?page=1", token="synthetic-native-b")[0],
            403,
        )
        self.assertEqual(
            self.request(base + "mediaserver/clients", token="synthetic-native-b")[0],
            403,
        )
        self.assertEqual(self.request(base + search + "1", token="synthetic-native-b")[0], 403)

        _, dashboard = self.request("/a/api/v1/dashboard/statistic", token="synthetic-native-a")
        self.assertIsNone(dashboard["data"]["episode_count"])
        self.assertEqual(dashboard["data"]["episode_count_month"], 4)

    def test_media_server_cookie_artwork_requires_explicit_proxy_flag(self):
        """资源会话有效仍须传递媒体服务器 Cookie 标记，否则不能把错误响应当图片。"""
        self.request("/__native/config", b'{"profile":"a","mode":"cookie-artwork"}')
        _, response = self.request("/a/api/v1/mediaserver/library?server=Trim", token="synthetic-native-a")
        self.assertTrue(all(row["use_cookies"] for row in response["data"]))
        reference = response["data"][1]["image_list"][0]
        path = self.base + "/a/api/v1/system/img/0?imgurl=" + reference
        headers = {"Cookie": "MoviePilot=" + MODULE.NativeHandler.resource_token("a")}
        with self.assertRaises(HTTPError) as rejected:
            urlopen(Request(path, headers=headers), timeout=2)
        self.assertEqual(rejected.exception.code, 403)
        with urlopen(Request(path + "&use_cookies=true", headers=headers), timeout=2) as image:
            self.assertEqual(image.headers["Content-Type"], "image/png")
            self.assertTrue(image.read().startswith(b"\x89PNG\r\n\x1a\n"))

    def test_animated_images_preserve_bytes_and_resource_authentication(self):
        """三端共用动画经真实 HTTP 返回原始字节，仍拒绝用主令牌替代资源 Cookie。"""
        self.request("/__native/config", b'{"profile":"a","mode":"animated-images"}')
        status, page = self.request("/a/api/v1/plugin/page/DemoPlugin", token="synthetic-native-a")
        self.assertEqual(status, 200)
        self.assertEqual(len(page["data"]["page"]), 4)
        cookie = "MoviePilot=" + MODULE.NativeHandler.resource_token("a")
        for name, mime in [("two-frames.gif", "image/gif"), ("two-frames.png", "image/png"),
                           ("two-frames.webp", "image/webp"), ("static.png", "image/png")]:
            path = self.base + "/a/api/v1/system/img/0?imgurl=https://images.example.test/animated/" + name
            with urlopen(Request(path, headers={"Cookie": cookie}), timeout=2) as response:
                expected = (Path(__file__).resolve().parents[2] / "shared/fixtures/animated-images" / name).read_bytes()
                self.assertEqual(response.headers.get_content_type(), mime)
                self.assertEqual(response.read(), expected)
            with self.assertRaises(HTTPError) as rejected:
                urlopen(Request(path, headers={"Authorization": "Bearer synthetic-native-a"}), timeout=2)
            self.assertEqual(rejected.exception.code, 401)
            rejected.exception.close()

    def test_log_snapshot_is_finite_newest_first_and_resource_authenticated(self):
        """有限日志文本必须使用资源 Cookie，并保持后端倒序与管理员边界。"""
        path = self.base + "/a/api/v1/system/logging?length=-1&logfile=plugins/demoplugin.log"
        with self.assertRaises(HTTPError) as rejected:
            urlopen(Request(path, headers={"Authorization": "Bearer synthetic-native-a"}), timeout=2)
        self.assertEqual(rejected.exception.code, 401)
        rejected.exception.close()
        cookie = "MoviePilot=" + MODULE.NativeHandler.resource_token("a")
        with urlopen(Request(path, headers={"Cookie": cookie}), timeout=2) as response:
            self.assertEqual(response.headers.get_content_type(), "text/plain")
            lines = [line for line in response.read().decode().splitlines() if line.strip()]
        self.assertEqual(len(lines), 450)
        self.assertTrue(lines[0].endswith("合成插件日志 450"))
        self.assertTrue(lines[-1].endswith("合成插件日志 001"))
        member_cookie = "MoviePilot=" + MODULE.NativeHandler.resource_token("b")
        with self.assertRaises(HTTPError) as forbidden:
            urlopen(Request(path.replace("/a/", "/b/"), headers={"Cookie": member_cookie}), timeout=2)
        self.assertEqual(forbidden.exception.code, 403)
        forbidden.exception.close()

    def test_log_stream_empty_failure_and_explicit_retry(self):
        """正数仍为带心跳的 SSE；空日志、暂时失败和显式重试均有独立真实响应。"""
        path = self.base + "/a/api/v1/system/logging?length="
        headers = {"Cookie": "MoviePilot=" + MODULE.NativeHandler.resource_token("a")}
        with urlopen(Request(path + "200", headers=headers), timeout=2) as response:
            self.assertEqual(response.headers.get_content_type(), "text/event-stream")
            self.assertTrue(response.readline().startswith(b"data: "))
        self.request("/__native/config", b'{"profile":"a","mode":"logs-empty"}')
        with urlopen(Request(path + "-1", headers=headers), timeout=2) as response:
            self.assertEqual(response.read(), b"")
        self.request("/__native/config", b'{"profile":"a","mode":"logs-failed"}')
        with self.assertRaises(HTTPError) as failed:
            urlopen(Request(path + "-1", headers=headers), timeout=2)
        self.assertEqual(failed.exception.code, 503)
        failed.exception.close()
        self.request("/__native/config", b'{"profile":"a","mode":"ready"}')
        with urlopen(Request(path + "-1", headers=headers), timeout=2) as response:
            self.assertIn("合成系统日志 450", response.read().decode())

    def test_initialization_needs_confirmation_and_never_returns_token(self):
        """创建、重复创建与普通登录分开，完整确认字段不可缺少。"""
        data = {"username": "native-new", "password": "fixture-new123", "api_key": "a" * 64}
        path = "/new/api/v1/login/initialization"
        self.assertEqual(self.request(path, json.dumps(data).encode())[0], 400)
        data["confirm_password"] = data["password"]
        status, response = self.request(path, json.dumps(data).encode())
        self.assertEqual(status, 200)
        self.assertNotIn("access_token", response)
        self.assertEqual(self.request(path, json.dumps(data).encode())[0], 409)
        _, stats = self.request("/__native/stats")
        self.assertNotIn("POST api/v1/login/access-token", stats["new"])

    def test_otp_requires_explicit_second_request_and_preserves_leading_zero(self):
        """挑战、错误验证码、正确验证码都有真实 HTTP 状态，不绕过登录。"""
        self.request("/__native/config", b'{"profile":"a","mode":"otp"}')
        body = b"username=native-a&password=fixture-a123&otp_password="
        path = "/a/api/v1/login/access-token"
        form = "application/x-www-form-urlencoded"
        status, challenge = self.request(path, body, form)
        self.assertEqual(status, 401)
        self.assertEqual(challenge["data"]["mfa_methods"], ["otp"])
        self.assertEqual(self.request(path, body + b"123456", form)[0], 401)
        status, success = self.request(path, body + b"012345", form)
        self.assertEqual(status, 200)
        self.assertEqual(success["user_name"], "native-a")

    def test_detail_status_person_and_subscribe_lifecycle(self):
        """媒体状态、演职员/人物详情和合成订阅增删均严格遵守认证与权限边界。"""
        base = "/a/api/v1/"
        tok = "synthetic-native-a"
        status, credits = self.request(base + "tmdb/credits/113/%E7%94%B5%E5%BD%B1", token=tok)
        self.assertEqual((status, credits["data"][0]["id"]), (200, 501))
        status, person = self.request(base + "tmdb/person/501", token=tok)
        self.assertEqual((status, person["data"]["name"]), (200, "合成主演"))
        status, works = self.request(base + "tmdb/person/credits/501?page=1", token=tok)
        self.assertEqual((status, len(works["data"])), (200, 2))

        query = json.dumps([{"media_source": "themoviedb", "media_id": "113", "mtype": "电影"}]).encode()
        status, before = self.request(base + "media/status", query, token=tok)
        self.assertEqual((status, before["data"][0]["server"], before["data"][0]["subscribed"]), (200, "Emby", False))

        sub_body = json.dumps({
            "name": "合成电影 113", "type": "电影", "year": "2025",
            "media_source": "themoviedb", "media_id": "113", "season": None,
        }).encode()
        status, _ = self.request(base + "subscribe/", sub_body, token=tok)
        self.assertEqual(status, 200)
        status, after = self.request(base + "media/status", query, token=tok)
        self.assertTrue(after["data"][0]["subscribed"])

    def test_subscribe_list_failure_and_large_body(self):
        """订阅列表故障返回 503，恢复后超过旧版 4 MiB 的有效信封仍完整可读。"""
        config = {"profile": "a", "mode": "subscribe-failed", "reset": True}
        self.assertEqual(self.request("/__native/config", json.dumps(config).encode())[0], 200)
        status, _ = self.request("/a/api/v1/subscribe/", token="synthetic-native-a")
        self.assertEqual(status, 503)
        config["mode"] = "subscribe-large-body"
        config["reset"] = False
        self.assertEqual(self.request("/__native/config", json.dumps(config).encode())[0], 200)
        request = Request(
            self.base + "/a/api/v1/subscribe/",
            headers={"Authorization": "Bearer synthetic-native-a"},
        )
        with urlopen(request, timeout=10) as response:
            raw = response.read()
        self.assertGreater(len(raw), 4 * 1024 * 1024)
        body = json.loads(raw)
        self.assertTrue(body["success"])
        self.assertEqual([row["id"] for row in body["data"]], [701, 702])
        self.assertEqual(len(body["padding"]), 5 * 1024 * 1024)
        _, counts = self.request("/__native/stats")
        self.assertEqual(counts["a"]["GET api/v1/subscribe"], 2)
        self.assertEqual(counts["unexpected"], {})

    def test_multipart_version_has_its_own_ordered_queue(self):
        """另一版本发现与各段播放清单使用独立条目标识和媒体源。"""
        self.assertEqual(self.request("/__native/config", b'{"profile":"a","mode":"multipart","reset":true}')[0], 200)
        for prefix in ["multi-main", "multi-alt"]:
            status, response = self.request(f"/a/api/v1/mediaserver/detail?itemid={prefix}&server=Emby", token="synthetic-native-a")
            self.assertEqual(status, 200)
            detail = response["data"]
            self.assertEqual(detail["part_count"], 2)
            self.assertEqual([part["item_id"] for part in detail["parts"]], [prefix, prefix + "-cd2"])
            for part in detail["parts"]:
                _, stream = self.request(f"/a/api/v1/mediaserver/stream-info?itemid={part['item_id']}&media_source_id={part['media_source_id']}", token="synthetic-native-a")
                self.assertEqual(stream["data"]["item_id"], part["item_id"])
                self.assertEqual(stream["data"]["media_source_id"], part["media_source_id"])

    def test_mediaserver_stream_info_and_range_stream(self):
        """媒体流清单签发同源 Cookie，流接口严格校权并支持 206 Range 切片。"""
        req = Request(
            self.base + "/a/api/v1/mediaserver/stream-info?itemid=ep-101&server=Emby",
            headers={"Authorization": "Bearer synthetic-native-a"},
        )
        with urlopen(req, timeout=5) as resp:
            self.assertEqual(resp.status, 200)
            cookie_header = resp.headers.get("Set-Cookie", "")
            self.assertIn("mp_media_token=synthetic-stream-a", cookie_header)
            manifest = json.load(resp)["data"]
            self.assertEqual(manifest["item_id"], "ep-101")
            stream_url = manifest["content_url"]

        # 无凭据拒绝
        with self.assertRaises(HTTPError) as ctx:
            urlopen(Request(stream_url), timeout=5)
        self.assertEqual(ctx.exception.code, 401)

        # Cookie + Range 206 返回有效 MP4 头部
        range_req = Request(
            stream_url,
            headers={
                "Cookie": "mp_media_token=synthetic-stream-a",
                "Range": "bytes=0-1023",
            },
        )
        with urlopen(range_req, timeout=5) as stream_resp:
            self.assertEqual(stream_resp.status, 206)
            self.assertEqual(stream_resp.headers.get("Accept-Ranges"), "bytes")
            chunk = stream_resp.read()
            self.assertEqual(len(chunk), 1024)
            self.assertIn(b"ftyp", chunk[:32])

    def test_vue_plugin_local_runtime_endpoints_require_auth_and_serve_esm(self):
        """验证合成联邦插件 remotes、ESM remoteEntry.js 与桥接状态接口在无前端 HTML 情况下独立工作。"""
        forbidden_status, _ = self.request("/a/api/v1/plugin/remotes?token=wrong")
        self.assertEqual(forbidden_status, 403)

        ok_status, items = self.request("/a/api/v1/plugin/remotes?token=moviepilot")
        self.assertEqual(ok_status, 200)
        self.assertEqual(items[0]["id"], "VueCompatDemo")
        self.assertEqual(items[0]["version"], "1.2.0")
        self.assertEqual(items[0]["bundle_hash"], "a1b2c3d4e5f6")

        unauth_status, _ = self.request("/a/api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js")
        self.assertEqual(unauth_status, 401)

        js_req = Request(
            self.base + "/a/api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js",
            headers={"Authorization": "Bearer synthetic-native-a"},
        )
        with self.assertRaises(HTTPError) as denied:
            urlopen(js_req, timeout=5)
        self.assertEqual(denied.exception.code, 401)
        js_req.add_header("Cookie", f"MoviePilot={MODULE.NativeHandler.resource_token('a')}")
        with urlopen(js_req, timeout=5) as js_resp:
            self.assertEqual(js_resp.status, 200)
            self.assertIn("javascript", js_resp.headers.get("Content-Type", ""))
            js_body = js_resp.read().decode("utf-8")
            self.assertIn("export async function get(", js_body)
            self.assertIn("emit('close')", js_body)
            self.assertIn("关闭插件", js_body)

        status_code, payload = self.request(
            "/a/api/v1/plugin/VueCompatDemo/status",
            token="synthetic-native-a",
        )
        self.assertEqual(status_code, 200)
        self.assertTrue(payload["success"])
        self.assertEqual(payload["data"]["items"], 42)

    def test_non_superuser_can_bind_and_unbind_mediaserver_account_without_admin_or_discovery(self):
        """非超级管理员即使无发现和管理权限，也可查询、绑定与解绑个人媒体服务器账号，而系统级配置仍返回 403。"""
        self.request("/__native/config", b'{"profile":"b","mode":"resource-search-only","reset":true}')
        self.assertEqual(
            self.request("/b/api/v1/system/setting/MediaServers", token="synthetic-native-b")[0],
            403,
        )
        status_code, initial = self.request(
            "/b/api/v1/mediaserver/account-bindings",
            token="synthetic-native-b",
        )
        self.assertEqual(status_code, 200)
        self.assertEqual(len(initial["data"]), 1)
        self.assertFalse(initial["data"][0]["bound"])
        self.assertEqual(initial["data"][0]["sync_mode"], "userdata")

        bind_status, bound = self.request(
            "/b/api/v1/mediaserver/account-bindings",
            body=json.dumps({
                "server": "Emby",
                "username": "member-emby",
                "password": "synthetic-password",
            }).encode(),
            token="synthetic-native-b",
            method="POST",
        )
        self.assertEqual(bind_status, 200)
        self.assertTrue(bound["data"]["bound"])
        self.assertEqual(bound["data"]["sync_mode"], "session")
        self.assertEqual(bound["data"]["remote_username"], "member-emby")
        self.assertIsInstance(bound["data"]["updated_at"], int)

        unbind_status, unbound = self.request(
            "/b/api/v1/mediaserver/account-bindings/Emby",
            token="synthetic-native-b",
            method="DELETE",
        )
        self.assertEqual(unbind_status, 200)
        self.assertTrue(unbound["success"])

        _, after = self.request(
            "/b/api/v1/mediaserver/account-bindings",
            token="synthetic-native-b",
        )
        self.assertFalse(after["data"][0]["bound"])

        # Emby 无密码账号仅提供用户名即可完成绑定；缺少用户名仍返回 422
        missing_user_status, _ = self.request(
            "/b/api/v1/mediaserver/account-bindings",
            body=json.dumps({"server": "Emby", "username": "", "password": ""}).encode(),
            token="synthetic-native-b",
            method="POST",
        )
        self.assertEqual(missing_user_status, 422)

        nopwd_status, nopwd_bound = self.request(
            "/b/api/v1/mediaserver/account-bindings",
            body=json.dumps({"server": "Emby", "username": "guest-emby"}).encode(),
            token="synthetic-native-b",
            method="POST",
        )
        self.assertEqual(nopwd_status, 200)
        self.assertTrue(nopwd_bound["data"]["bound"])
        self.assertEqual(nopwd_bound["data"]["remote_username"], "guest-emby")

    def test_workflow_updates_require_current_definition_revision(self):
        """工作流夹具模拟必需版本、原子冲突和成功递增，不允许旧客户端覆盖新定义。"""
        self.assertEqual(
            self.request("/__native/config", b'{"profile":"a","mode":"ready","reset":true}')[0],
            200,
        )
        path = "/a/api/v1/workflow/31"
        initial_status, initial = self.request(path, token="synthetic-native-a")
        self.assertEqual(initial_status, 200)
        self.assertEqual(initial["data"]["definition_revision"], 0)
        original_actions = initial["data"]["actions"]

        missing_status, _ = self.request(
            path,
            json.dumps({"actions": []}).encode(),
            token="synthetic-native-a",
            method="PUT",
        )
        self.assertEqual(missing_status, 428)

        stale_status, _ = self.request(
            path,
            json.dumps({"expected_definition_revision": 1, "actions": []}).encode(),
            token="synthetic-native-a",
            method="PUT",
        )
        self.assertEqual(stale_status, 409)
        _, unchanged = self.request(path, token="synthetic-native-a")
        self.assertEqual(unchanged["data"]["definition_revision"], 0)
        self.assertEqual(unchanged["data"]["actions"], original_actions)

        saved_status, _ = self.request(
            path,
            json.dumps({"expected_definition_revision": 0, "actions": []}).encode(),
            token="synthetic-native-a",
            method="PUT",
        )
        self.assertEqual(saved_status, 200)
        _, saved = self.request(path, token="synthetic-native-a")
        self.assertEqual(saved["data"]["definition_revision"], 1)
        self.assertEqual(saved["data"]["actions"], [])
        stale_again, _ = self.request(
            path,
            json.dumps({"expected_definition_revision": 0, "actions": original_actions}).encode(),
            token="synthetic-native-a",
            method="PUT",
        )
        self.assertEqual(stale_again, 409)
        _, still_saved = self.request(path, token="synthetic-native-a")
        self.assertEqual(still_saved["data"]["definition_revision"], 1)
        self.assertEqual(still_saved["data"]["actions"], [])
        _, writes = self.request("/__native/workflows?profile=a")
        self.assertEqual(
            [row["expected_definition_revision"] for row in writes["writes"]],
            [None, 1, 0, 0],
        )
        self.assertTrue(all(row["state_present"] is False for row in writes["writes"]))

    def test_workflow_basic_patch_saves_fields_and_preserves_graph_and_runtime(self):
        """基本编辑夹具实际保存补丁，记录请求键，未提交图、扩展定义和运行态维持原值。"""
        self.request("/__native/config", b'{"profile":"a","mode":"ready","reset":true}')
        path = "/a/api/v1/workflow/31"
        _, initial = self.request(path, token="synthetic-native-a")
        original = initial["data"]
        payload = {"expected_definition_revision": 0, "description": "合成基本信息修改"}
        status, receipt = self.request(
            path, json.dumps(payload).encode(), token="synthetic-native-a", method="PUT")
        self.assertEqual(status, 200)
        self.assertTrue(receipt["success"])
        _, saved = self.request(path, token="synthetic-native-a")
        self.assertEqual(saved["data"]["description"], payload["description"])
        self.assertEqual(saved["data"]["definition_revision"], 1)
        for key in ("actions", "flows", "execution_config", "future_policy", "state", "run_count", "result"):
            self.assertEqual(saved["data"][key], original[key])
        _, writes = self.request("/__native/workflows?profile=a")
        self.assertEqual(writes["writes"][0]["payload_keys"], ["description", "expected_definition_revision"])
