package com.moviepilot.tv

import android.graphics.Bitmap
import android.graphics.Color as AndroidColor
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import java.util.Locale

/** 电视端当前配对会话的扫码地址、短码、有效期和展示信息。 */
data class TvPairingSessionInfo(
    val pairingUrl: String,
    val displayCode: String,
    val compactCode: String,
    val endpoint: String,
    val qrBitmap: Bitmap?,
    val expiresInSeconds: Int = TvPairingServer.PAIRING_TTL_SECONDS,
)

/**
 * Android TV 局域网免密扫码配对服务（与 Apple TV / 鸿蒙智慧屏完全一致的协议）：
 * - GET /pair?t=<token>&code=<code6>：手机系统相机直接扫码时的网页兜底入口（支持账号密码登录与可选令牌粘贴）
 * - POST /pair/submit：接收手机端 MoviePilot App 提交的 { token, server, access_token } 或网页提交的 { token, server, username, password }
 * 令牌单次有效，授权成功后立即销毁，防止重放。
 */
class TvPairingServer(
    private val onPasswordLogin: (suspend (serverUrl: String, username: String, password: String) -> Result<Unit>)? = null,
    private val onAuthorized: suspend (serverUrl: String, accessToken: String) -> Result<Unit>,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null

    @Volatile
    private var activeToken: String = ""

    @Volatile
    private var activeCompactCode: String = ""

    /** 启动新一轮配对，旧二维码与监听端口同时失效。 */
    fun start(): TvPairingSessionInfo {
        stop()
        val socket = ServerSocket(0)
        serverSocket = socket
        val port = socket.localPort
        val host = resolveLanIpv4()
        val token = randomHex(32)
        val digits = randomSixDigits()
        val compactCode = "${digits.substring(0, 3)}-${digits.substring(3)}"
        val displayCode = "${digits.substring(0, 3)} - ${digits.substring(3)}"
        activeToken = token
        activeCompactCode = compactCode

        val url = "http://$host:$port/pair?t=$token&code=$compactCode"
        val bitmap = generateQrBitmap(url, 480)

        acceptJob = scope.launch {
            while (isActive && !socket.isClosed) {
                val client = runCatching { socket.accept() }.getOrNull() ?: break
                launch {
                    try {
                        handleClient(client)
                    } catch (_: IOException) {
                        // 扫码中断或读取超时只结束该连接，不能让子协程的异常取消整个监听任务。
                    }
                }
            }
        }
        return TvPairingSessionInfo(
            pairingUrl = url,
            displayCode = displayCode,
            compactCode = compactCode,
            endpoint = "$host:$port",
            qrBitmap = bitmap,
        )
    }

    /** 停止接收连接并清空本轮配对凭据，允许稍后重新启动。 */
    fun stop() {
        activeToken = ""
        activeCompactCode = ""
        acceptJob?.cancel()
        acceptJob = null
        runCatching { serverSocket?.close() }
        serverSocket = null
    }

    /** 页面销毁时停止配对并释放服务协程。 */
    fun close() {
        stop()
        scope.cancel()
    }

    /** 在单个连接内处理一次配对请求，退出时始终关闭套接字。 */
    private suspend fun handleClient(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 10_000
            val input = BufferedInputStream(client.getInputStream())
            val rawRequest = readHttpRequest(input) ?: return
            val headerEnd = rawRequest.indexOf("\r\n\r\n")
            if (headerEnd < 0) return
            val headerSection = rawRequest.substring(0, headerEnd)
            val bodySection = rawRequest.substring(headerEnd + 4)
            val lines = headerSection.split("\r\n")
            val requestLine = lines.firstOrNull().orEmpty().split(" ")
            if (requestLine.size < 2) return
            val method = requestLine[0].uppercase(Locale.US)
            val pathWithQuery = requestLine[1]
            val path = pathWithQuery.substringBefore('?')

            when {
                method == "GET" && (path == "/pair" || path == "/pair/") -> {
                    val token = activeToken
                    if (token.isEmpty()) {
                        writeResponse(client, 403, "text/plain; charset=utf-8", "Pairing session expired")
                    } else {
                        writeResponse(client, 200, "text/html; charset=utf-8", buildFallbackHtml(token, activeCompactCode))
                    }
                }
                method == "POST" && (path == "/pair/submit" || path == "/pair/submit/") -> {
                    val obj = runCatching { Json.parseToJsonElement(bodySection).jsonObject }.getOrNull()
                    val submittedToken = obj?.get("token")?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                    val server = obj?.get("server")?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                    val accessToken = obj?.get("access_token")?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                    val username = obj?.get("username")?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                    val password = obj?.get("password")?.jsonPrimitive?.contentOrNull.orEmpty()
                    val expected = activeToken
                    if (expected.isEmpty() || submittedToken != expected) {
                        writeResponse(
                            client,
                            403,
                            "application/json; charset=utf-8",
                            """{"ok":false,"message":"配对二维码已过期，请在电视上刷新后重试"}""",
                        )
                        return
                    }
                    if (server.isEmpty()) {
                        writeResponse(
                            client,
                            400,
                            "application/json; charset=utf-8",
                            """{"ok":false,"message":"缺少服务地址"}""",
                        )
                        return
                    }
                    val outcome = when {
                        accessToken.isNotEmpty() -> onAuthorized(server, accessToken)
                        username.isNotEmpty() && password.isNotEmpty() && onPasswordLogin != null ->
                            onPasswordLogin(server, username, password)
                        else -> {
                            writeResponse(
                                client,
                                400,
                                "application/json; charset=utf-8",
                                """{"ok":false,"message":"请填写用户名与密码，或提供访问令牌"}""",
                            )
                            return
                        }
                    }
                    if (outcome.isSuccess) {
                        activeToken = ""
                        writeResponse(
                            client,
                            200,
                            "application/json; charset=utf-8",
                            """{"ok":true,"message":"已授权电视端登录"}""",
                        )
                    } else {
                        val reason = (outcome.exceptionOrNull()?.message ?: "电视端验证失败")
                            .replace("\\", "\\\\")
                            .replace("\"", "\\\"")
                        writeResponse(
                            client,
                            400,
                            "application/json; charset=utf-8",
                            """{"ok":false,"message":"$reason"}""",
                        )
                    }
                }
                else -> writeResponse(client, 404, "text/plain; charset=utf-8", "Not Found")
            }
        }
    }

    /** 按请求头和声明的正文长度读取请求，超时交给连接协程处理。 */
    private fun readHttpRequest(input: BufferedInputStream): String? {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(4096)
        var headerEnd = -1
        var contentLength = 0
        while (out.size() < 65_536) {
            val read = input.read(buf)
            if (read <= 0) break
            out.write(buf, 0, read)
            val str = out.toString("UTF-8")
            if (headerEnd < 0) {
                headerEnd = str.indexOf("\r\n\r\n")
                if (headerEnd >= 0) {
                    val headers = str.substring(0, headerEnd).split("\r\n")
                    contentLength = headers.firstOrNull { it.startsWith("Content-Length:", ignoreCase = true) }
                        ?.substringAfter(':')
                        ?.trim()
                        ?.toIntOrNull()
                        ?: 0
                }
            }
            if (headerEnd >= 0) {
                val bodyBytes = out.size() - (headerEnd + 4)
                if (bodyBytes >= contentLength) break
            }
        }
        return if (out.size() == 0) null else out.toString("UTF-8")
    }

    /** 按 UTF-8 字节数写入响应，连接异常交由客户端协程统一处理。 */
    private fun writeResponse(socket: Socket, status: Int, contentType: String, body: String) {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val statusText = when (status) {
            200 -> "OK"
            400 -> "Bad Request"
            403 -> "Forbidden"
            else -> "Not Found"
        }
        val header = buildString {
            append("HTTP/1.1 $status $statusText\r\n")
            append("Content-Type: $contentType\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Connection: close\r\n\r\n")
        }
        val out = socket.getOutputStream()
        out.write(header.toByteArray(Charsets.US_ASCII))
        out.write(bytes)
        out.flush()
    }

    /** 为系统相机扫码生成当前配对会话的网页入口，优先账号密码登录并保留令牌兜底。 */
    private fun buildFallbackHtml(token: String, code: String): String = """
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>配对 MoviePilot TV</title>
        <style>
          body{margin:0;background:#090c14;color:#f3f5fa;font-family:-apple-system,BlinkMacSystemFont,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:20px;box-sizing:border-box}
          .card{width:100%;max-width:400px;background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.14);border-radius:22px;padding:24px}
          h1{font-size:20px;margin:0 0 8px}p{font-size:13px;color:rgba(243,245,250,.76);margin:0 0 16px;line-height:1.5}
          label{display:block;font-size:12.5px;margin:12px 0 6px;color:rgba(243,245,250,.85)}
          input{width:100%;box-sizing:border-box;padding:12px;border-radius:12px;border:1px solid rgba(255,255,255,.18);background:rgba(0,0,0,.3);color:#fff;font-size:14px}
          details{margin-top:14px;border-top:1px solid rgba(255,255,255,.12);padding-top:10px}
          summary{cursor:pointer;font-size:12.5px;color:rgba(243,245,250,.72)}
          button{width:100%;margin-top:18px;padding:13px;border:0;border-radius:999px;background:#5b8cff;color:#fff;font-size:15px;font-weight:600}
          #msg{margin-top:12px;font-size:13px;line-height:1.4}
        </style></head><body>
        <div class="card">
          <h1>连接 MoviePilot TV</h1>
          <p>屏幕配对码：<strong>$code</strong>。推荐使用 MoviePilot 手机端「更多 → 账号安全 → 连接电视端」扫一扫免密授权，也可直接在此输入服务地址与账号密码让电视完成登录。</p>
          <label>MoviePilot 服务地址</label>
          <input id="server" placeholder="http://192.168.1.10:3000" autocomplete="url" />
          <label>用户名</label>
          <input id="user" placeholder="admin" autocomplete="username" />
          <label>密码</label>
          <input id="pass" type="password" placeholder="输入密码" autocomplete="current-password" />
          <details>
            <summary>高级：粘贴访问令牌 (Bearer Token)</summary>
            <label>访问令牌 (可选)</label>
            <input id="at" placeholder="填写后将优先使用令牌免密授权" />
          </details>
          <button onclick="go()">授权登录电视</button>
          <div id="msg"></div>
        </div>
        <script>
          async function go(){
            const msg=document.getElementById('msg');
            msg.textContent='正在提交登录授权...';
            try{
              const r=await fetch('/pair/submit',{method:'POST',headers:{'Content-Type':'application/json'},
                body:JSON.stringify({
                  token:'$token',
                  server:document.getElementById('server').value,
                  username:document.getElementById('user').value,
                  password:document.getElementById('pass').value,
                  access_token:document.getElementById('at').value
                })});
              const d=await r.json();
              msg.textContent=d.ok?'已授权，电视端即将自动登录！':(d.message||'授权失败');
            }catch(e){msg.textContent='无法连接到电视，请确认同一局域网';}
          }
        </script></body></html>
    """.trimIndent()

    companion object {
        /** 单个配对二维码的有效时长（秒），超时后电视端自动刷新短码与令牌。 */
        const val PAIRING_TTL_SECONDS: Int = 300

        /** 优先返回手机可访问的局域网 IPv4 地址。 */
        fun resolveLanIpv4(): String {
            val interfaces = runCatching { NetworkInterface.getNetworkInterfaces().toList() }.getOrDefault(emptyList())
            val candidates = mutableListOf<String>()
            for (iface in interfaces) {
                if (!iface.isUp || iface.isLoopback) continue
                for (addr in iface.inetAddresses.toList()) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress.orEmpty()
                        if (ip.startsWith("192.168.") || ip.startsWith("10.") || ip.startsWith("172.")) {
                            candidates.add(ip)
                        }
                    }
                }
            }
            return candidates.firstOrNull() ?: "127.0.0.1"
        }

        /** 生成当前会话的一次性随机令牌。 */
        private fun randomHex(length: Int): String {
            val bytes = ByteArray(length / 2)
            SecureRandom().nextBytes(bytes)
            return bytes.joinToString("") { "%02x".format(it) }
        }

        /** 生成供手机与电视核对的六位短码。 */
        private fun randomSixDigits(): String {
            val num = SecureRandom().nextInt(900_000) + 100_000
            return num.toString()
        }

        /** 生成配对二维码，图像创建失败时保留手动配对入口。 */
        fun generateQrBitmap(content: String, sizePx: Int): Bitmap? = runCatching {
            val hints = mapOf(
                EncodeHintType.MARGIN to 1,
                EncodeHintType.CHARACTER_SET to "UTF-8",
            )
            val matrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx, hints)
            val pixels = IntArray(sizePx * sizePx)
            for (y in 0 until sizePx) {
                val row = y * sizePx
                for (x in 0 until sizePx) {
                    pixels[row + x] = if (matrix[x, y]) AndroidColor.BLACK else AndroidColor.WHITE
                }
            }
            Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888).apply {
                setPixels(pixels, 0, sizePx, 0, 0, sizePx, sizePx)
            }
        }.getOrNull()
    }
}
