"""约束系统 Files 验收回执，错误 MIME、截断或错文件不能形成通过证据。"""

import importlib.util
import json
from pathlib import Path
import threading
import unittest
from urllib.error import HTTPError
from urllib.request import Request, urlopen


SPEC = importlib.util.spec_from_file_location(
    "html_file_acceptance", Path(__file__).resolve().parents[1] / "ios/html-file-acceptance-fixture.py")
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class HTMLFileAcceptanceFixtureTests(unittest.TestCase):
    """每个案例使用独立回环服务，只发送内存中的合成字幕。"""

    def setUp(self):
        """启动独占服务，保留真实 HTTP 请求与服务回执边界。"""
        self.server = MODULE.HTMLFileAcceptanceFixture(0)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"
        self.boundary = "independent-test-boundary"
        self.body = (
            f'--{self.boundary}\r\nContent-Disposition: form-data; name="files"; filename="{MODULE.FILE_NAME}"\r\n'
            'Content-Type: application/x-subrip\r\n\r\n'
        ).encode() + MODULE.FILE_BYTES + f"\r\n--{self.boundary}--\r\n".encode()

    def tearDown(self):
        """关闭本案例服务，不清理或读取用户下载目录。"""
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def post(self, body, *, kind="multipart/form-data", authenticated=True):
        """提交实际 multipart 请求，HTTP 错误也必须读取明确状态。"""
        headers = {"Content-Type": kind + "; boundary=" + self.boundary}
        if authenticated:
            headers["Authorization"] = "Bearer synthetic-native-a"
        request = Request(self.base + "/a/api/v1/plugin/VueCompatDemo/inspect_file", data=body, headers=headers)
        try:
            response = urlopen(request, timeout=5)
        except HTTPError as error:
            response = error
        with response:
            return response.status, json.load(response)

    def test_download_and_exact_receipt_share_current_unique_identity(self):
        """下载实际字节、元数据和上传回执必须对应同一随机命名文件。"""
        with urlopen(self.base + "/__html-file/receipt", timeout=5) as response:
            expected = json.load(response)["expected"]
        with urlopen(self.base + "/download/" + expected["name"], timeout=5) as response:
            self.assertEqual(response.read(), MODULE.FILE_BYTES)
        status, result = self.post(self.body)
        self.assertEqual(status, 200)
        self.assertEqual(result["data"], expected)
        self.assertEqual(self.server.receipts, [expected])

    def test_wrong_bytes_and_identity_do_not_create_receipts(self):
        """同长度错内容和同内容错文件名都不能被判为验收通过。"""
        wrong = bytes([MODULE.FILE_BYTES[0] ^ 1]) + MODULE.FILE_BYTES[1:]
        for body in (self.body.replace(MODULE.FILE_BYTES, wrong), self.body.replace(MODULE.FILE_NAME.encode(), b"old.srt")):
            self.assertEqual(self.post(body)[0], 422)
        self.assertEqual(self.server.receipts, [])

    def test_mixed_and_truncated_multipart_are_rejected(self):
        """宽松 MIME parser 能解出 payload 的混合或截断正文仍必须拒绝。"""
        self.assertEqual(self.post(self.body, kind="multipart/mixed")[0], 422)
        truncated = self.body.removesuffix(f"--{self.boundary}--\r\n".encode())
        self.assertEqual(self.post(truncated)[0], 422)
        self.assertEqual(self.server.receipts, [])

    def test_authentication_and_size_limit_precede_receipt(self):
        """没有合成身份或超限正文不能进入成功回执。"""
        self.assertEqual(self.post(self.body, authenticated=False)[0], 401)
        self.assertEqual(self.post(b"x" * 65537)[0], 413)
        self.assertEqual(self.server.receipts, [])

    def test_remote_entry_identity_and_served_hash_match_current_module(self):
        """入口带本轮唯一标识，正式资源认证后的实收源码摘要必须匹配清单。"""
        with urlopen(self.base + "/a/api/v1/plugin/remotes?token=moviepilot", timeout=5) as response:
            remote = json.load(response)[0]
        self.assertIn(MODULE.FILE_NAME, remote["url"])
        request = Request(self.base + "/a" + remote["url"], headers={
            "Authorization": "Bearer synthetic-native-a",
            "Cookie": "MoviePilot=" + MODULE.NATIVE.NativeHandler.resource_token("a"),
        })
        with urlopen(request, timeout=5) as response:
            self.assertEqual(response.read(), MODULE.REMOTE.encode())
        with urlopen(self.base + "/__html-file/receipt", timeout=5) as response:
            module = json.load(response)["module"]
        self.assertEqual(remote["bundle_hash"], module["sha256"])
        self.assertEqual(module["served"], [module["sha256"]])


if __name__ == "__main__":
    unittest.main()
