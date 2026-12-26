import Combine
import GhosttyKit
import Observation
import Sharing
import SupacodeSettingsShared
import SwiftUI

@MainActor
@Observable
final class GhosttyShortcutManager {
  private let runtime: GhosttyRuntime
  private var generation: Int = 0
  /// The terminal theme's colours, built once per theme change. It lives here because this
  /// object already follows the config and reaches every window's hosting view.
  private(set) var kitTheme: KitTheme?
  @ObservationIgnored
  @Shared(.settingsFile) private var settingsFile: SettingsFile
  @ObservationIgnored
  private var overridesSubscription: AnyCancellable?

  init(runtime: GhosttyRuntime) {
    self.runtime = runtime
    kitTheme = runtime.kitTheme()
    runtime.onConfigChange = { [weak self] in
      self?.refresh()
    }
    // Rebinding a shortcut regenerates the app's unbind config lines; reload
    // here, not in a window's view tree, so the terminal releases the new chord
    // even while no window is open. A key-path map keeps the transform
    // nonisolated: the publisher emits off the main actor, so an inline closure
    // here (main-actor-isolated) would trap before the receive(on:) hop.
    overridesSubscription = $settingsFile.publisher
      .map(\.global.shortcutOverrides)
      .removeDuplicates()
      .dropFirst()
      .receive(on: DispatchQueue.main)
      .sink { [weak runtime] _ in
        MainActor.assumeIsolated {
          runtime?.reloadAppConfig()
        }
      }
  }

  func refresh() {
    generation += 1
    let theme = runtime.kitTheme()
    if kitTheme != theme { kitTheme = theme }
  }

  /// Reloads the generated Ghostty config now, e.g. after the user creates their
  /// Supacode config so it takes effect without a relaunch.
  func reloadConfig() {
    runtime.reloadAppConfig()
  }

  var commandPaletteEntries: [GhosttyCommand] {
    _ = generation
    return runtime.commandPaletteEntries()
  }

  func keyboardShortcut(for action: String) -> KeyboardShortcut? {
    _ = generation
    return runtime.keyboardShortcut(for: action)
  }

  func display(for action: String) -> String? {
    guard let shortcut = keyboardShortcut(for: action) else { return nil }
    return shortcut.display
  }

}

/// Identity equality, so the views carrying this reference stay diffable.
extension GhosttyShortcutManager: Equatable {
  nonisolated static func == (lhs: GhosttyShortcutManager, rhs: GhosttyShortcutManager) -> Bool {
    lhs === rhs
  }
}
