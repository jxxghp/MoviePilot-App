import Foundation

/// 订阅页下拉展开搜索框及右侧筛选按钮的状态机，对齐插件页「默认隐藏、下拉展开、上滑收起」的原生交互体验。
public struct SubscribePullSearchState: Equatable, Sendable {
  /// 顶部向下拉动达到该距离（pt）后展开搜索与筛选栏；低于下拉刷新阈值，避免轻拉误触发网络刷新。
  public static let defaultRevealThreshold: Double = 24
  /// 向上滑动浏览列表超过该距离（pt）后自动收起未激活的搜索与筛选栏。
  public static let defaultCollapseThreshold: Double = 28
  /// 无滚动阶段回调（iOS 16–17）时判定回弹至顶部静止区的容差（pt）。
  public static let defaultSettleTolerance: Double = 6

  /// 当前是否显示搜索框及右侧筛选按钮。
  public private(set) var isRevealed: Bool
  /// 刚完成下拉展开，等待本次拉动与回弹结束后再允许上滑自动收起。
  public private(set) var awaitingRevealSettle: Bool

  /// 创建订阅页下拉搜索栏状态机；默认不显示搜索框与筛选按钮。
  public init(isRevealed: Bool = false, awaitingRevealSettle: Bool = false) {
    self.isRevealed = isRevealed
    self.awaitingRevealSettle = awaitingRevealSettle
  }

  /// 根据当前顶部滚动偏移（正值表示顶部向下拉、负值表示向下浏览列表）、滚动是否静止与激活状态推进显隐。
  /// - Parameters:
  ///   - pullOffset: 顶部相对静止位置的偏移量（pt），正值向下拉，负值向上滚。
  ///   - isIdle: iOS 18+ 传入 `scrollPhase == .idle`，旧系统传 `nil` 以改用顶部静止容差判定。
  ///   - canReveal: 当前列表是否存在可筛选订阅；空态或加载态不允许展开。
  ///   - isSearchActive: 搜索框是否处于输入焦点或存在非空搜索关键词。
  /// - Returns: `isRevealed` 是否发生变化。
  @discardableResult
  public mutating func update(
    pullOffset: Double,
    isIdle: Bool?,
    canReveal: Bool,
    isSearchActive: Bool,
    revealThreshold: Double = defaultRevealThreshold,
    collapseThreshold: Double = defaultCollapseThreshold,
    settleTolerance: Double = defaultSettleTolerance
  ) -> Bool {
    let previous = isRevealed

    guard canReveal else {
      isRevealed = false
      awaitingRevealSettle = false
      return isRevealed != previous
    }

    if isSearchActive {
      isRevealed = true
      awaitingRevealSettle = false
      return isRevealed != previous
    }

    if !isRevealed {
      if pullOffset >= revealThreshold {
        isRevealed = true
        awaitingRevealSettle = true
      }
      return isRevealed != previous
    }

    if awaitingRevealSettle {
      if let isIdle {
        if isIdle {
          awaitingRevealSettle = false
        }
      } else if pullOffset >= -settleTolerance && pullOffset <= settleTolerance {
        awaitingRevealSettle = false
      }
      return false
    }

    if pullOffset <= -collapseThreshold {
      isRevealed = false
    }
    return isRevealed != previous
  }

  /// 滚动阶段进入静止态时结束展开保护期，确保后续上滑可顺滑收起。
  public mutating func markScrollIdle() {
    awaitingRevealSettle = false
  }

  /// 同步列表可用性与搜索激活状态，防止列表变空后残留搜索栏或有关键词时丢失入口。
  @discardableResult
  public mutating func syncAvailability(canReveal: Bool, isSearchActive: Bool) -> Bool {
    let previous = isRevealed
    guard canReveal else {
      isRevealed = false
      awaitingRevealSettle = false
      return isRevealed != previous
    }
    if isSearchActive {
      isRevealed = true
      awaitingRevealSettle = false
    }
    return isRevealed != previous
  }
}
