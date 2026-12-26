#!/usr/bin/env python3
"""交互式验证本机后端或 HTTPS 演示服务；凭据仅存在内存，原始登录活动结果在取证后销毁。"""

import argparse
import getpass
import json
import math
import os
from pathlib import Path
import re
import secrets
import shutil
import stat
from http.server import BaseHTTPRequestHandler, HTTPServer
import subprocess
import threading
import tempfile
from urllib.error import HTTPError
from urllib.parse import quote, urlencode, urlsplit
from urllib.request import Request, urlopen


WORKFLOW_EDIT_DESCRIPTION = "MoviePilot native workflow edit accepted."
EXTERNAL_TEMP_ROOT = Path("/Volumes/DISK/TmpBuild")


def live_temporary_root():
    """真实验收优先复用外置构建盘，无该卷时退回专用模拟器缓存目录。"""
    if EXTERNAL_TEMP_ROOT.is_dir():
        return EXTERNAL_TEMP_ROOT
    root = Path.home() / "Library/Caches/MoviePilotSimulator/tooling-tests"
    root.mkdir(parents=True, exist_ok=True)
    return root


class WorkflowLiveProbe:
    """只创建、验证与删除本次随机命名的暂停工作流，所有身份和基线均只存内存。"""

    def __init__(self, username, password, port, report_path):
        """预先保留可重试清理对象，创建请求异常时也不能丢失本次临时记录的身份。"""
        self.base = backend_api_base(port)
        self.username, self.password = username, password
        self.name = "native-r02-" + secrets.token_hex(16)
        self.headers = {}
        self.workflow_id = None
        self.baseline = None
        self.create_attempted = False
        self.preflight_clear = False
        self.report_path = Path(report_path)
        self.report = None

    def request(self, path, method="GET", payload=None):
        """严格解包主程序 success/data，拒绝把错误或裸响应当作真实服务验收数据。"""
        request = Request(
            self.base + path, method=method,
            data=json.dumps(payload).encode() if payload is not None else None,
            headers={**self.headers, "Content-Type": "application/json"},
        )
        with urlopen(request, timeout=20) as response:
            result = json.load(response)
        if not isinstance(result, dict) or result.get("success") is not True or "data" not in result:
            raise RuntimeError("临时工作流请求未取得明确成功回执")
        return result["data"]

    def matching_rows(self):
        """按随机唯一名称读取并在本机再次精确筛选，绝不挑选用户已有工作流。"""
        rows = self.request("workflow/agent?" + urlencode({"name": self.name, "count": 100}))
        if not isinstance(rows, list):
            raise RuntimeError("临时工作流列表响应无效")
        return [row for row in rows if isinstance(row, dict) and row.get("name") == self.name]

    def prepare(self):
        """创建不会自动运行的暂停手动工作流，并取得可验收完整基线。"""
        request = Request(
            self.base + "login/access-token",
            data=urlencode({"username": self.username, "password": self.password}).encode(),
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        )
        with urlopen(request, timeout=20) as response:
            token = json.load(response)["access_token"]
        self.username = self.password = None
        self.headers = {"Authorization": "Bearer " + token}
        if self.matching_rows():
            raise RuntimeError("随机工作流名称已存在，拒绝覆盖")
        self.preflight_clear = True
        payload = {
            "name": self.name, "description": "Native workflow probe before edit.",
            "trigger_type": "manual", "timer": None, "state": "P",
            "run_count": 3, "result": "paused native probe", "current_action": "probe-source",
            "execution_state": {"version": 1, "nodes": {"probe-source": {"state": "finished"}}},
            "event_conditions": {"probe": "preserve"}, "execution_config": {"max_workers": 2},
            "actions": [
                {"id": "probe-source", "type": "SendMessageAction", "name": "probe-source",
                 "position": {"x": 10, "y": 20}, "data": {"title": "unused probe"},
                 "future_node": {"preserve": True}, "inputs": ["context"],
                 "retry": {"max_attempts": 3}},
                {"id": "probe-target", "type": "SendMessageAction", "name": "probe-target",
                 "position": {"x": 40, "y": 180}, "data": {"title": "unused probe"}},
            ],
            "flows": [{"id": "probe-flow", "source": "probe-source", "target": "probe-target",
                       "future_edge": {"preserve": True}}],
        }
        # 在发出创建请求前记录意图；连接中断也按随机名称复读并清理。
        self.create_attempted = True
        self.request("workflow/", "POST", payload)
        rows = self.matching_rows()
        if len(rows) != 1 or type(rows[0].get("id")) is not int:
            raise RuntimeError("无法唯一识别本次临时工作流")
        self.workflow_id = rows[0]["id"]
        baseline = self.request("workflow/" + str(self.workflow_id))
        if (not isinstance(baseline, dict) or baseline.get("name") != self.name
                or baseline.get("state") != "P" or baseline.get("trigger_type") != "manual"
                or type(baseline.get("definition_revision")) is not int
                or not baseline.get("actions") or not baseline.get("flows")
                or baseline["actions"][0].get("future_node") != {"preserve": True}
                or baseline["flows"][0].get("future_edge") != {"preserve": True}):
            raise RuntimeError("临时工作流不满足版本、暂停状态或扩展字段验收前提")
        self.baseline = baseline
        return self.workflow_id

    def finish(self):
        """先复读验收结果，再删除本次临时记录并列表复读确认；清理失败保留对象供重试。"""
        if self.report is None:
            checks = {key: False for key in (
                "revisionIncremented", "descriptionSaved", "graphPreserved", "definitionPreserved", "runtimePreserved")}
            if self.baseline is not None:
                try:
                    current = self.request("workflow/" + str(self.workflow_id))
                    checks["revisionIncremented"] = current.get("definition_revision") == self.baseline["definition_revision"] + 1
                    checks["descriptionSaved"] = current.get("description") == WORKFLOW_EDIT_DESCRIPTION
                    checks["graphPreserved"] = all(current.get(key) == self.baseline.get(key) for key in ("actions", "flows"))
                    checks["definitionPreserved"] = all(current.get(key) == self.baseline.get(key) for key in (
                        "name", "trigger_type", "timer", "event_type", "event_conditions", "execution_config"))
                    checks["runtimePreserved"] = all(current.get(key) == self.baseline.get(key) for key in (
                        "state", "run_count", "result", "current_action", "execution_state", "add_time", "last_time"))
                except Exception:
                    pass
            self.report = {"verified": all(checks.values()), "checks": checks, "cleanupVerified": False}
        try:
            if self.create_attempted and self.preflight_clear:
                rows = self.matching_rows()
                if len(rows) > 1:
                    raise RuntimeError("本次临时工作流身份不唯一")
                for row in rows:
                    row_id = row.get("id")
                    if type(row_id) is not int or (self.workflow_id is not None and row_id != self.workflow_id):
                        raise RuntimeError("临时工作流身份核对失败")
                    self.request("workflow/" + str(row_id), "DELETE")
                if self.matching_rows():
                    raise RuntimeError("临时工作流删除后仍存在")
            self.report["cleanupVerified"] = True
        finally:
            self.report_path.write_text(json.dumps(self.report, ensure_ascii=False, indent=2))
        return self.report


