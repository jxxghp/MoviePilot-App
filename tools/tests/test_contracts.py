"""验证共享合同门禁能拒绝漂移、失效引用和被破坏的独立预期。"""

from __future__ import annotations

import importlib.util
import json
import os
import shutil
import tempfile
import unittest
from pathlib import Path

from jsonschema.exceptions import ValidationError
from referencing.exceptions import Unresolvable

ROOT = Path(__file__).resolve().parents[2]


def load_tool(name: str, filename: str):
    """加载实际生产校验 / 同步脚本，回归不复制其判定实现。"""
    spec = importlib.util.spec_from_file_location(name, ROOT / "tools" / filename)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


CHECK = load_tool("check_contracts", "check-contracts.py")
SYNC = load_tool("sync_contract_fixtures", "sync-contract-fixtures.py")


class ContractGateTests(unittest.TestCase):
    """以独立反例和变异文件证明 Schema、注册表和期望受门禁约束。"""

    def setUp(self):
        """只复制轻量合同目录，在外置任务目录内隔离变异，不修改共享工作区。"""
        external = Path("/Volumes/DISK/TmpBuild")
        temp_root = external if external.is_dir() else Path(os.environ.get("RUNNER_TEMP", tempfile.gettempdir()))
        self.temporary = tempfile.TemporaryDirectory(prefix="moviepilot-contract-test-", dir=temp_root)
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        for folder in ("shared/contracts", "shared/fixtures/contracts"):
            shutil.copytree(ROOT / folder, self.root / folder)

    def mutate(self, relative: str, transform) -> None:
        """对单个合成副本施加坏输入，保留其余基线作为门禁对照。"""
        path = self.root / relative
        document = json.loads(path.read_text(encoding="utf-8"))
        transform(document)
        path.write_text(json.dumps(document, ensure_ascii=False), encoding="utf-8")

    def test_all_contracts_and_independent_expectations_are_valid(self):
        """真实 SSOT 的全部正反例、序列和注册项均执行标准校验器。"""
        report = CHECK.check_contracts(ROOT)
        self.assertEqual(report["methods"], 37)
        self.assertEqual(report["events"], 13)
        self.assertGreaterEqual(report["cases"], 230)
        self.assertGreaterEqual(report["sequences"], 6)

    def mutate_history_sequence(self, identity: str, transform) -> None:
        """定位独立 v2 黄金序列，只对外置副本修改预期或输入。"""
        def update(document):
            """保持其它验收目标原样，避免删除整域掩盖单个回归。"""
            transform(next(item for item in document["sequences"] if item["id"] == identity))

        self.mutate("shared/fixtures/contracts/agent-conversation-v2.json", update)

    def test_history_capability_stays_disabled_and_implementation_pending(self):
        """共享黄金不能先宣称完整支持或平台已完成，仅允许待执行目标。"""
        for change in ({"capabilities": {"history_versions": [2]}}, {"implementation_status": "passed"}):
            with self.subTest(change=change):
                path = self.root / "shared/fixtures/contracts/agent-conversation-v2.json"
                original = path.read_bytes()
                self.mutate(path.relative_to(self.root).as_posix(), lambda doc: doc.update(change))
                try:
                    with self.assertRaises(ValidationError):
                        CHECK.check_contracts(self.root)
                finally:
                    path.write_bytes(original)

    def test_history_key_negative_case_cannot_disappear(self):
        """不能删掉未来提交回执反例后依靠其它正例或用例数通过。"""
        self.mutate("shared/fixtures/contracts/agent-conversation-v2.json",
                    lambda doc: doc.update(cases=[item for item in doc["cases"]
                                                  if item["id"] != "agent-v2-history-commit-newer-than-snapshot"]))
        with self.assertRaisesRegex(ValueError, "缺少 v2 关键正反例"):
            CHECK.check_contracts(self.root)

    def test_history_pending_false_sequence_cannot_disappear(self):
        """false 且非空旧历史是独立目标，不能被 true 或空历史替代。"""
        self.mutate("shared/fixtures/contracts/agent-conversation-v2.json",
                    lambda doc: doc.update(sequences=[item for item in doc["sequences"]
                                                      if item["id"] != "agent-v2-pending-nonempty-false"]))
        with self.assertRaisesRegex(ValueError, "缺少关键动作序列：agent-history-v2"):
            CHECK.check_contracts(self.root)

    def test_history_unconfirmed_turn_cannot_be_retired_by_false(self):
        """GET 的 processing=false 不是提交证据，独立预期不能偷偷销项。"""
        self.mutate_history_sequence("agent-v2-pending-nonempty-false",
                                     lambda seq: seq["actions"][0]["expected"].update(pending_client_turn_ids=[]))
        with self.assertRaisesRegex(ValueError, "未提交输入不能退役"):
            CHECK.check_contracts(self.root)

    def test_history_partial_reply_cannot_disappear_from_expectation(self):
        """仅保留用户输入仍不够，未确认的部分助手正文也受保护。"""
        self.mutate_history_sequence("agent-v2-pending-nonempty-true",
                                     lambda seq: seq["actions"][0]["expected"]["messages"].pop())
        with self.assertRaisesRegex(ValueError, "未确认输入或部分回复预期丢失"):
            CHECK.check_contracts(self.root)

    def test_history_authoritative_update_cannot_be_ignored_to_keep_pending(self):
        """不能通过忽略所有 GET 保住本地尾部，已保存历史的新内容仍必须应用。"""
        self.mutate_history_sequence("agent-v2-pending-nonempty-false",
                                     lambda seq: seq["actions"][0]["expected"]["messages"][0]["message"].update(content="先前历史"))
        with self.assertRaisesRegex(ValueError, "完整权威顺序和空值"):
            CHECK.check_contracts(self.root)

    def test_history_requested_receipt_omission_fails_gate(self):
        """请求回执集合中的任何 ID 都必须有明确状态，不能只返回最近几条。"""
        self.mutate_history_sequence("agent-v2-same-text-distinct-turns",
                                     lambda seq: seq["actions"][0]["value"]["history_meta"]["turn_receipts"].pop())
        with self.assertRaisesRegex(ValueError, "指定回执必须完整覆盖请求集合"):
            CHECK.check_contracts(self.root)

    def test_history_shared_selection_requires_distinct_commits(self):
        """复用选择回显必须来自不同版本的提交。"""
        self.mutate_history_sequence("agent-v2-choice-follow-up-receipts",
                                     lambda seq: seq["actions"][0]["value"]["history_meta"]["turn_receipts"][0].update(commit_revision="14"))
        with self.assertRaisesRegex(ValueError, "同一提交内消息归属重复"):
            CHECK.check_contracts(self.root)

    def test_history_reordered_receipts_rejected(self):
        """完整但顺序错误的选择和续流回执不能互换。"""
        self.mutate_history_sequence("agent-v2-choice-follow-up-receipts",
                                     lambda seq: seq["actions"][0]["value"]["history_meta"]["turn_receipts"].reverse())
        with self.assertRaisesRegex(ValueError, "指定回执必须完整覆盖请求集合"):
            CHECK.check_contracts(self.root)

    def test_history_future_commit_is_not_a_consistent_snapshot(self):
        """形状正确的回执也不能来自比消息更晚的事务版本。"""
        self.mutate_history_sequence("agent-v2-done-before-commit",
                                     lambda seq: seq["actions"][1]["value"]["history_meta"]["turn_receipts"][0].update(commit_revision="13"))
        with self.assertRaisesRegex(ValueError, "提交回执晚于展示快照"):
            CHECK.check_contracts(self.root)

    def test_history_versions_require_native_integer_tokens(self):
        """JSON Schema 数学整数的 2.0 不能绕过 v2 DTO 的原生整数约束。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        fixture = CHECK.load_json(ROOT / "shared/fixtures/contracts/agent-conversation-v2.json")
        cases = {case["id"]: case for case in fixture["cases"]}
        for name in ("history-float-version", "capability-float-version"):
            with self.subTest(name=name):
                case = cases[f"agent-v2-{name}"]
                self.assertTrue(CHECK.validator_for(case["schema"], schemas, registry).is_valid(case["instance"]))
                self.assertRegex(";".join(CHECK.case_errors(case, schemas, registry)), "原生整数")
        self.assertTrue(CHECK.case_errors(cases["agent-v2-history-boolean-version"], schemas, registry))

    def test_history_unbounded_revisions_keep_exact_snapshot_order(self):
        """超过 Python 整数转换位数上限的合法串仍按长度和字典序精确判断。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        fixture = CHECK.load_json(ROOT / "shared/fixtures/contracts/agent-conversation-v2.json")
        cases = {case["id"]: case for case in fixture["cases"]}
        for name in ("revision-valid-unbounded", "history-unbounded-revision", "turn-unbounded-revision"):
            with self.subTest(name=name):
                self.assertFalse(CHECK.case_errors(cases[f"agent-v2-{name}"], schemas, registry))
        self.assertRegex(";".join(CHECK.case_errors(cases["agent-v2-history-unbounded-future-revision"], schemas, registry)),
                         "提交回执晚于展示快照")
        self.assertLess(CHECK.revision_order("9" * 5000), CHECK.revision_order("1" + "0" * 5000))
        self.assertLess(CHECK.revision_order("8" + "9" * 4999), CHECK.revision_order("9" * 5000))

    def test_history_recovery_accepts_unbounded_revision_order(self):
        """恢复预期的过期判断也不能把超长十进制串转成 Python 整数。"""
        fixture = CHECK.load_json(ROOT / "shared/fixtures/contracts/agent-conversation-v2.json")
        sequence = next(item for item in fixture["sequences"] if item["id"] == "agent-v2-stale-revision")
        for current, older in (("9" * 5000, "8" + "9" * 4999), ("1" + "0" * 5000, "9" * 5000)):
            with self.subTest(current_length=len(current), older_length=len(older)):
                sequence["initial"]["display_revision"] = current
                sequence["actions"][0]["value"]["history_meta"]["display_revision"] = older
                sequence["actions"][0]["expected"]["display_revision"] = current
                CHECK.check_recovery_sequence(sequence)

    def test_history_stale_snapshot_cannot_change_the_visible_branch(self):
        """旧 revision 的响应必须整体忽略，不按时间或文字局部覆盖。"""
        self.mutate_history_sequence("agent-v2-stale-revision",
                                     lambda seq: seq["actions"][0]["expected"].update(display_revision="11"))
        with self.assertRaisesRegex(ValueError, "冲突或过期快照必须原子保留"):
            CHECK.check_contracts(self.root)

    def test_history_same_revision_conflict_cannot_be_relabelled_as_applied(self):
        """不能改预期标签把同 revision 的不同正文伪装成一次合法刷新。"""
        self.mutate_history_sequence("agent-v2-same-revision-conflict",
                                     lambda seq: seq["actions"][0]["expected"].update(outcome="applied", feedback_code="none"))
        with self.assertRaisesRegex(ValueError, "同版本冲突预期"):
            CHECK.check_contracts(self.root)

    def test_history_epoch_change_does_not_switch_pending_branch(self):
        """删除重建后的 epoch 不能自动采用并遗弃原分支。"""
        self.mutate_history_sequence("agent-v2-epoch-conflict",
                                     lambda seq: seq["actions"][0]["expected"].update(display_epoch="00000000-0000-4000-8000-000000000099"))
        with self.assertRaisesRegex(ValueError, "不得自动切换实例"):
            CHECK.check_contracts(self.root)

    def test_history_snapshot_and_committed_turn_keep_ui_identity(self):
        """已确认 turn 的服务端 ID 关联后仍需保留原本地 UI 身份。"""
        self.mutate_history_sequence("agent-v2-done-before-commit",
                                     lambda seq: seq["actions"][1]["expected"]["messages"][1].update(ui_id="new-ui"))
        with self.assertRaisesRegex(ValueError, "按映射保留 UI 身份"):
            CHECK.check_contracts(self.root)

    def test_history_automatic_post_and_put_are_forbidden_in_expectations(self):
        """恢复序列不能包含自动重执行业务或完整快照回写。"""
        for field in ("automatic_post_count", "automatic_put_count"):
            with self.subTest(field=field):
                path = self.root / "shared/fixtures/contracts/agent-conversation-v2.json"
                original = path.read_bytes()
                self.mutate_history_sequence("agent-v2-unknown-receipt",
                                             lambda seq: seq["actions"][0]["expected"].update({field: 1}))
                try:
                    with self.assertRaises(ValidationError):
                        CHECK.check_contracts(self.root)
                finally:
                    path.write_bytes(original)

    def test_history_v1_shape_and_v2_ack_are_separate_contracts(self):
        """v1 不泄露 metadata，v2 也不接受缺少响应确认头的成功外形。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        fixture = CHECK.load_json(ROOT / "shared/fixtures/contracts/agent-conversation-v2.json")
        by_id = {case["id"]: case for case in fixture["cases"]}
        for name in ("v1-reject-v2-history", "v1-reject-v2-start", "history-exchange-missing-ack",
                     "history-exchange-missing-request", "history-exchange-omitted-requested-turn"):
            with self.subTest(name=name):
                self.assertTrue(CHECK.case_errors(by_id[f"agent-v2-{name}"], schemas, registry))

    def test_history_v2_fixture_is_synced_as_an_independent_test_resource(self):
        """三端测试资源获得独立 v2 文件，现 v1 fixture 字节不变且不进入正式应用。"""
        SYNC.sync_contract_fixtures(self.root)
        for target in SYNC.TARGETS:
            for filename in ("agent-conversation.json", "agent-conversation-v2.json"):
                with self.subTest(target=target, filename=filename):
                    self.assertEqual((self.root / target / filename).read_bytes(),
                                     (ROOT / "shared/fixtures/contracts" / filename).read_bytes())

    def test_missing_registered_method_fails_gate(self):
        """在注册表漏掉一项时失败，避免新增接口没有参数 / 结果合同。"""
        self.mutate("shared/contracts/plugin-device-v1.schema.json",
                    lambda doc: doc["x-methods"].pop("device.share"))
        with self.assertRaisesRegex(ValueError, "方法覆盖漂移"):
            CHECK.check_contracts(self.root)

    def test_unexercised_broken_reference_fails_gate(self):
        """未被正例碰到的定义也必须解析，禁止死角中的失效引用。"""
        self.mutate("shared/contracts/plugin-device-v1.schema.json",
                    lambda doc: doc["$defs"].update(Unused={"$ref": "#/$defs/DoesNotExist"}))
        with self.assertRaises(Unresolvable):
            CHECK.check_contracts(self.root)

    def test_method_registry_must_point_to_executed_schema(self):
        """注册表引用与实际入口脱节时失败，避免只校验旁路辅助定义。"""
        self.mutate("shared/contracts/plugin-device-v1.schema.json",
                    lambda doc: doc["x-methods"]["device.share"].update(request={"$ref": "#/$defs/Empty"}))
        with self.assertRaisesRegex(ValueError, "实际验证入口脱节"):
            CHECK.check_contracts(self.root)

    def test_remote_reference_is_rejected_without_network(self):
        """引用只来自本地注册表，不能为校验隐式下载远端 Schema。"""
        self.mutate("shared/contracts/plugin-device-v1.schema.json",
                    lambda doc: doc["$defs"].update(Unused={"$ref": "https://example.invalid/schema.json"}))
        with self.assertRaises(Unresolvable):
            CHECK.check_contracts(self.root)

    def test_inverted_independent_expectation_fails_gate(self):
        """改坏黄金预期会失败，不能由实现输出覆盖答案后仍算通过。"""
        self.mutate("shared/fixtures/contracts/bridge-envelope.json",
                    lambda doc: doc["cases"][0].update(valid=False))
        with self.assertRaisesRegex(ValueError, "预期不符"):
            CHECK.check_contracts(self.root)

    def test_duplicate_fixture_id_across_files_fails_gate(self):
        """跨文件 ID 冲突也拒绝，确保平台按 ID 加载不会静默覆盖。"""
        self.mutate("shared/fixtures/contracts/settings-outcomes.json",
                    lambda doc: doc["cases"][0].update(id="agent-event-start"))
        with self.assertRaisesRegex(ValueError, "夹具 ID 重复"):
            CHECK.check_contracts(self.root)

    def test_missing_per_method_negative_case_fails_gate(self):
        """删除某方法反例后必须失败，保证不能仅覆盖快乐路径。"""
        self.mutate("shared/fixtures/contracts/device.json",
                    lambda doc: doc.update(cases=[case for case in doc["cases"]
                                                  if case["id"] != "request-unknown-device.info"]))
        with self.assertRaisesRegex(ValueError, "方法缺少正反例"):
            CHECK.check_contracts(self.root)

    def test_sequence_requires_independent_expected_state(self):
        """动作序列没有独立 expected 时不能当作回归输入入库。"""
        self.mutate("shared/fixtures/contracts/agent-conversation.json",
                    lambda doc: doc["sequences"][0].pop("expected"))
        with self.assertRaises(ValidationError):
            CHECK.check_contracts(self.root)

    def test_duplicate_json_key_is_rejected(self):
        """JSON 重复键不能被不同平台最后覆盖或首次读取成不同结果。"""
        path = self.root / "duplicate.json"
        path.write_text('{"ok": true, "ok": false}', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "重复 JSON 键"):
            CHECK.load_json(path)

    def test_non_finite_json_constants_are_rejected(self):
        """NaN 和正负无穷常量必须拒绝，不能通过 Python 宽松解码进入共享夹具。"""
        for constant in ("NaN", "Infinity", "-Infinity"):
            with self.subTest(constant=constant):
                path = self.root / "non-standard-number.json"
                path.write_text('{"value": ' + constant + '}', encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "非标准 JSON 数字常量"):
                    CHECK.load_json(path)

    def test_exponent_overflow_is_rejected_but_finite_numbers_remain_legal(self):
        """指数溢出不能绕过常量检查；有限浮点值和普通整数仍按标准读取。"""
        path = self.root / "number.json"
        for number in ("1e309", "-1e309"):
            with self.subTest(number=number):
                path.write_text('{"value": ' + number + '}', encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "超出有限浮点范围"):
                    CHECK.load_json(path)
        for number in ("1e308", "-1e308", "1.25", "42", "0"):
            with self.subTest(number=number):
                path.write_text('{"value": ' + number + '}', encoding="utf-8")
                self.assertEqual(CHECK.load_json(path)["value"], json.loads(number))

    def test_each_domain_requires_action_sequences(self):
        """删光任一业务域的序列不能借其它业务域仍有序列继续通过门禁。"""
        for filename, domain in (("agent-conversation.json", "agent"),
                                 ("settings-outcomes.json", "settings"), ("device.json", "device")):
            with self.subTest(domain=domain):
                path = self.root / "shared/fixtures/contracts" / filename
                original = path.read_bytes()
                self.mutate(f"shared/fixtures/contracts/{filename}", lambda doc: doc.update(sequences=[]))
                try:
                    with self.assertRaisesRegex(ValueError, f"缺少业务域动作序列：{domain}"):
                        CHECK.check_contracts(self.root)
                finally:
                    path.write_bytes(original)

    def test_critical_sequence_cannot_be_replaced_by_other_count(self):
        """单个关键验收目标删除后也失败，不只检查各域非空或序列总数。"""
        self.mutate("shared/fixtures/contracts/agent-conversation.json",
                    lambda doc: doc.update(sequences=[item for item in doc["sequences"]
                                                      if item["id"] != "agent-callback-replay"]))
        with self.assertRaisesRegex(ValueError, "缺少关键动作序列：agent"):
            CHECK.check_contracts(self.root)

    def test_partial_support_and_runtime_permission_are_distinct(self):
        """暂未授权不能冒充平台永久不支持，二者在详细能力报告独立表示。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        validator = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/FeatureReport", schemas, registry)
        self.assertTrue(validator.is_valid({"support": "partial", "permission": "denied",
                                           "parameters": {"text": "supported", "base64": "unsupported"},
                                           "resultObservation": "opened", "limitations": ["SHARE_COMPLETION_UNOBSERVABLE"]}))
        self.assertFalse(validator.is_valid({"support": "denied", "parameters": {}, "limitations": []}))

    def test_binary_size_metadata_does_not_imply_base64_limit(self):
        """不返回 Base64 可报告大文件；携带字节时不能以截断换取成功。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        validator = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/PickedFile", schemas, registry)
        metadata = {"name": "fixture.bin", "mimeType": "application/octet-stream", "sizeBytes": 33554432}
        self.assertTrue(validator.is_valid(metadata))
        self.assertFalse(validator.is_valid({**metadata, "base64": "YWJj"}))

    def test_notification_mechanism_and_persistence_must_agree(self):
        """系统托管和进程队列的持久性必须与 SDK 联合类型一致，不能只约束其中一个方向。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        validator = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/Result", schemas, registry)
        for mechanism, persistent in (("system", True), ("process", False)):
            with self.subTest(mechanism=mechanism):
                result = {"scheduled": True, "id": "fixture-notice", "mechanism": mechanism,
                          "persistent": persistent}
                self.assertTrue(validator.is_valid({"method": "device.notify", "result": result}))
                self.assertFalse(validator.is_valid({"method": "device.notify",
                                                     "result": {**result, "persistent": not persistent}}))

    def test_picker_empty_success_and_invalid_options_are_rejected(self):
        """选择器成功必须有文件，数量边界与严格 accept 语法在共享合同先行冻结。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        result = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/PickResult", schemas, registry)
        self.assertFalse(result.is_valid({"cancelled": False, "files": []}))
        self.assertTrue(result.is_valid({"cancelled": True, "files": []}))
        media = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/device_pickMediaRequest", schemas, registry)
        for value in (0, 21, 1.5, True, "2"):
            with self.subTest(maxCount=value):
                self.assertFalse(media.is_valid({"maxCount": value}))
        for value in (1, 20):
            self.assertTrue(media.is_valid({"maxCount": value}))
        files = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/device_pickFileRequest", schemas, registry)
        for value in ("application/pdf", " Image/PNG ", "image/*", "*/*", ".PDF", ".tar.gz"):
            with self.subTest(accept=value):
                self.assertTrue(files.is_valid({"accept": [value]}))
        for value in ("", " ", "pdf", "*/pdf", "image/*+xml", "text/plain;charset=utf-8", ".", ".p df", 1):
            with self.subTest(accept=value):
                self.assertFalse(files.is_valid({"accept": [value]}))
        self.assertTrue(files.is_valid({"accept": []}))
        self.assertFalse(files.is_valid({"maxCount": 2}))

    def test_each_platform_picker_golden_cannot_disappear(self):
        """删除任一端的读取失败黄金序列必须失败，不能靠其它端或快乐路径凑数量。"""
        for platform in ("ios", "android", "harmony"):
            with self.subTest(platform=platform):
                fixture = self.root / "shared/fixtures/contracts/device.json"
                original = fixture.read_bytes()
                missing = f"device-picker-partial-read-{platform}"
                self.mutate("shared/fixtures/contracts/device.json",
                            lambda doc: doc.update(sequences=[item for item in doc["sequences"]
                                                              if item["id"] != missing]))
                try:
                    with self.assertRaisesRegex(ValueError, "缺少关键动作序列：device"):
                        CHECK.check_contracts(self.root)
                finally:
                    fixture.write_bytes(original)

    def test_transport_identifier_cannot_hide_final_newline(self):
        """正则的终行锚不能放过尾换行，三端 requestId 必须逐字符满足可打印 ASCII。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        identifier = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/Identifier", schemas, registry)
        for value in ("request-1\n", "request\r", "request\u2028", "a b", "中文", "a" * 129):
            with self.subTest(value=repr(value)):
                self.assertFalse(identifier.is_valid(value))
        self.assertTrue(identifier.is_valid("!~"))
        self.assertTrue(identifier.is_valid("a" * 128))

    def test_scanner_prompt_formats_and_cancel_are_strict(self):
        """扫码提示按码点计数，原生数字 / 私有格式与伪装取消不能成为合法结果。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        request = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/device_scanCodeRequest", schemas, registry)
        result = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/device_scanCodeResult", schemas, registry)
        self.assertTrue(request.is_valid({}))
        self.assertTrue(request.is_valid({"prompt": "😀" * 200}))
        for value in ("", " \n\t", "\u0085\ufeff", "😀" * 201, None, 1, True):
            with self.subTest(prompt=repr(value)):
                self.assertFalse(request.is_valid({"prompt": value}))
        self.assertFalse(request.is_valid({"prompt": "合成扫码", "unknown": True}))
        self.assertTrue(result.is_valid({"cancelled": True}))
        self.assertFalse(result.is_valid({"cancelled": True, "value": "隐藏错误"}))
        for value, scan_format in (("", "QR_CODE"), ("abc", "11"), ("abc", "org.iso.QRCode")):
            with self.subTest(value=value, scan_format=scan_format):
                self.assertFalse(result.is_valid({"cancelled": False, "value": value, "format": scan_format}))
        self.assertTrue(result.is_valid({"cancelled": False, "value": "001234567890", "format": "CODE_128"}))

    def test_scanner_capabilities_distinguish_conditional_formats(self):
        """八格式报告独立于请求参数与权限；旧能力报告仍兼容，不允许未知格式或状态。"""
        schemas, registry = CHECK.load_schemas(ROOT)
        feature = CHECK.validator_for("plugin-device-v1.schema.json#/$defs/FeatureReport", schemas, registry)
        legacy = {"support": "partial", "parameters": {"prompt": "supported"},
                  "permission": "undetermined", "limitations": ["FORMATS_NOT_PROBED"]}
        self.assertTrue(feature.is_valid(legacy))
        formats = {name: "conditional" for name in
                   ("QR_CODE", "EAN_8", "EAN_13", "CODE_128", "CODE_39", "PDF_417", "AZTEC", "DATA_MATRIX")}
        self.assertTrue(feature.is_valid({**legacy, "formats": formats}))
        self.assertFalse(feature.is_valid({**legacy, "formats": {**formats, "11": "supported"}}))
        self.assertFalse(feature.is_valid({**legacy, "formats": {**formats, "QR_CODE": "maybe"}}))
        self.assertFalse(feature.is_valid({**legacy, "formats": {"QR_CODE": "conditional"}}))

    def test_each_platform_scanner_failure_golden_cannot_disappear(self):
        """任一端的扫码运行失败序列缺失均失败，不能由其他端或取消用例替代。"""
        for platform in ("ios", "android", "harmony"):
            with self.subTest(platform=platform):
                fixture = self.root / "shared/fixtures/contracts/device.json"
                original = fixture.read_bytes()
                missing = f"device-scan-runtime-failure-{platform}"
                self.mutate("shared/fixtures/contracts/device.json",
                            lambda doc: doc.update(sequences=[item for item in doc["sequences"]
                                                              if item["id"] != missing]))
                try:
                    with self.assertRaisesRegex(ValueError, "缺少关键动作序列：device"):
                        CHECK.check_contracts(self.root)
                finally:
                    fixture.write_bytes(original)

    def test_deterministic_fixture_sync_detects_drift_read_only(self):
        """实际同步器按字节复制，检查模式仅报告差异并处理过时受管夹具。"""
        initial = SYNC.sync_contract_fixtures(self.root, check=True)
        expected = {f"{target}/{name}" for target in SYNC.TARGETS for name in (
            "agent-conversation.json", "agent-conversation-v2.json", "bridge-envelope.json",
            "device.json", "settings-outcomes.json",
        )}
        self.assertEqual(set(initial), expected)
        SYNC.sync_contract_fixtures(self.root)
        self.assertEqual(SYNC.sync_contract_fixtures(self.root, check=True), [])
        target = self.root / SYNC.TARGETS[0] / "device.json"
        target.write_bytes(b"broken")
        stale = target.with_name("obsolete.json")
        stale.write_bytes(b"{}")
        drifted = SYNC.sync_contract_fixtures(self.root, check=True)
        self.assertEqual(len(drifted), 2)
        self.assertEqual(target.read_bytes(), b"broken")
        self.assertTrue(stale.exists())
        SYNC.sync_contract_fixtures(self.root)
        self.assertFalse(stale.exists())
        self.assertEqual(target.read_bytes(), (self.root / "shared/fixtures/contracts/device.json").read_bytes())

    def test_empty_fixture_source_cannot_erase_targets(self):
        """源目录为空时拒绝执行，不能误删现有受管测试资源。"""
        SYNC.sync_contract_fixtures(self.root)
        for path in (self.root / "shared/fixtures/contracts").glob("*.json"):
            path.unlink()
        with self.assertRaisesRegex(ValueError, "共享黄金夹具为空"):
            SYNC.sync_contract_fixtures(self.root)
        self.assertTrue((self.root / SYNC.TARGETS[0] / "device.json").exists())


if __name__ == "__main__":
    unittest.main()
