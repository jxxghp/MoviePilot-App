#!/usr/bin/env python3
"""以标准 JSON Schema 校验共享合同、正反例及方法 / 事件覆盖，不访问网络。"""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path
from urllib.parse import urldefrag

from jsonschema import Draft202012Validator
from jsonschema.exceptions import SchemaError, ValidationError
from referencing import Registry, Resource
from referencing.exceptions import Unresolvable

ROOT = Path(__file__).resolve().parents[1]

# 这些独立验收目标不能因其它域仍有序列而消失；新增序列可继续扩充，不以总数替代覆盖。
REQUIRED_SEQUENCES = {
    "agent": {
        "agent-order-and-replacement", "agent-callback-replay", "agent-protected-output",
        "agent-transport-heartbeat-and-malformed", "agent-steering-ack-keeps-main-open",
        "agent-steering-applied-timeline-boundary",
        "agent-identity-target-replacement", "agent-replacement-legacy-segments",
        "agent-history-full-roundtrip", "agent-replacement-target-missing",
        "agent-identity-stale-context", "agent-processing-empty-history",
        "agent-order-without-replacement", "agent-protected-mixed-content",
        "agent-callback-double-unclaimed", "agent-callback-business-rejection",
    },
    "settings": {"settings-unknown-does-not-write", "settings-partial-save-retry"},
    "device": {
        "device-share-open-observation", "device-share-ios-completed",
        "device-share-ios-cancelled", "device-share-harmony-copied",
        "device-share-harmony-binary-rejected", "device-share-harmony-title-rejected",
        "device-notify-harmony-fractional-delay-rejected", "device-notify-harmony-timer-scheduled", "device-notify-ios-system-scheduled",
        "device-notify-android-process-scheduled", "device-notify-harmony-system-scheduled",
        "device-notify-android-delayed-failure",
        "device-picker-failure-not-cancel", "device-permission-denied-runtime",
    },
}
# 同一语义给三端各自独立预期，平台测试不得改写 environment 或用一端结果代替另一端。
REQUIRED_SEQUENCES["device"].update(
    f"device-picker-{scenario}-{platform}"
    for scenario in ("cancelled", "metadata-large", "count-prefix", "exact-mime", "extension",
                     "zero-byte", "oversize", "short-read", "partial-read", "startup-failure")
    for platform in ("ios", "android", "harmony")
)
# v2 序列是待三端执行的独立验收目标；门禁只约束样本和预期，不冒充生产归约器。
REQUIRED_SEQUENCES["agent-history-v2"] = {
    "agent-v2-pending-nonempty-true", "agent-v2-pending-nonempty-false",
    "agent-v2-done-before-commit", "agent-v2-stale-revision", "agent-v2-same-revision-conflict",
    "agent-v2-epoch-conflict", "agent-v2-unknown-receipt", "agent-v2-same-text-distinct-turns",
    "agent-v2-choice-follow-up-receipts", "agent-v2-committed-then-deleted", "agent-v2-full-empty-replacement", "agent-v2-legacy-unconfirmed",
}
# 关键反例必须独立保留，不能删掉困难样本后靠其它域正例继续过门禁。
REQUIRED_HISTORY_CASES = {
    "history-same-revision-duplicate-owner", "receipt-unknown", "receipt-accepted", "receipt-committed", "unknown-with-server-id",
    "accepted-with-ids", "accepted-with-revision", "committed-with-empty-ids",
    "committed-with-null-revision", "committed-with-duplicate-id", "receipt-private-digest",
    "receipt-secret", "capability-disabled", "capability-complete-shape", "negotiated-header",
    "prepare-request", "prepare-no-admission", "prepare-blank-spaces", "prepare-blank-linebreaks",
    "prepare-blank-unicode", "stream-request", "stream-missing-client_turn_id",
    "stream-missing-expected_display_epoch", "history-query-duplicate", "history-query-over-limit",
    "history-commit-newer-than-snapshot", "history-duplicate-receipt", "history-duplicate-server-turn",
    "history-duplicate-wire-id", "history-deleted-committed-messages", "history-private-meta",
    "history-protected-message", "history-missing-meta", "put-cas-empty",
    "put-missing-expected_display_revision", "turn-committed-first-execution", "event-start",
    "event-start-no-turn", "event-done-no-commit", "event-steering-queued", "event-steering-applied",
    "callback-modern-response", "callback-traditional-response", "v1-reject-v2-history", "v1-reject-v2-start",
    "history-boolean-version", "history-float-version", "capability-float-version",
    "revision-valid-unbounded", "history-unbounded-revision", "history-unbounded-future-revision",
    "turn-unbounded-revision",
}
# 扫码每端独立执行相同语义；不能删掉失败 / 权限路径后仅保留识别成功。
REQUIRED_SEQUENCES["device"].update(
    f"device-scan-{scenario}-{platform}"
    for scenario in ("decoded", "linear", "cancelled", "permission-denied", "unavailable",
                     "startup-failure", "runtime-failure", "empty-result", "unknown-format")
    for platform in ("ios", "android", "harmony")
)