class FileRecognitionLiveProbe:
    """只创建外置任务盘中的空媒体样本，真实后端只读识别，清理严格限于本次所有物。"""

    FILE_NAME = "Running.Point.S01E08.2160p.NF.WEB-DL.DV.H.265.DDP5.1.Atmos-ADWeb.mkv"
    ROOT = Path("/Volumes/DISK/TmpBuild/moviepilot-u01-file-recognition")

    def __init__(self, username, password, port, report_path):
        """瞬时凭据只留内存，目录及文件尚未创建时也可安全执行清理。"""
        self.base = backend_api_base(port)
        self.username, self.password = username, password
        self.report_path = Path(report_path)
        self.directory = None
        self.file_path = None
        self.directory_identity = None
        self.file_identity = None
        self.report = {
            "readOnlyBackend": True, "testFileCreated": False,
            "preflightPassed": False, "cleanupVerified": False,
        }

    @staticmethod
    def identity(value):
        """仅使用设备和 inode 确认本次创建的对象，不能按同名路径删除后来替换的文件。"""
        return value.st_dev, value.st_ino

    def prepare(self):
        """识别独立零字节样本并严格检查真实信封；失败或中断也立即清理本次所有物。"""
        if self.directory is not None:
            raise RuntimeError("文件识别预检不能重复创建样本。")
        try:
            self.ROOT.mkdir(parents=True, exist_ok=True)
            self.directory = Path(tempfile.mkdtemp(prefix="native-file-recognition-", dir=self.ROOT))
            self.directory_identity = self.identity(self.directory.lstat())
            self.file_path = self.directory / self.FILE_NAME
            with self.file_path.open("xb"):
                pass
            self.file_identity = self.identity(self.file_path.lstat())
            self.report["testFileCreated"] = True
            login = Request(
                self.base + "login/access-token",
                data=urlencode({"username": self.username, "password": self.password}).encode(),
                headers={"Content-Type": "application/x-www-form-urlencoded"},
            )
            with urlopen(login, timeout=20) as response:
                token = json.load(response)["access_token"]
            self.username = self.password = None
            if not isinstance(token, str) or not token:
                raise RuntimeError("文件识别预检登录未取得有效会话。")
            request = Request(
                self.base + "media/recognize_file?" + urlencode({"path": str(self.file_path)}),
                headers={"Authorization": "Bearer " + token},
            )
            with urlopen(request, timeout=100) as response:
                payload = json.load(response)
            if (not isinstance(payload, dict) or payload.get("success") is not True
                    or not isinstance(payload.get("message"), str)
                    or not isinstance(payload.get("data"), dict)):
                raise RuntimeError("文件识别预检未取得正式成功信封。")
            media = payload["data"].get("media_info")
            meta = payload["data"].get("meta_info")
            title = media.get("title") if isinstance(media, dict) else None
            if (not isinstance(title, str) or not title.strip() or not isinstance(meta, dict)
                    or type(meta.get("begin_season")) is not int or meta["begin_season"] != 1
                    or type(meta.get("begin_episode")) is not int or meta["begin_episode"] != 8):
                raise RuntimeError("文件识别预检没有得到有效片名和 S01E08。")
            self.report["preflightPassed"] = True
            return {
                "recognitionDirectory": str(self.directory), "recognitionFileName": self.FILE_NAME,
                "recognitionTitle": title.strip(),
            }
        except BaseException:
            self.username = self.password = None
            self.finish()
            raise RuntimeError("文件识别预检失败，未启动 UI 验收。") from None

    def finish(self):
        """仅删除仍属于本次且内容未改变的空样本，再移除空目录，不递归删除意外内容。"""
        clean = True
        if self.directory is not None:
            try:
                directory_stat = self.directory.lstat()
                if (not stat.S_ISDIR(directory_stat.st_mode)
                        or self.identity(directory_stat) != self.directory_identity):
                    clean = False
                else:
                    if self.file_path is not None:
                        try:
                            file_stat = self.file_path.lstat()
                            if (stat.S_ISREG(file_stat.st_mode) and file_stat.st_size == 0
                                    and self.identity(file_stat) == self.file_identity):
                                self.file_path.unlink()
                            else:
                                clean = False
                        except FileNotFoundError:
                            pass
                    if clean:
                        self.directory.rmdir()
            except FileNotFoundError:
                pass
            except OSError:
                clean = False
        self.report["cleanupVerified"] = clean
        self.report_path.write_text(json.dumps(self.report, ensure_ascii=False, indent=2))
        return dict(self.report)


