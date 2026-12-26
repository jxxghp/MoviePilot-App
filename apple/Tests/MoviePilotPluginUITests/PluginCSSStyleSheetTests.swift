import Foundation
import XCTest

@testable import MoviePilotPluginUI

final class PluginCSSStyleSheetTests: XCTestCase {
  func testParsesSimpleMovieCalendarContainerGridAndResponsiveRules() {
    let css = """
      .smc-page { container-type: inline-size; min-width: 0; }
      .smc-page .smc-grid { display: grid; grid-template-columns: minmax(0, 1fr); align-items: start; gap: 14px; }
      .smc-page .smc-film { border-radius: 11px; overflow: hidden; border: 1px solid rgba(var(--v-theme-on-surface), .12); background: rgb(var(--v-theme-surface)); }
      .smc-page .smc-heading { display: flex; align-items: center; gap: 9px; font-size: 17px; font-weight: 600; margin: 0 0 12px; }
      .smc-page .smc-heading::before { content: ''; width: 4px; height: 17px; border-radius: 3px; background: rgb(var(--v-theme-primary)); }
      .smc-page .smc-recent .smc-heading::before { background: rgba(var(--v-theme-on-surface), .5); }
      .smc-page .smc-timing { color: rgb(var(--v-theme-primary)); background: rgba(var(--v-theme-primary), .08); border: 1px solid rgba(var(--v-theme-primary), .15); border-radius: 14px; padding: 1px 9px; font-size: 11px; }
      .smc-page .smc-recent .smc-timing { color: rgba(var(--v-theme-on-surface), .65); background: rgba(var(--v-theme-on-surface), .04); border-color: rgba(var(--v-theme-on-surface), .1); }
      .smc-page .smc-brand-douban { background: #12a64e; color: #fff; }
      .smc-page .smc-brand-imdb { background: #f5c518; color: #191811; letter-spacing: -.5px; }
      @container (min-width: 260px) {
        .smc-page .smc-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
      }
      @container (min-width: 560px) {
        .smc-page .smc-grid { grid-template-columns: repeat(3, minmax(0, 1fr)); }
      }
      @container (max-width: 559px) {
        .smc-page .smc-grid { gap: 12px; }
        .smc-page .smc-film-info { padding: 10px 7px 8px; }
      }
      """
    let sheet = PluginCSSStyleSheet.parse(blocks: [css])
    let pageAnc = PluginCSSAncestor(tag: "div", classes: ["smc-page"])
    let recentAnc = PluginCSSAncestor(tag: "section", classes: ["smc-section", "smc-recent"])

    let gridNode = PluginCSSNodeContext(
      tag: "div",
      classes: ["smc-grid"],
      ancestors: [pageAnc]
    )
    let narrowGrid = sheet.resolve(for: gridNode, containerWidth: 360)
    XCTAssertEqual(narrowGrid.display, "grid")
    XCTAssertEqual(narrowGrid.gridColumnCount, 2)
    XCTAssertEqual(narrowGrid.gap?.row, 12)
    XCTAssertEqual(narrowGrid.gap?.column, 12)

    let wideGrid = sheet.resolve(for: gridNode, containerWidth: 600)
    XCTAssertEqual(wideGrid.gridColumnCount, 3)
    XCTAssertEqual(wideGrid.gap?.row, 14)

    let upcomingHeading = sheet.resolve(
      for: PluginCSSNodeContext(tag: "h3", classes: ["smc-heading"], ancestors: [pageAnc]),
      containerWidth: 360
    )
    XCTAssertEqual(upcomingHeading.fontSize, 17)
    XCTAssertEqual(upcomingHeading.fontWeight, 600)
    XCTAssertEqual(upcomingHeading.beforePseudo?.width, 4)
    XCTAssertEqual(upcomingHeading.beforePseudo?.height, 17)
    XCTAssertEqual(upcomingHeading.beforePseudo?.background, .themePrimary(alpha: 1.0))

    let recentHeading = sheet.resolve(
      for: PluginCSSNodeContext(
        tag: "h3", classes: ["smc-heading"], ancestors: [pageAnc, recentAnc]),
      containerWidth: 360
    )
    XCTAssertEqual(recentHeading.beforePseudo?.background, .themeOnSurface(alpha: 0.5))

    let recentTiming = sheet.resolve(
      for: PluginCSSNodeContext(
        tag: "span", classes: ["smc-timing"], ancestors: [pageAnc, recentAnc]),
      containerWidth: 360
    )
    XCTAssertEqual(recentTiming.color, .themeOnSurface(alpha: 0.65))
    XCTAssertEqual(recentTiming.backgroundColor, .themeOnSurface(alpha: 0.04))
    XCTAssertEqual(recentTiming.border?.color, .themeOnSurface(alpha: 0.1))

    let doubanBadge = sheet.resolve(
      for: PluginCSSNodeContext(
        tag: "span", classes: ["smc-brand", "smc-brand-douban"], ancestors: [pageAnc]),
      containerWidth: 360
    )
    XCTAssertEqual(doubanBadge.backgroundColor, PluginCSSComputedStyle.parseColor("#12a64e"))
    XCTAssertEqual(doubanBadge.color, PluginCSSComputedStyle.parseColor("#fff"))

    let imdbBadge = sheet.resolve(
      for: PluginCSSNodeContext(
        tag: "span", classes: ["smc-brand", "smc-brand-imdb"], ancestors: [pageAnc]),
      containerWidth: 360
    )
    XCTAssertEqual(imdbBadge.letterSpacing, -0.5)
  }

