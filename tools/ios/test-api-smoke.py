#!/usr/bin/env python3
"""在专用模拟器运行 API-only 回归，复用已签名构建并清理本次设备和缓存。"""

import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
from urllib.request import urlopen


def run(*args, **kwargs):
    """使用调用方 Xcode 环境运行一条命令，失败时保留原始退出状态。"""
    return subprocess.run(args, check=True, text=True, **kwargs)


def limit_main_thread_stack(products, test_run):
    """向测试副本注入栈保护库，并用进程内凭据核验主线程实际施加的 1 MiB 可访问边界。"""
    apps = list(products.glob("*/MoviePilot.app"))
    if len(apps) != 1:
        raise RuntimeError("需要唯一的 MoviePilot 模拟器 App")
    binary = apps[0] / "MoviePilot"
    architectures = run("xcrun", "lipo", "-archs", str(binary), capture_output=True).stdout.split()
    if len(architectures) != 1 or architectures[0] not in {"arm64", "x86_64"}:
        raise RuntimeError("栈限制验收需要单架构 64 位模拟器 App")
    sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path", capture_output=True).stdout.strip()
    library = apps[0] / "Frameworks/MoviePilotTestStack.dylib"
    run("xcrun", "clang", "-target", f"{architectures[0]}-apple-ios16.0-simulator", "-isysroot", sdk,
        "-dynamiclib", "-Wl,-adhoc_codesign", str(Path(__file__).with_name("test-main-stack.c")), "-o", str(library))
    run("codesign", "--force", "--sign", "-", str(apps[0]))
    plan = plistlib.loads(test_run.read_bytes())
    if "TestConfigurations" in plan:
        targets = [target for configuration in plan["TestConfigurations"] for target in configuration["TestTargets"]]
    else:
        targets = [target for key, target in plan.items() if not key.startswith("__") and isinstance(target, dict)]
    targets = [target for target in targets if target.get("UITargetAppPath")]
    if not targets:
        raise RuntimeError("测试计划缺少 UI 测试 App")
    for target in targets:
        environment = target.setdefault("UITargetAppEnvironmentVariables", {})
        libraries = ["@executable_path/Frameworks/MoviePilotTestStack.dylib"]
        if environment.get("DYLD_INSERT_LIBRARIES"):
            libraries.append(environment["DYLD_INSERT_LIBRARIES"])
        environment["DYLD_INSERT_LIBRARIES"] = ":".join(libraries)
    test_run.write_bytes(plistlib.dumps(plan))
    return plistlib.loads((apps[0] / "Info.plist").read_bytes())["CFBundleIdentifier"]