def file_recognition_evidence(value, report, returncode):
    """只保留验收计数、布尔预检和清理结论，失败详情不携带账号活动、路径或响应正文。"""
    keys = ("passedTests", "failedTests", "skippedTests")
    counts = {key: value.get(key) if type(value.get(key)) is int else 0 for key in keys}
    ui_passed = (returncode == 0 and value.get("result") == "Passed"
                 and counts == {"passedTests": 1, "failedTests": 0, "skippedTests": 0})
    checks = {key: report.get(key) is True for key in (
        "readOnlyBackend", "testFileCreated", "preflightPassed", "cleanupVerified",
    )}
    return {
        "result": "Passed" if ui_passed and all(checks.values()) else "Failed",
        **counts, "uiPassed": ui_passed, "fileRecognitionVerification": checks,
        "failedSourceLines": [line for line in value.get("failedSourceLines", []) if type(line) is int],
    }


def live_screenshot_name(target, name):
    """文件识别只导出明确的结果截图；其余既有验收保留原业务截图命名约定。"""
    if not isinstance(name, str):
        return None
    if target == "file-recognition":
        if re.fullmatch(
            r"native-file-recognition-live-result(?:_[0-9]+)?"
            r"(?:_[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12})?\.png", name,
        ):
            return "native-file-recognition-live-result.png"
        return None
    if name.startswith("native-v2-live-") and name.endswith(".png"):
        return name.split("_")[0] + ".png"
    return None


class AgentHistoryLiveProbe:
    """只读挑选可恢复的真实历史，身份仅交付一次性输入通道，报告只保留计数和布尔值。"""

    def __init__(self, username, password, port):
        """保留瞬时登录输入和固定本机地址，不将会话资料写入报告。"""
        self.base = backend_api_base(port)
        self.username, self.password = username, password
        self.report = {
            "verified": False, "readOnly": True, "sessionsListed": 0,
            "detailsRead": 0, "messagesRead": 0, "visibleMessages": 0,
        }

    def request(self, path, headers):
        """业务端点只允许 GET，并严格检查成功信封，错误不包含请求地址或响应正文。"""
        with urlopen(Request(self.base + path, headers=headers), timeout=20) as response:
            result = json.load(response)
        if not isinstance(result, dict) or result.get("success") is not True or "data" not in result:
            raise RuntimeError("历史只读预检未取得明确成功回执")
        return result["data"]

    @staticmethod
    def is_visible_message(message):
        """按原生消息可见规则筛选具备合法身份、时间和基本集合类型的历史消息。"""
        if not isinstance(message, dict):
            return False
        identity, role, timestamp = (message.get(key) for key in ("id", "role", "createdAt"))
        if (not isinstance(identity, str) or not identity.strip()
                or not isinstance(role, str) or not role.strip()
                or type(timestamp) not in (int, float) or not math.isfinite(timestamp)):
            return False
        content = message.get("content", "")
        if not isinstance(content, str) or any(
            not isinstance(message.get(key, []), list) for key in ("tools", "choices", "attachments")
        ):
            return False
        return role == "user" or bool(content.strip()) or any(
            message.get(key) for key in ("tools", "choices", "attachments")
        )

    def prepare(self):
        """认证后只读目录和候选详情；没有已结束且有可见消息的历史时明确失败。"""
        try:
            request = Request(
                self.base + "login/access-token",
                data=urlencode({"username": self.username, "password": self.password}).encode(),
                headers={"Content-Type": "application/x-www-form-urlencoded"},
            )
            with urlopen(request, timeout=20) as response:
                result = json.load(response)
            token = result.get("access_token") if isinstance(result, dict) else None
            if not isinstance(token, str) or not token:
                raise RuntimeError("历史只读预检登录失败")
            headers = {"Authorization": "Bearer " + token}
            rows = self.request("message/agent/sessions?" + urlencode({"page": 1, "count": 30}), headers)
            if not isinstance(rows, list):
                raise RuntimeError("历史只读预检目录无效")
            self.report["sessionsListed"] = len(rows)
            seen = set()
            for row in rows[:30]:
                session_id = row.get("session_id") if isinstance(row, dict) else None
                if not isinstance(session_id, str) or not session_id.strip() or session_id in seen:
                    continue
                seen.add(session_id)
                detail = self.request("message/agent/sessions/" + quote(session_id, safe=""), headers)
                self.report["detailsRead"] += 1
                if (not isinstance(detail, dict) or detail.get("session_id") != session_id
                        or detail.get("is_processing") is not False
                        or not isinstance(detail.get("messages"), list)):
                    continue
                messages = detail["messages"]
                visible = [message for message in messages if self.is_visible_message(message)]
                self.report["messagesRead"] += len(messages)
                self.report["visibleMessages"] += len(visible)
                if visible:
                    self.report["verified"] = True
                    return {"agentSessionID": session_id, "agentMessageID": visible[-1]["id"]}
            raise RuntimeError("没有满足验收条件的已结束可见历史")
        except Exception as error:
            # HTTPError 等异常可能携带真实会话 URL，只向调用方暴露固定失败原因。
            if isinstance(error, HTTPError):
                error.close()
            raise RuntimeError("历史只读预检失败：没有取得可验收的已结束历史。") from None
        finally:
            self.username = self.password = None


def agent_history_evidence(value, report, returncode):
    """真实历史验收仅公开测试计数和布尔结论，丢弃失败详情、身份及无障碍树。"""
    evidence = {
        key: value.get(key) if type(value.get(key)) is int else 0
        for key in ("passedTests", "failedTests", "skippedTests")
    }
    evidence["runnerSucceeded"] = returncode == 0
    evidence["testPassed"] = (
        value.get("result") == "Passed" and evidence["passedTests"] == 1
        and evidence["failedTests"] == 0 and evidence["skippedTests"] == 0 and returncode == 0
    )
    evidence["agentHistoryPreflight"] = {
        key: item for key, item in report.items()
        if key in {"verified", "readOnly", "sessionsListed", "detailsRead", "messagesRead", "visibleMessages"}
        and type(item) in (int, bool)
    }
    return evidence


