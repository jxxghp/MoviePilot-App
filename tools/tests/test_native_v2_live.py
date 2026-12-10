"""一次性真实后端验收通道只用合成输入检查，不访问真实实例。"""

import importlib.util
import io
import json
from pathlib import Path
import tempfile
import threading
import unittest
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, urlopen
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "native_live", Path(__file__).resolve().parents[1] / "ios/native-v2-live.py"
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class LiveInputBoundaryTests(unittest.TestCase):
    """验证回环限制、随机能力、单次消费和错误请求不取走输入。"""

    def setUp(self):
        """以动态端口启动内存通道，凭据为无实际用途的合成字符串。"""
        self.payload = {
            "username": "synthetic-reader", "password": "synthetic-only",
            "backendURL": "http://127.0.0.1:3000/",
            "nextPageIdentities": ["themoviedb|123|电影"],
        }
        self.server = MODULE.SessionInputServer(self.payload)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        """关闭监听并清空一次性输入引用，避免测试之间留有能力。"""
        self.server.payload = None
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def request(self, path="/session-input", nonce=None):
        """返回 HTTP 状态和 JSON，不记录会话输入正文。"""
        request = Request(
            self.base + path,
            headers={"X-MoviePilot-Live-Test": nonce or self.server.nonce},
        )
        try:
            response = urlopen(request, timeout=5)
        except HTTPError as error:
            response = error
        with response:
            return response.status, json.load(response)

    def test_consumes_the_input_only_once(self):
        """有效请求拿到完整合成输入，重放只收到空对象。"""
        self.assertEqual(self.server.server_address[0], "127.0.0.1")
        self.assertGreaterEqual(len(self.server.nonce), 32)
        self.assertEqual(self.request(), (200, self.payload))
        self.assertIsNone(self.server.payload)
        self.assertEqual(self.request(), (403, {}))

    def test_wrong_capability_and_unknown_path_preserve_input(self):
        """错误随机能力和非白名单路径都不能提前消费或读取凭据。"""
        self.assertEqual(self.request(nonce="not-authorized"), (403, {}))
        self.assertEqual(self.request(path="/"), (403, {}))
        self.assertEqual(self.request(), (200, self.payload))

    def test_backend_target_is_loopback_with_a_bounded_port(self):
        """真实验收端口可配置，但目的地址仍固定在本机 loopback。"""
        self.assertEqual(MODULE.backend_api_base(3000), "http://127.0.0.1:3000/api/v1/")
        for port in (0, 80, 65536, True, "3000"):
            with self.subTest(port=port), self.assertRaises(ValueError):
                MODULE.backend_api_base(port)


class SettingsOutcomeTests(unittest.TestCase):
    """执行结果附件仅允许固定业务结论，不能把原始活动或私有文本带进摘要。"""

    def test_only_known_outcomes_are_retained_once(self):
        """保留未执行说明，过滤未知内容、错误附件名和目录外引用。"""
        with tempfile.TemporaryDirectory(prefix="native-live-outcomes-", dir="/Volumes/DISK/TmpBuild") as temp_dir:
            exported = Path(temp_dir)
            expected = "真实服务没有启用站点，订阅站点保存未执行；继续验收媒体源。"
            (exported / "safe.txt").write_text(expected)
            (exported / "private.txt").write_text("synthetic private value")
            attachments = [
                {"suggestedHumanReadableName": "settings-live-outcome_0.txt", "exportedFileName": "safe.txt"},
                {"suggestedHumanReadableName": "settings-live-outcome", "exportedFileName": "safe.txt"},
                {"suggestedHumanReadableName": "settings-live-outcome_1.txt", "exportedFileName": "private.txt"},
                {"suggestedHumanReadableName": "Debug description", "exportedFileName": "safe.txt"},
                {"suggestedHumanReadableName": "settings-live-outcome_2.txt", "exportedFileName": "../outside.txt"},
            ]
            (exported / "manifest.json").write_text(json.dumps([{"attachments": attachments}]))
            self.assertEqual(MODULE.settings_outcomes(exported), [expected])


