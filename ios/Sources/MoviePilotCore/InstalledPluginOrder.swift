import Foundation

/// 已安装插件偏好保留暂时缺席的 ID，只移动筛选可见的槽位。
public enum InstalledPluginOrder {
  /// 在保存的序列末尾补入此前未见的插件，去除旧记录或服务端重复 ID。
  public static func merge(saved: [String], installed: [String]) -> [String] {
    var seen = Set<String>()
    return (saved + installed).filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  /// 将移动后的可见插件写入原有槽位，忽略不完整或属于另一份列表的草稿。
  public static func replacingVisible(
    in order: [String], visible: [String], edited: [String]
  ) -> [String] {
    let slots = Set(visible)
    guard slots.count == visible.count, Set(edited) == slots,
      edited.count == visible.count, order.filter({ slots.contains($0) }) == visible
    else { return order }
    var replacement = edited.makeIterator()
    return order.map { id in slots.contains(id) ? (replacement.next() ?? id) : id }
  }
}