def load_json(path: Path) -> dict:
    """读取标准 JSON；拒绝语法错误、重复键及非有限常量，保持三端解释一致。"""
    def unique_pairs(pairs: list[tuple[str, object]]) -> dict:
        """保留顺序，同时拒绝会被普通解码器悄悄覆盖的重复键。"""
        result: dict = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"重复 JSON 键：{path.name}: {key}")
            result[key] = value
        return result

    def reject_constant(value: str) -> None:
        """拒绝 Python 默认接受、但标准 JSON 和原生解码器不接受的数字常量。"""
        raise ValueError(f"非标准 JSON 数字常量：{path.name}: {value}")

    def finite_float(value: str) -> float:
        """合法指数表示也不得在平台 Double 中溢出成无穷值。"""
        parsed = float(value)
        if not math.isfinite(parsed):
            raise ValueError(f"JSON 数字超出有限浮点范围：{path.name}: {value}")
        return parsed

    return json.loads(
        path.read_text(encoding="utf-8"), object_pairs_hook=unique_pairs,
        parse_constant=reject_constant, parse_float=finite_float,
    )


def load_schemas(root: Path) -> tuple[dict[str, dict], Registry]:
    """检查每个版本化 Schema 并创建只含仓库资源的注册表，禁止隐式远端引用。"""
    schemas: dict[str, dict] = {}
    resources = []
    for path in sorted((root / "shared/contracts").glob("*.schema.json")):
        document = load_json(path)
        Draft202012Validator.check_schema(document)
        schema_id = document.get("$id")
        if schema_id != f"https://moviepilot.local/contracts/{path.name}":
            raise ValueError(f"Schema $id 与版本化文件名不一致：{path.name}")
        schemas[path.name] = document
        resources.append((schema_id, Resource.from_contents(document)))
    registry = Registry().with_resources(resources)
    for document in schemas.values():
        check_references(document, registry, document["$id"])
    return schemas, registry


def check_references(value: object, registry: Registry, base: str) -> None:
    """递归解析所有引用；即使未被夹具触及的失效定义也必须在门禁失败。"""
    if isinstance(value, dict):
        if "$ref" in value:
            registry.resolver(base).lookup(value["$ref"])
        for child in value.values():
            check_references(child, registry, base)
    elif isinstance(value, list):
        for child in value:
            check_references(child, registry, base)


def validator_for(reference: str, schemas: dict[str, dict], registry: Registry) -> Draft202012Validator:
    """把夹具的相对文件及可选定义指针绑定到本地资源，避免改变子 Schema 的引用基址。"""
    filename, fragment = urldefrag(reference)
    if filename not in schemas:
        raise ValueError(f"夹具引用未知 Schema：{reference}")
    target = schemas[filename]["$id"] + (f"#{fragment}" if fragment else "")
    return Draft202012Validator({"$ref": target}, registry=registry)


