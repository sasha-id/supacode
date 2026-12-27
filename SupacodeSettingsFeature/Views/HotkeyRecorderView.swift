import AppKit
import Carbon.HIToolbox
import SupacodeSettingsShared
import SwiftUI

/// Takes the next keys while it is on screen. Draws nothing.
public struct HotkeyRecorder: NSViewRepresentable {
  private let onRecorded: (AppShortcutOverride) -> Void
  private let onCancelled: () -> Void

  /// `onCancelled` also runs when something else, or another window, takes the keyboard.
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
    let lostKeyboard = NSWindow.didResignKeyNotification
    NotificationCenter.default.removeObserver(self, name: lostKeyboard, object: nil)
    guard let window else { return }
    window.makeFirstResponder(self)
    // A window that closes gives the keyboard away too.
    NotificationCenter.default.addObserver(
      self, selector: #selector(windowLostKeyboard), name: lostKeyboard, object: window)
  }

  @objc private func windowLostKeyboard() { onCancelled?() }

  override public func resignFirstResponder() -> Bool {
    // Later, because SwiftUI takes the view away in the middle of an update.
    Task { @MainActor [onCancelled] in onCancelled?() }
    return super.resignFirstResponder()
  }

  // Menu shortcuts do not fire while recording, except the ones every app has, like ⌘W and ⌘Q.
  override public func performKeyEquivalent(with event: NSEvent) -> Bool {
    if let pressed = Self.keys(of: event),
      AppShortcutOverride.appKitReservedDisplayStrings.contains(pressed.displayString)
    {
      onCancelled?()
      return false
    }
    keyDown(with: event)
    return true
  }

  override public func keyDown(with event: NSEvent) {
    // Escape cancels recording.
    if event.keyCode == UInt16(kVK_Escape) {
      onCancelled?()
      return
    }
    if let pressed = Self.keys(of: event) { onRecorded?(pressed) }
  }

  /// Require a command-like modifier: a shift-only chord would swallow plain
  /// typing wherever shortcuts are matched ahead of the responder chain.
  static func keys(of event: NSEvent) -> AppShortcutOverride? {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }

    var overrideFlags: AppShortcutOverride.ModifierFlags = []
    if flags.contains(.command) { overrideFlags.insert(.command) }
    if flags.contains(.option) { overrideFlags.insert(.option) }
    if flags.contains(.control) { overrideFlags.insert(.control) }
    if flags.contains(.shift) { overrideFlags.insert(.shift) }

    return AppShortcutOverride(keyCode: event.keyCode, modifiers: overrideFlags)
  }
}
