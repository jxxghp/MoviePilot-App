#!/usr/bin/env python3
"""复用 build-for-testing 产物，在全新专用模拟器执行原生设备能力测试。"""

import argparse
import json
import os
from pathlib import Path
import platform
import plistlib
import shlex
import shutil
import subprocess
import sys
import tempfile
import uuid


TARGET = "MoviePilotNativeCapabilityTests"
DEVICE_TYPE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"


def run(command, output, name, check=True):
    """记录完整命令和合并输出，失败时保留日志并阻止后续验收。"""
    print(f"+ {shlex.join(command)}", flush=True)
    (output / f"{name}.command.json").write_text(json.dumps(command, indent=2) + "\n")
    with (output / f"{name}.log").open("w") as log:
        completed = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, text=True, check=False)
    text = (output / f"{name}.log").read_text()
    if check and completed.returncode:
        raise RuntimeError(f"{name} 失败（退出码 {completed.returncode}），详见 {output / f'{name}.log'}")
    return completed.returncode, text


def native_targets(plan):
    """兼容两种 xctestrun 格式，查找真实原生测试目标。"""
    if "TestConfigurations" in plan:
        return [target for config in plan["TestConfigurations"] for target in config.get("TestTargets", [])
                if target.get("BlueprintName") == TARGET or target.get("ProductModuleName") == TARGET]
    return [value for key, value in plan.items() if key == TARGET and isinstance(value, dict)]


def isolate_test_run(products):
    """只修改任务副本的测试范围，保留 App-host 和 XCTest 注入环境。"""
    candidates = []
    for path in products.glob("*.xctestrun"):
        plan = plistlib.loads(path.read_bytes())
        if native_targets(plan):
            candidates.append((path, plan))
    if len(candidates) != 1:
        raise RuntimeError("需要唯一包含原生能力测试目标的 build-for-testing xctestrun")
    source, plan = candidates[0]
    if len(native_targets(plan)) != 1:
        raise RuntimeError("原生能力测试配置必须唯一，不能重复或遗漏测试")
    if "TestConfigurations" in plan:
        configurations = []
        for config in plan["TestConfigurations"]:
            targets = [target for target in config.get("TestTargets", [])
                       if target.get("BlueprintName") == TARGET or target.get("ProductModuleName") == TARGET]
            if targets:
                config["TestTargets"] = targets
                configurations.append(config)
        plan["TestConfigurations"] = configurations
    else:
        plan = {key: value for key, value in plan.items() if key.startswith("__") or key == TARGET}
    target = native_targets(plan)[0]
    if not target.get("IsAppHostedTestBundle") or target.get("IsUITestBundle"):
        raise RuntimeError("原生能力测试必须使用真实 App-hosted 目标")
    # 执行整个原生目标，新增测试类也须进入默认门禁，不能继承旧方法筛选或跳过列表。
    target.pop("OnlyTestIdentifiers", None)
    target.pop("SkipTestIdentifiers", None)
    target["DependentProductPaths"] = [path for path in target.get("DependentProductPaths", [])
                                       if "MoviePilotUITests" not in path]
    host = Path(target["TestHostPath"].replace("__TESTROOT__", str(products)))
    bundle = Path(target["TestBundlePath"].replace("__TESTROOT__", str(products)).replace("__TESTHOST__", str(host)))
    if not host.resolve().is_relative_to(products.resolve()) or not bundle.resolve().is_relative_to(host.resolve()):
        raise RuntimeError("测试宿主与测试包必须属于本任务复制的 Products")
    if not host.is_dir() or not bundle.is_dir():
        raise RuntimeError("缺少 App-host 或已编译的原生能力测试包")
    destination = products / "NativeCapabilities.xctestrun"
    destination.write_bytes(plistlib.dumps(plan))
    executable = plistlib.loads((host / "Info.plist").read_bytes())["CFBundleExecutable"]
    return source.name, destination, host / executable


def validate_summary(counts, simulator):
    """以实际 xcresult 为准，拒绝零测试、跳过、预期失败及部分执行。"""
    fields = ("totalTestCount", "passedTests", "failedTests", "skippedTests", "expectedFailures")
    if any(type(counts.get(key)) is not int or counts[key] < 0 for key in fields):
        raise RuntimeError("xcresult 缺少有效的完整测试计数")
    if (counts["passedTests"] <= 0 or counts["totalTestCount"] != counts["passedTests"] or
            any(counts[key] != 0 for key in ("failedTests", "skippedTests", "expectedFailures")) or
            counts.get("result") != "Passed"):
        raise RuntimeError("原生能力测试必须全部实际通过，不能跳过、预期失败或零执行")
    devices = counts.get("devicesAndConfigurations", [])
    if not devices or any(item.get("device", {}).get("deviceId") != simulator or
                          item.get("device", {}).get("architecture") != "arm64" for item in devices):
        raise RuntimeError("xcresult 不是本任务专用 arm64 模拟器的执行结果")


