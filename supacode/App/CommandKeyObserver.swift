import AppKit
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// Tracks whether the user is holding ⌘ or ⌃ for a moment, so the UI can surface shortcut hints. A quick ⌘V or ⌃C
/// never shows them.
@MainActor
@Observable
final class CommandKeyObserver {
  var isPressed: Bool
  /// ⌃ is among the held keys: it alone brings out the hints that need it.
  private(set) var isControlPressed = false
  /// Slot-aligned Select Tab N chords, resolved here so no tab-bar view body observes the settings file.
  private var tabSelectionHints: [String?]
  private let clock: any Clock<Duration>
  private var showing: Task<Void, Never>?
  private var monitor: Any?
  private var didBecomeActiveObserver: NSObjectProtocol?
  private var didResignActiveObserver: NSObjectProtocol?

  init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
    isPressed = false
    tabSelectionHints = Self.resolvedTabSelectionHints()
    monitor = nil
    didBecomeActiveObserver = nil
    didResignActiveObserver = nil
    configureObservers()
  }

  func tabSelectionHint(atSlot index: Int) -> String? {
    guard tabSelectionHints.indices.contains(index) else { return nil }
    return tabSelectionHints[index]
  }

  /// The hint to draw right now. Reads the keys only when there is a hint, so a view
  /// without one is left alone by a modifier press.
  func visibleHint(_ hint: String?) -> String? {
    guard let hint else { return nil }
    return (hint.contains("⌃") ? isControlPressed : isPressed) ? hint : nil
  }

  private func configureObservers() {
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
      MainActor.assumeIsolated {
        if event.type == .keyDown {
          self?.keyPressed()
        } else {
          self?.modifiersChanged(to: event.modifierFlags)
        }
      }
      return event
    }
    let center = NotificationCenter.default
    didBecomeActiveObserver = center.addObserver(
      forName: NSApplication.didBecomeActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.modifiersChanged(to: NSEvent.modifierFlags)
      }
    }
    didResignActiveObserver = center.addObserver(
      forName: NSApplication.didResignActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.modifiersChanged(to: [])
      }
    }
  }

  nonisolated static func shouldShowShortcuts(for modifierFlags: NSEvent.ModifierFlags) -> Bool {
    modifierFlags.contains(.command) || modifierFlags.contains(.control)
  }

  func modifiersChanged(to flags: NSEvent.ModifierFlags) {
    showing?.cancel()
    showing = nil
    let isDown = Self.shouldShowShortcuts(for: flags)
    if isDown {
      // Re-resolve on the way in only: the hints must survive the release so consumers can fade them out.
      let hints = Self.resolvedTabSelectionHints()
      if hints != tabSelectionHints {
        tabSelectionHints = hints
      }
    }
    let isControlDown = flags.contains(.control)
    guard isDown, !isPressed else {
      show(isPressed: isDown, isControlPressed: isDown && isControlDown)
      return
    }
    showing = Task { [weak self, clock] in
      do { try await clock.sleep(for: .milliseconds(300)) } catch { return }
      self?.show(isPressed: true, isControlPressed: isControlDown)
    }
  }

  /// The modifier belongs to this key, so nobody asks for the hints.
  func keyPressed() {
    showing?.cancel()
    showing = nil
  }

  private func show(isPressed: Bool, isControlPressed: Bool) {
    if self.isPressed != isPressed { self.isPressed = isPressed }
    if self.isControlPressed != isControlPressed { self.isControlPressed = isControlPressed }
  }

  private static func resolvedTabSelectionHints() -> [String?] {
    @Shared(.settingsFile) var settingsFile
    return AppShortcuts.tabSelectionShortcutDisplays(overrides: settingsFile.global.shortcutOverrides)
  }
}

/// Identity equality, so the views carrying this reference stay diffable.
extension CommandKeyObserver: Equatable {
  nonisolated static func == (lhs: CommandKeyObserver, rhs: CommandKeyObserver) -> Bool {
    lhs === rhs
  }
}
