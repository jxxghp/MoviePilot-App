#!/usr/bin/env python3
"""经正式联邦插件容器验收系统 Files；只收合成小文件，不连接真实后端。"""

import argparse
from email import policy
from email.parser import BytesParser
import hashlib
import importlib.util
from pathlib import Path
import secrets
from urllib.parse import parse_qs, quote, urlsplit


SPEC = importlib.util.spec_from_file_location("native_fixture", Path(__file__).with_name("native-v2-fixture.py"))
NATIVE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(NATIVE)
FILE_NAME = "MoviePilot-chooser-" + secrets.token_hex(6) + ".srt"
FILE_BYTES = ("1\n00:00:00,000 --> 00:00:01,000\nMoviePilot 文件选择验收。" + FILE_NAME + "\n").encode()
FILE_SHA256 = hashlib.sha256(FILE_BYTES).hexdigest()

REMOTE = r"""
let sharedScope;
// 按正式联邦协议保存宿主提供的共享模块，不创建替代运行时。
export function init(scope) { sharedScope = scope; }
// 从宿主的真实 Vue 实例构造原生 input 验收组件。
export async function get() {
  const entry = Object.values(sharedScope.vue)[0];
  const Vue = typeof entry.lib === 'function' ? await entry.lib() : (await entry.get())();
  const component = Vue.defineComponent({
    props: { api: { type: Object, required: true } },
    // 只记录原 input 的 change 与后端回执，不伪造选择事件或 FileList。
    setup(props) {
      const status = Vue.ref('等待系统文件选择');
      const activation = Vue.ref('尚未收到 click');
      let changes = 0;
      // 仅观察真实事件的目标与可信标记，不调用 click 或改变默认激活。
      function observeActivation(kind, event) {
        activation.value = kind + ':' + event.isTrusted + ':' + event.defaultPrevented;
      }
      // FormData 先持有真实 File，再清空 input，以便相同文件再次触发 change。
      async function receive(event) {
        const input = event.target;
        const files = Array.from(input.files || []);
        if (files.length !== 1) { status.value = '文件数量错误'; return; }
        changes += 1;
        const data = new FormData();
        data.append('files', files[0]);
        input.value = '';
        try {
          const result = await props.api.post('plugin/VueCompatDemo/inspect_file', data);
          if (result.success !== true || !result.data) throw new Error('没有成功回执');
          status.value = '字节校验通过 · change ' + changes + ' · ' + result.data.size
            + ' bytes · input ' + input.files.length + ' · ' + result.data.sha256;
        } catch (error) { status.value = '上传失败：' + error.message; }
      }
      return () => Vue.h('div', { style: 'padding:32px;font-size:18px;' }, [
        Vue.h('h2', '系统 Files 验收'),
        Vue.h('label', { for: 'evidence-file', onClick: event => observeActivation('label', event) }, '选择验收字幕'),
        Vue.h('input', { id: 'evidence-file', type: 'file', accept: '.srt', onChange: receive,
          onClick: event => observeActivation('input', event),
          style: 'display:block;margin:24px 0;font-size:18px;' }),
        Vue.h('p', { role: 'status', style: 'overflow-wrap:anywhere;' }, status.value),
        Vue.h('p', '激活观察：' + activation.value),
      ]);
    },
  });
  return () => ({ __esModule: true, default: component });
}
"""


