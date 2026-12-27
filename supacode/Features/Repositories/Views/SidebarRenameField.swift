import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Edits the name of a row or heading in its place. What is typed stays here until Return.
struct SidebarRenameField: View {
  let renaming: SidebarRenaming
  let store: StoreOf<RepositoriesFeature>
  @State private var text: String
  @State private var isOver = false
  @FocusState private var isFocused: Bool

  init(renaming: SidebarRenaming, store: StoreOf<RepositoriesFeature>) {
    self.renaming = renaming
    self.store = store
    _text = State(initialValue: renaming.name)
  }

  var body: some View {
    KitTextField(renaming.placeholder, text: $text, size: .row)
      .focused($isFocused)
      .accessibilityLabel("Name in the sidebar")
      .onSubmit {
        commit()
        focusTerminal()
      }
      .onExitCommand {
        isOver = true
        store.send(.cancelRename)
        focusTerminal()
      }
      .onChange(of: isFocused) { _, isFocused in
        // A click elsewhere keeps the keyboard where it went.
        if !isFocused { commit() }
      }
      .onDisappear {
        // Another field took over: like a click elsewhere. Without one the row is gone, and half a name is not kept.
        if let current = store.renaming, current != renaming {
          commit()
        } else if !isOver {
          isOver = true
          store.send(.cancelRename)
        }
      }
      .onArrivalInWindow { isFocused = true }
  }

  private func commit() {
    guard !isOver else { return }
    isOver = true
    store.send(.commitRename(text, for: renaming.target))
  }

  /// The selection can have changed since the editing began.
  private func focusTerminal() {
    guard let id = store.selectedWorktreeID, store.state.sidebarItems[id: id]?.lifecycle == .idle else { return }
    store.send(.sidebarItems(.element(id: id, action: .focusTerminalRequested)))
  }
}
