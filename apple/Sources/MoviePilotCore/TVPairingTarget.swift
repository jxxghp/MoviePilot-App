import Foundation

/// Apple TV 局域网免密扫码配对目标解析器。
/// 严格校验目标必须位于私有局域网 IPv4、回环地址或 `.local` 域名且携带一次性配对令牌，
/// 防止恶意公网二维码诱导手机端泄露当前会话访问令牌。
public struct TVPairingTarget: Equatable, Hashable, Sendable {
  public let host: String
  public let port: Int
  public let token: String
  public let pairingCode: String?
  public let submitURL: URL

  public var displayEndpoint: String { "\(host):\(port)" }

  public var displayCode: String? {
    guard let pairingCode, !pairingCode.isEmpty else { return nil }
    let digits = pairingCode.filter(\.isNumber)
    if digits.count == 6 {
      return "\(digits.prefix(3)) - \(digits.suffix(3))"
    }
    return pairingCode
  }

  /// 解析并校验 Apple TV 端生成的配对二维码地址（例如 `http://192.168.1.50:54321/pair?t=<token>&code=483-735`）。
  public static func parse(_ raw: String) -> TVPairingTarget? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let comps = URLComponents(string: trimmed),
      comps.scheme?.lowercased() == "http",
      comps.user == nil,
      comps.password == nil,
      let rawHost = comps.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
      !rawHost.isEmpty,
      isLocalNetworkHost(rawHost),
      let port = comps.port,
      (1024...65535).contains(port)
    else {
      return nil
    }

    let normalizedPath = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    guard normalizedPath == "pair" else { return nil }

    let queryItems = comps.queryItems ?? []
    guard let token = queryItems.first(where: { $0.name == "t" })?.value?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      (16...128).contains(token.count),
      token.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" })
    else {
      return nil
    }

    let rawCode = queryItems.first(where: { $0.name == "code" })?.value?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanCode = (rawCode?.isEmpty == false) ? rawCode : nil

    var submitComps = URLComponents()
    submitComps.scheme = "http"
    submitComps.host = rawHost
    submitComps.port = port
    submitComps.path = "/pair/submit"
    guard let submitURL = submitComps.url else { return nil }

    return TVPairingTarget(
      host: rawHost,
      port: port,
      token: token,
      pairingCode: cleanCode,
      submitURL: submitURL
    )
  }

  /// 仅允许局域网私有 IPv4（RFC 1918 / 链路本地 / 回环）与局域网 `.local` 主机名，拒绝公网地址。
  public static func isLocalNetworkHost(_ host: String) -> Bool {
    let lower = host.lowercased()
    if lower == "localhost" { return true }
    if lower.hasSuffix(".local"), lower.count > 6,
      lower.unicodeScalars.allSatisfy({
        CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "."
      })
    {
      return true
    }

    let octets = lower.split(separator: ".", omittingEmptySubsequences: false)
    guard octets.count == 4 else { return false }
    let nums = octets.compactMap { part -> Int? in
      guard !part.isEmpty, part.allSatisfy(\.isNumber), let v = Int(part), (0...255).contains(v) else {
        return nil
      }
      return v
    }
    guard nums.count == 4 else { return false }
    let a = nums[0]
    let b = nums[1]
    if a == 10 { return true }
    if a == 127 { return true }
    if a == 169 && b == 254 { return true }
    if a == 172 && (16...31).contains(b) { return true }
    if a == 192 && b == 168 { return true }
    return false
  }
}
