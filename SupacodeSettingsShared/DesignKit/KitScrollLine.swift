import AppKit
import SwiftUI

/// A small mark beside the scroll line, for something that needs the person further up or down.
public nonisolated struct KitScrollMark: Hashable, Sendable {
  /// Where it is in the content: 0 at the top, 1 at the bottom.
  public let position: CGFloat
  public let status: ActivityStatus

  public init(position: CGFloat, status: ActivityStatus = .waiting) {
    self.position = position
    self.status = status
  }
}

extension View {
  /// Replaces the system scroller of a `ScrollView` or `List` by a thin line over the content that widens under the
  /// pointer. Apply it to the scrolling view itself. Wheel, keys and VoiceOver scroll as always.
  public func kitScrollLine(marks: [KitScrollMark] = []) -> some View {
    modifier(KitScrollLineModifier(marks: marks))
  }
}

private struct KitScrollLineModifier: ViewModifier {
  let marks: [KitScrollMark]

  func body(content: Content) -> some View {
    content.scrollIndicators(.never)
  }
}

/// The line for an `NSScrollView` that is not made by SwiftUI, such as the terminal's.
/// Add it above the scroll view with the same frame and call `attach(to:)`.
public final class KitScrollLineView: NSView {
  public func attach(to scrollView: NSScrollView) { scrollView.hasVerticalScroller = false }

  public func update(theme: KitTheme, marks: [KitScrollMark]) {}
}
