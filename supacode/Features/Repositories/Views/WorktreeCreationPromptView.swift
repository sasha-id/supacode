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
          let title = store.repositories.first { $0.id == store.repositoryID }?.title ?? store.repositoryName
          KitPopup("Repository", value: KitBranchPickerLabel.shortened(title)) {
            Picker("Repository", selection: $store.repositoryID.sending(\.repositorySelected)) {
              ForEach(store.repositories) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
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
            KitBranchPicker(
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
        KitBranchPicker(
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
