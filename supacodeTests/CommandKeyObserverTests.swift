import AppKit
import Carbon.HIToolbox
import Clocks
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Observation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

struct CommandKeyObserverTests {
  @Test func shouldShowShortcutsForCommandOrControl() {
    #expect(CommandKeyObserver.shouldShowShortcuts(for: [.command]))
    #expect(CommandKeyObserver.shouldShowShortcuts(for: [.control]))
    #expect(CommandKeyObserver.shouldShowShortcuts(for: [.command, .shift]))
    #expect(CommandKeyObserver.shouldShowShortcuts(for: [.control, .option]))
  }

  @Test func shouldNotShowShortcutsForOtherModifiers() {
    #expect(CommandKeyObserver.shouldShowShortcuts(for: []) == false)
    #expect(CommandKeyObserver.shouldShowShortcuts(for: [.shift]) == false)
    #expect(CommandKeyObserver.shouldShowShortcuts(for: [.option]) == false)
    #expect(CommandKeyObserver.shouldShowShortcuts(for: [.shift, .option]) == false)
  }

  @MainActor
  @Test func visibleHintShowsOnlyWhilePressed() {
    let observer = CommandKeyObserver()
    observer.isPressed = false
    #expect(observer.visibleHint("⌘1") == nil)
    observer.isPressed = true
    #expect(observer.visibleHint("⌘1") == "⌘1")
    #expect(observer.visibleHint(nil) == nil)
  }

  @MainActor
  @Test func numbersWait300ms() async {
    let clock = TestClock()
    let observer = CommandKeyObserver(clock: clock)

    observer.modifiersChanged(to: .control)
    await clock.advance(by: .milliseconds(290))
    #expect(observer.visibleHint("⌃1") == nil)
    await clock.advance(by: .milliseconds(10))
    #expect(observer.visibleHint("⌃1") == "⌃1")
    observer.modifiersChanged(to: [])
    #expect(observer.visibleHint("⌃1") == nil)

    // ⌃C, with ⌃ held on.
    observer.modifiersChanged(to: .control)
    await clock.advance(by: .milliseconds(100))
    observer.keyPressed()
    await clock.advance(by: .seconds(1))
    #expect(observer.visibleHint("⌃1") == nil)

    // ⌘ alone shows no number that needs ⌃.
    observer.modifiersChanged(to: .command)
    await clock.advance(by: .seconds(1))
    #expect(observer.visibleHint("⌃1") == nil)
    #expect(observer.visibleHint("⌘1") == "⌘1")
  }

  /// A row without a shortcut must not be re-evaluated by a modifier press.
  @MainActor
  @Test(arguments: [("⌘1", 1), (nil, 0)])
  func onlyAViewWithAHintObservesTheModifier(hint: String?, expectedChanges: Int) {
    let observer = CommandKeyObserver()
    observer.isPressed = false
    let changes = LockIsolated(0)
    withObservationTracking {
      _ = observer.visibleHint(hint)
    } onChange: {
      changes.withValue { $0 += 1 }
    }
    observer.isPressed = true
    #expect(changes.value == expectedChanges)
  }

  @MainActor
  @Test(.dependencies) func tabSelectionHintsFollowTheConfiguredOverride() {
    withDependencies {
      $0.settingsFileStorage = SettingsTestStorage().storage
      $0.settingsFileURL = URL(fileURLWithPath: "/tmp/supacode-hints-\(UUID().uuidString).json")
    } operation: {
      @Shared(.settingsFile) var settingsFile
      $settingsFile.withLock {
        $0.global.shortcutOverrides = [
          .selectTab(1): AppShortcutOverride(keyCode: UInt16(kVK_ANSI_1), modifiers: .control),
          .selectTab(2): .disabled,
        ]
      }

      let observer = CommandKeyObserver()

      #expect(observer.tabSelectionHint(atSlot: 0) == "⌃1")
      #expect(observer.tabSelectionHint(atSlot: 1) == nil)
      #expect(observer.tabSelectionHint(atSlot: 2) == "⌘3")
      // The tab bar reads a slot per open tab, so a tenth tab must not index past the family.
      #expect(observer.tabSelectionHint(atSlot: 9) == nil)
      #expect(observer.tabSelectionHint(atSlot: -1) == nil)
    }
  }
}
