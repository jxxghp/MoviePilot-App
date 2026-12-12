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
}
