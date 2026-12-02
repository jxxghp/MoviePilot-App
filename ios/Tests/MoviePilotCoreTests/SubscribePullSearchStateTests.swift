import Testing

@testable import MoviePilotCore

@Suite("SubscribePullSearchState 订阅页下拉搜索栏状态测试")
struct SubscribePullSearchStateTests {
  @Test("默认状态不显示搜索框与筛选按钮，轻微抖动不误展开")
  func hiddenByDefaultAndIgnoresSmallJitter() {
    var state = SubscribePullSearchState()
    #expect(!state.isRevealed)

    let changed = state.update(
      pullOffset: 16, isIdle: false, canReveal: true, isSearchActive: false)
    #expect(!changed)
    #expect(!state.isRevealed)
  }

  @Test("向下拉超过阈值后展开，回弹期间不会误收起，静止后上滑自动收起")
  func revealsOnPullDownSurvivesInsetBounceAndCollapsesOnScrollDown() {
    var state = SubscribePullSearchState()

    // 轻拉超过 24pt 展开搜索框及右侧筛选按钮
    let revealed = state.update(
      pullOffset: 28, isIdle: false, canReveal: true, isSearchActive: false)
    #expect(revealed)
    #expect(state.isRevealed)
    #expect(state.awaitingRevealSettle)

    // 展开瞬间因顶部 safeAreaInset 增加导致偏移回落为负值，保护期内不收起
    let bounced = state.update(
      pullOffset: -32, isIdle: false, canReveal: true, isSearchActive: false)
    #expect(!bounced)
    #expect(state.isRevealed)

    // 松手静止在顶部后解除保护期，保持可见供用户点击搜索或筛选
    state.markScrollIdle()
    #expect(!state.awaitingRevealSettle)
    #expect(state.isRevealed)

    // 未输入关键词时上滑浏览列表超过阈值则自动收起
    let collapsed = state.update(
      pullOffset: -34, isIdle: false, canReveal: true, isSearchActive: false)
    #expect(collapsed)
    #expect(!state.isRevealed)
  }

  @Test("旧系统无 scrollPhase 时回弹到顶部静止区即可解除保护并支持上滑收起")
  func legacyScrollToleranceSettlesAndCollapses() {
    var state = SubscribePullSearchState()
    let revealed = state.update(pullOffset: 30, isIdle: nil, canReveal: true, isSearchActive: false)
    #expect(revealed)
    #expect(state.isRevealed)

    // 瞬时负偏移不误收起
    let bounced = state.update(pullOffset: -30, isIdle: nil, canReveal: true, isSearchActive: false)
    #expect(!bounced)
    #expect(state.isRevealed)

    // 回到顶部静止区后解除保护
    let settled = state.update(pullOffset: 0, isIdle: nil, canReveal: true, isSearchActive: false)
    #expect(!settled)
    #expect(!state.awaitingRevealSettle)

    // 再次上滑浏览列表时正常收起
    let collapsed = state.update(
      pullOffset: -32, isIdle: nil, canReveal: true, isSearchActive: false)
    #expect(collapsed)
    #expect(!state.isRevealed)
  }

  @Test("搜索激活或有关键词时滚动列表始终保持显示")
  func staysRevealedWhileSearchActive() {
    var state = SubscribePullSearchState(isRevealed: true, awaitingRevealSettle: false)

    let changed = state.update(
      pullOffset: -120, isIdle: false, canReveal: true, isSearchActive: true)
    #expect(!changed)
    #expect(state.isRevealed)
  }

  @Test("列表为空或不可筛选时强制收起且不可下拉展开")
  func forcesHiddenWhenUnavailable() {
    var state = SubscribePullSearchState(isRevealed: true, awaitingRevealSettle: false)

    let synced = state.syncAvailability(canReveal: false, isSearchActive: true)
    #expect(synced)
    #expect(!state.isRevealed)

    let pulled = state.update(
      pullOffset: 48, isIdle: false, canReveal: false, isSearchActive: false)
    #expect(!pulled)
    #expect(!state.isRevealed)
  }
}