class HTMLFileAcceptanceHandler(NATIVE.NativeHandler):
    """沿用合成认证和插件目录，只替换本次联邦模块及严格的字节回执。"""

    def dispatch(self):
        """提供 Safari 下载源和只接收已知合成文件的 multipart 端点。"""
        path = urlsplit(self.path).path
        if path == "/download/" + FILE_NAME and self.command == "GET":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", "attachment; filename*=UTF-8''" + quote(FILE_NAME))
            self.send_header("Content-Length", str(len(FILE_BYTES)))
            self.end_headers()
            self.wfile.write(FILE_BYTES)
            return
        if path == "/__html-file/receipt" and self.command == "GET":
            with self.server.lock:
                receipt = list(self.server.receipts)
                modules = list(self.server.loaded_modules)
            self.reply(200, {"receipts": receipt, "expected": {
                "name": FILE_NAME, "size": len(FILE_BYTES), "sha256": FILE_SHA256},
                "module": {"sha256": hashlib.sha256(REMOTE.encode()).hexdigest(), "served": modules}})
            return
        if path == "/a/api/v1/plugin/VueCompatDemo/inspect_file" and self.command == "POST":
            self.inspect_file()
            return
        super().dispatch()

    def inspect_file(self):
        """限制正文与身份，实际解析 multipart 并比较文件名、长度和完整内容。"""
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
        if self.headers.get("Authorization") != "Bearer synthetic-native-a":
            self.reply(401, {"success": False})
            return
        if not 0 < length <= 65536:
            self.reply(413, {"success": False})
            return
        content_type = self.headers.get("Content-Type", "")
        body = self.rfile.read(length)
        try:
            message = BytesParser(policy=policy.default).parsebytes(
                b"Content-Type: " + content_type.encode("ascii") + b"\r\nMIME-Version: 1.0\r\n\r\n" + body)
            boundary = message.get_boundary()
            complete = boundary and body.endswith(b"\r\n--" + boundary.encode("ascii") + b"--\r\n")
        except (UnicodeError, ValueError):
            self.reply(422, {"success": False})
            return
        parts = list(message.iter_parts()) if message.is_multipart() else []
        if (message.get_content_type() != "multipart/form-data" or not complete or message.defects
                or any(part.defects for part in parts) or len(parts) != 1
                or parts[0].get_content_disposition() != "form-data"
                or parts[0].get_param("name", header="content-disposition") != "files"
                or parts[0].get_filename() != FILE_NAME or parts[0].get_payload(decode=True) != FILE_BYTES):
            self.reply(422, {"success": False, "message": "合成文件内容不匹配"})
            return
        receipt = {"name": FILE_NAME, "size": len(FILE_BYTES), "sha256": FILE_SHA256}
        with self.server.lock:
            self.server.receipts.append(receipt)
        self.reply(200, {"success": True, "data": receipt})

    def plugin_remotes_endpoint(self, name):
        """每轮更新入口 URL 并发布源码摘要，避免旧联邦磁盘缓存替代本轮模块。"""
        query = parse_qs(urlsplit(self.path).query)
        if name != "a" or query.get("token") != ["moviepilot"]:
            self.reply(403, {"success": False})
            return
        digest = hashlib.sha256(REMOTE.encode()).hexdigest()
        self.reply(200, [{
            "id": "VueCompatDemo", "name": "合成远程组件插件", "version": "1.2.0",
            "url": "/api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js?v=" + FILE_NAME,
            "bundle_hash": digest,
        }])

    def plugin_remote_entry_js_endpoint(self, name):
        """保持正式资源认证校验，返回不替换 input 或伪造 FileList 的最小 Vue 模块。"""
        if (name != "a" or self.headers.get("Authorization") != "Bearer synthetic-native-a"
                or self.headers.get("Cookie") != f"MoviePilot={self.resource_token(name)}"):
            self.reply(401, {"success": False})
            return
        data = REMOTE.encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/javascript; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)
        with self.server.lock:
            self.server.loaded_modules.append(hashlib.sha256(data).hexdigest())


class HTMLFileAcceptanceFixture(NATIVE.NativeFixture):
    """在独占回环端口运行，回执仅存内存，退出后不留下业务数据。"""

    def __init__(self, port):
        """复用原生 API 夹具，替换请求类并初始化空回执。"""
        super().__init__(port)
        self.RequestHandlerClass = HTMLFileAcceptanceHandler
        self.receipts = []
        self.loaded_modules = []


def main():
    """显式启动专用验收服务，端口由调用者选择并在退出时关闭。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=5337)
    args = parser.parse_args()
    server = HTMLFileAcceptanceFixture(args.port)
    print(f"HTML Files fixture: 127.0.0.1:{server.server_port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
