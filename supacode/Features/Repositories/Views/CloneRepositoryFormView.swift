import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI
import UniformTypeIdentifiers

private nonisolated let cloneFormLogger = SupaLogger("Clone")

/// Asks what to clone and where to. It stays until the server has answered, so that a wrong address can be mended.
struct CloneRepositoryFormView: View {
  @Bindable var store: StoreOf<CloneRepositoryFormFeature>
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @FocusState private var isAddressFocused: Bool
  @State private var isChoosingLocation = false

  var body: some View {
    KitDialog(
      "Clone Repository",
      actions: [
        .cancel { store.send(.cancelButtonTapped) },
        .confirm(store.cloneFailureMessage == nil ? "Clone" : "Try Again", isDisabled: !store.canSubmit) {
          store.send(.submitButtonTapped)
        },
      ]
    ) {
      KitForm {
        KitFormRow("Address") {
          KitTextField("", text: $store.repositoryURL, isWrong: store.cloneFailureMessage != nil)
            .focused($isAddressFocused)
            .help("An https or ssh address")
        }
        if let message = store.cloneFailureMessage { KitFormNote(error: message) }
        KitFormRow("Into") {
          HStack(spacing: metrics.space2) {
            Text(Self.shortened(store.cloneLocationPath)).kitFont(.mono).lineLimit(1).truncationMode(.middle)
              .frame(maxWidth: .infinity, alignment: .leading)
              .help(store.cloneLocationPath)
            KitButton("Choose…", help: "Choose the folder that will hold the clone") { isChoosingLocation = true }
          }
        }
        KitFormRow("Folder name") {
          KitTextField(store.derivedFolderName, text: $store.folderName)
        }
        if let destination = store.destinationURL {
          KitFormNote(Self.shortened(destination.path(percentEncoded: false)), isMonospaced: true)
        }
        if store.showAdvancedOptions {
          KitDisclosure("Advanced", isExpanded: $store.showAdvancedOptions).gridCellColumns(2)
          KitFormRow("Branch") { KitTextField("Default branch", text: $store.branch) }
          KitFormRow("Depth") {
            KitTextField("All commits", text: $store.depth, isWrong: !store.isDepthValid)
          }
          if let message = store.depthValidationMessage { KitFormNote(error: message) }
        }
      }
      .disabled(store.isCloning)
      if !store.showAdvancedOptions {
        KitDisclosure("Advanced", isExpanded: $store.showAdvancedOptions)
      }
    } accessory: {
      if store.isCloning {
        KitMarkView(.status(.working))
        Text("Connecting…").foregroundStyle(theme.text2)
      }
    }
    .task {
      store.send(.opened(clipboard: NSPasteboard.general.string(forType: .string)))
      isAddressFocused = true
    }
    // Being disabled took the focus from the field.
    .onChange(of: store.isCloning) { if !store.isCloning { isAddressFocused = true } }
    .fileImporter(isPresented: $isChoosingLocation, allowedContentTypes: [.folder]) { result in
      switch result {
      case .success(let url):
        store.send(.locationSelected(url))
      case .failure(let error):
        cloneFormLogger.error("clone location picker failed: \(error.localizedDescription)")
      }
    }
  }

  private static func shortened(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }
}

/// The clones that go on, or failed, below the repositories. The only view that reads `clones`.
struct SidebarCloneRows: View {
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    ForEach(store.clones.filter(\.isInSidebar)) { clone in
      KitRow(.name(clone.name), mark: .status(clone.isRunning ? .creating : .failed), subtitle: clone.subtitle) {
        if clone.isCancelling {
          EmptyView()
        } else if clone.isRunning {
          KitButton("Cancel", help: "Stop cloning and delete what is there so far") {
            store.send(.clone(clone.id, .cancelTapped))
          }
        } else {
          KitButton("Try Again", icon: .refresh) { store.send(.clone(clone.id, .retryTapped)) }
          KitToolButton(.close, label: "Take off the list") { store.send(.clone(clone.id, .cancelTapped)) }
        }
      }
      .help("\(clone.request.destination.path(percentEncoded: false))\n\(clone.subtitle ?? "")")
      .sidebarListRow()
      .selectionDisabled()
      .listRowSeparator(.hidden)
    }
  }
}
