import Foundation
import MoviePilotCore
import Testing

@Suite("底部导航栏滚动折叠状态机")
struct BottomNavCollapsePolicyTests {
  @Test("主动向下拖动达到慢折叠阈值才折叠，惯性下滑不误折")
  func collapsesSlowlyOnDragOnly() {
    var state = BottomNavScrollCollapseState(offset: 100)

    // 惯性下滑不触发折叠
    #expect(state.update(offset: 220, maximum: 1000, dragging: false, now: 1.0) == nil)
    // 主动向下拖动不足 56pt 不折叠
    #expect(state.update(offset: 260, maximum: 1000, dragging: true, now: 1.1) == nil)
    // 继续主动拖动超过 56pt 才折叠
    #expect(state.update(offset: 290, maximum: 1000, dragging: true, now: 1.2) == true)
  }

  @Test("折叠后向上拖动或惯性上滑达到快展开阈值立即展开")
  func expandsQuicklyOnReverseDragAndFling() {
    var state = BottomNavScrollCollapseState(offset: 100)
    #expect(state.update(offset: 170, maximum: 1000, dragging: true, now: 1.0) == true)

    // 松手惯性上滑小幅回滚（14pt >= 12pt）立刻展开
    #expect(state.update(offset: 156, maximum: 1000, dragging: false, now: 1.1) == false)
  }

  @Test("到达顶部、底部或短页边界时无条件展开")
  func expandsAtTopBottomAndShortContentBoundaries() {
    var state = BottomNavScrollCollapseState(offset: 100)
    #expect(state.update(offset: 170, maximum: 1000, dragging: true, now: 1.0) == true)

    // 到达底部边界附近强制展开
    #expect(state.update(offset: 980, maximum: 1000, dragging: true, now: 1.1) == false)

    // 重新折叠后回到顶部强制展开
    state.reset(offset: 200, now: 2.0)
    #expect(state.update(offset: 270, maximum: 1000, dragging: true, now: 2.1) == true)
    #expect(state.update(offset: 10, maximum: 1000, dragging: false, now: 2.2) == false)

    // 内容变短不可滚动时强制展开
    state.reset(offset: 200, now: 3.0)
    #expect(state.update(offset: 270, maximum: 1000, dragging: true, now: 3.1) == true)
    #expect(state.update(offset: 20, maximum: 20, dragging: false, now: 3.2) == false)
  }

  @Test("手动展开冷却期内主动下滑不会立即重新折叠")
  func manualExpandCooldownPreventsImmediateRecollapse() {
    var state = BottomNavScrollCollapseState(offset: 300)
    state.reset(offset: 300, applyCooldown: true, now: 10.0)

    // 冷却期内即使大幅下滑也不折叠
    #expect(state.update(offset: 400, maximum: 1000, dragging: true, now: 10.1) == nil)
    // 冷却期结束后正常慢折叠
    #expect(state.update(offset: 470, maximum: 1000, dragging: true, now: 10.5) == true)
  }
}