def check_registry(root: Path, schemas: dict[str, dict], cases: list[dict]) -> dict[str, int]:
    """将方法和事件注册表与兼容协议目录逐项核对，并要求每项都有正反例。"""
    protocol = load_json(root / "shared/contracts/plugin-host-bridge-v2.json")
    device = schemas["plugin-device-v1.schema.json"]
    expected_methods = {name for name in protocol["webToHostTypes"]
                        if name.startswith(("device.", "audio.", "media.", "widget."))}
    methods = device["x-methods"]
    if set(methods) != expected_methods:
        raise ValueError(f"方法覆盖漂移：{set(methods) ^ expected_methods}")
    if set(device["x-events"]) != set(protocol["deviceEventNames"]):
        raise ValueError("设备事件覆盖与兼容协议目录不一致")
    for name, method in methods.items():
        if set(method) != {"request", "result"}:
            raise ValueError(f"方法必须注册请求和结果：{name}")
        for kind, field, registration in [("Request", "params", "request"), ("Result", "result", "result")]:
            registered = method[registration]
            if set(registered) != {"$ref"} or not registered["$ref"].startswith("#/$defs/"):
                raise ValueError(f"方法必须引用具体定义：{name} {registration}")
            branch = next((item for item in device["$defs"][kind]["oneOf"]
                           if item.get("properties", {}).get("method", {}).get("const") == name), None)
            if branch is None or branch["properties"].get(field) != registered:
                raise ValueError(f"方法注册与实际验证入口脱节：{name} {kind}")
            definition = registered
            seen: set[str] = set()
            while "$ref" in definition:
                reference = definition["$ref"]
                if reference in seen or not reference.startswith("#/$defs/"):
                    raise ValueError(f"方法引用不能循环或逃逸：{name}")
                seen.add(reference)
                definition = device["$defs"][reference.removeprefix("#/$defs/")]
            if not any(key in definition for key in ("properties", "oneOf", "allOf")):
                raise ValueError(f"方法不允许使用自由对象代替合同：{name} {registration}")
    envelope = schemas["plugin-bridge-envelope-v2.schema.json"]["$defs"]
    for key, catalog in [("WebToHost", "webToHostTypes"), ("HostToWeb", "hostToWebTypes")]:
        actual = {branch["properties"]["type"]["const"] for branch in envelope[key]["oneOf"]}
        if actual != set(protocol[catalog]):
            raise ValueError(f"桥消息覆盖漂移：{key}: {actual ^ set(protocol[catalog])}")
    for name in methods:
        for kind, field in [("Request", "params"), ("Result", "result")]:
            for valid in (True, False):
                if not any(case["schema"] == f"plugin-device-v1.schema.json#/$defs/{kind}"
                           and case["instance"].get("method") == name and field in case["instance"]
                           and case["valid"] is valid for case in cases):
                    raise ValueError(f"方法缺少正反例：{name} {kind} valid={valid}")
    for name in device["x-events"]:
        for valid in (True, False):
            if not any(case["schema"] == "plugin-device-v1.schema.json#/$defs/Event"
                       and case["instance"].get("event") == name and case["valid"] is valid for case in cases):
                raise ValueError(f"事件缺少正反例：{name} valid={valid}")
    return {"methods": len(methods), "events": len(device["x-events"])}


def revision_order(value: str) -> tuple[int, str]:
    """按规范十进制串的长度和字典序比较，不转换整数或限制合法位数。"""
    return len(value), value


def history_semantic_errors(value: object) -> list[str]:
    """校验 Schema 无法比较的同快照关系，不推断真实数据库事务或执行业务效果。"""
    errors: list[str] = []
    if isinstance(value, list):
        for item in value:
            errors.extend(history_semantic_errors(item))
    elif isinstance(value, dict):
        if {"version", "display_revision", "turn_receipts"} <= value.keys():
            if type(value["version"]) is not int or value["version"] != 2:
                errors.append("展示合同版本必须是原生整数2")
            clients: set[str] = set()
            servers: set[str] = set()
            assignments: set[tuple[str, str]] = set()
            for receipt in value["turn_receipts"]:
                client = receipt["client_turn_id"]
                server = receipt.get("server_turn_id")
                if client in clients or (server is not None and server in servers):
                    errors.append("同快照轮次身份重复")
                clients.add(client)
                if server is not None:
                    servers.add(server)
                if receipt["display_state"] == "committed":
                    revision = receipt["commit_revision"]
                    if revision_order(revision) > revision_order(value["display_revision"]):
                        errors.append("提交回执晚于展示快照")
                    for identity in receipt["message_ids"]:
                        if (revision, identity) in assignments:
                            errors.append("同一提交内消息归属重复")
                        assignments.add((revision, identity))
        if {"display_state", "display_revision", "commit_revision"} <= value.keys():
            if value["display_state"] == "committed" and revision_order(value["commit_revision"]) > revision_order(value["display_revision"]):
                errors.append("提交回执晚于展示快照")
        if "history_versions" in value and any(type(version) is not int for version in value["history_versions"]):
            errors.append("能力合同版本必须是原生整数")
        if "history_meta" in value and "messages" in value:
            identities = [item["id"] for item in value["messages"]]
            if len(set(identities)) != len(identities):
                errors.append("版本快照 wire ID 重复")
        if "selection_message_id" in value and "history_meta" in value:
            committed = [item for item in value["history_meta"]["turn_receipts"] if item["display_state"] == "committed"]
            if not any(value["selection_message_id"] in item["message_ids"] for item in committed):
                errors.append("选择反馈缺少同快照提交回执")
        if {"query", "response"} <= value.keys() and "history_meta" in value["response"].get("data", {}):
            requested = value["query"].get("client_turn_id", [])
            returned = [item["client_turn_id"] for item in value["response"]["data"]["history_meta"]["turn_receipts"]]
            if requested != returned:
                errors.append("指定回执必须完整覆盖请求集合")
        for child in value.values():
            errors.extend(history_semantic_errors(child))
    return errors


