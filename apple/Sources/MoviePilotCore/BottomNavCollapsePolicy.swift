import Foundation

/// 底部导航栏滚动折叠状态机（慢折叠、快展开、边界必展开）：
/// - 向下浏览仅在用户主动拖拽且累计达到较高阈值（默认 56pt）时折叠，避免轻触抖动、惯性下滑与短页误折；
/// - 向上回滚（包含松手后的惯性上滑）只需较小距离（默认 12pt）即快速展开；
/// - 抵达列表顶部（`offset <= topExpandMargin`）或底部（`offset >= maximum - bottomExpandMargin`）时无条件展开；
/// - 手动点按展开后进入短暂冷却期，防止残余惯性立即将底栏重新收起。
public struct BottomNavScrollCollapseState: Sendable {
  private let collapseThreshold: Double
  private let expandThreshold: Double
  private let topExpandMargin: Double
  private let bottomExpandMargin: Double
  private let manualExpandCooldownSeconds: TimeInterval

  private var lastOffset: Double
  private var accumulated: Double = 0
  private var isCollapsed: Bool = false
  private var cooldownUntil: TimeInterval = 0

  /// 以当前滚动容器的实际纵向偏移量初始化状态机。
  public init(
    offset: Double = 0,
    collapseThreshold: Double = 56,
    expandThreshold: Double = 12,
    topExpandMargin: Double = 16,
    bottomExpandMargin: Double = 24,
    manualExpandCooldownSeconds: TimeInterval = 0.35
  ) {
    self.lastOffset = offset
    self.collapseThreshold = collapseThreshold
    self.expandThreshold = expandThreshold
    self.topExpandMargin = topExpandMargin
    self.bottomExpandMargin = bottomExpandMargin
    self.manualExpandCooldownSeconds = manualExpandCooldownSeconds
  }

  /// 重置累积位移与折叠态；手动点击展开时可启用冷却窗口避免残余惯性立刻回吸。
  public mutating func reset(
    offset: Double,
    applyCooldown: Bool = false,
    now: TimeInterval = 0
  ) {
    lastOffset = offset
    accumulated = 0
    isCollapsed = false
    cooldownUntil = applyCooldown ? now + manualExpandCooldownSeconds : 0
  }

  /// 处理一次纵向滚动偏移变化；仅在目标折叠态发生变更或抵达强制展开边界时返回目标状态。
  public mutating func update(
    offset: Double,
    maximum: Double,
    dragging: Bool,
    now: TimeInterval = 0
  ) -> Bool? {
    let delta = offset - lastOffset
    lastOffset = offset

    // 不可滚动短页或回到顶部附近：始终保持展开
    if maximum <= 40 || offset <= topExpandMargin {
      accumulated = 0
      if isCollapsed {
        isCollapsed = false
        return false
      }
      return false
    }

    // 抵达或接近底部边界：用户往往准备切换标签，强制展开
    if offset >= maximum - bottomExpandMargin {
      accumulated = 0
      if isCollapsed {
        isCollapsed = false
        return false
      }
      return nil
    }

    guard abs(delta) >= 0.5 else { return nil }

    if delta < 0 {
      // 向上回滚（拖动或惯性上滑）快速展开；仅忽略底部越界回弹区（offset > maximum）
      guard offset <= maximum else { return nil }
      if !isCollapsed {
        accumulated = 0
        return nil
      }
      if accumulated > 0 { accumulated = 0 }
      accumulated += delta
      if accumulated <= -expandThreshold {
        accumulated = 0
        isCollapsed = false
        return false
      }
      return nil
    }

    // delta > 0：向下浏览，仅在主动拖拽且已过手动展开冷却期时慢折叠
    if isCollapsed {
      accumulated = 0
      return nil
    }
    guard dragging, now >= cooldownUntil else {
      accumulated = 0
      return nil
    }
    if accumulated < 0 { accumulated = 0 }
    accumulated += delta
    if accumulated >= collapseThreshold {
      accumulated = 0
      isCollapsed = true
      return true
    }
    return nil
  }
}
