"""一次性真实后端验收通道只用合成输入检查，不访问真实实例。"""

import importlib.util
import io
import json
from pathlib import Path
import tempfile
import threading
import unittest
from urllib.error import HTTPError
from urllib.parse import parse_qs, quote, urlsplit
from urllib.request import Request, urlopen
from unittest.mock import patch


def _test_temp_root() -> Path:
    """本地优先使用外置构建盘；CI 将合成验收产物放在允许的模拟器缓存内。"""
    external = Path("/Volumes/DISK/TmpBuild")
    if external.is_dir():
        return external
    temporary_root = Path.home() / "Library/Caches/MoviePilotSimulator/tooling-tests"
    temporary_root.mkdir(parents=True, exist_ok=True)
    return temporary_root


TEST_TEMP_ROOT = _test_temp_root()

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

    def test_live_temporary_root_uses_cache_when_external_volume_is_missing(self):
        """无外置盘时验收脚本改用允许的模拟器缓存，并自动建立小型临时目录。"""
        with tempfile.TemporaryDirectory(dir=TEST_TEMP_ROOT) as temp_dir:
            home = Path(temp_dir)
            with patch.object(MODULE, "EXTERNAL_TEMP_ROOT", home / "missing-volume"), \
                    patch.object(MODULE.Path, "home", return_value=home):
                root = MODULE.live_temporary_root()
            self.assertEqual(root, home / "Library/Caches/MoviePilotSimulator/tooling-tests")
            self.assertTrue(root.is_dir())