class WorkflowLiveProbeTests(unittest.TestCase):
    """内存服务验证临时工作流的唯一身份、读后校验与失败清理，不使用真实凭据。"""

    def setUp(self):
        """隔离合成工作流和临时报告，只替换被测模块的网络边界。"""
        self.folder = tempfile.TemporaryDirectory(prefix="workflow-live-probe-", dir="/Volumes/DISK/TmpBuild")
        self.addCleanup(self.folder.cleanup)
        self.rows = {91: {"id": 91, "name": "existing-workflow", "state": "P"}}
        self.events = []
        self.lose_create_response = False
        self.drop_extension = False
        self.http_patch = patch.object(MODULE, "urlopen", side_effect=self.urlopen)
        self.http_patch.start()
        self.addCleanup(self.http_patch.stop)

    def response(self, payload):
        """以明确的主程序 envelope 模拟普通端点响应。"""
        return io.BytesIO(json.dumps(payload).encode())

    def urlopen(self, request, timeout):
        """模拟认证和仅限本机合成端口的工作流创建、查找、读取与删除。"""
        url = urlsplit(request.full_url)
        self.assertEqual((url.hostname, url.port), ("127.0.0.1", 47031))
        self.assertGreater(timeout, 0)
        path = url.path.removeprefix("/api/v1/")
        method = request.get_method()
        self.events.append((method, path))
        if path == "login/access-token":
            return self.response({"access_token": "synthetic-workflow-token"})
        self.assertEqual(request.get_header("Authorization"), "Bearer synthetic-workflow-token")
        if path == "workflow/agent" and method == "GET":
            name = parse_qs(url.query)["name"][0]
            return self.response({"success": True, "data": [row for row in self.rows.values() if row["name"] == name]})
        if path == "workflow/" and method == "POST":
            payload = json.loads(request.data)
            self.assertEqual((payload["trigger_type"], payload["state"]), ("manual", "P"))
            self.rows[92] = {**payload, "id": 92, "definition_revision": 0, "run_count": 0,
                             "result": None, "current_action": None, "execution_state": {}}
            if self.drop_extension:
                self.rows[92]["actions"][0].pop("future_node")
            if self.lose_create_response:
                raise OSError("synthetic create response lost")
            return self.response({"success": True, "data": None})
        row_id = int(path.removeprefix("workflow/"))
        self.assertEqual(row_id, 92, "existing workflows must never be read or deleted")
        if method == "DELETE":
            self.rows.pop(row_id, None)
            return self.response({"success": True, "data": None})
        self.assertEqual(method, "GET")
        return self.response({"success": True, "data": self.rows.get(row_id)})

    def probe(self):
        """构造一次性随机身份的被测清理器，不将凭据写入报告。"""
        return MODULE.WorkflowLiveProbe(
            "synthetic-workflow-reader", "synthetic-only", 47031, Path(self.folder.name) / "report.json")

    def test_edit_verifies_revision_graph_runtime_and_deletes_only_created_record(self):
        """成功编辑必须版本递增、图和运行态不变，删除后还要精确名称复读确认。"""
        probe = self.probe()
        self.assertEqual(probe.prepare(), 92)
        self.rows[92]["description"] = MODULE.WORKFLOW_EDIT_DESCRIPTION
        self.rows[92]["definition_revision"] += 1
        report = probe.finish()
        self.assertTrue(report["verified"])
        self.assertTrue(report["cleanupVerified"])
        self.assertEqual(set(self.rows), {91})
        self.assertEqual(self.events[-2:], [("DELETE", "workflow/92"), ("GET", "workflow/agent")])
        serialized = Path(probe.report_path).read_text()
        self.assertNotIn("synthetic", serialized)
        self.assertNotIn(probe.name, serialized)
        self.assertNotIn("Bearer", serialized)
        self.assertIsNone(probe.username)
        self.assertIsNone(probe.password)

    def test_ui_failure_or_definition_loss_is_not_passed_but_still_cleaned(self):
        """页面没保存或图丢失都产生未验收报告，清理不因验收失败而跳过。"""
        probe = self.probe()
        probe.prepare()
        self.rows[92]["actions"] = []
        report = probe.finish()
        self.assertFalse(report["verified"])
        self.assertFalse(report["checks"]["graphPreserved"])
        self.assertTrue(report["cleanupVerified"])
        self.assertEqual(set(self.rows), {91})

    def test_lost_create_receipt_still_finds_and_deletes_own_unique_record(self):
        """创建已落库但回执中断时，已保留的清理对象按随机身份只删除本次记录。"""
        probe = self.probe()
        self.lose_create_response = True
        with self.assertRaises(OSError):
            probe.prepare()
        report = probe.finish()
        self.assertFalse(report["verified"])
        self.assertTrue(report["cleanupVerified"])
        self.assertEqual(set(self.rows), {91})

    def test_invalid_preflight_extension_still_cleans_the_created_workflow(self):
        """后端未保留未来字段时拒绝启动 UI 验收，但仍清理已创建工作流。"""
        probe = self.probe()
        self.drop_extension = True
        with self.assertRaises(RuntimeError):
            probe.prepare()
        self.assertTrue(probe.finish()["cleanupVerified"])
        self.assertEqual(set(self.rows), {91})

    def test_failed_cleanup_retains_identity_and_can_retry_without_touching_existing(self):
        """删除回执失败保留相同清理器，下次调用可复读后完成删除。"""
        probe = self.probe()
        probe.prepare()
        original_urlopen = self.urlopen

        def reject_delete(request, timeout):
            """只使删除失败，不改变临时或已有记录。"""
            if request.get_method() == "DELETE":
                return self.response({"success": False, "data": None})
            return original_urlopen(request, timeout)

        with patch.object(MODULE, "urlopen", side_effect=reject_delete), self.assertRaises(RuntimeError):
            probe.finish()
        self.assertEqual(set(self.rows), {91, 92})
        self.assertFalse(json.loads(probe.report_path.read_text())["cleanupVerified"])
        self.assertTrue(probe.finish()["cleanupVerified"])
        self.assertEqual(set(self.rows), {91})

    def test_name_collision_refuses_creation_and_never_deletes_preexisting_record(self):
        """即便合成随机名冲突，也在写入前停止并保留原工作流。"""
        probe = self.probe()
        self.rows[91]["name"] = probe.name
        with self.assertRaises(RuntimeError):
            probe.prepare()
        self.assertTrue(probe.finish()["cleanupVerified"])
        self.assertEqual(set(self.rows), {91})
        self.assertFalse(any(method in ("DELETE", "POST") and path.startswith("workflow") for method, path in self.events))