def main():
    """复制测试产物、创建专用设备、严格验收，并只清理本次设备和镜像。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived-data", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--test-class", default="", help="仅执行指定的原生 XCTest 测试类")
    parser.add_argument("--runtime-version", help="指定回归所需的 iOS 模拟器版本，默认选最新版本")
    args = parser.parse_args()
    if args.test_class and not args.test_class.isidentifier():
        parser.error("测试类必须是 Swift 类型名")
    test_identifier = f"{TARGET}/{args.test_class}" if args.test_class else TARGET
    ci = bool(os.environ.get("CI"))
    parent = Path(os.environ["RUNNER_TEMP"]) if ci else Path.home() / "Library/Caches/MoviePilotSimulator"
    output = args.output_dir.resolve()
    allowed = parent.resolve() if ci else Path("/Volumes/DISK/TmpBuild")
    if not output.is_relative_to(allowed) or any(path in output.parents or output == path for path in (Path("/tmp"), Path("/private/tmp"))):
        parser.error("测试证据必须放在本机外置 TmpBuild 或 CI RUNNER_TEMP，不能使用 /tmp")
    output.mkdir(parents=True, exist_ok=True)
    parent.mkdir(parents=True, exist_ok=True)
    scratch = Path(tempfile.mkdtemp(prefix="native-capabilities-", dir=parent))
    simulator = None
    result = scratch / "native-capabilities.xcresult"
    summary = {"testIdentifier": test_identifier, "status": "failed", "scratch": str(scratch)}
    failure = None
    try:
        if platform.machine() not in {"arm64", "aarch64"}:
            raise RuntimeError("原生能力门禁需要 arm64 模拟器宿主")
        products = scratch / "Products"
        shutil.copytree(args.derived_data.resolve() / "Build/Products", products, symlinks=True)
        source, test_run, binary = isolate_test_run(products)
        summary["sourceTestRun"] = source
        shutil.copyfile(test_run, output / "native-capabilities.xctestrun")
        _, architectures = run(["xcrun", "lipo", "-archs", str(binary)], output, "architectures")
        if "arm64" not in architectures.split():
            raise RuntimeError("复用的 App 不含 arm64 模拟器架构")
        _, text = run(["xcrun", "simctl", "list", "runtimes", "--json"], output, "runtimes")
        available = [runtime for runtime in json.loads(text)["runtimes"]
                     if runtime.get("isAvailable") and runtime["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")
                     and (not args.runtime_version or runtime["version"] == args.runtime_version)
                     and any(device["identifier"] == DEVICE_TYPE for device in runtime.get("supportedDeviceTypes", []))]
        if not available:
            version = f" {args.runtime_version}" if args.runtime_version else ""
            raise RuntimeError(f"没有支持 iPhone 17 的可用 iOS{version} 模拟器运行时")
        runtime = max(available, key=lambda item: tuple(int(part) for part in item["version"].split(".")))
        _, created = run(["xcrun", "simctl", "create", f"MoviePilot-Native-Capabilities-{scratch.name}",
                          DEVICE_TYPE, runtime["identifier"]], output, "create")
        simulator = str(uuid.UUID(created.strip())).upper()
        summary.update(simulator=simulator, simulatorDeviceType=DEVICE_TYPE, simulatorRuntime=runtime["version"])
        run(["xcrun", "simctl", "boot", simulator], output, "boot")
        run(["xcrun", "simctl", "bootstatus", simulator, "-b"], output, "bootstatus")
        packages = Path(os.environ["RUNNER_TEMP"]) / "SourcePackages" if ci else Path("/Volumes/DISK/Xcode/SourcePackages")
        command = ["xcodebuild", "test-without-building", "-xctestrun", str(test_run),
                   "-derivedDataPath", str(args.derived_data.resolve()),
                   "-destination", f"platform=iOS Simulator,id={simulator},arch=arm64",
                   "-parallel-testing-enabled", "NO", "-enableCodeCoverage", "NO",
                   "-test-timeouts-enabled", "YES", "-maximum-test-execution-time-allowance", "120",
                   "-clonedSourcePackagesDirPath", str(packages), "-resultBundlePath", str(result),
                   f"-only-testing:{test_identifier}"]
        # 继承正常生产启动环境，不注入夹具地址、账号或绕过启动的测试开关。
        status, _ = run(command, output, "test", check=False)
        summary["xcodebuildExitCode"] = status
        if not result.is_dir():
            raise RuntimeError("没有实际 xcresult，不能视为测试通过")
        _, text = run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result)], output, "xcresult-summary")
        counts = json.loads(text)
        summary.update(counts)
        validate_summary(counts, simulator)
        if status:
            raise RuntimeError(f"xcodebuild 测试失败（退出码 {status}）")
        summary["status"] = "passed"
    except BaseException as error:
        failure = error
    finally:
        if simulator:
            try:
                # 已关闭的专用设备允许 shutdown 返回非零；删除失败仍使门禁失败。
                run(["xcrun", "simctl", "shutdown", simulator], output, "shutdown", check=False)
                run(["xcrun", "simctl", "delete", simulator], output, "delete")
            except BaseException as error:
                failure = failure or error
                summary["cleanupError"] = str(error)
        retained_result = not result.is_dir()
        if result.is_dir():
            try:
                retained = output / f"{'failed' if failure else 'passed'}-{scratch.name}.xcresult"
                shutil.copytree(result, retained)
                summary["resultBundle"] = str(retained)
                retained_result = True
            except BaseException as error:
                failure = failure or error
                summary["resultRetentionError"] = str(error)
        try:
            if retained_result:
                shutil.rmtree(scratch)
            else:
                # 外置证据写入失败时仍删任务镜像，但保留唯一原始结果以便恢复。
                shutil.rmtree(scratch / "Products")
                summary["unretainedResultBundle"] = str(result)
        except BaseException as error:
            failure = failure or error
            summary["scratchCleanupError"] = str(error)
        if failure:
            summary.update(status="failed", error=str(failure))
        (output / "summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n")
        print(json.dumps(summary, ensure_ascii=False, indent=2))
    return 130 if isinstance(failure, KeyboardInterrupt) else int(failure is not None)


if __name__ == "__main__":
    sys.exit(main())
