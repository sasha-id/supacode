import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The first run: three ways to add a repository.
struct EmptyStateView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Shared(.settingsFile) private var settingsFile
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let overrides = settingsFile.global.shortcutOverrides
    let shape = RoundedRectangle(cornerRadius: KitMetrics.panelRadius)
    VStack(alignment: .leading, spacing: metrics.scaled(14)) {
      Text("Add a repository to start").kitFont(.title).accessibilityAddTraits(.isHeader)
      VStack(spacing: 0) {
        AddRepositoryWay(
          icon: .folder, title: "Open Folder…", text: "A repository or folder on this Mac",
          key: AppShortcuts.openRepository.effective(from: overrides)?.keyboardShortcut.kitHint, isFirst: true
        ) {
          store.send(.setOpenPanelPresented(true))
        }
        AddRepositoryWay(
          icon: .download, title: "Clone…", text: "Download a repository from its address",
          key: AppShortcuts.cloneRepository.effective(from: overrides)?.keyboardShortcut.kitHint
        ) {
          store.send(.requestCloneRepository)
        }
        AddRepositoryWay(
          icon: .remote, title: "Connect over SSH…", text: "A repository on another computer",
          key: AppShortcuts.addRemoteRepository.effective(from: overrides)?.keyboardShortcut.kitHint
        ) {
          store.send(.requestAddRemoteRepository)
        }
      }
      .padding(metrics.space1)
      .overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
      Text("You can also drop a folder here.").foregroundStyle(theme.text2)
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .frame(maxWidth: metrics.scaled(420))
    .padding(metrics.space5)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .contentShape(.rect)
    .dropDestination(for: URL.self) { urls, _ in
      let folders = urls.filter(\.isFileURL)
      guard !folders.isEmpty else { return false }
      store.send(.openRepositories(folders))
      return true
    }
  }
}

private struct AddRepositoryWay: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let icon: KitIcon.Name
  let title: String
  let text: String
  let key: String?
  var isFirst = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: metrics.space3) {
        KitIcon(icon).foregroundStyle(theme.text2)
        VStack(alignment: .leading, spacing: 0) {
          Text(title).kitFont(.large, weight: .medium)
          Text(text).foregroundStyle(theme.text2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let key { KitKeyHint(key) }
      }
      .padding(.horizontal, metrics.scaled(10))
      .padding(.vertical, metrics.scaled(9))
      .kitRowGround(isSelected: isFirst)
    }
    .buttonStyle(.plain)
    .help(title + (key.map { " (\($0))" } ?? ""))
  }
}