class AgentEmptyLiveProbe:
    """只读选择已有空闲空会话，前后复读核对；不创建历史或触发任何 Agent 动作。"""

    def __init__(self, username, password, port, access_log_path=None):
        """凭据和真实身份仅留内存，公开报告不保留标题、正文或会话标识。"""
        self.base = backend_api_base(port)
        self.username, self.password = username, password
        self.headers = {}
        self.session_id = None
        self.baseline = None
        self.session_ids = None
        self.access_log_path = Path(access_log_path) if access_log_path is not None else None
        self.access_log_identity = None
        self.access_log_offset = None
        self.access_log_pattern = None
        self.report = {
            "verified": False, "readOnly": True, "sessionsListed": 0, "detailsRead": 0,
            "messagesRead": 0, "processingFalse": False, "postflightVerified": False,
            "sessionUnchanged": False, "sessionSetUnchanged": False,
            "probeBusinessWritesSent": 0, "businessWriteCountersAvailable": False,
            "uiDetailAccessLogAvailable": False, "uiDetailGET200Count": 0,
            "uiDetailGET200Observed": False,
        }

    def request(self, path):
        """只发业务 GET，严格读取正式信封；不探测不存在的写请求统计接口。"""
        with urlopen(Request(self.base + path, headers=self.headers), timeout=20) as response:
            value = json.load(response)
        if (not isinstance(value, dict) or value.get("success") is not True
                or not isinstance(value.get("message"), str) or "data" not in value):
            raise RuntimeError("空会话只读预检未取得正式成功信封。")
        return value["data"]

    @staticmethod
    def listed_session_ids(rows):
        """目录身份须非空且唯一；保留内存集合用于验收后检查，不写入证据。"""
        if not isinstance(rows, list):
            raise ValueError("空会话目录结构无效。")
        ids = [row.get("session_id") if isinstance(row, dict) else None for row in rows]
        if (any(not isinstance(value, str) or not value.strip() for value in ids)
                or len(set(ids)) != len(ids)):
            raise ValueError("空会话目录身份无效。")
        return frozenset(ids)

    @staticmethod
    def is_idle_empty(detail, session_id):
        """严格 Bool false 与真正空数组才是可验收目标，不能把缺字段或零值当空闲。"""
        return (isinstance(detail, dict) and detail.get("session_id") == session_id
                and detail.get("is_processing") is False
                and isinstance(detail.get("messages"), list) and not detail["messages"])

    def start_access_observation(self):
        """预检后记录既有私有 access 日志位置，只接受外置任务盘普通文件和准确详情路由。"""
        if self.access_log_path is None:
            return
        try:
            path = self.access_log_path
            info = path.lstat()
            if (not path.resolve().is_relative_to(EXTERNAL_TEMP_ROOT.resolve())
                    or not stat.S_ISREG(info.st_mode) or info.st_size > 16 * 1024 * 1024):
                return
            data = path.read_bytes()
            route = "/api/v1/message/agent/sessions/" + quote(self.session_id, safe="")
            pattern = re.compile(rb'"GET ' + re.escape(route.encode()) + rb'(?:\?[^ "\r\n]*)? HTTP/[0-9.]+"\s+200(?:\s|$)')
            # 先确认预检的真实 GET 已留下可识别记录；不把任意后台日志误当 access 来源。
            if pattern.search(data) is None:
                return
            self.access_log_identity = (info.st_dev, info.st_ino)
            self.access_log_offset = len(data)
            self.access_log_pattern = pattern
            self.report["uiDetailAccessLogAvailable"] = True
        except (OSError, ValueError):
            return

    def observe_ui_reads(self):
        """自行后读前只数 UI 期间追加的目标 GET 200，原始行、路径及身份从不进入报告。"""
        if self.access_log_identity is None:
            return
        try:
            info = self.access_log_path.lstat()
            if (not stat.S_ISREG(info.st_mode) or (info.st_dev, info.st_ino) != self.access_log_identity
                    or info.st_size < self.access_log_offset
                    or info.st_size - self.access_log_offset > 16 * 1024 * 1024):
                self.report["uiDetailAccessLogAvailable"] = False
                return
            with self.access_log_path.open("rb") as stream:
                stream.seek(self.access_log_offset)
                data = stream.read(16 * 1024 * 1024 + 1)
            if len(data) > 16 * 1024 * 1024:
                self.report["uiDetailAccessLogAvailable"] = False
                return
            count = len(self.access_log_pattern.findall(data))
            self.report["uiDetailGET200Count"] = count
            self.report["uiDetailGET200Observed"] = count > 0
        except OSError:
            self.report["uiDetailAccessLogAvailable"] = False

    def prepare(self):
        """仅登录并读取既有目录和详情；无合格会话时失败，不补造或清空会话。"""
        try:
            request = Request(
                self.base + "login/access-token",
                data=urlencode({"username": self.username, "password": self.password}).encode(),
                headers={"Content-Type": "application/x-www-form-urlencoded"},
            )
            with urlopen(request, timeout=20) as response:
                value = json.load(response)
            token = value.get("access_token") if isinstance(value, dict) else None
            if not isinstance(token, str) or not token:
                raise RuntimeError("空会话只读预检登录失败。")
            self.headers = {"Authorization": "Bearer " + token}
            rows = self.request("message/agent/sessions?" + urlencode({"page": 1, "count": 30}))
            self.session_ids = self.listed_session_ids(rows)
            self.report["sessionsListed"] = len(rows)
            for row in rows:
                session_id = row["session_id"]
                detail = self.request("message/agent/sessions/" + quote(session_id, safe=""))
                self.report["detailsRead"] += 1
                if isinstance(detail, dict) and isinstance(detail.get("messages"), list):
                    self.report["messagesRead"] += len(detail["messages"])
                if not self.is_idle_empty(detail, session_id):
                    continue
                self.session_id, self.baseline = session_id, detail
                self.report["verified"] = self.report["processingFalse"] = True
                self.start_access_observation()
                return {"agentSessionID": session_id}
            raise RuntimeError("没有既有的合法空闲空会话。")
        except Exception as error:
            if isinstance(error, HTTPError):
                error.close()
            self.close()
            raise RuntimeError("空会话只读预检失败，未取得可验收的既有空闲会话。") from None
        finally:
            self.username = self.password = None

    def finish(self):
        """验收后只读复核目标和目录未变，任何异常均留失败布尔值并释放身份引用。"""
        try:
            if self.session_id is None or not self.report["verified"]:
                return self.report
            self.observe_ui_reads()
            detail = self.request("message/agent/sessions/" + quote(self.session_id, safe=""))
            self.report["detailsRead"] += 1
            rows = self.request("message/agent/sessions?" + urlencode({"page": 1, "count": 30}))
            ids = self.listed_session_ids(rows)
            self.report["sessionUnchanged"] = (
                self.is_idle_empty(detail, self.session_id) and detail == self.baseline)
            self.report["sessionSetUnchanged"] = ids == self.session_ids
            self.report["postflightVerified"] = (
                self.report["sessionUnchanged"] and self.report["sessionSetUnchanged"])
        except Exception as error:
            if isinstance(error, HTTPError):
                error.close()
        finally:
            self.close()
        return self.report

    def close(self):
        """清除瞬时凭据与会话资料引用；不请求后端，不修改任何业务状态。"""
        self.username = self.password = None
        self.headers = {}
        self.session_id = self.baseline = self.session_ids = None
        self.access_log_path = self.access_log_identity = self.access_log_offset = self.access_log_pattern = None