  func testMatchesAdjacentSiblingAndBlocksDangerousCSS() {
    let css = """
      @import url('https://evil.example/a.css');
      .smc-page .smc-section + .smc-section { margin-top: 26px; padding-top: 22px; border-top: 1px solid rgba(var(--v-theme-on-surface), .12); }
      .safe { background: url(https://evil.example/bg.png); color: #ff0000; }
      """
    let sheet = PluginCSSStyleSheet.parse(blocks: [css])
    let pageAnc = PluginCSSAncestor(tag: "div", classes: ["smc-page"])
    let firstSection = PluginCSSNodeContext(
      tag: "section", classes: ["smc-section"], ancestors: [pageAnc])
    let secondSection = PluginCSSNodeContext(
      tag: "section", classes: ["smc-section"], ancestors: [pageAnc],
      previousSibling: firstSection.asAncestor)

    XCTAssertNil(sheet.resolve(for: firstSection, containerWidth: 360).borderTop)
    let secondStyle = sheet.resolve(for: secondSection, containerWidth: 360)
    XCTAssertEqual(secondStyle.margin.top, 26)
    XCTAssertEqual(secondStyle.padding.top, 22)
    XCTAssertEqual(secondStyle.borderTop?.width, 1)

    let safeStyle = sheet.resolve(
      for: PluginCSSNodeContext(tag: "div", classes: ["safe"]), containerWidth: 360)
    XCTAssertNil(safeStyle.backgroundColor)
    XCTAssertEqual(safeStyle.color, .srgb(r: 1, g: 0, b: 0, a: 1))
  }

  func testParsesColorMixAndInlineOverride() {
    let color = PluginCSSComputedStyle.parseColor(
      "color-mix(in srgb, #cba04b 82%, rgb(var(--v-theme-on-surface)))"
    )
    if case .mix(let first, let weight, let second) = color {
      XCTAssertEqual(weight, 0.82, accuracy: 0.001)
      XCTAssertEqual(first, PluginCSSComputedStyle.parseColor("#cba04b"))
      XCTAssertEqual(second, .themeOnSurface(alpha: 1.0))
    } else {
      XCTFail("Expected color-mix value")
    }
  }

  func testParsesAutoSignInColumnFlexAndThemeVariables() {
    let css = """
      .autosignin-page { display: flex; flex-direction: column; gap: 12px; }
      .autosignin-stat__head { color: rgba(var(--v-theme-on-surface), var(--v-medium-emphasis-opacity)); font-size: .75rem; font-weight: 600; }
      .autosignin-row { border-bottom: 1px solid rgba(var(--v-theme-warning), .4); opacity: 0.85; }
      """
    let sheet = PluginCSSStyleSheet.parse(blocks: [css])
    let page = sheet.resolve(
      for: PluginCSSNodeContext(tag: "div", classes: ["autosignin-page"]), containerWidth: 360)
    XCTAssertEqual(page.display, "flex")
    XCTAssertEqual(page.flexDirection, "column")
    XCTAssertEqual(page.gap?.row, 12)

    let head = sheet.resolve(
      for: PluginCSSNodeContext(tag: "div", classes: ["autosignin-stat__head"]), containerWidth: 360)
    XCTAssertEqual(head.color, .themeOnSurface(alpha: 0.68))
    XCTAssertEqual(head.fontSize, 12)

    let row = sheet.resolve(
      for: PluginCSSNodeContext(tag: "div", classes: ["autosignin-row"]), containerWidth: 360)
    XCTAssertEqual(row.borderBottom?.width, 1)
    XCTAssertEqual(row.borderBottom?.color, .themeWarning(alpha: 0.4))
    XCTAssertEqual(row.opacity, 0.85)
  }
}