class FileRecognitionLiveProbeTests(unittest.TestCase):
    """使用合成 HTTP 验证真实文件识别验收的只读网络、所有权清理和报告脱敏。"""

    def setUp(self):
        """在隔离临时根内创建夹具，预检只接触本组合成端口和凭据。"""
        self.temp = tempfile.TemporaryDirectory(prefix="native-recognition-probe-tests-", dir=TEST_TEMP_ROOT)
        self.root = Path(self.temp.name)
        self.addCleanup(self.temp.cleanup)
        self.root_patch = patch.object(MODULE.FileRecognitionLiveProbe, "ROOT", self.root)
        self.root_patch.start()
        self.addCleanup(self.root_patch.stop)
        self.events = []
        self.payload = {"success": True, "message": "", "data": {
            "media_info": {"title": "synthetic-private-title"},
            "meta_info": {"begin_season": 1, "begin_episode": 8},
        }}
        self.login = {"access_token": "synthetic-recognition-token"}
        self.http_patch = patch.object(MODULE, "urlopen", side_effect=self.urlopen)
        self.http_patch.start()
        self.addCleanup(self.http_patch.stop)

    def urlopen(self, request, timeout):
        """仅接受登录 POST 和单个文件识别 GET，拒绝配置写入或用户文件操作。"""
        target = urlsplit(request.full_url)
        self.assertEqual((target.scheme, target.hostname, target.port), ("http", "127.0.0.1", 47031))
        self.assertGreater(timeout, 0)
        path = target.path.removeprefix("/api/v1/")
        self.events.append((request.get_method(), path))
        if path == "login/access-token":
            self.assertEqual(request.get_method(), "POST")
            self.assertEqual(parse_qs(request.data.decode()), {
                "username": ["synthetic-reader"], "password": ["synthetic-only"],
            })
            return io.BytesIO(json.dumps(self.login).encode())
        self.assertEqual(path, "media/recognize_file")
        self.assertEqual(request.get_method(), "GET")
        self.assertIsNone(request.data)
        self.assertEqual(request.get_header("Authorization"), "Bearer synthetic-recognition-token")
        query = parse_qs(target.query)
        self.assertEqual(set(query), {"path"})
        sample = Path(query["path"][0])
        self.assertEqual(sample.name, MODULE.FileRecognitionLiveProbe.FILE_NAME)
        self.assertTrue(sample.parent.is_relative_to(self.root))
        self.assertEqual(sample.read_bytes(), b"")
        return io.BytesIO(json.dumps(self.payload).encode())

    def probe(self):
        """为一轮验收创建瞬时凭据持有者，报告始终写在样本目录以外。"""
        return MODULE.FileRecognitionLiveProbe(
            "synthetic-reader", "synthetic-only", 47031, self.root / "verification.json",
        )

    def test_preflight_reads_formal_context_and_cleans_only_owned_empty_sample(self):
        """真实形状数据只进入一次性 UI 输入，证据仅保留布尔结论且清理可重复。"""
        probe = self.probe()
        payload = probe.prepare()
        self.assertEqual(payload, {
            "recognitionDirectory": str(probe.directory),
            "recognitionFileName": MODULE.FileRecognitionLiveProbe.FILE_NAME,
            "recognitionTitle": "synthetic-private-title",
        })
        self.assertEqual(self.events, [("POST", "login/access-token"), ("GET", "media/recognize_file")])
        self.assertIsNone(probe.username)
        self.assertIsNone(probe.password)
        self.assertTrue(probe.file_path.exists())
        self.assertEqual(set(probe.directory.iterdir()), {probe.file_path})
        report = probe.finish()
        self.assertTrue(all(report.values()))
        self.assertFalse(probe.directory.exists())
        self.assertEqual(probe.finish(), report)
        self.assertEqual(json.loads(probe.report_path.read_text()), report)
        self.assertNotIn("synthetic", probe.report_path.read_text())
        self.assertNotIn(str(probe.directory), probe.report_path.read_text())

    def test_invalid_context_never_starts_ui_and_cleans_created_sample(self):
        """业务失败、裸 Context、无片名或错误季集不能计作成功预检。"""
        valid = self.payload
        invalid = [
            {"success": False, "message": "synthetic-private", "data": None},
            valid["data"],
            {"success": True, "message": "", "data": None},
            {"success": True, "message": "", "data": {"media_info": None, "meta_info": None}},
            {"success": True, "message": "", "data": {
                "media_info": {"title": " "}, "meta_info": {"begin_season": 1, "begin_episode": 8}}},
            {"success": True, "message": "", "data": {
                "media_info": {"title": "synthetic-title"}, "meta_info": {"begin_season": True, "begin_episode": 8}}},
            {"success": True, "message": "", "data": {
                "media_info": {"title": "synthetic-title"}, "meta_info": {"begin_season": 1, "begin_episode": 2}}},
        ]
        for self.payload in invalid:
            with self.subTest(payload=self.payload):
                probe = self.probe()
                with self.assertRaisesRegex(RuntimeError, "预检失败") as error:
                    probe.prepare()
                self.assertNotIn("synthetic", str(error.exception))
                self.assertFalse(probe.directory.exists())
                self.assertIsNone(probe.password)
                self.assertFalse(probe.report["preflightPassed"])
                self.assertTrue(probe.report["cleanupVerified"])

    def test_transport_and_login_failures_clean_sample_and_sanitize_exception(self):
        """私有网络错误或登录异常不会把输入、路径和响应内容写入错误或证据。"""
        for response in ({"access_token": ""}, {}, {"access_token": None}):
            self.login = response
            probe = self.probe()
            with self.assertRaisesRegex(RuntimeError, "预检失败"):
                probe.prepare()
            self.assertFalse(probe.directory.exists())
            self.assertTrue(probe.report["cleanupVerified"])
        probe = self.probe()
        with patch.object(MODULE, "urlopen", side_effect=OSError("synthetic-private-token-path")):
            with self.assertRaises(RuntimeError) as error:
                probe.prepare()
        self.assertNotIn("synthetic", str(error.exception))
        self.assertFalse(probe.directory.exists())
        self.assertNotIn("synthetic", probe.report_path.read_text())

    def test_cleanup_preserves_unexpected_file_and_can_finish_after_it_is_removed(self):
        """样本目录出现非本次创建的文件时不递归删除，移走额外文件后可安全重试。"""
        probe = self.probe()
        probe.prepare()
        other = probe.directory / "unexpected.txt"
        other.write_text("synthetic-preserve")
        self.assertFalse(probe.finish()["cleanupVerified"])
        self.assertEqual(other.read_text(), "synthetic-preserve")
        self.assertFalse(probe.file_path.exists())
        other.unlink()
        self.assertTrue(probe.finish()["cleanupVerified"])

    def test_cleanup_preserves_replaced_and_modified_samples(self):
        """同名文件被替换或原空文件新增内容后均保留，不能仅按路径判为可删除。"""
        for replacement in (False, True):
            with self.subTest(replacement=replacement):
                probe = self.probe()
                probe.prepare()
                if replacement:
                    saved = probe.directory / "original-owned.mkv"
                    probe.file_path.rename(saved)
                    probe.file_path.touch()
                else:
                    probe.file_path.write_text("synthetic-preserve")
                self.assertFalse(probe.finish()["cleanupVerified"])
                self.assertTrue(probe.file_path.exists())

    def test_evidence_rejects_skips_missing_counts_and_unconfirmed_cleanup(self):
        """编译或跳过不代替单项 UI 通过，未清理样本不能报告验收完成。"""
        report = {key: True for key in ("readOnlyBackend", "testFileCreated", "preflightPassed", "cleanupVerified")}
        value = {"result": "Passed", "passedTests": 1, "failedTests": 0, "skippedTests": 0,
                 "failureDetails": "synthetic-private", "backend": "synthetic-private-address",
                 "failedSourceLines": [7, "synthetic-private"]}
        result = MODULE.file_recognition_evidence(value, report, 0)
        self.assertEqual(result["result"], "Passed")
        self.assertEqual(result["failedSourceLines"], [7])
        self.assertNotIn("synthetic", json.dumps(result))
        for changed in ({"passedTests": 0, "skippedTests": 1}, {"passedTests": True},
                        {"result": "Failed"}, {"failedTests": 1}):
            self.assertEqual(MODULE.file_recognition_evidence({**value, **changed}, report, 0)["result"], "Failed")
        self.assertEqual(MODULE.file_recognition_evidence(value, {**report, "cleanupVerified": False}, 0)["result"], "Failed")
        self.assertEqual(MODULE.file_recognition_evidence(value, report, 1)["result"], "Failed")

    def test_screenshot_name_accepts_only_exact_file_recognition_result(self):
        """接收实际 XCTest 结果名称、序号及 UUID 后缀，拒绝登录、路径与近似前缀。"""
        for name in ("native-file-recognition-live-result.png", "native-file-recognition-live-result_0.png",
                     "native-file-recognition-live-result_12.png",
                     "native-file-recognition-live-result_0_28112425-DDF6-404A-A76E-F7073777903F.png",
                     "native-file-recognition-live-result_28112425-ddf6-404a-a76e-f7073777903f.png"):
            self.assertEqual(MODULE.live_screenshot_name("file-recognition", name),
                             "native-file-recognition-live-result.png")
        for name in ("Sign in.png", "native-v2-live-login_0.png", "native-v2-live-file-recognition_0.png",
                     "native-file-recognition-live-result-login_0.png", "native-file-recognition-live-result_private.png",
                     "native-file-recognition-live-result_0.png.txt", "../native-file-recognition-live-result_0.png",
                     "native-file-recognition-live-result_0_28112425-DDF6-404A-A76E-F7073777903Z.png",
                     "native-file-recognition-live-result_0_28112425-DDF6-404A-A76E-F7073777903.png",
                     "native-file-recognition-live-result_0_28112425-DDF6-404A-A76E-F7073777903F/login.png",
                     "native-file-recognition-live-result_0.png\n", None):
            self.assertIsNone(MODULE.live_screenshot_name("file-recognition", name))
        self.assertIsNone(MODULE.live_screenshot_name("settings", "native-file-recognition-live-result_0.png"))
        self.assertEqual(MODULE.live_screenshot_name("settings", "native-v2-live-settings_0.png"),
                         "native-v2-live-settings.png")

    def test_main_preflights_after_staging_and_cleans_after_passing_or_failing_ui(self):
        """主流程真实创建样本并向一次性通道交付输入，模拟 UI 成败均清理样本和原始活动。"""
        for returncode in (0, 1):
            with self.subTest(returncode=returncode):
                root = self.root / f"main-{returncode}"
                products = root / "Derived/Build/Products"
                products.mkdir(parents=True)
                (products / "Synthetic.xctestrun").write_text("synthetic")
                payloads, samples, raw_paths = [], [], []
                original_server = MODULE.SessionInputServer

                def input_server(payload):
                    """保留同一输入对象引用，以验证预检后再补入业务字段且最终清空。"""
                    payloads.append(payload)
                    return original_server(payload)

                def run(command, **kwargs):
                    """模拟 XCTest 及附件工具；不运行真实模拟器，故意让原始结果含合成秘密。"""
                    if command[0] == "xcodebuild":
                        self.assertIn("-only-testing:MoviePilotUITests/NativeV2EntryTests/"
                                      "testLiveBackendFileRecognitionDisplaysMedia", command)
                        sample = Path(payloads[-1]["recognitionDirectory"]) / payloads[-1]["recognitionFileName"]
                        self.assertTrue(sample.exists())
                        samples.append(sample)
                        raw = Path(command[command.index("-resultBundlePath") + 1])
                        raw.mkdir()
                        (raw / "private.txt").write_text("synthetic-only")
                        raw_paths.append(raw)
                        return MODULE.subprocess.CompletedProcess(command, returncode, stdout=b"synthetic-only")
                    if "summary" in command:
                        value = {"result": "Passed" if returncode == 0 else "Failed",
                                 "passedTests": 1 if returncode == 0 else 0,
                                 "failedTests": returncode, "skippedTests": 0,
                                 "testFailures": [{"failureText": "synthetic-only"}]}
                        return MODULE.subprocess.CompletedProcess(command, 0, stdout=json.dumps(value))
                    if "tests" in command:
                        return MODULE.subprocess.CompletedProcess(command, 0, stdout='{"testNodes":[]}')
                    if "attachments" in command:
                        exported = Path(command[command.index("--output-path") + 1])
                        (exported / "business.png").write_bytes(b"synthetic-business-only")
                        (exported / "private.png").write_bytes(b"synthetic-only")
                        (exported / "manifest.json").write_text(json.dumps([{"attachments": [
                            {"suggestedHumanReadableName": "native-file-recognition-live-result_0.png", "exportedFileName": "business.png"},
                            {"suggestedHumanReadableName": "Sign in.png", "exportedFileName": "private.png"},
                            {"suggestedHumanReadableName": "native-file-recognition-live-result-login_0.png", "exportedFileName": "private.png"},
                            {"suggestedHumanReadableName": "native-v2-live-login_0.png", "exportedFileName": "private.png"},
                        ]}]))
                        return MODULE.subprocess.CompletedProcess(command, 0)
                    self.assertIn("terminate", command)
                    return MODULE.subprocess.CompletedProcess(command, 0)

                output = root / "evidence"
                argv = ["native-v2-live.py", "--device", "synthetic-device", "--derived-data", str(root / "Derived"),
                        "--output", str(output), "--target", "file-recognition", "--backend-port", "47031",
                        "--username", "synthetic-reader"]
                with patch("sys.argv", argv), patch.object(MODULE.getpass, "getpass", return_value="synthetic-only"), \
                        patch.object(MODULE, "SessionInputServer", side_effect=input_server), \
                        patch.object(MODULE.subprocess, "run", side_effect=run), patch("builtins.print"), \
                        self.assertRaises(SystemExit) as exited:
                    MODULE.main()
                self.assertEqual(exited.exception.code, returncode)
                self.assertTrue(samples)
                self.assertTrue(all(not path.parent.exists() for path in samples))
                self.assertTrue(all(not path.exists() for path in raw_paths))
                evidence = json.loads((output / "summary.json").read_text())
                self.assertTrue(evidence["fileRecognitionVerification"]["cleanupVerified"])
                self.assertEqual(evidence["result"], "Passed" if returncode == 0 else "Failed")
                self.assertNotIn("synthetic", (output / "summary.json").read_text())
                self.assertEqual((output / "native-file-recognition-live-result.png").read_bytes(), b"synthetic-business-only")
                self.assertFalse((output / "Sign in.png").exists())
                self.assertFalse((output / "native-file-recognition-live-result-login.png").exists())
                self.assertFalse((output / "native-v2-live-login.png").exists())

    def test_main_staging_failure_never_creates_a_recognition_sample(self):
        """缺少可测试 Products 时不提前创建媒体样本，不启动真实工具或留下临时所有物。"""
        products = self.root / "Derived/Build/Products"
        products.mkdir(parents=True)
        output = self.root / "evidence"
        argv = ["native-v2-live.py", "--device", "synthetic-device", "--derived-data", str(self.root / "Derived"),
                "--output", str(output), "--target", "file-recognition", "--backend-port", "47031",
                "--username", "synthetic-reader"]
        with patch("sys.argv", argv), patch.object(MODULE.getpass, "getpass", return_value="synthetic-only"), \
                patch.object(MODULE.FileRecognitionLiveProbe, "prepare") as prepare, \
                patch.object(MODULE.subprocess, "run") as run, self.assertRaisesRegex(RuntimeError, "唯一"):
            MODULE.main()
        prepare.assert_not_called()
        run.assert_not_called()
        self.assertEqual(list(self.root.glob("native-file-recognition-*")), [])

    def test_main_preflight_failure_cleans_sample_without_starting_ui(self):
        """无匹配结果时输出明确失败和清理证据，原始响应与瞬时凭据不进入报告。"""
        self.payload = {"success": True, "message": "", "data": {"media_info": None, "meta_info": None}}
        products = self.root / "Derived/Build/Products"
        products.mkdir(parents=True)
        (products / "Synthetic.xctestrun").write_text("synthetic")
        output = self.root / "evidence"
        argv = ["native-v2-live.py", "--device", "synthetic-device", "--derived-data", str(self.root / "Derived"),
                "--output", str(output), "--target", "file-recognition", "--backend-port", "47031",
                "--username", "synthetic-reader"]
        with patch("sys.argv", argv), patch.object(MODULE.getpass, "getpass", return_value="synthetic-only"), \
                patch.object(MODULE.subprocess, "run") as run, patch("builtins.print"), \
                self.assertRaisesRegex(RuntimeError, "预检失败"):
            MODULE.main()
        self.assertEqual(run.call_count, 1)
        self.assertIn("terminate", run.call_args.args[0])
        evidence = json.loads((output / "summary.json").read_text())
        self.assertEqual(evidence["result"], "Failed")
        self.assertFalse(evidence["fileRecognitionVerification"]["preflightPassed"])
        self.assertTrue(evidence["fileRecognitionVerification"]["cleanupVerified"])
        self.assertNotIn("synthetic", (output / "summary.json").read_text())
        self.assertEqual(list(self.root.glob("native-file-recognition-*")), [])


