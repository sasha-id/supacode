import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI
import UniformTypeIdentifiers

public struct WorktreeSettingsView: View {
  public static let searchEntries: [SettingsSearchEntry] = [
    entry("promptForWorktreeCreation", "Ask for a branch name", ["new worktree", "create", "prompt", "random"]),
    entry("fetchOriginBeforeWorktreeCreation", "Fetch first", ["git", "remote", "newest", "update", "origin"]),
    entry("defaultWorktreeBaseDirectoryPath", "Folder for new worktrees", ["directory", "path", "location"]),
    entry("copyOnWorktreeCreate", "Also copy", ["ignored files", "untracked files", ".env", "supaignore"]),
    entry(
      "mergedWorktreeAction", "When a pull request is merged", ["after a merge", "archive", "delete", "remove"]),
    entry("autoDelete", "Delete archived worktrees", ["remove", "clean up", "days", "automatic"]),
    entry("deleteBranchOnDeleteWorktree", "Delete the local branch too", ["remove", "clean up", "git"]),
  ]

  private static func entry(_ id: String, _ title: String, _ words: [String]) -> SettingsSearchEntry {
    SettingsSearchEntry(id: id, title: title, words: words, section: .worktree)
  }

  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Bindable var store: StoreOf<SettingsFeature>

  public init(store: StoreOf<SettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    SettingsPage {
      Text(
        Self.summary(
          afterMerge: store.mergedWorktreeAction, period: store.autoDeleteArchivedWorktreesAfterDays,
          deletesBranch: store.deleteBranchOnDeleteWorktree)
      )
      .kitFont(.large)
      .foregroundStyle(theme.text2)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, metrics.scaled(6))
      creating
      afterMerge
      cleaningUp
    }
    .task { store.send(.readRepositorySettings) }
    .sheet(item: question) { ArchivedDeletionQuestionView(store: store, question: $0) }
  }

  private var question: Binding<ArchivedDeletionQuestion?> {
    Binding(
      get: { store.archivedDeletionQuestion },
      set: { if $0 == nil, store.archivedDeletionQuestion != nil { store.send(.archivedDeletionCancelled) } })
  }

  private var creating: some View {
    KitSettingsSection("Creating") {
      SettingsSwitchRow(
        label: "Ask for a branch name", id: "promptForWorktreeCreation", isOn: $store.promptForWorktreeCreation)
      SettingsSwitchRow(
        label: "Fetch first", id: "fetchOriginBeforeWorktreeCreation",
        note: "Starts from the newest state of the remote branch.", isOn: $store.fetchOriginBeforeWorktreeCreation)
      WorktreeFolderRow(store: store)
      SettingsRow(
        "Also copy", id: "copyOnWorktreeCreate", note: "A supaignore file in the repository can leave files out."
      ) {
        Toggle("Ignored files", isOn: $store.copyIgnoredOnWorktreeCreate).toggleStyle(.kitCheckbox)
        Toggle("Untracked files", isOn: $store.copyUntrackedOnWorktreeCreate).toggleStyle(.kitCheckbox)
      }
    }
  }

  private var afterMerge: some View {
    KitSettingsSection("After a merge") {
      let label = "When a pull request is merged"
      SettingsRow(label, id: "mergedWorktreeAction") {
        RepositoriesDifferView(label: label, rows: Self.repositories(in: store.state)) {
          store.send(.setSelection($0))
        }
        KitPicker(
          label, selection: $store.mergedWorktreeAction, options: MergedWorktreeAction.allCases, title: \.choice)
      }
    }
  }

  private var cleaningUp: some View {
    KitSettingsSection("Cleaning up") {
      let label = "Delete archived worktrees"
      SettingsRow(
        label, id: "autoDelete",
        note: "Changes that were never committed are lost, and so are ignored files such as .env."
      ) {
        KitPicker(
          label,
          selection: $store.autoDeleteArchivedWorktreesAfterDays.sending(\.requestAutoDeleteDaysChange),
          options: [nil] + AutoDeletePeriod.allCases.map(Optional.some)
        ) { $0?.label ?? "Never" }
      }
      SettingsSwitchRow(
        label: "Delete the local branch too", id: "deleteBranchOnDeleteWorktree",
        note: "Only the branch checked out in that worktree. The branch on GitHub or GitLab stays.",
        isOn: $store.deleteBranchOnDeleteWorktree)
    }
  }

  static func repositories(in state: SettingsFeature.State) -> [RepositoriesDifferView.Row] {
    RepositoriesDifferView.rows(
      state.repositorySummaries, settings: state.repositorySettingsByID, global: state.mergedWorktreeAction,
      title: \.title, own: \.mergedWorktreeAction)
  }

  /// What happens to a worktree from its merge on, in plain words.
  static func summary(
    afterMerge action: MergedWorktreeAction, period: AutoDeletePeriod?, deletesBranch: Bool
  ) -> String {
    let days = period.map { $0 == .oneDay ? "1 day" : "\($0.rawValue) days" }
    let archived =
      days.map {
        "Archived worktrees are deleted after \($0)\(deletesBranch ? ", with their local branches" : "")."
      } ?? "Archived worktrees are kept until you delete them."
    let branch = deletesBranch ? ", with its local branch" : ""
    switch action {
    case .ignore: return "After a merge the worktree stays. \(archived)"
    case .delete: return "After a merge the worktree is deleted\(branch). \(archived)"
    case .archive:
      let start = "After a merge the worktree is archived."
      return start + " " + (days.map { "It is deleted \($0) later\(branch)." } ?? archived)
    }
  }
}

