import CryptoKit
import Foundation

/// AI 智能助手附件的跨端大小合同；上传、取回与本地预检必须使用同一上限。
public enum AgentAttachmentContract {
  /// 服务端 `WEB_AGENT_UPLOAD_MAX_BYTES` 对应的单个附件上限。
  public static let maximumBytes = 32 * 1024 * 1024

  /// 判断附件大小是否处于允许范围，零字节文件由调用方按读取失败处理。
  public static func accepts(size: Int) -> Bool {
    size > 0 && size <= maximumBytes
  }

  /// 计算附件完整内容的十六进制 SHA-256，用于上传回执和受保护取回的端到端校验。
  public static func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  /// 仅接受当前实例或相对文件路由，避免将任意路径的末段当作本实例的附件。
  public static func fileID(_ raw: String, server: ServerAddress) -> String? {
    guard let parts = URLComponents(string: raw), parts.user == nil, parts.password == nil,
      !raw.hasPrefix("//"), parts.fragment == nil
    else { return nil }
    if parts.host != nil || parts.scheme != nil {
      guard let url = parts.url, server.contains(url) else { return nil }
    }
    var path = parts.percentEncodedPath.split(separator: "/").map(String.init)
    let base = server.url.path.split(separator: "/").map(String.init)
    if path.starts(with: base) { path.removeFirst(base.count) }
    if path.starts(with: ["api", "v1"]) { path.removeFirst(2) }
    guard path.count == 4, path.starts(with: ["message", "agent", "file"]),
      path[3].range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil
    else { return nil }
    return path[3]
  }

  /// 同时校验响应大小和可选摘要，历史记录缺少大小时仍检查实际字节上限。
  public static func matches(_ data: Data, attachment: AgentConversationAttachment) -> Bool {
    guard accepts(size: data.count), attachment.size == nil || attachment.size == data.count else {
      return false
    }
    guard let digest = attachment.sha256, !digest.isEmpty else { return true }
    return sha256Hex(data) == digest.lowercased()
  }

  /// 只采用普通文件名，避免分享路径指向临时目录之外。
  public static func exportName(_ raw: String) -> String {
    let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 220,
      !name.contains("/"), !name.contains("\\"),
      name.rangeOfCharacter(from: .controlCharacters) == nil
    else { return "附件" }
    return name
  }
}

extension AgentConversationMessage {
  /// 只允许朗读已完成的普通助手正文，工具、保护结果和输入均不参与语音合成。
  public var spokenReply: String? {
    guard role == "assistant", !isProtected, status == "done" else { return nil }
    let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }
}
