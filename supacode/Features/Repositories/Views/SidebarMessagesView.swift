import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The messages at the foot of the sidebar. The only view that reads `messages`.
struct SidebarMessagesView: View {
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let messages = store.messages
    VStack(spacing: 8) {
      ForEach(messages) { message in
        KitMessage(
          message.subject.map { "\(message.title) \($0)" } ?? message.title,
          detail: message.detail,
          mark: message.kind.mark
        ) {
          if let action = message.action {
            KitButton(action.title) { store.send(.messageActionTapped(message.id)) }
              .help(action.title)
          }
        } onDismiss: {
          store.send(.dismissMessage(message.id))
        }
        .transition(.opacity)
      }
    }
    .padding(messages.isEmpty ? 0 : 8)
    // The array, not the `IdentifiedArray`: a Release build links without its `Equatable`, and the view then aborts.
    .animation(.easeInOut(duration: 0.2), value: messages.elements)
  }
}

extension SidebarMessage.Kind {
  fileprivate var mark: KitMark {
    switch self {
    case .progress: .status(.working)
    case .success: .icon(.check)
    case .failure: .status(.failed)
    }
  }
}

extension SidebarMessage.Action {
  fileprivate var title: String {
    switch self {
    case .showTab, .showWorktree: "Show"
    case .showFailed: "Show in List"
    case .editCreation: "Edit…"
    case .archive: "Archive…"
    case .delete: "Delete…"
    case .undoArchive, .undoUnarchive: "Undo"
    }
  }
}
