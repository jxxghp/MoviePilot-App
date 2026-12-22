import Foundation
import Testing

@testable import MoviePilotCore

/// 验证 AI 附件大小合同在边界值和非法输入上的稳定行为。
struct AgentAttachmentContractTests {
  /// 0 字节与超过服务端上限的文件均不可上传，恰好 32 MB 必须完整放行。
  @Test func enforcesMaximumAttachmentBytes() {
    #expect(!AgentAttachmentContract.accepts(size: 0))
    #expect(!AgentAttachmentContract.accepts(size: -1))
    #expect(AgentAttachmentContract.accepts(size: AgentAttachmentContract.maximumBytes))
    #expect(!AgentAttachmentContract.accepts(size: AgentAttachmentContract.maximumBytes + 1))
  }

  /// 当前实例的文件路由可含反代前缀，其他来源、截断或嵌套路径不应触发下载。
  @Test func validatesFileRoute() throws {
    let server = try ServerAddress("https://fixture.invalid/pilot")
    for raw in [
      "message/agent/file/a-b", "/api/v1/message/agent/file/a-b?download=1",
      "https://fixture.invalid/pilot/api/v1/message/agent/file/a-b",
    ] {
      #expect(AgentAttachmentContract.fileID(raw, server: server) == "a-b")
    }
    for raw in [
      "https://other.invalid/message/agent/file/a", "//other.invalid/message/agent/file/a",
      "other/a", "message/agent/file/..", "message/agent/file/a%2Fb", "message/agent/file/a/b",
    ] {
      #expect(AgentAttachmentContract.fileID(raw, server: server) == nil)
    }
    #expect(AgentAttachmentContract.exportName("  记录.txt ") == "记录.txt")
    for bad in [".", "..", "../a", "a\\b", ""] {
      #expect(AgentAttachmentContract.exportName(bad) == "附件")
    }
  }

  /// 图片、音频和文件按同一规则拒绝截断、空内容和错误摘要。
  @Test func verifiesAttachmentBytes() {
    let data = Data("abc".utf8)
    for kind in ["image", "audio", "file"] {
      let item = AgentConversationAttachment(
        kind: kind, url: "message/agent/file/1", downloadURL: nil,
        name: nil, mimeType: nil, size: 3,
        sha256: AgentAttachmentContract.sha256Hex(data).uppercased())
      #expect(AgentAttachmentContract.matches(data, attachment: item))
      #expect(!AgentAttachmentContract.matches(Data(), attachment: item))
      #expect(!AgentAttachmentContract.matches(Data("ab".utf8), attachment: item))
      #expect(!AgentAttachmentContract.matches(Data("bad".utf8), attachment: item))
    }
  }

  /// 合成语音仅接收已完成且未受保护的助手正文。
  @Test func speechExcludesProtectedAndIncompleteText() {
    for user in [false, true] {
      var message = AgentConversationMessage(
        id: "a", isUser: user, content: " 回复 ", tools: [],
        segments: [], attachments: [], choices: [], isProtected: false)
      #expect(message.spokenReply == (user ? nil : "回复"))
      message.isProtected = true
      #expect(message.spokenReply == nil)
      message.isProtected = false
      message.status = "streaming"
      #expect(message.spokenReply == nil)
    }
  }
}