def case_errors(case: dict, schemas: dict[str, dict], registry: Registry) -> list[str]:
    """先验证严格形状，再检查 v2 跨字段关系，坏形状不能进入语义读取。"""
    errors = [error.message for error in validator_for(case["schema"], schemas, registry).iter_errors(case["instance"])]
    if not errors and case["schema"].startswith("agent-conversation-v2.schema.json"):
        errors.extend(history_semantic_errors(case["instance"]))
    return errors


def check_recovery_sequence(sequence: dict) -> None:
    """约束黄金的版本、保留身份和禁止自动写预期；不计算平台实际合并结果。"""
    before = sequence["initial"]
    pending = {turn["client_turn_id"]: turn for turn in before["pending_turns"]}
    for action in sequence["actions"]:
        expected = action["expected"]
        current = {item["ui_id"]: item for item in before["messages"]}
        after = {item["ui_id"]: item for item in expected["messages"]}
        if len(current) != len(before["messages"]) or len(after) != len(expected["messages"]):
            raise ValueError("恢复预期 UI 身份重复")
        value = action["value"]
        if errors := history_semantic_errors(value):
            raise ValueError(errors[0])
        preserve = False
        confirmed: set[str] = set()
        if action["kind"] == "legacy_history":
            if expected["outcome"] != "legacy_unconfirmed" or expected["feedback_code"] != "legacy_confirmation_unavailable":
                raise ValueError("旧服务预期必须明确无法确认")
            if expected["display_revision"] != before["display_revision"]:
                raise ValueError("旧服务不能提供展示版本")
        else:
            meta = value["history_meta"]
            receipts = {item["client_turn_id"]: item for item in meta["turn_receipts"]}
            if list(receipts) != action["requested_client_turn_ids"]:
                raise ValueError("指定回执必须完整覆盖请求集合")
            if meta["display_epoch"] != before["display_epoch"]:
                preserve = True
                if expected["outcome"] != "conflict" or expected["feedback_code"] != "epoch_conflict":
                    raise ValueError("实例变化必须保留冲突")
            elif revision_order(meta["display_revision"]) < revision_order(before["display_revision"]):
                preserve = True
                if expected["outcome"] != "ignored_stale":
                    raise ValueError("旧版本预期必须整体忽略")
            elif meta["display_revision"] == before["display_revision"] and value["messages"] != [
                item["message"] for item in before["messages"]
                if item["ui_id"] not in {identity for turn in pending.values() for identity in turn["message_ui_ids"]}
            ]:
                preserve = True
                if expected["outcome"] != "conflict" or expected["feedback_code"] != "revision_conflict":
                    raise ValueError("同版本冲突预期缺少精确版本")
            else:
                if expected["display_revision"] != meta["display_revision"]:
                    raise ValueError("恢复预期版本必须来自读取快照")
                confirmed = {key for key, receipt in receipts.items() if receipt["display_state"] == "committed"}
        if expected["display_epoch"] != before["display_epoch"]:
            raise ValueError("未确认本地分支不得自动切换实例")
        remaining = set(pending) if preserve else set(pending) - confirmed
        if set(expected["pending_client_turn_ids"]) != remaining:
            raise ValueError("未提交输入不能退役或凭空产生")
        for key in remaining:
            for ui_id in pending[key]["message_ui_ids"]:
                if ui_id not in current or after.get(ui_id) != current[ui_id]:
                    raise ValueError("未确认输入或部分回复预期丢失")
        if preserve:
            if expected["messages"] != before["messages"] or expected["display_revision"] != before["display_revision"]:
                raise ValueError("冲突或过期快照必须原子保留")
        else:
            local_ids = {ui_id for key in remaining for ui_id in pending[key]["message_ui_ids"]}
            authoritative = [item["message"] for item in expected["messages"] if item["ui_id"] not in local_ids]
            if authoritative != value["messages"]:
                raise ValueError("已提交展示必须采用完整权威顺序和空值")
            existing_wire_ui = {item["message"]["id"]: item["ui_id"] for item in before["messages"]}
            for item in expected["messages"]:
                previous_ui = existing_wire_ui.get(item["message"]["id"])
                if previous_ui is not None and previous_ui != item["ui_id"]:
                    raise ValueError("同 wire ID 必须保留 UI 身份")
            if action["kind"] == "history":
                for key in set(pending) & confirmed:
                    mapped = receipts[key]["message_ids"]
                    owned = pending[key]["message_ui_ids"]
                    if len(mapped) == len(owned):
                        for wire_id, ui_id in zip(mapped, owned):
                            actual = next((item for item in expected["messages"] if item["message"]["id"] == wire_id), None)
                            if actual is not None and actual["ui_id"] != ui_id:
                                raise ValueError("已确认轮次必须按映射保留 UI 身份")
        pending = {key: value for key, value in pending.items() if key in remaining}
        before = {**before, "messages": expected["messages"], "display_revision": expected["display_revision"]}


