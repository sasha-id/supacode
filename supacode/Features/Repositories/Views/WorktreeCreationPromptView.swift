import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct WorktreeCreationPromptView: View {
  @Bindable var store: StoreOf<WorktreeCreationPromptFeature>
  @FocusState private var isNameFocused: Bool
  @Environment(\.kitTheme) private var theme
  @State private var readLink: DeeplinkQuestion?

  var body: some View {
    let isStepDisabled = store.isStepDisabled || readLink != store.linkQuestion
    KitDialog(
      "New Worktree",
      actions: [
        .cancel { store.send(.cancelButtonTapped) },
        .confirm(
          store.step.title, key: store.linkQuestion == nil ? .returnKey : .none, isDisabled: isStepDisabled
        ) { store.send(.createButtonTapped) },
      ]
    ) {
      if let link = store.linkQuestion {
        Text(
          "A link opened outside Supacode asks for this."
            + (link.command == nil ? "" : " This setup script runs in the new worktree:")
        )
        .foregroundStyle(theme.text2)
        .fixedSize(horizontal: false, vertical: true)
        if let script = link.command { CommandBox(script) }
      }
      if let creation = store.creation {
        KitMessage(
          creation.hasFailed ? "\(creation.name) was not created" : "Creating \(creation.name)",
          mark: .status(creation.hasFailed ? .failed : .creating), isInline: true)
      }
      if let message = store.state.problem(under: nil) {
        KitMessage(message, mark: .status(.failed), isInline: true)
      }
      KitForm {
        KitFormRow("Repository") {
          KitPicker(
            "Repository", selection: $store.repositoryID.sending(\.repositorySelected),
            options: store.repositories.map(\.id)
          ) { id in
            BranchPickerLabel.shortened(
              store.repositories.first { $0.id == id }?.title ?? store.repositoryName)
          }
          .disabled(store.isRepositoryFixed)
          .help(
            store.isRepositoryFixed
              ? "What opened this sheet chose the repository" : "The repository the worktree belongs to")
        }
        KitFormRow("Name") {
          KitTextField(store.suggestedName, text: $store.branchName, isWrong: store.nameProblem != nil)
            .focused($isNameFocused)
            .onSubmit { if store.linkQuestion == nil { store.send(.createButtonTapped) } }
        }
        WorktreeNameNote(store: store)
        if store.step != .openExistingBranch {
          KitFormRow("Start from") {
            BranchPicker(
              "Start from", value: store.baseRefLabel,
              selection: store.selectedBaseRef ?? store.automaticBaseRef,
              branches: { store.branches?.baseRefs }, title: \.self,
              onSelect: { store.send(.baseRefSelected($0)) }
            )
          }
          if let message = store.baseRefProblem { KitFormNote(error: message) }
        }
        if store.showAdvancedOptions {
          KitDisclosure("Advanced", isExpanded: $store.showAdvancedOptions).gridCellColumns(2)
          WorktreeAdvancedRows(store: store)
        }
      }
      .disabled(store.isValidating)
      if !store.showAdvancedOptions {
        KitDisclosure("Advanced", isExpanded: $store.showAdvancedOptions)
      }
    } accessory: {
      Toggle("Add another", isOn: $store.addsAnother)
        .toggleStyle(.kitCheckbox)
        .disabled(store.isValidating)
        .help("Keep this sheet open for the next worktree")
    }
    .pausesAnswer(to: store.linkQuestion, read: $readLink)
    .task { isNameFocused = true }
    // Being disabled took the focus from the field.
    .onChange(of: store.isValidating) { if !store.isValidating { isNameFocused = true } }
  }
}

/// Under the name: what is wrong with it, what is known about the branch, or where the worktree goes.
private struct WorktreeNameNote: View {
  let store: StoreOf<WorktreeCreationPromptFeature>

  var body: some View {
    if let message = store.nameProblem {
      KitFormNote(error: message)
    } else {
      switch store.step {
      case .create: KitFormNote(store.locationPreview, isMonospaced: true)
      case .openExistingBranch: KitFormNote("This branch exists and has no worktree yet.")
      case .showWorktree: KitFormNote("This branch already has a worktree.")
      }
    }
  }
}

private struct WorktreeAdvancedRows: View {
  @Bindable var store: StoreOf<WorktreeCreationPromptFeature>

  var body: some View {
    KitFormRow("Folder name") {
      KitTextField(
        store.resolvedBranchName, text: $store.worktreeNameOverride, isWrong: store.folderProblem != nil)
    }
    if let message = store.folderProblem { KitFormNote(error: message) }
    KitFormRow("Parent folder") {
      KitTextField(store.parentFolderPlaceholder, text: $store.worktreePathOverride)
    }
    if store.step != .openExistingBranch {
      KitFormRow("Tracks") {
        BranchPicker(
          "Tracks", value: store.selectedUpstream.title,
          selection: store.selectedUpstream, others: [.automatic, .unset],
          branches: { store.branches?.upstreams }, title: \.title,
          onSelect: { store.send(.upstreamSelected($0)) }
        )
      }
      if let message = store.upstreamProblem { KitFormNote(error: message) }
      GridRow {
        Color.clear.frame(width: 0, height: 0)
        Toggle("Fetch the branch first", isOn: $store.fetchOrigin)
          .toggleStyle(.kitCheckbox)
          .disabled(store.isFetchOriginDisabled)
          .help("Get the newest commits of the branch from the server before starting from it")
      }
    }
  }
}

