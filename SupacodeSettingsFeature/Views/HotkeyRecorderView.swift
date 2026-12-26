import AppKit
import Carbon.HIToolbox
import SupacodeSettingsShared
import SwiftUI

/// Takes the next keys while it is on screen. Draws nothing.
public struct HotkeyRecorder: NSViewRepresentable {
  private let onRecorded: (AppShortcutOverride) -> Void
  private let onCancelled: () -> Void

  /// `onCancelled` also runs when something else takes the keyboard.
  public init(onRecorded: @escaping (AppShortcutOverride) -> Void, onCancelled: @escaping () -> Void) {
    self.onRecorded = onRecorded
    self.onCancelled = onCancelled
  }

  public func makeNSView(context: Context) -> HotkeyRecorderNSView {
    let view = HotkeyRecorderNSView()
    updateNSView(view, context: context)
    return view
  }

  public func updateNSView(_ nsView: HotkeyRecorderNSView, context: Context) {
    nsView.onRecorded = onRecorded
    nsView.onCancelled = onCancelled
  }
}

public final class HotkeyRecorderNSView: NSView {
  var onRecorded: ((AppShortcutOverride) -> Void)?
  var onCancelled: (() -> Void)?

  override public var acceptsFirstResponder: Bool { true }

  override public func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    window?.makeFirstResponder(self)
  }

  override public func resignFirstResponder() -> Bool {
    // Later, because SwiftUI takes the view away in the middle of an update.
    Task { @MainActor [onCancelled] in onCancelled?() }
    return super.resignFirstResponder()
  }

  // Intercept all key equivalents to prevent menu shortcuts from firing while recording.
  override public func performKeyEquivalent(with event: NSEvent) -> Bool {
    keyDown(with: event)
    return true
  }

  override public func keyDown(with event: NSEvent) {
    let keyCode = event.keyCode

    // Escape cancels recording.
    if keyCode == UInt16(kVK_Escape) {
      onCancelled?()
      return
    }

    // Require a command-like modifier: a shift-only chord would swallow plain
    // typing wherever shortcuts are matched ahead of the responder chain.
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard !flags.isDisjoint(with: [.command, .control, .option]) else { return }

    var overrideFlags: AppShortcutOverride.ModifierFlags = []
    if flags.contains(.command) { overrideFlags.insert(.command) }
    if flags.contains(.option) { overrideFlags.insert(.option) }
    if flags.contains(.control) { overrideFlags.insert(.control) }
    if flags.contains(.shift) { overrideFlags.insert(.shift) }

    onRecorded?(AppShortcutOverride(keyCode: keyCode, modifiers: overrideFlags))
  }
}
