import Darwin
import Foundation
import Network
import UIKit

/// 局域网临时脱敏日志导出服务器：
/// - 仅在用户主动打开导出界面时在随机端口启动 `NWListener`；
/// - 使用 8 位无歧义随机访问令牌并在 5 分钟后自动停服销毁；
/// - 手机扫码后可在浏览器直接预览或一键下载完整脱敏诊断日志。
@MainActor
final class TVLogExportServer: ObservableObject {
  @Published private(set) var exportURLString: String?
  @Published private(set) var qrImage: UIImage?
  @Published private(set) var secondsRemaining: Int = 300
  @Published private(set) var errorMessage: String?

  private var listener: NWListener?
  private var countdownTimer: Timer?
  private var token: String = ""
  private var payloadText: String = ""
  private let queue = DispatchQueue(label: "com.moviepilot.tv.logexport")

  /// 启动临时导出服务并生成扫码二维码。
  func start(logText: String) {
    stop()
    payloadText = logText
    token = Self.generateToken(length: 8)
    secondsRemaining = 300
    errorMessage = nil

    guard let ip = Self.localIPv4Address() else {
      errorMessage = "未检测到局域网 IP，无法开启扫码导出"
      return
    }

    do {
      let params = NWParameters.tcp
      params.allowLocalEndpointReuse = true
      let listener = try NWListener(using: params, on: .any)
      self.listener = listener
      let expectedToken = token
      let text = payloadText

      listener.stateUpdateHandler = { [weak self] state in
        Task { @MainActor in
          guard let self, self.listener === listener else { return }
          switch state {
          case .ready:
            if let port = listener.port?.rawValue {
              let urlString = "http://\(ip):\(port)/?token=\(expectedToken)"
              self.exportURLString = urlString
              self.qrImage = TVSessionManager.generateQRCode(from: urlString)
            }
          case .failed(let err):
            self.errorMessage = "导出服务启动失败：\(err.localizedDescription)"
            self.stop()
          default:
            break
          }
        }
      }

      listener.newConnectionHandler = { [weak self] connection in
        guard let self else {
          connection.cancel()
          return
        }
        self.handleConnection(connection, expectedToken: expectedToken, logText: text)
      }

      listener.start(queue: queue)
      countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
        Task { @MainActor in
          guard let self else { return }
          if self.secondsRemaining > 1 {
            self.secondsRemaining -= 1
          } else {
            self.stop()
          }
        }
      }
    } catch {
      errorMessage = "无法创建临时导出端口：\(error.localizedDescription)"
    }
  }

  /// 立即停止监听并清空二维码与临时令牌。
  func stop() {
    countdownTimer?.invalidate()
    countdownTimer = nil
    listener?.cancel()
    listener = nil
    exportURLString = nil
    qrImage = nil
    token = ""
  }

  nonisolated private func handleConnection(
    _ connection: NWConnection,
    expectedToken: String,
    logText: String
  ) {
    connection.start(queue: queue)
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
      guard let data,
        let requestLine = String(data: data, encoding: .utf8)?
          .components(separatedBy: "\r\n").first
      else {
        connection.cancel()
        return
      }
      let parts = requestLine.split(separator: " ")
      let method = parts.first.map(String.init) ?? ""
      let rawTarget = parts.count > 1 ? String(parts[1]) : "/"
      guard method == "GET",
        let comps = URLComponents(string: "http://localhost\(rawTarget)"),
        comps.queryItems?.first(where: { $0.name == "token" })?.value == expectedToken
      else {
        let forbidden =
          "HTTP/1.1 403 Forbidden\r\nContent-Length: 9\r\nConnection: close\r\n\r\nForbidden"
        connection.send(
          content: Data(forbidden.utf8),
          completion: .contentProcessed { _ in connection.cancel() })
        return
      }

      if comps.path == "/download" {
        let body = Data(logText.utf8)
        let header =
          "HTTP/1.1 200 OK\r\n"
          + "Content-Type: text/plain; charset=utf-8\r\n"
          + "Content-Disposition: attachment; filename=\"moviepilot-appletv-diagnostics.txt\"\r\n"
          + "Content-Length: \(body.count)\r\n"
          + "Cache-Control: no-store\r\n"
          + "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(
          content: payload, completion: .contentProcessed { _ in connection.cancel() })
      } else {
        let escaped = Self.escapeHTML(logText)
        let html = """
          <!doctype html>
          <html lang="zh-CN">
          <head>
            <meta charset="utf-8" />
            <meta name="viewport" content="width=device-width, initial-scale=1" />
            <title>MoviePilot Apple TV 诊断日志</title>
            <style>
              body { background:#0c0f16; color:#eef2f7; font-family:-apple-system,BlinkMacSystemFont,sans-serif; margin:0; padding:20px; }
              .bar { display:flex; gap:12px; align-items:center; justify-content:space-between; margin-bottom:16px; flex-wrap:wrap; }
              h1 { font-size:18px; margin:0; }
              a.btn, button.btn { background:#6d5efc; color:#fff; text-decoration:none; border:0; border-radius:999px; padding:10px 18px; font-size:14px; font-weight:600; cursor:pointer; }
              pre { background:#151925; border:1px solid rgba(255,255,255,.12); border-radius:14px; padding:16px; overflow:auto; font-size:12px; line-height:1.55; white-space:pre-wrap; word-break:break-word; }
            </style>
          </head>
          <body>
            <div class="bar">
              <h1>MoviePilot Apple TV 脱敏诊断日志</h1>
              <div style="display:flex;gap:10px;">
                <button class="btn" onclick="navigator.clipboard?.writeText(document.getElementById('log').innerText)">复制全文</button>
                <a class="btn" href="/download?token=\(expectedToken)">下载 .txt</a>
              </div>
            </div>
            <pre id="log">\(escaped)</pre>
          </body>
          </html>
          """
        let body = Data(html.utf8)
        let header =
          "HTTP/1.1 200 OK\r\n"
          + "Content-Type: text/html; charset=utf-8\r\n"
          + "Content-Length: \(body.count)\r\n"
          + "Cache-Control: no-store\r\n"
          + "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(
          content: payload, completion: .contentProcessed { _ in connection.cancel() })
      }
    }
  }

  /// 生成不含易混淆字符（0/O/1/I）的随机访问令牌。
  nonisolated static func generateToken(length: Int = 8) -> String {
    let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    return String((0..<max(4, length)).map { _ in alphabet.randomElement()! })
  }

  /// 对 HTML 文本做基础转义，防止日志内容破坏页面结构。
  nonisolated private static func escapeHTML(_ text: String) -> String {
    text
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }

  /// 查询 Apple TV 当前首选局域网 IPv4 地址（优先 en0 / en1）。
  nonisolated private static func localIPv4Address() -> String? {
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
    defer { freeifaddrs(ifaddr) }
    var preferred: String?
    var fallback: String?
    var ptr: UnsafeMutablePointer<ifaddrs>? = first
    while let current = ptr {
      let flags = Int32(current.pointee.ifa_flags)
      let isUp = (flags & IFF_UP) != 0
      let isLoopback = (flags & IFF_LOOPBACK) != 0
      if isUp, !isLoopback, let addr = current.pointee.ifa_addr,
        addr.pointee.sa_family == UInt8(AF_INET)
      {
        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(
          addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count),
          nil, 0, NI_NUMERICHOST) == 0
        {
          let ipBytes = hostname.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:))
          let ip = String(decoding: ipBytes, as: UTF8.self)
          let name = String(cString: current.pointee.ifa_name)
          if name == "en0" || name == "en1" {
            preferred = ip
            break
          } else if fallback == nil {
            fallback = ip
          }
        }
      }
      ptr = current.pointee.ifa_next
    }
    return preferred ?? fallback ?? "127.0.0.1"
  }
}