extension WorktreeUpstreamPreference {
  fileprivate var title: String {
    switch self {
    case .automatic: "Automatic"
    case .unset: "Nothing"
    case .branch(let ref): ref
    }
  }
}

/// A button that shows a branch and opens a list to search in.
private struct BranchPicker<Option: Hashable>: View {
  @State private var isPresented = false
  private let label: String
  private let value: String
  private let selection: Option
  private let others: [Option]
  private let branches: () -> [Option]?
  private let title: (Option) -> String
  private let onSelect: (Option) -> Void

  /// `others` stand above the branches. `branches` is asked only while the list is open, and `nil` while they load.
  init(
    _ label: String, value: String, selection: Option, others: [Option] = [],
    branches: @escaping () -> [Option]?, title: @escaping (Option) -> String,
    onSelect: @escaping (Option) -> Void
  ) {
    self.label = label
    self.value = value
    self.selection = selection
    self.others = others
    self.branches = branches
    self.title = title
    self.onSelect = onSelect
  }

  var body: some View {
    Button {
      isPresented = true
    } label: {
      BranchPickerLabel(value: value)
    }
    .buttonStyle(KitButtonStyle())
    .help(value)
    .accessibilityLabel(label)
    .accessibilityValue(value)
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      BranchPickerList(selection: selection, others: others, branches: branches, title: title) { option in
        isPresented = false
        onSelect(option)
      }
    }
  }
}

private struct BranchPickerLabel: View {
  @Environment(\.kitTheme) private var theme
  let value: String

  var body: some View {
    Text(Self.shortened(value))
    KitIcon(.updown, size: 11).foregroundStyle(theme.text2)
  }

  /// Kit buttons are as wide as their words, and a long name would leave the sheet.
  static func shortened(_ value: String) -> String {
    value.count <= 40 ? value : "\(value.prefix(18))…\(value.suffix(21))"
  }
}

private struct BranchPickerList<Option: Hashable>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @FocusState private var isSearchFocused: Bool
  @State private var query = ""
  @State private var highlighted = 0
  /// Kept, as a long list would otherwise be searched again for every arrow key.
  @State private var matches: [Option] = []
  @State private var foundBranches = 0
  let selection: Option
  let others: [Option]
  let branches: () -> [Option]?
  let title: (Option) -> String
  let onSelect: (Option) -> Void

  var body: some View {
    let branches = branches()
    VStack(alignment: .leading, spacing: 0) {
      KitSearchField("Find a branch", text: $query)
        .focused($isSearchFocused)
        .onKeyPress(.downArrow) { move(by: 1) }
        .onKeyPress(.upArrow) { move(by: -1) }
        .onKeyPress(.return) { choose() }
      list
        .padding(.top, metrics.space2)
        .padding(.horizontal, -metrics.space1)
      Text(branches.map { "\(foundBranches) of \($0.count) branches" } ?? "Loading branches…")
        .foregroundStyle(theme.text2)
        .padding(.top, metrics.scaled(6))
        .padding(.horizontal, metrics.space1)
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(metrics.scaled(12))
    .frame(width: metrics.scaled(290))
    .presentationBackground(theme.raised)
    .task { isSearchFocused = true }
    .onChange(of: query, initial: true) { search(branches ?? []) }
    .onChange(of: branches) { search(branches ?? []) }
  }

  private var list: some View {
    let current = matches.indices.contains(highlighted) ? matches[highlighted] : nil
    return ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(matches, id: \.self) { option in
            KitMenuRow(
              title(option), mark: option == selection ? .icon(.check) : .blank, isHighlighted: option == current
            ) { onSelect(option) }
            .truncationMode(.middle)
            .help(title(option))
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .kitScrollLine()
      .frame(height: metrics.menuRow * CGFloat(min(matches.count, 10)))
      .onChange(of: highlighted) {
        if matches.indices.contains(highlighted) { proxy.scrollTo(matches[highlighted]) }
      }
    }
  }

  private func search(_ branches: [Option]) {
    let found = matching(branches)
    matches = matching(others) + found
    foundBranches = found.count
    highlighted = 0
  }

  private func matching(_ options: [Option]) -> [Option] {
    let query = query.trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return options }
    return options.filter { title($0).localizedCaseInsensitiveContains(query) }
  }

  private func move(by step: Int) -> KeyPress.Result {
    guard !matches.isEmpty else { return .handled }
    highlighted = min(max(highlighted + step, 0), matches.count - 1)
    return .handled
  }

  private func choose() -> KeyPress.Result {
    if matches.indices.contains(highlighted) { onSelect(matches[highlighted]) }
    return .handled
  }
}