def agent_empty_evidence(value, report, returncode):
    """只公开计数和布尔值；UI、实际详情 GET 观察与前后复读须同时成功。"""
    evidence = {
        key: value.get(key) if type(value.get(key)) is int else 0
        for key in ("passedTests", "failedTests", "skippedTests")
    }
    evidence["runnerSucceeded"] = returncode == 0
    evidence["testPassed"] = (
        value.get("result") == "Passed" and evidence["passedTests"] == 1
        and evidence["failedTests"] == 0 and evidence["skippedTests"] == 0 and returncode == 0
        and report.get("verified") is True and report.get("postflightVerified") is True
        and report.get("uiDetailAccessLogAvailable") is True and report.get("uiDetailGET200Observed") is True
        and type(report.get("uiDetailGET200Count")) is int and report["uiDetailGET200Count"] >= 1)
    allowed = {
        "verified", "readOnly", "sessionsListed", "detailsRead", "messagesRead", "processingFalse",
        "postflightVerified", "sessionUnchanged", "sessionSetUnchanged",
        "probeBusinessWritesSent", "businessWriteCountersAvailable",
        "uiDetailAccessLogAvailable", "uiDetailGET200Count", "uiDetailGET200Observed",
    }
    evidence["agentEmptyPreflight"] = {
        key: item for key, item in report.items() if key in allowed and type(item) in (int, bool)
    }
    return evidence


class SessionInputServer(HTTPServer):
    """只向持有一次性随机口令的本机测试运行器交付一次输入。"""

    def __init__(self, payload):
        """绑定动态回环端口，不向局域网暴露真实账号或重复提供凭据。"""
        self.payload = payload
        self.nonce = secrets.token_urlsafe(40)
        self.lock = threading.Lock()
        super().__init__(("127.0.0.1", 0), SessionInputHandler)


class SessionInputHandler(BaseHTTPRequestHandler):
    """不记录路径、头部或正文；成功交付后立即销毁服务持有的凭据引用。"""

    def log_message(self, *_):
        """关闭 HTTP 默认日志，防止认证输入进入控制台或文件。"""

    def do_GET(self):
        """验证随机能力和固定路径，只允许取得一次凭据。"""
        with self.server.lock:
            valid = (
                self.path == "/session-input"
                and secrets.compare_digest(
                    self.headers.get("X-MoviePilot-Live-Test", ""), self.server.nonce
                )
                and self.server.payload is not None
            )
            data = json.dumps(self.server.payload).encode() if valid else b"{}"
            self.server.payload = None if valid else self.server.payload
        self.send_response(200 if valid else 403)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def next_page_identities(username, password, port=3001):
    """只读获取真实下一页标识，用来独立确认 UI 自动翻页，令牌不离开本函数。"""
    base = backend_api_base(port)
    body = urlencode({"username": username, "password": password}).encode()
    request = Request(
        base + "login/access-token", data=body,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
    )
    with urlopen(request, timeout=20) as response:
        token = json.load(response)["access_token"]
    request = Request(
        base + "discover/tmdb_movies?page=2",
        headers={"Authorization": "Bearer " + token},
    )
    with urlopen(request, timeout=45) as response:
        rows = json.load(response)["data"]
    return [
        "|".join((
            item.get("media_source") or "themoviedb",
            str(item.get("media_id") or item["tmdb_id"]),
            item.get("type") or "电影",
        ))
        for item in rows
    ]


def backend_api_base(port):
    """构造固定 IPv4 loopback 的 API 地址，不接受任意服务器或局域网目标。"""
    if not isinstance(port, int) or not (1024 <= port <= 65535):
        raise ValueError("验收只允许连接本机动态端口。")
    return f"http://127.0.0.1:{port}/api/v1/"


def agent_selection_restorer(username, password, port):
    """只在内存中保存原选择和一次性授权，验收完成后原样恢复助手配置。"""
    base = backend_api_base(port)
    request = Request(
        base + "login/access-token",
        data=urlencode({"username": username, "password": password}).encode(),
    )
    with urlopen(request, timeout=20) as response:
        token = json.load(response)["access_token"]
    headers = {"Authorization": "Bearer " + token}
    with urlopen(Request(base + "user/config/AgentPet", headers=headers), timeout=20) as response:
        original = json.load(response)["data"]["value"]

    def restore():
        """使用原始值恢复配置并读取确认，不保留服务端资料。"""
        request = Request(
            base + "user/config/AgentPet", data=json.dumps(original).encode(),
            headers={**headers, "Content-Type": "application/json"}, method="POST",
        )
        with urlopen(request, timeout=20) as response:
            if not json.load(response).get("success"):
                raise RuntimeError("无法恢复原助手选择")
        with urlopen(Request(base + "user/config/AgentPet", headers=headers), timeout=20) as response:
            if json.load(response)["data"]["value"] != original:
                raise RuntimeError("助手选择恢复校验失败")
        print("Original AgentPet selection restored.", flush=True)
    return restore