extension MergedWorktreeAction {
  /// As a choice for what happens after a merge.
  var choice: String {
    switch self {
    case .ignore: "Do nothing"
    case .archive: "Archive the worktree"
    case .delete: "Delete the worktree"
    }
  }
}

/// The folder is written when he is done with it, not with every key.
private struct WorktreeFolderRow: View {
  @Environment(\.kitMetrics) private var metrics
  @Bindable var store: StoreOf<SettingsFeature>
  @State private var typed = ""
  @State private var isUsable = true
  @State private var isChoosing = false
  @FocusState private var isFocused: Bool

  var body: some View {
    let path = store.defaultWorktreeBaseDirectoryPath
    SettingsRow(
      "Folder for new worktrees", id: "defaultWorktreeBaseDirectoryPath", note: example,
      error: isUsable ? nil : "This folder cannot be used. New worktrees fail until you choose another."
    ) {
      KitTextField(
        Self.shortened(SupacodePaths.reposDirectory.path(percentEncoded: false)), text: $typed, isWrong: !isUsable
      )
      .focused($isFocused)
      .frame(width: metrics.scaled(210))
      .accessibilityLabel("Folder for new worktrees")
      .onSubmit(save)
      KitButton("Choose…", help: "Choose the folder for new worktrees") { isChoosing = true }
    }
    .onChange(of: path, initial: true) { typed = Self.shortened(path) }
    .onChange(of: isFocused) { if !isFocused { save() } }
    .onDisappear(perform: save)
    .task(id: path) { isUsable = await Self.isUsable(path) }
    .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
      guard case .success(let folder) = result else { return }
      typed = Self.shortened(folder.path(percentEncoded: false))
      save()
    }
  }

  private var example: String? {
    guard let repository = store.repositorySummaries.first(where: { $0.isGitRepository && $0.host == nil })
    else { return nil }
    let path = SupacodePaths.exampleWorktreePath(
      for: repository.rootURL, globalDefaultPath: store.defaultWorktreeBaseDirectoryPath, repositoryOverridePath: nil)
    return "For example \(Self.shortened(path))"
  }

  private func save() {
    guard typed != Self.shortened(store.defaultWorktreeBaseDirectoryPath) else { return }
    let path = SupacodePaths.normalizedWorktreeBaseDirectoryPath(typed) ?? ""
    store.send(.binding(.set(\.defaultWorktreeBaseDirectoryPath, path)))
    typed = Self.shortened(path)
  }

  private static func shortened(_ path: String) -> String {
    let short = (path as NSString).abbreviatingWithTildeInPath
    return short.count > 1 && short.hasSuffix("/") ? String(short.dropLast()) : short
  }

  /// A missing folder is made with the first worktree, so only one that cannot be made is wrong.
  @concurrent
  private nonisolated static func isUsable(_ path: String) async -> Bool {
    guard var folder = SupacodePaths.normalizedWorktreeBaseDirectoryPath(path).map({ URL(filePath: $0) })
    else { return true }
    var isDirectory: ObjCBool = false
    while !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false), isDirectory: &isDirectory) {
      let parent = folder.deletingLastPathComponent()
      guard parent.path != folder.path else { return false }
      folder = parent
    }
    return isDirectory.boolValue && FileManager.default.isWritableFile(atPath: folder.path(percentEncoded: false))
  }
}

/// A shorter period asks first and names what goes.
private struct ArchivedDeletionQuestionView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<SettingsFeature>
  let question: ArchivedDeletionQuestion

  var body: some View {
    KitDialog(
      question.title, text: question.text,
      actions: [
        .cancel { store.send(.archivedDeletionCancelled) },
        .destructive(question.deleteTitle, hasKey: false, isDisabled: !question.canDelete) {
          store.send(.archivedDeletionConfirmed)
        },
      ]
    ) {
      let row = metrics.scaled(26)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(question.worktrees) { worktree in
            let loss = question.losses?[worktree.id] ?? "checking…"
            KitRow(.name(worktree.name), mark: .stripe(worktree.color), height: row) {
              Text("\(worktree.repositoryName), \(loss)")
                .kitFont(.small)
                .foregroundStyle(theme.text2)
                .lineLimit(1)
            }
            .help("\(worktree.name)\n\(worktree.repositoryName), \(loss)")
          }
        }
      }
      .kitScrollLine()
      .frame(height: row * CGFloat(min(question.worktrees.count, 10)))
      .padding(.horizontal, -metrics.space2)
    }
  }
}