def check_contracts(root: Path = ROOT) -> dict[str, int]:
    """验证形状、引用、唯一身份和独立预期；只报告合同基础，绝不计作平台实现通过。"""
    schemas, registry = load_schemas(root)
    fixture_validator = validator_for("contract-fixtures-v1.schema.json", schemas, registry)
    all_cases: list[dict] = []
    ids: set[str] = set()
    sequences = 0
    domain_sequences: dict[str, set[str]] = {}
    for path in sorted((root / "shared/fixtures/contracts").glob("*.json")):
        fixture = load_json(path)
        if path.name == "agent-conversation-v2.json":
            validator_for("agent-conversation-v2.schema.json#/$defs/Fixture", schemas, registry).validate(fixture)
            for sequence in fixture["sequences"]:
                check_recovery_sequence(sequence)
        else:
            fixture_validator.validate(fixture)
        for entry in fixture["cases"] + fixture.get("sequences", []):
            if entry["id"] in ids:
                raise ValueError(f"夹具 ID 重复：{entry['id']}")
            ids.add(entry["id"])
        for case in fixture["cases"]:
            errors = case_errors(case, schemas, registry)
            if (not errors) is not case["valid"]:
                detail = errors[0] if errors else "反例被错误接受"
                raise ValueError(f"夹具 {case['id']} 预期不符：{detail}")
        all_cases.extend(fixture["cases"])
        sequences += len(fixture.get("sequences", []))
        for sequence in fixture.get("sequences", []):
            domain_sequences.setdefault(sequence["domain"], set()).add(sequence["id"])
    if not all_cases or not sequences:
        raise ValueError("必须同时包含 Schema 正反例和真实适配器待执行动作序列")
    if missing_cases := {f"agent-v2-{name}" for name in REQUIRED_HISTORY_CASES} - {case["id"] for case in all_cases}:
        raise ValueError(f"缺少 v2 关键正反例：{sorted(missing_cases)}")
    for domain, required in REQUIRED_SEQUENCES.items():
        actual = domain_sequences.get(domain, set())
        if not actual:
            raise ValueError(f"缺少业务域动作序列：{domain}")
        if missing := required - actual:
            raise ValueError(f"缺少关键动作序列：{domain}: {sorted(missing)}")
    return {"schemas": len(schemas), "cases": len(all_cases), "sequences": sequences,
            **check_registry(root, schemas, all_cases)}


def main(argv: list[str] | None = None) -> int:
    """提供 CI 单一入口，校验失败输出具体夹具并返回非零状态。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    args = parser.parse_args(argv)
    try:
        report = check_contracts(args.root)
    except (OSError, ValueError, SchemaError, ValidationError, Unresolvable) as error:
        print(f"共享合同校验失败：{error}", file=sys.stderr)
        return 1
    print(f"共享合同基础校验通过：{report}；不代表平台适配器或设备验收通过。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