def settings_restorer(username, password, port, report_path=None):
    """只在内存保存本次可写配置，结束时恢复变化项并复读，异常也不泄露原值。"""
    base = backend_api_base(port)
    request = Request(
        base + "login/access-token",
        data=urlencode({"username": username, "password": password}).encode(),
    )
    with urlopen(request, timeout=20) as response:
        token = json.load(response)["access_token"]
    headers = {"Authorization": "Bearer " + token}
    keys = ("RssSites", "IndexerSites", "SubscribeFilterRuleGroups",
            "BestVersionFilterRuleGroups", "SearchFilterRuleGroups", "SEARCH_SOURCE")

    def read_setting(key):
        """读取明确含 value 的设置，不把缺键响应当作可恢复的空值。"""
        with urlopen(Request(base + "system/setting/" + key, headers=headers), timeout=20) as response:
            result = json.load(response)
        if (result.get("success") is not True or not isinstance(result.get("data"), dict)
                or "value" not in result["data"]):
            raise RuntimeError("真实配置备份或恢复读取失败")
        return result["data"]["value"]

    def read_mode():
        """只读订阅模式，不保留完整系统变量与其他私有配置。"""
        with urlopen(Request(base + "system/env", headers=headers), timeout=20) as response:
            result = json.load(response)
        if (result.get("success") is not True or not isinstance(result.get("data"), dict)
                or "SUBSCRIBE_MODE" not in result["data"]):
            raise RuntimeError("真实订阅模式备份或恢复读取失败")
        return result["data"]["SUBSCRIBE_MODE"]

    original = {key: read_setting(key) for key in keys}
    original_mode = read_mode()

    def restore():
        """逐项重试恢复并复读，记录不含配置值的结果，失败仍继续恢复其他字段。"""
        items = []
        for key in (*original, "SUBSCRIBE_MODE"):
            value = original_mode if key == "SUBSCRIBE_MODE" else original[key]
            verified = False
            for attempt in range(1, 4):
                try:
                    current = read_mode() if key == "SUBSCRIBE_MODE" else read_setting(key)
                    if current != value:
                        request = Request(
                            base + ("system/env" if key == "SUBSCRIBE_MODE" else "system/setting/" + key),
                            data=json.dumps({key: value} if key == "SUBSCRIBE_MODE" else value).encode(),
                            headers={**headers, "Content-Type": "application/json"}, method="POST",
                        )
                        with urlopen(request, timeout=20) as response:
                            if json.load(response).get("success") is not True:
                                raise RuntimeError("恢复回执失败")
                    confirmed = read_mode() if key == "SUBSCRIBE_MODE" else read_setting(key)
                    if confirmed != value:
                        raise RuntimeError("恢复复读失败")
                    verified = True
                    break
                except Exception:
                    continue
            items.append({"key": key, "verified": verified, "attempts": attempt})
        failed = sum(not item["verified"] for item in items)
        report = {"verified": failed == 0, "items": items}
        if report_path is not None:
            Path(report_path).write_text(json.dumps(report, ensure_ascii=False, indent=2))
        if failed:
            raise RuntimeError(f"真实设置恢复有 {failed} 项未确认，需保留会话继续处理")
        print("Original settings restored and verified.", flush=True)
        return report
    return restore


def settings_outcomes(exported):
    """只保留测试代码预先定义的执行结果，丢弃账号、站点和 XCTest 活动文本。"""
    allowed = {
        "订阅站点范围已通过真实页面修改并保存。",
        "真实服务没有启用站点，订阅站点保存未执行；继续验收媒体源。",
        "真实服务策略未显示订阅搜索入口；继续验收媒体源。",
        "媒体源已通过真实页面修改并保存；原配置由验收脚本恢复并复读验证。",
    }
    outcomes = []
    for row in json.loads((exported / "manifest.json").read_text()):
        for attachment in row.get("attachments", []):
            name = attachment.get("suggestedHumanReadableName", "")
            if not (name == "settings-live-outcome" or name.startswith("settings-live-outcome_")):
                continue
            path = (exported / attachment["exportedFileName"]).resolve()
            if path.parent != exported.resolve():
                continue
            content = path.read_text().strip()
            if content in allowed and content not in outcomes:
                outcomes.append(content)
    return outcomes