def main():
    """复用 Products 并在专用设备验证登录、权限、Agent、用户编辑与日志快照。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived-data", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--only-test", action="append", help="只重跑指定用例；缺省执行全部 smoke")
    parser.add_argument("--export-attachments", action="store_true", help="导出截图附件用于视觉验收")
    parser.add_argument("--port", type=int, default=5330, help="专用 API 夹具端口，默认 5330")
    parser.add_argument("--runtime-version", help="可选 iOS 模拟器版本，例如 26.1；默认选择最新版本")
    parser.add_argument("--device-type", default="com.apple.CoreSimulator.SimDeviceType.iPhone-17",
                        help="专用模拟器机型标识；iPad 可使用 com.apple.CoreSimulator.SimDeviceType.iPad-Air-5th-generation")
    parser.add_argument("--device-stack", action="store_true", help="将测试副本主线程栈限制为 1 MiB，验证真机栈边界")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=True)
    tests = ["testNativePluginDashboardImages", "testNativeMediaServerCookieArtwork", "testNativeVuePluginSheetDismissesWithoutCloseButton", "testNativeLatestWatchBadgesRefresh", "testNativeAnimatedImagesKeepPlayingAfterReturn", "testBuiltinAgentPetDocksAndRestoresAfterDialogs", "testAgentPetRestoresAfterPickerDismissal", "testNativePluginNestedProgressBars", "testNativeAgentChatStreamAndSessionHistory", "testNativeBusinessHidesUnpermittedEntries",
             "testOTPAndSessionNotRemembered", "testUserEditorPreservesUneditedFields",
             "testPluginLogSnapshotLoadsRefreshesAndRetries", "testNativeDiagnosticsAndShortcutsTools"]
    if args.only_test:
        supported = tests + ["testNativeChannelDraftOwnership", "testNativeGlobalNoticeRecovery", "testNativeMusicDiscoveryAlbumArtistAndSubscribe", "testNativeMusicDisabledHidesDiscoverySearchAndSettings",
                             "testNativeEmbyQuality", "testNativePlaybackInformation", "testNativeAetherPlayback", "testNativeVideoChapterSeekKeepsCurrentMarker",
                             "testNativeMultipartSelectionAndAutomaticPlayback",
                             "testNativeLibraryWatchBadgesRefresh", "testNativeStorageInstancesAndLegacyDeepLink",
                             "testNativeFileManagerAndWorkflowFlows", "testNativeFileManagerUsesInstanceLanguage",
                             "testNativeDirectoryClassificationReadback", "testNativeStorageDirectoryInstances", "testNativeScrapingPolicyReadback",
                             "testNativeWorkflowCanvasEditSaveAndCommunityFork",
                             "testNativeWorkflowCommunitySearchPages",
                             "testNativeWorkflowBasicEditorRequiresDetailAndPreservesConflictDraft",
                             "testNativeMusicSearchSiteScope",
                             "testNativeMusicSubscriptionSiteScope",
                             "testNativeMusicDefaultRuleRoundTrip",
                             "testNativeSubscriptionRuleShortcutAndMusicEdit",
                             "testNativeSubscriptionSearchInterval",
                             "testNativeSubscriptionSeriesRules",
                             "testNativeSubscriptionRulesHiddenForMembers",
                             "testNativeSubscriptionGlobalPolicy",
                             "testNativeDownloaderOptionsRetryAndRoundTrip", "testNativeMediaServerSyncRetryAndRoundTrip", "testNativeSiteEditorRoundTrip", "testNativeSitePolicyRoundTrip",
                             "testMediaServerBrowseAndThreeLevelDetail", "testMediaServerSeasonDoesNotWaitForParentDetail",
                             "testMediaLibraryFullIndexRestoresPreferences", "testLocalLibraryIndexStartsAtFirstMatch",
                             "testNativeSettingsReadFailureNeverWritesDefaults",
                             "testNativeSettingsPartialSaveKeepsDraftAndRetriesOnlyPending",
                             "testNativeDashboardDownloaderReadings", "testNativeDashboardRefreshesBackgroundServicesOnReturn",
                             "testNativeDashboardHidesUnsupportedVueWidgets", "testNativeSystemSettingsAndUsersFlows",
                             "testNativeMediaSourceFailurePreservesSelection",
                             "testNativeSubscriptionsPullDownSearchAndFilterBar",
                             "testNativeSubscriptionsFailureReasonAndLargePayload",
                             "testNativeDownloadSettingsPartialRetryAndClassification", "testNativeDownloadsUsesInstanceLanguage",
                             "testNativeDownloadsSubscriptionsAndCalendarFlows",
                             "testNativeCalendarCompletesWeekPaginationAfterRetry",
                             "testNativeSubscriptionAirTimeAndLongPressMenu",
                             "testIPhoneLoginAndColdLaunchWithTabs", "testIPadLoginAndColdLaunchWithSidebarTabs",
                             "testAdaptiveIPadAndDuoNavigationShowcase",
                             "testNativeDiscoverLoadsArtworkAndPaginatedDetail"]
        supported += ["testNativeAgentSteeringAckKeepsMainAndMergesAppliedUser",
                      "testNativeAgentExplicitAckDoneKeepsMainOpen", "testNativeAgentExplicitAckErrorKeepsMainOpen",
                      "testNativeAgentDirectExplicitAckDoneKeepsMainOpen", "testNativeAgentDirectExplicitAckErrorKeepsMainOpen"]
        supported += [
            'testNativeAgentHistoricalReplacementKeepsCurrentReply',
            'testNativeAgentNewConversationRejectsLateBootstrap',
            'testNativeAgentCallbackBusinessFailureDoesNotContinue',
            'testNativeAgentMalformedCallbackDoesNotSelectOrContinue',
            'testNativeAgentCallbackDoubleTapContinuesOnceWithCompletePayload',
            'testNativeAgentInterruptedChoiceResumesOnce',
            'testNativeAgentClaimedChoiceDoesNotResume',
            'testNativeAgentTraditionalCallbackKeepsOriginalChat',
            'testNativeAgentTraditionalCallbackNullClearsOldCardAndContinuesOnce',
            'testNativeAgentLateCallbackCannotWriteNewConversation',
            'testNativeAgentSameSessionRefreshRetainsPendingCallback',
            'testNativeAgentStopClosesRunningToolsAndRejectsLateTail',
            'testNativeAgentNewHistoryReceipt',
            'testNativeAgentForeignChannelHistoryIsReadOnly',
            'testNativeAgentContinueChannel',
            'testNativeAgentRejectedInputReturnsDraft',
            'testNativeAgentHTTPRejectedInputReturnsDraft',
            'testNativeAgentExistingHistoryReceipt',
            'testNativeAgentReopenedTaskRecoversAfterIntermittentFailures',
            'testNativeAgentManualReadAfterRepeatedFailures',
            'testNativeAgentAudioAndSpeech',
            'testNativeAgentImageAndFile',
            'testNativeAgentForeignDoneWithoutBodyKeepsCurrentRequestOpen',
            'testNativeAgentForeignErrorKeepsCurrentRequestOpen',
            'testNativeAgentMalformedKnownEventDoesNotPartiallyChangeTimeline',
            'testNativeAgentInitialFalseEOFConfirmsBackgroundProcessing',
            'testNativeAgentInitialTrueEOFConfirmsBackgroundProcessing',
            'testNativeAgentInitialFalseMalformedConfirmsBackgroundProcessing',
            'testNativeAgentInitialTrueMalformedConfirmsBackgroundProcessing',
            'testNativeAgentInitialFalseNetworkFailureConfirmsBackgroundProcessing',
            'testNativeAgentInitialTrueNetworkFailureConfirmsBackgroundProcessing',
            'testNativeAgentProcessingHTTPFailureRetries',
            'testNativeAgentProcessingBusinessFailureRetries',
            'testNativeAgentProcessingInvalidJSONRetries',
            'testNativeAgentProcessingInvalidDTORetries',
            'testNativeAgentStopFailureConfirmsBackgroundProcessing',
            'testNativeAgentStopMalformedReceiptConfirmsBackgroundProcessing',
            'testNativeAgentStopFalseReceiptShowsNoRunningTask',
            'testNativeAgentStopTrueReceiptShowsStoppedTask',
            'testNativeAgentLateStopTrueRequiresFreshAuthority',
            'testNativeAgentLateStopFalseRequiresFreshAuthority',
            'testNativeAgentLateStopFailureRequiresFreshAuthority',
            'testNativeAgentProcessingPausesWhileDismissedAndResumes',
            'testNativeAgentProcessingRapidReopenKeepsPolling',
            'testNativeAgentStaleProcessingGETCannotReplaceNewReply',
            'testNativeAgentCanonicalAliasCannotBypassPendingStop',
            'testNativeAgentProcessingGETCannotReplacePendingCallback',
            'testNativeAgentProcessingGETCannotReplaceManualHistory',
            'testNativeAgentProcessingTrueHistoryShowsIntermediateResult',
            'testNativeAgentProcessingGETCannotCrossReauthentication',
            'testNativeAgentProcessingWaitsForAllParallelStreams',
            'testNativeAgentProcessingExplicitAckDoneKeepsRecovery',
            'testNativeAgentProcessingExplicitAckErrorKeepsRecovery',
            'testNativeAgentProcessingDirectAckDoneKeepsRecovery',
            'testNativeAgentProcessingDirectAckErrorKeepsRecovery',
            'testNativeAgentSteeringFallbackConsumesBothMainStreams',
            'testNativeAgentProtectedDeliveryClearsOnDismissalAndRejectsLateSecret',
        ]
        supported.append("testNativeMediaSearchOnlySubmitsOnActionAndRetries")
        supported.append("testNativeTransferHistoryServerPaging")
        supported.append("testNativeGitHubAuthorizationSettings")
        supported.append("testNativeSettingsHomeUsesInstanceLanguage")
        supported.append("testNativeTransferHistoryUsesInstanceLanguage")
        supported.append("testNativeManualTransferUsesInstanceLanguage")
        supported.append("testNativeInstalledPluginManualOrder")
        supported.append("testNativeMessageCategoryCanReadOlderPages")
        supported.append("testNativeAgentDirectoryOpensOlderSession")
        supported.append("testNativeSubscribeCommunitySearchPages")
        supported.append("testNativePopularSubscriptionsFilterAndPage")
        supported.append("testNativeSubscribeEditorAndCommunityForkFlows")
        supported.append("testStableSceneRoutingAndNativeLanguages")
        supported.append("testNativeClientUpdateShowsInstalledVersionAndReleaseLink")
        supported.append("testNativeSubtitleFontsOpensSystemImporter")
        supported.append("testNativeAgentPhotoAndFilePickersInteractive")
        supported.append("testNativeDisabledAppPoliciesHideAdministrativeEntries")
        if set(args.only_test) - set(supported):
            raise ValueError("只能选择已声明的 smoke 用例")
        tests = list(dict.fromkeys(args.only_test))
    animated = "testNativeAnimatedImagesKeepPlayingAfterReturn"
    if animated in tests and len(tests) > 1:
        # 持续动图会让部分 XCTest 版本在重启 App 后仍等待动画结束；独立设备隔离其自动化状态。
        groups = {"standard": [test for test in tests if test != animated], "animated": [animated]}
        summaries = {}
        for index, (name, selected) in enumerate(groups.items()):
            command = [sys.executable, str(Path(__file__).resolve()), "--derived-data", str(args.derived_data),
                       "--output-dir", str(output / name), "--port", str(args.port + index),
                       "--device-type", args.device_type]
            if args.runtime_version:
                command += ["--runtime-version", args.runtime_version]
            if args.export_attachments:
                command.append("--export-attachments")
            if args.device_stack:
                command.append("--device-stack")
            for test in selected:
                command += ["--only-test", test]
            run(*command)
            summaries[name] = json.loads((output / name / "summary.json").read_text())
        combined = {key: sum(summary.get(key, 0) for summary in summaries.values())
                    for key in ("totalTestCount", "passedTests", "failedTests", "skippedTests")}
        combined["groups"] = summaries
        (output / "summary.json").write_text(json.dumps(combined, indent=2))
        return
    parent = Path(os.environ.get("MOVIEPILOT_SIMULATOR_CACHE_DIR", "")) if os.environ.get("MOVIEPILOT_SIMULATOR_CACHE_DIR") else (
        Path(os.environ["RUNNER_TEMP"]) if os.environ.get("CI") else Path.home() / "Library/Caches/MoviePilotSimulator"
    )
    parent.mkdir(parents=True, exist_ok=True)
    scratch = Path(tempfile.mkdtemp(prefix="api-smoke-", dir=parent))
    simulator = None
    fixture = None
    fixture_log = None
    try:
        # 模拟器安装器不能读取部分外置卷；只复制 Products，避免再次编译。
        products = scratch / "Products"
        shutil.copytree(args.derived_data.resolve() / "Build/Products", products, symlinks=True)
        runs = list(products.glob("*.xctestrun"))
        if len(runs) != 1:
            raise RuntimeError("需要唯一的 build-for-testing xctestrun 产物")
        stack_bundle = limit_main_thread_stack(products, runs[0]) if args.device_stack else None
        runtimes = json.loads(run("xcrun", "simctl", "list", "runtimes", "--json", capture_output=True).stdout)["runtimes"]
        available = [r for r in runtimes if r.get("isAvailable") and r["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")
                     and (args.runtime_version is None or r["version"] == args.runtime_version)
                     and any(d["identifier"] == args.device_type for d in r.get("supportedDeviceTypes", []))]
        if not available:
            raise RuntimeError("没有可用的目标 iOS 模拟器运行时")
        runtime = max(available, key=lambda r: tuple(int(n) for n in r["version"].split(".")))
        simulator = run("xcrun", "simctl", "create", f"MoviePilot-API-Smoke-{os.getpid()}",
                        args.device_type, runtime["identifier"], capture_output=True).stdout.strip()
        run("xcrun", "simctl", "boot", simulator)
        run("xcrun", "simctl", "bootstatus", simulator, "-b")
        run("xcrun", "simctl", "spawn", simulator, "defaults", "write", "com.apple.Accessibility", "ReduceMotionEnabled", "-bool", "YES")
        # 端口被占用时直接失败，不能接入或停止其他任务的服务。
        import socket
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", args.port))
        fixture_log = (output / "fixture.log").open("w")
        fixture = subprocess.Popen([os.environ.get("PYTHON", "python3"), str(root / "tools/ios/native-v2-fixture.py"), "--port", str(args.port)],
                                   stdout=fixture_log, stderr=subprocess.STDOUT)
        for _ in range(100):
            if fixture.poll() is not None:
                raise RuntimeError("专用 API 夹具启动失败")
            try:
                with urlopen(f"http://127.0.0.1:{args.port}/__native/stats", timeout=1):
                    break
            except OSError:
                time.sleep(0.1)
        else:
            raise RuntimeError("专用 API 夹具就绪超时")
        result = scratch / "smoke.xcresult"
        command = ["xcodebuild", "test-without-building", "-xctestrun", str(runs[0]),
                   "-destination", f"platform=iOS Simulator,id={simulator}", "-parallel-testing-enabled", "NO",
                   "-enableCodeCoverage", "NO",
                   "-test-timeouts-enabled", "YES", "-maximum-test-execution-time-allowance", "540",
                   "-clonedSourcePackagesDirPath", "/Volumes/DISK/Xcode/SourcePackages" if Path("/Volumes/DISK").is_dir() else str(parent / "SourcePackages"),
                   "-resultBundlePath", str(result)]
        command += [f"-only-testing:MoviePilotUITests/NativeV2EntryTests/{test}" for test in tests]
        environment = dict(
            os.environ,
            TEST_RUNNER_MOVIEPILOT_NATIVE_V2_E2E="1",
            TEST_RUNNER_MOVIEPILOT_NATIVE_V2_BASE=f"http://127.0.0.1:{args.port}/",
            MOVIEPILOT_NATIVE_V2_BASE=f"http://127.0.0.1:{args.port}/",
        )
        if os.environ.get("CI"):
            environment["TEST_RUNNER_MOVIEPILOT_CI"] = "1"
        completed = subprocess.run(command, env=environment, check=False)
        if not result.exists():
            raise RuntimeError("模拟器没有生成测试结果，不能视为通过")
        summary = run("xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result), capture_output=True).stdout
        counts = json.loads(summary)
        counts.update(simulatorDeviceType=args.device_type, simulatorRuntime=runtime["version"],
                      mainThreadStackBytes=None)
        (output / "summary.json").write_text(json.dumps(counts, indent=2))
        if completed.returncode or counts.get("passedTests") != len(tests) or counts.get("totalTestCount") != len(tests):
            shutil.copytree(result, output / f"failed-{os.getpid()}.xcresult")
            if not completed.returncode:
                raise RuntimeError("API 回归未完整执行全部测试")
        if args.export_attachments:
            run("xcrun", "xcresulttool", "export", "attachments", "--path", str(result), "--output-path", str(output / "attachments"))
        if stack_bundle:
            home = Path(run("xcrun", "simctl", "get_app_container", simulator, stack_bundle, "data", capture_output=True).stdout.strip())
            receipt = json.loads((home / "Library/Caches/MoviePilotTestStack.json").read_text())
            if receipt["limitBytes"] != 1024 * 1024 or receipt["protectedBytes"] != max(receipt["allocatedBytes"] - 1024 * 1024, 0):
                raise RuntimeError("模拟器未实际施加 1 MiB 主线程栈保护，不能视为通过")
            counts["mainThreadStack"] = receipt
            counts["mainThreadStackBytes"] = receipt["limitBytes"]
            (output / "summary.json").write_text(json.dumps(counts, indent=2))
        if completed.returncode:
            raise SystemExit(completed.returncode)
    finally:
        if fixture is not None:
            fixture.terminate()
            fixture.wait(timeout=10)
        if fixture_log is not None:
            fixture_log.close()
        if simulator:
            subprocess.run(["xcrun", "simctl", "shutdown", simulator], check=False)
            subprocess.run(["xcrun", "simctl", "delete", simulator], check=False)
        shutil.rmtree(scratch)


if __name__ == "__main__":
    main()
