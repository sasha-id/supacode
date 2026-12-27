import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The selected worktree without tabs. Nothing starts until a button is pressed.
struct EmptyTerminalPaneView: View {
  let store: StoreOf<AppFeature>

  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let scripts = Self.runnable(store.allScripts, isLoaded: store.hasLoadedRepoScripts)
    let text =
      scripts.isEmpty
      ? "Start with a terminal in this worktree."
      : "Start with a terminal in this worktree, or run its script."
    KitEmptyState("No open tabs", text: text, icon: .terminal) {
      KitButton("New Terminal", kind: .primary, key: key(AppShortcuts.newTerminalTab)) {
        store.send(.newTerminal)
      }
      if let first = scripts.primaryScript ?? scripts.first {
        runButtons(first, all: scripts)
      }
    }
  }

  /// Nothing before the repository's own scripts are read: they win over the global ones.
  static func runnable(_ scripts: [ScriptDefinition], isLoaded: Bool) -> [ScriptDefinition] {
    guard isLoaded else { return [] }
    return scripts.filter { !$0.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  }

  @ViewBuilder
  private func runButtons(_ first: ScriptDefinition, all scripts: [ScriptDefinition]) -> some View {
    // The shortcut runs the first script of the kind Run, whatever its command.
    let hasKey = store.primaryScript?.id == first.id
    HStack(spacing: 1) {
      KitButton(
        "Run Script", icon: .run, key: hasKey ? key(AppShortcuts.runScript) : nil, help: "Run \(first.displayName)"
      ) {
        store.send(.runNamedScript(first))
      }
      if scripts.count > 1 {
        Menu {
          ForEach(scripts) { script in
            Button(script.displayName) { store.send(.runNamedScript(script)) }
              .appKeyboardShortcut(hasKey && script.id == first.id ? effective(AppShortcuts.runScript) : nil)
          }
        } label: {
          KitIcon(.down, size: 11)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(KitButtonStyle())
        .help("Choose a script")
        .accessibilityLabel("Choose a script")
      }
    }
  }

  private func effective(_ shortcut: AppShortcut) -> AppShortcut? {
    shortcut.effective(from: settingsFile.global.shortcutOverrides)
  }

  private func key(_ shortcut: AppShortcut) -> String? {
    effective(shortcut)?.display
  }
}