def main():
    """运行已构建的原生 UI 测试，仅保留业务截图和无凭据的通过/失败摘要。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--derived-data", type=Path, required=True)
    parser.add_argument("--project", type=Path, default=Path("apple/MoviePilot.xcodeproj"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument(
        "--target", choices=("media", "plugins", "agent", "agent-history", "agent-empty", "settings", "workflow", "dashboard", "file-recognition", "app-policy"),
        default="media",
    )
    parser.add_argument("--backend-port", type=int, default=3001)
    parser.add_argument("--username", default="admin")
    parser.add_argument("--backend-url", help="仅 app-policy 只读核验允许指定 HTTPS 演示服务地址，不接受内嵌凭据")
    parser.add_argument("--policy-admin", action="store_true", help="app-policy 追加管理员专属系统检查，只读不保存")
    parser.add_argument("--agent-access-log", type=Path, help="agent-empty 详情 GET 验收所需的本任务外置私有 access 日志（只读）")
    args = parser.parse_args()
    backend_url = backend_api_base(args.backend_port).removesuffix("api/v1/")
    if args.backend_url:
        parsed = urlsplit(args.backend_url)
        if (args.target != "app-policy" or parsed.scheme != "https" or not parsed.hostname
                or parsed.username or parsed.password or parsed.query or parsed.fragment):
            parser.error("远程地址仅允许 app-policy 的纯 HTTPS 服务地址")
        backend_url = args.backend_url.rstrip("/") + "/"
    output = args.output.resolve()
    permitted = (
        Path("/Volumes/DISK/TmpBuild").resolve(),
        Path.home() / "Library/Caches/MoviePilotSimulator",
    )
    if not any(output.is_relative_to(root) for root in permitted):
        raise SystemExit("验收产物只能位于外置任务目录或专用模拟器缓存。")
    output.mkdir(parents=True, exist_ok=False)
    username = args.username
    password = getpass.getpass("Backend password (hidden): ")
    history_probe = AgentHistoryLiveProbe(username, password, args.backend_port) if args.target == "agent-history" else None
    empty_probe = AgentEmptyLiveProbe(
        username, password, args.backend_port, args.agent_access_log,
    ) if args.target == "agent-empty" else None
    readonly_probe = history_probe or empty_probe
    readonly_evidence = agent_history_evidence if history_probe is not None else agent_empty_evidence
    history_input = {}
    if readonly_probe is not None:
        try:
            history_input = readonly_probe.prepare()
        except Exception:
            evidence = readonly_evidence({}, readonly_probe.report, 1)
            (output / "summary.json").write_text(json.dumps(evidence, ensure_ascii=False, indent=2))
            print(json.dumps(evidence, ensure_ascii=False), flush=True)
            username = password = None
            raise SystemExit("会话只读预检失败，未启动 UI 验收。") from None
    identities = (
        next_page_identities(username, password, port=args.backend_port)
        if args.target == "media" else []
    )
    restore_selection = (
        agent_selection_restorer(username, password, args.backend_port)
        if args.target == "agent" else (
            settings_restorer(username, password, args.backend_port, output / "restoration.json")
            if args.target == "settings" else None
        )
    )
    workflow_probe = (
        WorkflowLiveProbe(username, password, args.backend_port, output / "workflow-verification.json")
        if args.target == "workflow" else None
    )
    if workflow_probe is not None:
        restore_selection = workflow_probe.finish
    server = SessionInputServer({
        "username": username, "password": password, "nextPageIdentities": identities,
        "backendURL": backend_url, **history_input,
    })
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    environment = dict(os.environ)
    environment["TEST_RUNNER_MOVIEPILOT_NATIVE_V2_LIVE_INPUT_PORT"] = str(server.server_port)
    environment["TEST_RUNNER_MOVIEPILOT_NATIVE_V2_LIVE_NONCE"] = server.nonce
    if args.target == "app-policy":
        environment["TEST_RUNNER_MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] = "app-policy-check"
        environment["TEST_RUNNER_MOVIEPILOT_NATIVE_V2_POLICY_ADMIN"] = "1" if args.policy_admin else "0"
    environment["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
    temporary = live_temporary_root() / ("native-v2-live-" + secrets.token_hex(8))
    temporary.mkdir(parents=True)
    environment["TMPDIR"] = str(temporary)
    # 模拟器安装器不能稳定读取外置卷中的测试副本；把已构建 Products staged 到内置缓存。
    simulator_cache = Path.home() / "Library/Caches/MoviePilotSimulator" / (
        "native-v2-live-" + secrets.token_hex(8)
    )
    simulator_products = simulator_cache / "Products"
    simulator_cache.mkdir(parents=True, exist_ok=False)
    try:
        shutil.copytree(args.derived_data.resolve() / "Build/Products", simulator_products, symlinks=True)
        staged_runs = list(simulator_products.glob("*.xctestrun"))
        if len(staged_runs) != 1:
            raise RuntimeError("需要唯一的 staged build-for-testing xctestrun 产物")
    except BaseException:
        server.payload = None
        server.shutdown()
        server.server_close()
        thread.join()
        shutil.rmtree(simulator_cache, ignore_errors=True)
        shutil.rmtree(temporary, ignore_errors=True)
        if empty_probe is not None:
            empty_probe.close()
        raise
    staged_run = staged_runs[0]
    raw = simulator_cache / "smoke.xcresult"
    exported = simulator_cache / "attachments"
    command = [
        "xcodebuild", "test-without-building",
        "-destination", "platform=iOS Simulator,id=" + args.device,
        "-xctestrun", str(staged_run), "-clonedSourcePackagesDirPath",
        "/Volumes/DISK/Xcode/SourcePackages", "-resultBundlePath", str(raw),
        "-parallel-testing-enabled", "NO", "-test-timeouts-enabled", "YES",
        "-default-test-execution-time-allowance", "900",
        "-maximum-test-execution-time-allowance", "900",
        "-only-testing:MoviePilotUITests/NativeV2EntryTests/" + (
            {"media": "testLiveBackendReadOnlyMediaScreens",
             "app-policy": "testLiveBackendReadOnlyMediaScreens",
             "plugins": "testLivePluginFormsAndVueSheetTakeover",
             "agent": "testLiveAgentPetRestoresAfterDialogs",
             "agent-history": "testLiveBackendAgentHistoryRestoresCanonicalMessages",
             "agent-empty": "testLiveBackendAgentEmptyHistoryConfirmsIdle",
             "file-recognition": "testLiveBackendFileRecognitionDisplaysMedia",
             "settings": "testLiveBackendSettingsLoadAndSave",
            "workflow": "testLiveBackendWorkflowBasicEdit",
            "dashboard": "testLiveBackendDashboardRefreshesWhileVisible"}[args.target]
        ),
        "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_ALLOWED=YES",
    ]
    evidence = {}
    value = {}
    result = None
    restored = None
    recognition_probe = None
    try:
        if args.target == "file-recognition":
            recognition_probe = FileRecognitionLiveProbe(
                username, password, args.backend_port, output / "file-recognition-verification.json",
            )
            recognition_input = recognition_probe.prepare()
            with server.lock:
                server.payload.update(recognition_input)
        if workflow_probe is not None:
            workflow_id = workflow_probe.prepare()
            with server.lock:
                server.payload["workflowID"] = workflow_id
        # 原始输出只留内存，避免 XCTest 的输入活动包含账号或密码。
        result = subprocess.run(command, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        summary = subprocess.run(
            ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(raw), "--format", "json"],
            env=environment, capture_output=True, text=True, check=True,
        )
        tests = subprocess.run(
            ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(raw)],
            env=environment, capture_output=True, text=True, check=True,
        )
        value = json.loads(summary.stdout)
        test_tree = json.loads(tests.stdout)
        evidence = {key: value.get(key) for key in ("result", "passedTests", "failedTests", "skippedTests")}
        evidence["backend"] = backend_url
        evidence["failedTestIds"] = [
            item.get("testIdentifierString")
            for item in value.get("testFailures", [])
            if isinstance(item.get("testIdentifierString"), str)
        ]
        evidence["failureDetails"] = [
            re.sub(r"(?i)bearer\s+[A-Za-z0-9._-]+", "Bearer [redacted]", detail)
            .replace(username, "[redacted]")
            .replace(password, "[redacted]")[:1200]
            for item in value.get("testFailures", [])
            if isinstance(item.get("failureText"), str)
            for detail in [item["failureText"]]
        ]
        def collect_source_lines(node):
            """仅收集 UI 测试自身的失败源码行号，避免输出 XCTest 活动内容。"""
            source = node.get("sourceLocation", {})
            path = source.get("filePath", "")
            line = source.get("lineNumber")
            lines = [line] if (
                node.get("result") == "Failed"
                and path.endswith("NativeV2EntryTests.swift")
                and isinstance(line, int)
            ) else []
            for child in node.get("children", []):
                lines.extend(collect_source_lines(child))
            return lines

        source_lines = {
            line
            for node in test_tree.get("testNodes", [])
            for line in collect_source_lines(node)
        }
        log_text = result.stdout.decode("utf-8", errors="replace")
        if not (value.get("passedTests") or value.get("failedTests") or value.get("skippedTests")):
            lines = log_text.splitlines()
            evidence["runnerErrors"] = [
                re.sub(r"(?i)bearer\s+[A-Za-z0-9._-]+", "Bearer [redacted]", "\n".join(lines[index:index + 6]))
                .replace(username, "[redacted]").replace(password, "[redacted]")[:2000]
                for index, line in enumerate(lines)
                if any(marker in line for marker in ("error:", "Error Domain=", "Testing failed:"))
            ][:8]
        source_lines.update(
            int(line)
            for line in re.findall(
                r"NativeV2EntryTests\.swift:(\d+):\s+error:", log_text
            )
        )
        source_lines.update(
            int(match.group(1))
            for item in value.get("testFailures", [])
            if isinstance(item.get("failureText"), str)
            for match in [re.search(r"NativeV2EntryTests\.swift:(\d+)", item["failureText"])]
            if match is not None
        )
        evidence["failedSourceLines"] = sorted(source_lines)
        if args.target in ("dashboard", "agent-history", "agent-empty", "file-recognition", "app-policy"):
            # XCTest 失败详情可能包含真实卡片的无障碍树；该目标只保留计数与测试源码行号。
            evidence.pop("failureDetails", None)
            evidence.pop("runnerErrors", None)
        if readonly_probe is not None:
            evidence = readonly_evidence(value, readonly_probe.report, result.returncode)
        (output / "summary.json").write_text(json.dumps(evidence, ensure_ascii=False, indent=2))
        if args.target in ("media", "plugins", "settings", "file-recognition"):
            exported.mkdir(parents=True, exist_ok=True)
            subprocess.run(
                ["xcrun", "xcresulttool", "export", "attachments", "--path", str(raw), "--output-path", str(exported)],
                env=environment, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True,
            )
            for row in json.loads((exported / "manifest.json").read_text()):
                for attachment in row.get("attachments", []):
                    name = attachment.get("suggestedHumanReadableName", "")
                    screenshot_name = live_screenshot_name(args.target, name)
                    if screenshot_name is not None:
                        shutil.copy2(exported / attachment["exportedFileName"], output / screenshot_name)
        if args.target == "settings":
            evidence["settingsOutcomes"] = settings_outcomes(exported)
            (output / "summary.json").write_text(json.dumps(evidence, ensure_ascii=False, indent=2))
        if workflow_probe is None and args.target != "file-recognition" and empty_probe is None:
            print(json.dumps(evidence, ensure_ascii=False), flush=True)
    finally:
        server.payload = None
        server.shutdown()
        server.server_close()
        thread.join()
        # 先停止客户端，防止仍在执行的 UI 保存请求覆盖恢复结果。
        subprocess.run(
            ["xcrun", "simctl", "terminate", args.device, "com.moviepilot.app"],
            env=environment, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        shutil.rmtree(raw, ignore_errors=True)
        shutil.rmtree(exported, ignore_errors=True)
        shutil.rmtree(simulator_cache, ignore_errors=True)
        shutil.rmtree(temporary, ignore_errors=True)
        if empty_probe is not None:
            empty_report = empty_probe.finish()
            evidence = agent_empty_evidence(value, empty_report, result.returncode if result is not None else 1)
            (output / "summary.json").write_text(json.dumps(evidence, ensure_ascii=False, indent=2))
            print(json.dumps(evidence, ensure_ascii=False), flush=True)
        if recognition_probe is not None:
            recognition_report = recognition_probe.finish()
            evidence = file_recognition_evidence(
                evidence, recognition_report, result.returncode if result is not None else 1,
            )
            evidence["backend"] = backend_url
            (output / "summary.json").write_text(json.dumps(evidence, ensure_ascii=False, indent=2))
            print(json.dumps(evidence, ensure_ascii=False), flush=True)
        if restore_selection is not None:
            while True:
                try:
                    restored = restore_selection()
                    break
                except (Exception, KeyboardInterrupt):
                    # 原值只在闭包内存中；恢复未确认时保留进程，不丢弃唯一备份。
                    print("恢复尚未确认，内存备份已保留；修复本机服务后按回车重试。", flush=True)
                    try:
                        input()
                    except (EOFError, KeyboardInterrupt):
                        threading.Event().wait(30)
        username = password = None
    if workflow_probe is not None:
        evidence["workflowVerification"] = restored
        if not restored or not restored.get("verified") or not restored.get("cleanupVerified"):
            evidence["result"] = "Failed"
        (output / "summary.json").write_text(json.dumps(evidence, ensure_ascii=False, indent=2))
        print(json.dumps(evidence, ensure_ascii=False), flush=True)
    passed = evidence.get("testPassed") if readonly_probe is not None else evidence.get("result") != "Failed"
    raise SystemExit(result.returncode if result is not None and passed else 1)


if __name__ == "__main__":
    main()