class SettingsOutcomeTests(unittest.TestCase):
    """执行结果附件仅允许固定业务结论，不能把原始活动或私有文本带进摘要。"""

    def test_only_known_outcomes_are_retained_once(self):
        """保留未执行说明，过滤未知内容、错误附件名和目录外引用。"""
        with tempfile.TemporaryDirectory(prefix="native-live-outcomes-", dir=TEST_TEMP_ROOT) as temp_dir:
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


class AgentHistoryLiveProbeTests(unittest.TestCase):
    """合成 HTTP 验证历史只读预检、一次性身份输入与公开证据的隐私边界。"""

    def setUp(self):
        """建立仅供内存替身使用的历史、认证及请求记录，不连接真实服务。"""
        self.events = []
        self.session_id = "synthetic/history?private#中文"
        self.message_id = "synthetic-last-visible-message"
        self.rows = [{"session_id": "synthetic-running"}, {"session_id": self.session_id}]
        self.details = {
            "synthetic-running": {"session_id": "synthetic-running", "is_processing": True, "messages": []},
            self.session_id: {
                "session_id": self.session_id, "is_processing": False,
                "title": "synthetic-private-history-title",
                "messages": [
                    {"id": "synthetic-user", "role": "user", "createdAt": 1, "content": "synthetic-private-body"},
                    {"id": self.message_id, "role": "assistant", "createdAt": 2,
                     "content": "", "choices": [{"id": "synthetic-private-choice"}]},
                    {"id": "synthetic-hidden", "role": "assistant", "createdAt": 3, "content": " "},
                ],
            },
        }
        self.login_response = {"access_token": "synthetic-history-token"}
        self.list_response = None
        self.http_patch = patch.object(MODULE, "urlopen", side_effect=self.urlopen)
        self.http_patch.start()
        self.addCleanup(self.http_patch.stop)

    @staticmethod
    def response(payload):
        """将合成 JSON 包装成支持上下文管理的内存响应。"""
        return io.BytesIO(json.dumps(payload).encode())

    def urlopen(self, request, timeout):
        """只允许登录 POST 与历史 GET，任何配置恢复、流或写入端点立即失败。"""
        target = urlsplit(request.full_url)
        self.assertEqual((target.scheme, target.hostname, target.port), ("http", "127.0.0.1", 47031))
        self.assertGreater(timeout, 0)
        path = target.path.removeprefix("/api/v1/")
        method = request.get_method()
        self.events.append((method, path))
        if path == "login/access-token":
            self.assertEqual(method, "POST")
            self.assertEqual(parse_qs(request.data.decode()), {
                "username": ["synthetic-reader"], "password": ["synthetic-only"],
            })
            return self.response(self.login_response)
        self.assertEqual(method, "GET")
        self.assertIsNone(request.data)
        self.assertEqual(request.get_header("Authorization"), "Bearer synthetic-history-token")
        if path == "message/agent/sessions":
            self.assertEqual(parse_qs(target.query), {"page": ["1"], "count": ["30"]})
            return self.response(self.list_response if self.list_response is not None
                                 else {"success": True, "data": self.rows})
        self.assertEqual(target.query, "")
        self.assertEqual(target.fragment, "")
        identities = {"message/agent/sessions/" + quote(key, safe=""): key for key in self.details}
        self.assertIn(path, identities)
        return self.response({"success": True, "data": self.details[identities[path]]})

    @staticmethod
    def probe():
        """以无实际用途的凭据构造固定合成本机端口的预检对象。"""
        return MODULE.AgentHistoryLiveProbe("synthetic-reader", "synthetic-only", 47031)

    def test_preflight_uses_only_history_gets_and_selects_last_visible_identity(self):
        """跳过运行中会话，安全编码路径，并只把最后可见身份交给一次性输入。"""
        probe = self.probe()
        self.assertEqual(probe.prepare(), {"agentSessionID": self.session_id, "agentMessageID": self.message_id})
        self.assertEqual(self.events, [
            ("POST", "login/access-token"), ("GET", "message/agent/sessions"),
            ("GET", "message/agent/sessions/synthetic-running"),
            ("GET", "message/agent/sessions/" + quote(self.session_id, safe="")),
        ])
        self.assertEqual(probe.report, {"verified": True, "readOnly": True, "sessionsListed": 2,
                                        "detailsRead": 2, "messagesRead": 3, "visibleMessages": 2})
        self.assertIsNone(probe.username)
        self.assertIsNone(probe.password)
        self.assertNotIn("synthetic", json.dumps(probe.report))
        self.assertTrue(all(type(value) in (int, bool) for value in probe.report.values()))

    def test_visibility_rejects_invalid_identity_time_and_collection_shapes(self):
        """空用户行仍可见，空助手隐藏，错误字段不能成为假验收目标。"""
        message = {"id": "synthetic-row", "role": "assistant", "createdAt": 1, "content": ""}
        self.assertFalse(MODULE.AgentHistoryLiveProbe.is_visible_message(message))
        for fields in ({"role": "user"}, {"content": "readable"}, {"tools": [{"id": "tool"}]},
                       {"choices": [{"id": "choice"}]}, {"attachments": [{"url": "synthetic"}]}):
            with self.subTest(fields=fields):
                self.assertTrue(MODULE.AgentHistoryLiveProbe.is_visible_message({**message, **fields}))
        for fields in ({"id": ""}, {"role": None}, {"createdAt": True}, {"createdAt": float("nan")},
                       {"createdAt": float("inf")}, {"createdAt": "1"}, {"content": None},
                       {"tools": {}}, {"attachments": "private"}, {"choices": None}):
            with self.subTest(fields=fields):
                self.assertFalse(MODULE.AgentHistoryLiveProbe.is_visible_message({**message, "content": "visible", **fields}))

    def test_no_finished_visible_history_fails_without_fabricating_input(self):
        """合法空、缺处理状态、非布尔状态和错误身份均不能伪造可验收历史。"""
        for fields in ({"messages": []}, {"is_processing": None}, {"is_processing": 0},
                       {"session_id": "synthetic-other"}, {"messages": "synthetic-private"}):
            with self.subTest(fields=fields):
                original = self.details[self.session_id]
                self.details[self.session_id] = {**original, **fields}
                probe = self.probe()
                with self.assertRaisesRegex(RuntimeError, "没有取得可验收") as raised:
                    probe.prepare()
                self.assertFalse(probe.report["verified"])
                self.assertNotIn("synthetic", str(raised.exception))
                self.assertIsNone(probe.password)
                self.details[self.session_id] = original

    def test_failed_envelope_login_and_transport_are_sanitized(self):
        """错误信封及带私有 URL 的网络异常都只产生固定失败原因。"""
        for response in ({"success": False, "data": self.rows, "message": "synthetic-private"},
                         {"success": True}, {"success": True, "data": {}}):
            with self.subTest(response=response):
                self.list_response = response
                with self.assertRaises(RuntimeError) as raised:
                    self.probe().prepare()
                self.assertNotIn("synthetic", str(raised.exception))
        self.list_response = None
        self.login_response = {"access_token": ""}
        self.events.clear()
        with self.assertRaises(RuntimeError):
            self.probe().prepare()
        self.assertEqual(self.events, [("POST", "login/access-token")])
        self.login_response = {"access_token": "synthetic-history-token"}
        with patch.object(MODULE, "urlopen", side_effect=HTTPError(
            "http://synthetic-private/history", 500, "synthetic-private-body", {}, None
        )), self.assertRaises(RuntimeError) as raised:
            self.probe().prepare()
        self.assertNotIn("synthetic", str(raised.exception))

    def test_public_evidence_whitelists_counts_and_booleans_for_success_and_failure(self):
        """成功和失败报告均丢弃正文、身份、失败活动、URL 与未知预检字段。"""
        for returncode, passed, failed, skipped, result in (
            (0, 1, 0, 0, "Passed"), (1, 0, 1, 0, "Failed"), (0, 0, 0, 0, "Passed"),
            (0, 0, 0, 1, "Passed"), (0, 1, 1, 0, "Passed"),
        ):
            with self.subTest(returncode=returncode, passed=passed, failed=failed, skipped=skipped, result=result):
                value = {"result": result, "passedTests": passed, "failedTests": failed, "skippedTests": skipped,
                         "failureDetails": self.session_id, "runnerErrors": self.message_id,
                         "testFailures": [{"failureText": "synthetic-private-body"}], "backend": "synthetic-private"}
                report = {**self.probe().report, "session_id": self.session_id, "content": "synthetic-private-body"}
                evidence = MODULE.agent_history_evidence(value, report, returncode)
                self.assertEqual(evidence["testPassed"], returncode == 0 and passed == 1 and failed == skipped == 0)
                self.assertNotIn("synthetic", json.dumps(evidence))
                self.assertTrue(all(type(item) in (int, bool) for key, item in evidence.items()
                                    if key != "agentHistoryPreflight"))
                self.assertTrue(all(type(item) in (int, bool) for item in evidence["agentHistoryPreflight"].values()))

    def test_main_history_target_never_restores_configuration_or_exports_private_artifacts(self):
        """合成运行器同时验证目标接线、凭据内存交付和失败原始活动的最终销毁。"""
        for returncode, passed, failed, skipped in ((0, 1, 0, 0), (1, 0, 1, 0), (0, 0, 0, 0), (0, 0, 0, 1)):
            expected_pass = returncode == 0 and passed == 1 and failed == skipped == 0
            with self.subTest(returncode=returncode, passed=passed, skipped=skipped), tempfile.TemporaryDirectory(
                prefix="agent-history-live-", dir=TEST_TEMP_ROOT
            ) as temp_dir:
                root = Path(temp_dir)
                products = root / "derived/Build/Products"
                products.mkdir(parents=True)
                (products / "Synthetic.xctestrun").write_text("synthetic")
                output = root / "Library/Caches/MoviePilotSimulator/evidence"
                output.parent.mkdir(parents=True)
                payloads, commands, raw_paths = [], [], []
                original_server = MODULE.SessionInputServer

                def input_server(payload):
                    """捕获一次性合成输入，仅用于验证 UI 获得身份而报告不含身份。"""
                    payloads.append(dict(payload))
                    return original_server(payload)

                def run(command, **kwargs):
                    """只模拟测试及结果读取，禁止附件导出和任何真实构建或模拟器操作。"""
                    commands.append(command)
                    if command[0] == "xcodebuild":
                        self.assertIn("-only-testing:MoviePilotUITests/NativeV2EntryTests/"
                                      "testLiveBackendAgentHistoryRestoresCanonicalMessages", command)
                        raw = Path(command[command.index("-resultBundlePath") + 1])
                        raw.mkdir()
                        (raw / "private-activity.txt").write_text(self.session_id)
                        raw_paths.append(raw)
                        return MODULE.subprocess.CompletedProcess(command, returncode, stdout=(
                            "error: synthetic-private-body " + self.session_id + " " + self.message_id).encode())
                    if "summary" in command:
                        value = {"result": "Passed" if returncode == 0 else "Failed",
                                 "passedTests": passed, "failedTests": failed, "skippedTests": skipped,
                                 "testFailures": [{"testIdentifierString": self.session_id,
                                                   "failureText": "synthetic-private-body " + self.message_id}]}
                        return MODULE.subprocess.CompletedProcess(command, 0, stdout=json.dumps(value))
                    if "tests" in command:
                        return MODULE.subprocess.CompletedProcess(command, 0, stdout=json.dumps({"testNodes": []}))
                    self.assertEqual(command[:3], ["xcrun", "simctl", "terminate"])
                    return MODULE.subprocess.CompletedProcess(command, 0)

                with patch("sys.argv", [str(SPEC.origin), "--target", "agent-history", "--device", "synthetic-device",
                                         "--derived-data", str(root / "derived"), "--output", str(output),
                                         "--backend-port", "47031", "--username", "synthetic-reader"]), \
                        patch.object(MODULE.getpass, "getpass", return_value="synthetic-only"), \
                        patch.object(MODULE, "SessionInputServer", side_effect=input_server), \
                        patch.object(MODULE.Path, "home", return_value=root), \
                        patch.object(MODULE.subprocess, "run", side_effect=run), \
                        patch.object(MODULE, "agent_selection_restorer", side_effect=AssertionError("unexpected configuration access")), \
                        patch("sys.stdout", new_callable=io.StringIO) as stdout, self.assertRaises(SystemExit) as raised:
                    MODULE.main()
                self.assertEqual(raised.exception.code, 0 if expected_pass else 1)
                self.assertEqual(payloads[0]["agentSessionID"], self.session_id)
                self.assertEqual(payloads[0]["agentMessageID"], self.message_id)
                self.assertEqual(set(output.iterdir()), {output / "summary.json"})
                evidence = json.loads((output / "summary.json").read_text())
                self.assertEqual(evidence["testPassed"], expected_pass)
                self.assertNotIn("synthetic", (output / "summary.json").read_text())
                self.assertNotIn("synthetic", stdout.getvalue())
                self.assertFalse(any(path.exists() for path in raw_paths))
                self.assertFalse(any("export" in command for command in commands))

    def test_main_failed_preflight_writes_only_safe_counts_and_does_not_launch_ui(self):
        """没有可验收历史时留下准确失败计数，不启动模拟器或调用配置恢复器。"""
        self.rows = []
        with tempfile.TemporaryDirectory(prefix="agent-history-empty-", dir=TEST_TEMP_ROOT) as temp_dir:
            output = Path(temp_dir) / "evidence"
            with patch("sys.argv", [str(SPEC.origin), "--target", "agent-history", "--device", "synthetic-device",
                                     "--derived-data", temp_dir, "--output", str(output),
                                     "--backend-port", "47031", "--username", "synthetic-reader"]), \
                    patch.object(MODULE.getpass, "getpass", return_value="synthetic-only"), \
                    patch.object(MODULE.subprocess, "run") as run, \
                    patch.object(MODULE, "agent_selection_restorer") as restorer, \
                    patch("sys.stdout", new_callable=io.StringIO) as stdout, self.assertRaises(SystemExit) as raised:
                MODULE.main()
            self.assertIn("未启动 UI", str(raised.exception))
            run.assert_not_called()
            restorer.assert_not_called()
            evidence = json.loads((output / "summary.json").read_text())
            self.assertFalse(evidence["testPassed"])
            self.assertFalse(evidence["agentHistoryPreflight"]["verified"])
            self.assertNotIn("synthetic", stdout.getvalue())


