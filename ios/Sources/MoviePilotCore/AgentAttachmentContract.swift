import Foundation
import CryptoKit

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
}