class SettingsRestorerTests(unittest.TestCase):
    """仅使用内存 HTTP 替身验证设置备份、变化恢复和失败后的继续处理。"""

    def setUp(self):
        """准备合成设置与认证响应，并替换被测模块的全部 HTTP 请求。"""
        self.original = {
            "RssSites": [3],
            "IndexerSites": [3, 9],
            "SubscribeFilterRuleGroups": ["synthetic-subscribe"],
            "BestVersionFilterRuleGroups": None,
            "SearchFilterRuleGroups": [],
            "SEARCH_SOURCE": "themoviedb,bangumi",
        }
        self.values = json.loads(json.dumps(self.original))
        self.original_mode = "spider"
        self.mode = self.original_mode
        self.events = []
        self.read_overrides = {}
        self.write_failures = {}
        self.http_patch = patch.object(MODULE, "urlopen", side_effect=self.urlopen)
        self.http_patch.start()
        self.addCleanup(self.http_patch.stop)

    def response(self, payload):
        """生成支持上下文管理的内存 JSON 响应，不建立任何网络连接。"""
        return io.BytesIO(json.dumps(payload).encode())

    def urlopen(self, request, timeout):
        """模拟仅限本组合成端口的登录、设置和环境变量读写。"""
        target = urlsplit(request.full_url)
        self.assertEqual((target.scheme, target.hostname, target.port), ("http", "127.0.0.1", 47031))
        self.assertGreater(timeout, 0)
        path = target.path.removeprefix("/api/v1/")
        method = request.get_method()
        payload = json.loads(request.data) if request.data and path != "login/access-token" else None
        self.events.append((method, path, payload))
        if path == "login/access-token":
            self.assertEqual(method, "POST")
            return self.response({"access_token": "synthetic-restorer-token"})
        self.assertEqual(request.get_header("Authorization"), "Bearer synthetic-restorer-token")
        if method == "GET" and path in self.read_overrides:
            return self.response(self.read_overrides[path])
        if path == "system/env":
            if method == "POST":
                self.assertEqual(set(payload), {"SUBSCRIBE_MODE"})
                self.mode = payload["SUBSCRIBE_MODE"]
                return self.response({"success": True})
            self.assertEqual(method, "GET")
            return self.response({"success": True, "data": {"SUBSCRIBE_MODE": self.mode}})
        self.assertTrue(path.startswith("system/setting/"))
        key = path.removeprefix("system/setting/")
        self.assertIn(key, self.values)
        if method == "POST":
            failure = self.write_failures.get(key)
            if failure == "exception":
                raise OSError("synthetic restore transport failure")
            if failure == "receipt":
                return self.response({"success": False})
            if failure != "verification":
                self.values[key] = payload
            return self.response({"success": True})
        self.assertEqual(method, "GET")
        return self.response({"success": True, "data": {"value": self.values[key]}})

    def restorer(self):
        """仅以无实际用途的合成凭据创建被测恢复闭包。"""
        return MODULE.settings_restorer("synthetic-restorer", "synthetic-only", 47031)

    def change_settings(self):
        """模拟验收修改所有可写字段，包含原值为 null 的设置。"""
        for key in self.values:
            self.values[key] = "synthetic-changed" if key == "SEARCH_SOURCE" else [91]
        self.mode = "rss"
        self.events.clear()

    def assert_restored_and_reread(self, path, value):
        """确认恢复使用精确原值，并在写入成功后再次读取同一路径。"""
        writes = [(index, payload) for index, (method, target, payload) in enumerate(self.events)
                  if method == "POST" and target == path]
        self.assertEqual(len(writes), 1)
        index, payload = writes[0]
        self.assertEqual(payload, value)
        self.assertTrue(any(method == "GET" and target == path for method, target, _ in self.events[:index]))
        self.assertTrue(any(method == "GET" and target == path for method, target, _ in self.events[index + 1:]))

    def test_unchanged_settings_do_not_write(self):
        """设置和订阅模式均未变化时只复读核验，不发送任何恢复写入。"""
        restore = self.restorer()
        self.events.clear()
        with patch("builtins.print"):
            restore()
        self.assertFalse(any(method == "POST" for method, _, _ in self.events))
        read_paths = {path for method, path, _ in self.events if method == "GET"}
        self.assertEqual(read_paths, {"system/setting/" + key for key in self.original} | {"system/env"})
        self.assertEqual(self.values, self.original)
        self.assertEqual(self.mode, self.original_mode)

    def test_changed_settings_and_original_null_restore_and_reread(self):
        """变化字段精确恢复含 null 的原值，环境变量也只恢复本次涉及的键并复读。"""
        restore = self.restorer()
        self.change_settings()
        with patch("builtins.print"):
            restore()
        self.assertEqual(self.values, self.original)
        self.assertEqual(self.mode, self.original_mode)
        for key, value in self.original.items():
            self.assert_restored_and_reread("system/setting/" + key, value)
        self.assert_restored_and_reread("system/env", {"SUBSCRIBE_MODE": self.original_mode})
        self.assertIsNone(self.values["BestVersionFilterRuleGroups"])

    def test_failed_restore_still_processes_other_settings_and_env(self):
        """某项网络、回执或复读失败不阻断其余字段和订阅模式的恢复，并准确汇总失败。"""
        for failure in ("exception", "receipt", "verification"):
            with self.subTest(failure=failure):
                self.values = json.loads(json.dumps(self.original))
                self.mode = self.original_mode
                self.write_failures.clear()
                restore = self.restorer()
                self.change_settings()
                self.write_failures["RssSites"] = failure
                with patch("builtins.print") as output:
                    with self.assertRaisesRegex(RuntimeError, "1 项未确认"):
                        restore()
                output.assert_not_called()
                self.assertEqual(self.values["RssSites"], [91])
                for key, value in self.original.items():
                    if key != "RssSites":
                        self.assertEqual(self.values[key], value)
                        self.assert_restored_and_reread("system/setting/" + key, value)
                self.assertEqual(self.mode, self.original_mode)
                self.assert_restored_and_reread("system/env", {"SUBSCRIBE_MODE": self.original_mode})

    def test_incomplete_setting_backup_refuses_to_start(self):
        """任一设置备份缺少 value 或显式失败时拒绝生成恢复闭包，且不写任何字段。"""
        for key in self.original:
            for invalid in ({"success": True, "data": {}},
                            {"success": True, "data": None},
                            {"success": True, "data": ["value"]},
                            {"success": False, "data": {"value": []}}):
                with self.subTest(key=key, response=invalid):
                    self.read_overrides = {"system/setting/" + key: invalid}
                    self.events.clear()
                    with self.assertRaises(RuntimeError):
                        self.restorer()
                    self.assertFalse(any(method == "POST" and path != "login/access-token"
                                         for method, path, _ in self.events))
                    self.assertEqual(self.values, self.original)
                    self.assertEqual(self.mode, self.original_mode)

    def test_incomplete_env_backup_refuses_to_start(self):
        """订阅模式备份缺键或显式失败时拒绝启动，避免之后恢复未经确认的原值。"""
        for invalid in ({"success": True, "data": {}},
                        {"success": True, "data": None},
                        {"success": True, "data": ["SUBSCRIBE_MODE"]},
                        {"success": False, "data": {"SUBSCRIBE_MODE": "rss"}}):
            with self.subTest(response=invalid):
                self.read_overrides = {"system/env": invalid}
                self.events.clear()
                with self.assertRaises(RuntimeError):
                    self.restorer()
                self.assertFalse(any(method == "POST" and path != "login/access-token"
                                     for method, path, _ in self.events))
                self.assertEqual(self.values, self.original)
                self.assertEqual(self.mode, self.original_mode)

    def test_transient_restore_read_failure_retries_until_verified(self):
        """单次或两次读取瞬断会在三次预算内恢复，并以脱敏报告记录实际尝试数。"""
        for failures in (1, 2):
            with self.subTest(failures=failures), tempfile.TemporaryDirectory(
                prefix="native-live-retry-", dir="/Volumes/DISK/TmpBuild"
            ) as temp_dir:
                self.values = json.loads(json.dumps(self.original))
                self.mode = self.original_mode
                self.read_overrides.clear()
                restore = MODULE.settings_restorer(
                    "synthetic-restorer", "synthetic-only", 47031,
                    Path(temp_dir) / "restoration.json",
                )
                self.change_settings()
                target = "system/setting/RssSites"
                remaining = failures
                original_urlopen = self.urlopen

                def fail_transiently(request, timeout):
                    """只对目标字段注入有限次瞬断，其余请求继续走内存后端。"""
                    nonlocal remaining
                    if request.get_method() == "GET" and urlsplit(request.full_url).path.endswith(target) and remaining:
                        remaining -= 1
                        raise OSError("synthetic transient read failure")
                    return original_urlopen(request, timeout)

                with patch.object(MODULE, "urlopen", side_effect=fail_transiently), patch("builtins.print"):
                    report = restore()

                self.assertEqual(remaining, 0)
                self.assertEqual(self.values, self.original)
                self.assertTrue(report["verified"])
                item = next(entry for entry in report["items"] if entry["key"] == "RssSites")
                self.assertEqual(item, {"key": "RssSites", "verified": True, "attempts": failures + 1})
                written_report = json.loads((Path(temp_dir) / "restoration.json").read_text())
                self.assertEqual(written_report, report)
                serialized = json.dumps(written_report)
                self.assertNotIn("synthetic", serialized)
                self.assertNotIn("themoviedb", serialized)
                self.assertNotIn("Bearer", serialized)
                self.assertEqual(set(written_report), {"verified", "items"})
                self.assertTrue(all(set(entry) == {"key", "verified", "attempts"}
                                    for entry in written_report["items"]))

    def test_retry_exhaustion_continues_and_later_closure_can_recover(self):
        """三次耗尽仅标记目标字段失败，其他字段照常恢复，保留闭包可再次成功。"""
        with tempfile.TemporaryDirectory(
            prefix="native-live-exhaustion-", dir="/Volumes/DISK/TmpBuild"
        ) as temp_dir:
            report_path = Path(temp_dir) / "restoration.json"
            self.values = json.loads(json.dumps(self.original))
            self.mode = self.original_mode
            restore = MODULE.settings_restorer(
                "synthetic-restorer", "synthetic-only", 47031, report_path,
            )
            self.change_settings()
            target = "system/setting/RssSites"
            failures_left = 3
            original_urlopen = self.urlopen

            def fail_three_reads(request, timeout):
                """耗尽目标字段的三次读取预算，不影响其他字段的恢复请求。"""
                nonlocal failures_left
                if request.get_method() == "GET" and urlsplit(request.full_url).path.endswith(target) and failures_left:
                    failures_left -= 1
                    raise OSError("synthetic persistent read failure")
                return original_urlopen(request, timeout)

            with patch.object(MODULE, "urlopen", side_effect=fail_three_reads), patch("builtins.print") as output:
                with self.assertRaisesRegex(RuntimeError, "1 项未确认"):
                    restore()
            output.assert_not_called()
            self.assertEqual(failures_left, 0)
            report = json.loads(report_path.read_text())
            self.assertFalse(report["verified"])
            self.assertEqual(set(report), {"verified", "items"})
            self.assertTrue(all(set(entry) == {"key", "verified", "attempts"}
                                for entry in report["items"]))
            self.assertNotIn("synthetic", report_path.read_text())
            self.assertNotIn("themoviedb", report_path.read_text())
            self.assertNotIn("Bearer", report_path.read_text())
            failed = next(entry for entry in report["items"] if entry["key"] == "RssSites")
            self.assertEqual(failed, {"key": "RssSites", "verified": False, "attempts": 3})
            for key, value in self.original.items():
                if key != "RssSites":
                    self.assertEqual(self.values[key], value)
                    self.assert_restored_and_reread("system/setting/" + key, value)
            self.assertEqual(self.mode, self.original_mode)
            self.assert_restored_and_reread("system/env", {"SUBSCRIBE_MODE": self.original_mode})
            self.assertNotEqual(self.values["RssSites"], self.original["RssSites"])

            self.events.clear()
            with patch("builtins.print"):
                recovered = restore()
            self.assertTrue(recovered["verified"])
            self.assertEqual(self.values, self.original)
            self.assertEqual(self.mode, self.original_mode)
            self.assertEqual(json.loads(report_path.read_text()), recovered)
            rss_report = next(entry for entry in recovered["items"] if entry["key"] == "RssSites")
            self.assertEqual(rss_report, {"key": "RssSites", "verified": True, "attempts": 1})
