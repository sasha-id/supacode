import AppKit
import ConcurrencyExtras
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct WindowArrivalTests {
  private func makeWindow() -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: .borderless, backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    return window
  }

  @Test func theFindFieldTakesTheKeyboardWhenItArrivesInTheWindow() async throws {
    let search = GhosttySurfaceSearch(clock: ContinuousClock()) { _ in }
    let field = FindTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 20))
    field.search = search
    field.takeKeyboardIfWanted()
    #expect(search.wantsFocus)

    let window = makeWindow()
    try #require(window.contentView).addSubview(field)
    await Task.megaYield()
    #expect(!search.wantsFocus)
    #expect((window.firstResponder as? NSTextView)?.delegate === field)
  }

  @Test func aFindFieldThatDoesNotAskLeavesTheKeyboardAlone() async throws {
    let search = GhosttySurfaceSearch(clock: ContinuousClock()) { _ in }
    search.wantsFocus = false
    let field = FindTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 20))
    field.search = search
    let window = makeWindow()
    try #require(window.contentView).addSubview(field)
    await Task.megaYield()
    #expect(window.firstResponder === window)
  }

  @Test func arrivalIsToldOnlyWhileTheViewIsInAWindow() async throws {
    var arrivals = 0
    let view = WindowArrivalView { arrivals += 1 }
    let window = makeWindow()
    let content = try #require(window.contentView)
    content.addSubview(view)
    view.removeFromSuperview()
    await Task.megaYield()
    #expect(arrivals == 0)

    content.addSubview(view)
    await Task.megaYield()
    #expect(arrivals == 1)
  }
}
