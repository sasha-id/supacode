import AppKit
import SwiftUI

extension View {
  /// Runs `action` once this view is in a window. Before that a field cannot take the keyboard, and `onAppear` and
  /// `task` can both run too early.
  func onArrivalInWindow(perform action: @escaping () -> Void) -> some View {
    background(WindowArrival(action: action))
  }
}

private struct WindowArrival: NSViewRepresentable {
  let action: () -> Void

  func makeNSView(context: Context) -> WindowArrivalView { WindowArrivalView(action: action) }

  func updateNSView(_ view: WindowArrivalView, context: Context) {}
}

final class WindowArrivalView: NSView {
  private let action: () -> Void

  init(action: @escaping () -> Void) {
    self.action = action
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    // One turn later the rest of the same update is in the window too.
    Task { if window != nil { action() } }
  }
}