class AgentEmptyLiveProbeTests(unittest.TestCase):
    """验证既有空会话的严格预检、只读复核和真实验收活动的安全销毁接线。"""

    def setUp(self):
        """准备带敏感形状字段的合成响应，任何非登录 POST 或业务写入立即失败。"""
        self.session_id = "synthetic/empty?private#中文"
        self.rows = [{"session_id": self.session_id, "title": "synthetic-private-title"}]
        self.detail = {"session_id": self.session_id, "is_processing": False, "messages": []}
        self.events = []
        self.envelope = None
        self.login = {"access_token": "synthetic-empty-token"}
        self.http_patch = patch.object(MODULE, "urlopen", side_effect=self.urlopen)
        self.http_patch.start()
        self.addCleanup(self.http_patch.stop)

    def urlopen(self, request, timeout):
        """仅以真实 Request 方法和编码路径回应允许的 GET；不提供伪造的写统计接口。"""
        target = urlsplit(request.full_url)
        self.assertEqual((target.scheme, target.hostname, target.port), ("http", "127.0.0.1", 47031))
        self.assertGreater(timeout, 0)
        path = target.path.removeprefix("/api/v1/")
        self.events.append((request.get_method(), path))
        if path == "login/access-token":
            self.assertEqual(request.get_method(), "POST")
            self.assertEqual(parse_qs(request.data.decode()), {
                "username": ["synthetic-reader"], "password": ["synthetic-only"],
            })
            value = self.login
        else:
            self.assertEqual(request.get_method(), "GET")
            self.assertIsNone(request.data)
            self.assertEqual(request.get_header("Authorization"), "Bearer synthetic-empty-token")
            if path == "message/agent/sessions":
                self.assertEqual(parse_qs(target.query), {"page": ["1"], "count": ["30"]})
                data = self.rows
            else:
                self.assertEqual(path, "message/agent/sessions/" + quote(self.session_id, safe=""))
                self.assertFalse(target.query or target.fragment)
                data = self.detail
            value = self.envelope if self.envelope is not None else {"success": True, "message": "", "data": data}
        return io.BytesIO(json.dumps(value).encode())

    @staticmethod
    def probe():
        """构造仅访问合成回环服务的预检，绝不从磁盘读取凭据。"""
        return MODULE.AgentEmptyLiveProbe("synthetic-reader", "synthetic-only", 47031)

    def test_existing_empty_false_session_is_read_only_and_rechecked_without_identity_leaks(self):
        """合法空会话只交付一次性身份，前后复读不变后清除令牌及原始数据引用。"""
        probe = self.probe()
        self.assertEqual(probe.prepare(), {"agentSessionID": self.session_id})
        self.assertIsNone(probe.username)
        self.assertIsNone(probe.password)
        report = probe.finish()
        self.assertTrue(report["verified"] and report["postflightVerified"])
        self.assertTrue(report["sessionUnchanged"] and report["sessionSetUnchanged"])
        self.assertFalse(report["businessWriteCountersAvailable"])
        self.assertEqual(report["probeBusinessWritesSent"], 0)
        detail_path = "message/agent/sessions/" + quote(self.session_id, safe="")
        self.assertEqual(self.events, [("POST", "login/access-token"), ("GET", "message/agent/sessions"),
                                       ("GET", detail_path), ("GET", detail_path), ("GET", "message/agent/sessions")])
        self.assertEqual(report["detailsRead"], 2)
        self.assertFalse(probe.headers)
        self.assertIsNone(probe.session_id)
        self.assertIsNone(probe.baseline)
        self.assertNotIn("synthetic", json.dumps(report))

    def test_wrong_processing_identity_messages_and_nonformal_envelopes_never_forge_idle(self):
        """false 字符串、0、缺字段、非空消息及外来身份均不能误当合法空闲。"""
        original = self.detail
        for fields in ({"is_processing": "false"}, {"is_processing": 0}, {"is_processing": None},
                       {"is_processing": True}, {"session_id": "synthetic-foreign"},
                       {"messages": None}, {"messages": {}}, {"messages": [None]}):
            with self.subTest(fields=fields):
                self.detail = {**original, **fields}
                probe = self.probe()
                with self.assertRaisesRegex(RuntimeError, "预检失败") as raised:
                    probe.prepare()
                self.assertNotIn("synthetic", str(raised.exception))
                self.assertFalse(probe.report["verified"])
                self.assertFalse(probe.headers)
                self.assertIsNone(probe.password)
        self.detail = original
        for self.envelope in ({"success": True, "data": self.rows}, {"success": 1, "message": "", "data": self.rows},
                              {"success": False, "message": "synthetic-private", "data": None}, self.detail):
            with self.subTest(envelope=self.envelope), self.assertRaises(RuntimeError):
                self.probe().prepare()

    def test_changed_target_or_directory_and_postflight_failures_do_not_count_as_unchanged(self):
        """UI 后目标被修改、目录新增或查询失败时报告失败，不回写恢复真实业务数据。"""
        for change in ("detail", "directory", "transport"):
            with self.subTest(change=change):
                self.rows = [{"session_id": self.session_id}]
                self.detail = {"session_id": self.session_id, "is_processing": False, "messages": []}
                probe = self.probe()
                probe.prepare()
                if change == "detail":
                    self.detail = {**self.detail, "title": "synthetic-new-title"}
                elif change == "directory":
                    self.rows = self.rows + [{"session_id": "synthetic-new-session"}]
                with patch.object(probe, "request", side_effect=OSError("synthetic-private")) if change == "transport" \
                        else patch.object(probe, "request", wraps=probe.request):
                    report = probe.finish()
                self.assertFalse(report["postflightVerified"])
                self.assertFalse(probe.headers)
                self.assertNotIn("synthetic", json.dumps(report))

    def test_invalid_directory_login_and_transport_fail_without_secret_details(self):
        """坏目录、重复身份、无令牌和带真实形状 URL 的异常均终止预检并销毁凭据。"""
        for rows in ([], {}, [None], [{"session_id": " "}], [self.rows[0], self.rows[0]]):
            self.rows = rows
            probe = self.probe()
            with self.assertRaises(RuntimeError):
                probe.prepare()
            self.assertFalse(probe.headers)
        self.login = {"access_token": ""}
        with self.assertRaises(RuntimeError):
            self.probe().prepare()
        probe = self.probe()
        with patch.object(MODULE, "urlopen", side_effect=HTTPError(
                "http://synthetic-private/session", 500, "synthetic-private-body", {}, None)), \
                self.assertRaises(RuntimeError) as raised:
            probe.prepare()
        self.assertNotIn("synthetic", str(raised.exception))
        self.assertIsNone(probe.password)

    def test_public_evidence_requires_ui_and_postflight_and_filters_private_unknown_fields(self):
        """通过、失败、跳过及状态变化均按实际计数判定，不公开身份、正文或错误活动。"""
        for returncode, passed, failed, skipped, postflight, observed in (
                (0, 1, 0, 0, True, True), (1, 0, 1, 0, True, True), (0, 0, 0, 1, True, True),
                (0, 1, 0, 0, False, True), (0, 1, 0, 0, True, False)):
            value = {"result": "Passed", "passedTests": passed, "failedTests": failed, "skippedTests": skipped,
                     "testFailures": [{"failureText": self.session_id}]}
            report = {**self.probe().report, "verified": True, "postflightVerified": postflight,
                      "uiDetailAccessLogAvailable": observed, "uiDetailGET200Observed": observed,
                      "uiDetailGET200Count": int(observed),
                      "session_id": self.session_id, "content": "synthetic-private"}
            evidence = MODULE.agent_empty_evidence(value, report, returncode)
            self.assertEqual(evidence["testPassed"], returncode == 0 and passed == 1 and failed == skipped == 0 and postflight and observed)
            self.assertNotIn("synthetic", json.dumps(evidence))

    def test_access_observation_counts_only_exact_ui_get200_before_its_own_postflight(self):
        """私有日志只统计预检后的准确目标 200，忽略其他路由、错误码和探针后读。"""
        with tempfile.TemporaryDirectory(prefix="agent-empty-access-", dir=TEST_TEMP_ROOT) as folder:
            log = Path(folder) / "private.log"
            route = "/api/v1/message/agent/sessions/" + quote(self.session_id, safe="")
            line = f'INFO: 127.0.0.1:1 - "GET {route} HTTP/1.1" 200 OK\n'
            log.write_text(line)
            probe = MODULE.AgentEmptyLiveProbe("synthetic-reader", "synthetic-only", 47031, log)
            with patch.object(MODULE, "EXTERNAL_TEMP_ROOT", Path(folder)):
                probe.prepare()
            self.assertTrue(probe.report["uiDetailAccessLogAvailable"])
            with log.open("a") as stream:
                stream.write(f'INFO: "GET {route}-other HTTP/1.1" 200 OK\n')
                stream.write(f'INFO: "GET {route} HTTP/1.1" 500 ERROR\n')
                stream.write(f'INFO: "POST {route} HTTP/1.1" 200 OK\n')
                stream.write(line)
            original = probe.request

            def postflight_request(path):
                """模拟探针后读也产生日志，证明它在 UI 计数快照之后。"""
                with log.open("a") as stream:
                    stream.write(line)
                return original(path)

            with patch.object(probe, "request", side_effect=postflight_request):
                report = probe.finish()
            self.assertEqual(report["uiDetailGET200Count"], 1)
            self.assertTrue(report["uiDetailGET200Observed"])
            self.assertNotIn("synthetic", json.dumps(report))
            self.assertIsNone(probe.access_log_path)

    def test_access_observation_reports_unavailable_or_zero_without_forging_ui_transport(self):
        """无 access、目录外日志、无 UI 新请求或日志被替换时不冒充真实详情读取。"""
        for change in ("no-access", "outside-root", "no-ui", "rotation"):
            with self.subTest(change=change), tempfile.TemporaryDirectory(
                    prefix="agent-empty-access-", dir=TEST_TEMP_ROOT) as folder:
                log = Path(folder) / "private.log"
                route = "/api/v1/message/agent/sessions/" + quote(self.session_id, safe="")
                log.write_text('backend startup only\n' if change == "no-access"
                               else f'INFO: "GET {route} HTTP/1.1" 200 OK\n')
                probe = MODULE.AgentEmptyLiveProbe("synthetic-reader", "synthetic-only", 47031, log)
                allowed_root = Path(folder) / "allowed" if change == "outside-root" else Path(folder)
                allowed_root.mkdir(exist_ok=True)
                with patch.object(MODULE, "EXTERNAL_TEMP_ROOT", allowed_root):
                    probe.prepare()
                if change == "outside-root":
                    with log.open("a") as stream:
                        stream.write(f'INFO: "GET {route} HTTP/1.1" 200 OK\n')
                if change == "rotation":
                    log.rename(log.with_suffix(".old"))
                    log.write_text(f'INFO: "GET {route} HTTP/1.1" 200 OK\n')
                report = probe.finish()
                self.assertEqual(report["uiDetailAccessLogAvailable"], change == "no-ui")
                self.assertFalse(report["uiDetailGET200Observed"])
                self.assertEqual(report["uiDetailGET200Count"], 0)
                value = {"result": "Passed", "passedTests": 1, "failedTests": 0, "skippedTests": 0}
                self.assertFalse(MODULE.agent_empty_evidence(value, report, 0)["testPassed"])

    def test_main_empty_target_rechecks_after_ui_and_destroys_raw_activities_for_every_outcome(self):
        """合成运行真实主流程接线，UI 成败或后读变化都只留安全摘要并销毁原始登录结果。"""
        for returncode, passed, failed, skipped, changed, observed in (
                (0, 1, 0, 0, False, True), (1, 0, 1, 0, False, True), (0, 0, 0, 1, False, True),
                (0, 1, 0, 0, True, True), (0, 1, 0, 0, False, False)):
            with self.subTest(returncode=returncode, skipped=skipped, changed=changed, observed=observed), tempfile.TemporaryDirectory(
                    prefix="agent-empty-live-", dir=TEST_TEMP_ROOT) as folder:
                root = Path(folder)
                products = root / "derived/Build/Products"
                products.mkdir(parents=True)
                (products / "Synthetic.xctestrun").write_text("synthetic")
                output = root / "Library/Caches/MoviePilotSimulator/evidence"
                output.parent.mkdir(parents=True)
                self.detail = {"session_id": self.session_id, "is_processing": False, "messages": []}
                log = root / "private.log"
                route = "/api/v1/message/agent/sessions/" + quote(self.session_id, safe="")
                line = f'INFO: "GET {route} HTTP/1.1" 200 OK\n'
                log.write_text(line)
                payloads, raw_paths, commands = [], [], []
                original_server = MODULE.SessionInputServer

                def input_server(payload):
                    """仅在测试内存捕获输入，确认不传消息 ID、令牌或替身历史正文。"""
                    payloads.append(dict(payload))
                    return original_server(payload)

                def run(command, **kwargs):
                    """只模拟原生测试和结果工具，禁止真实构建、模拟器操作或私有附件导出。"""
                    commands.append(command)
                    if command[0] == "xcodebuild":
                        self.assertIn("-only-testing:MoviePilotUITests/NativeV2EntryTests/"
                                      "testLiveBackendAgentEmptyHistoryConfirmsIdle", command)
                        raw = Path(command[command.index("-resultBundlePath") + 1])
                        raw.mkdir()
                        (raw / "private-activity.txt").write_text(self.session_id)
                        raw_paths.append(raw)
                        if changed:
                            self.detail = {**self.detail, "title": "synthetic-changed-title"}
                        if observed:
                            with log.open("a") as stream:
                                stream.write(line)
                        return MODULE.subprocess.CompletedProcess(command, returncode, stdout=b"synthetic-only")
                    if "summary" in command:
                        return MODULE.subprocess.CompletedProcess(command, 0, stdout=json.dumps({
                            "result": "Passed" if returncode == 0 else "Failed", "passedTests": passed,
                            "failedTests": failed, "skippedTests": skipped,
                            "testFailures": [{"failureText": self.session_id}]}))
                    if "tests" in command:
                        return MODULE.subprocess.CompletedProcess(command, 0, stdout='{"testNodes":[]}')
                    self.assertEqual(command[:3], ["xcrun", "simctl", "terminate"])
                    return MODULE.subprocess.CompletedProcess(command, 0)

                with patch("sys.argv", [str(SPEC.origin), "--target", "agent-empty", "--device", "synthetic-device",
                                         "--derived-data", str(root / "derived"), "--output", str(output),
                                         "--backend-port", "47031", "--username", "synthetic-reader",
                                         "--agent-access-log", str(log)]), \
                        patch.object(MODULE.getpass, "getpass", return_value="synthetic-only"), \
                        patch.object(MODULE, "SessionInputServer", side_effect=input_server), \
                        patch.object(MODULE.Path, "home", return_value=root), \
                        patch.object(MODULE, "EXTERNAL_TEMP_ROOT", root), \
                        patch.object(MODULE.subprocess, "run", side_effect=run), \
                        patch.object(MODULE, "agent_selection_restorer", side_effect=AssertionError("unexpected write")), \
                        patch("sys.stdout", new_callable=io.StringIO) as stdout, self.assertRaises(SystemExit) as raised:
                    MODULE.main()
                expected_pass = returncode == 0 and passed == 1 and failed == skipped == 0 and not changed and observed
                self.assertEqual(raised.exception.code, 0 if expected_pass else 1)
                self.assertEqual(payloads[0]["agentSessionID"], self.session_id)
                self.assertNotIn("agentMessageID", payloads[0])
                self.assertEqual(set(output.iterdir()), {output / "summary.json"})
                evidence = json.loads((output / "summary.json").read_text())
                self.assertEqual(evidence["testPassed"], expected_pass)
                self.assertNotIn("synthetic", stdout.getvalue())
                self.assertNotIn("synthetic", (output / "summary.json").read_text())
                self.assertFalse(any(path.exists() for path in raw_paths))
                self.assertFalse(any("export" in command for command in commands))

    def test_main_preflight_failure_does_not_start_ui_or_write_private_input(self):
        """没有既有空闲空会话时只留失败摘要，不能创建数据来满足验收前提。"""
        self.rows = []
        with tempfile.TemporaryDirectory(prefix="agent-empty-no-target-", dir=TEST_TEMP_ROOT) as folder:
            output = Path(folder) / "evidence"
            with patch("sys.argv", [str(SPEC.origin), "--target", "agent-empty", "--device", "synthetic-device",
                                     "--derived-data", folder, "--output", str(output), "--backend-port", "47031",
                                     "--username", "synthetic-reader"]), \
                    patch.object(MODULE.getpass, "getpass", return_value="synthetic-only"), \
                    patch.object(MODULE.subprocess, "run") as run, \
                    patch("sys.stdout", new_callable=io.StringIO) as stdout, self.assertRaises(SystemExit):
                MODULE.main()
            run.assert_not_called()
            evidence = json.loads((output / "summary.json").read_text())
            self.assertFalse(evidence["testPassed"])
            self.assertFalse(evidence["agentEmptyPreflight"]["verified"])
            self.assertNotIn("synthetic", stdout.getvalue())

    def test_main_staging_failure_clears_retained_probe_identity_without_postflight_or_ui(self):
        """缺失测试 Runner 时释放预检保留的身份，不留下带凭据通道或请求清理性业务写入。"""
        with tempfile.TemporaryDirectory(prefix="agent-empty-no-products-", dir=TEST_TEMP_ROOT) as folder:
            root = Path(folder)
            (root / "derived/Build/Products").mkdir(parents=True)
            probe = self.probe()
            with patch("sys.argv", [str(SPEC.origin), "--target", "agent-empty", "--device", "synthetic-device",
                                     "--derived-data", str(root / "derived"), "--output", str(root / "evidence"),
                                     "--backend-port", "47031", "--username", "synthetic-reader"]), \
                    patch.object(MODULE.getpass, "getpass", return_value="synthetic-only"), \
                    patch.object(MODULE, "AgentEmptyLiveProbe", return_value=probe), \
                    patch.object(MODULE.subprocess, "run") as run, self.assertRaisesRegex(RuntimeError, "唯一"):
                MODULE.main()
            run.assert_not_called()
            self.assertFalse(probe.headers)
            self.assertIsNone(probe.session_id)
            self.assertFalse(probe.report["postflightVerified"])
            self.assertFalse((root / "evidence/summary.json").exists())


class WorkflowLiveProbeTests(unittest.TestCase):
    """内存服务验证临时工作流的唯一身份、读后校验与失败清理，不使用真实凭据。"""

    def setUp(self):
        """隔离合成工作流和临时报告，只替换被测模块的网络边界。"""
        self.folder = tempfile.TemporaryDirectory(prefix="workflow-live-probe-", dir=TEST_TEMP_ROOT)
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
                prefix="native-live-retry-", dir=TEST_TEMP_ROOT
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
            prefix="native-live-exhaustion-", dir=TEST_TEMP_ROOT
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
