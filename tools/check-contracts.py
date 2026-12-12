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
        fixture_validator.validate(fixture)
        for entry in fixture["cases"] + fixture.get("sequences", []):
            if entry["id"] in ids:
                raise ValueError(f"夹具 ID 重复：{entry['id']}")
            ids.add(entry["id"])
        for case in fixture["cases"]:
            errors = list(validator_for(case["schema"], schemas, registry).iter_errors(case["instance"]))
            if (not errors) is not case["valid"]:
                detail = errors[0].message if errors else "反例被错误接受"
                raise ValueError(f"夹具 {case['id']} 预期不符：{detail}")
        all_cases.extend(fixture["cases"])
        sequences += len(fixture.get("sequences", []))
        for sequence in fixture.get("sequences", []):
            domain_sequences.setdefault(sequence["domain"], set()).add(sequence["id"])
    if not all_cases or not sequences:
        raise ValueError("必须同时包含 Schema 正反例和真实适配器待执行动作序列")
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
