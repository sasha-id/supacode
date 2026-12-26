import AppKit
import QuartzCore
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct ShimmerTests {
  /// Hosted in a real window: the sweep only runs for a label a window can show.
  private func makeHost(
    title: String = "Busy tab", state: ControlActiveState = .key
  ) -> (window: NSWindow, host: NSHostingView<AnyView>) {
    let host = NSHostingView(rootView: Self.label(title, state: state))
    host.frame = NSRect(x: 0, y: 0, width: 200, height: 30)
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView?.addSubview(host)
    host.layoutSubtreeIfNeeded()
    return (window, host)
  }

  private static func label(_ title: String, state: ControlActiveState = .key) -> AnyView {
    AnyView(Text(title).lineLimit(1).shimmer(isActive: true).environment(\.controlActiveState, state))
  }

  private func sweep(in view: NSView) -> CAAnimation? {
    if let mask = view.layer?.mask {
      for band in mask.sublayers ?? [] {
        if let animation = band.animation(forKey: "shimmer") { return animation }
      }
    }
    return view.subviews.lazy.compactMap { sweep(in: $0) }.first
  }

  @Test func busyLabelSweepsInCoreAnimation() throws {
    let (window, host) = makeHost()
    defer { window.close() }
    let animation = try #require(sweep(in: host) as? CAKeyframeAnimation)
    #expect(animation.keyPath == "transform.translation")
    #expect(animation.repeatCount == .infinity)
  }

  @Test func hidingTheTreeStopsTheSweepUntilItIsShownAgain() {
    let (window, host) = makeHost()
    defer { window.close() }
    host.isHidden = true
    #expect(sweep(in: host) == nil)
    // A resize reaches hidden worktrees too and must not restart it.
    host.frame.size.width = 40
    host.layoutSubtreeIfNeeded()
    #expect(sweep(in: host) == nil)
    host.isHidden = false
    #expect(sweep(in: host) != nil)
  }

  @Test func inactiveWindowHoldsTheLabelStill() {
    let (window, host) = makeHost(state: .inactive)
    defer { window.close() }
    #expect(sweep(in: host) == nil)
    host.rootView = Self.label("Busy tab")
    host.layoutSubtreeIfNeeded()
    #expect(sweep(in: host) != nil)
  }

  @Test func rerenderingTheSameLabelKeepsTheRunningSweep() throws {
    let (window, host) = makeHost()
    defer { window.close() }
    let first = try #require(sweep(in: host))
    for _ in 0..<5 {
      host.rootView = Self.label("Busy tab")
      host.layoutSubtreeIfNeeded()
    }
    #expect(sweep(in: host) === first)
  }

  @Test func shimmeringKeepsTheLabelsSize() {
    let text = Text("A long busy tab title").lineLimit(1)
    let plain = NSHostingController(rootView: text)
    let busy = NSHostingController(
      rootView: text.shimmer(isActive: true).environment(\.controlActiveState, .key))
    for width in [60, 1_000] as [CGFloat] {
      let proposal = CGSize(width: width, height: 100)
      #expect(busy.sizeThatFits(in: proposal) == plain.sizeThatFits(in: proposal))
    }
  }
}
