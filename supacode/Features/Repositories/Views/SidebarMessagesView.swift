import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The messages at the foot of the sidebar. The toolbar reads `messages` too while the sidebar is hidden.
struct SidebarMessagesView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<RepositoriesFeature>
  @State private var contentHeight: CGFloat = 0

  var body: some View {
    let messages = store.state.shownMessages
    ScrollView {
      stack(messages).onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
    }
    .frame(height: min(contentHeight, metrics.scaled(240)))
    .scrollBounceBehavior(.basedOnSize)
    .defaultScrollAnchor(.bottom)
    .background(theme.frame)
    .animation(.easeInOut(duration: 0.2), value: messages)
  }

  private func stack(_ messages: [SidebarMessage]) -> some View {
    VStack(spacing: 8) {
      ForEach(messages) { message in
        KitMessage(
          message.title,
          note: "",
          name: message.subject?.name,
          repository: message.subject?.repository,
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
