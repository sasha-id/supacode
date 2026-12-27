import Sharing
import SupacodeSettingsShared
import SwiftUI

struct WindowCommands: Commands {
  @Shared(.settingsFile) private var settingsFile
  @FocusedValue(\.closeTabAction) private var closeTabAction

  var body: some Commands {
    // Close Tab is non-customizable, so it always resolves and always owns ⌘W.
    let closeTab = AppShortcuts.closeTab.effective(from: settingsFile.global.shortcutOverrides)
    let closeTabEnabled = closeTabAction?.isEnabled == true
    CommandGroup(replacing: .saveItem) {
      Button("Close Tab") {
        closeTabAction?()
      }
      // Suppressed while unavailable so Close Window can claim ⌘W.
      .appKeyboardShortcut(closeTabEnabled ? closeTab : nil)
      .disabled(!closeTabEnabled)

      Button("Close Window") {
        // Menu clicks land here from a pane window too; close the tab, never
        // the window (the chord itself is consumed by the pane window).
        if let paneWindow = NSApp.keyWindow as? PaneWindow, let closeTab = paneWindow.closeSelectedTab {
          closeTab()
          return
        }
        NSApplication.shared.keyWindow?.performClose(nil)
      }
      .keyboardShortcut(closeTabEnabled ? nil : .init("w"))
    }
  }
}
