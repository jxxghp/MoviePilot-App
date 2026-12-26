import Foundation
import MoviePilotCore
import Testing

struct TVPairingTargetTests {
  @Test func acceptsValidLocalNetworkTargets() {
    let cases: [(String, String, Int, String, String?)] = [
      (
        "http://192.168.1.50:54321/pair?t=0123456789abcdef0123456789abcdef&code=483-735",
        "192.168.1.50", 54321, "0123456789abcdef0123456789abcdef", "483 - 735"
      ),
      (
        "http://10.0.0.8:49152/pair?t=abcdef0123456789",
        "10.0.0.8", 49152, "abcdef0123456789", nil
      ),
      (
        "http://172.20.10.4:8080/pair?t=token_1234567890_ok&code=123456",
        "172.20.10.4", 8080, "token_1234567890_ok", "123 - 456"
      ),
      (
        "http://127.0.0.1:51000/pair?t=0123456789abcdef0123456789abcdef",
        "127.0.0.1", 51000, "0123456789abcdef0123456789abcdef", nil
      ),
      (
        "http://living-room-tv.local:52000/pair?t=0123456789abcdef",
        "living-room-tv.local", 52000, "0123456789abcdef", nil
      ),
    ]

    for (raw, expectedHost, expectedPort, expectedToken, expectedCode) in cases {
      let target = TVPairingTarget.parse(raw)
      #expect(target != nil, "Expected valid target for \(raw)")
      #expect(target?.host == expectedHost)
      #expect(target?.port == expectedPort)
      #expect(target?.token == expectedToken)
      #expect(target?.displayCode == expectedCode)
      #expect(target?.submitURL.absoluteString == "http://\(expectedHost):\(expectedPort)/pair/submit")
    }
  }

  @Test func rejectsPublicHostsAndMalformedURLs() {
    let invalid = [
      "http://evil.example.com:8080/pair?t=0123456789abcdef0123456789abcdef",
      "http://8.8.8.8:8080/pair?t=0123456789abcdef0123456789abcdef",
      "http://172.32.0.1:8080/pair?t=0123456789abcdef0123456789abcdef",
      "https://192.168.1.50:8080/pair?t=0123456789abcdef0123456789abcdef",
      "http://192.168.1.50:80/pair?t=0123456789abcdef0123456789abcdef",
      "http://192.168.1.50:54321/other?t=0123456789abcdef0123456789abcdef",
      "http://192.168.1.50:54321/pair?t=short",
      "http://user:pass@192.168.1.50:54321/pair?t=0123456789abcdef0123456789abcdef",
      "not a url",
    ]
    for raw in invalid {
      #expect(TVPairingTarget.parse(raw) == nil, "Should reject \(raw)")
    }
  }
}
