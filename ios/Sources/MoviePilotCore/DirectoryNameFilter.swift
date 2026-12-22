import Foundation

/// 匹配当前目录的单个名称。普通输入按子串搜索，带通配符时匹配完整名称。
public struct DirectoryNameFilter: Sendable {
  private let query: String
  private let pattern: [Character]?

  /// 每次筛选只解析一次模式，方括号等文件名字符按字面量处理。
  public init(_ input: String) {
    query = input.lowercased()
    pattern = query.contains("*") || query.contains("?") ? Array(query) : nil
  }

  /// 星号失配时只扩展最近一个星号的匹配范围，避免连续星号触发递归回溯。
  public func matches(_ name: String) -> Bool {
    if query.isEmpty { return true }
    guard let pattern else { return name.lowercased().contains(query) }
    let text = Array(name.lowercased())
    var i = 0
    var j = 0
    var star: Int?
    var restart = 0
    while i < text.count {
      if j < pattern.count, pattern[j] == "*" {
        star = j
        restart = i
        j += 1
      } else if j < pattern.count, pattern[j] == "?" || pattern[j] == text[i] {
        i += 1
        j += 1
      } else if let star {
        restart += 1
        i = restart
        j = star + 1
      } else {
        return false
      }
    }
    return pattern.dropFirst(j).allSatisfy { $0 == "*" }
  }
}
