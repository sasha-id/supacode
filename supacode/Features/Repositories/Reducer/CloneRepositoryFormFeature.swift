import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// A clone. Until the server answers only its sheet shows it, then it goes on as a row in the sidebar.
struct RepositoryClone: Equatable, Identifiable {
  struct Request: Equatable, Sendable {
    let url: String
    let destination: URL
    var branch: String?
    var depth: Int?
  }

  enum Event: Equatable {
    case progress(String)
    /// The new repository.
    case finished(URL)
    case failed(String)
    /// Git ended after a cancel, and what it left is deleted.
    case cancelled
    /// Also takes a failed one off the list.
    case cancelTapped
    case retryTapped
  }

  let id: UUID
  let request: Request
  var progress: String?
  var failure: String?
  /// Keeps the folder taken until git has ended and what it left is deleted.
  var isCancelling = false

  var name: String { request.destination.lastPathComponent }
  var isRunning: Bool { failure == nil }
  var isInSidebar: Bool { progress != nil || failure != nil || isCancelling }
  var subtitle: String? { isCancelling ? "Cancelling…" : failure ?? progress }

  /// "Cloning, 45 %" while it downloads, else Git's own word for the step; `nil` for a line without a percentage.
  nonisolated static func progressText(_ line: String) -> String? {
    guard let match = line.firstMatch(of: /([A-Z][A-Za-z ]+):\s+(\d+)%/) else { return nil }
    let step = match.1 == "Receiving objects" ? "Cloning" : String(match.1)
    return "\(step), \(match.2) %"
  }

  /// What went wrong, in a sentence. `progress` is how far it came.
  static func failureText(_ error: any Error, progress: String?) -> String {
    let output = (error as? GitClientError)?.output ?? error.localizedDescription
    func says(_ phrases: String...) -> Bool { phrases.contains { output.contains($0) } }
    let isLost = says(
      "early EOF", "unexpected disconnect", "hung up", "RPC failed", "Connection reset", "Connection closed",
      "timed out", "Could not resolve host")
    if let progress, isLost {
      let download = "Cloning, "
      let place = progress.hasPrefix(download) ? " at \(progress.dropFirst(download.count))" : ""
      return "The connection was lost\(place)"
    }
    if says("Could not resolve host") { return "There is no server at this address, or you are offline." }
    if says("Host key verification failed") {
      return "The server does not have the key this Mac knows it by. Connect to it with ssh to see more."
    }
    if says("timed out", "Connection refused") { return "The server did not answer." }
    if says(
      "Repository not found", "' not found", "could not read Username", "Authentication failed", "Permission denied (",
      "Could not read from remote repository", "returned error: 40")
    {
      return "There is no repository at this address, or you have no access to it."
    }
    let reason = output.split(whereSeparator: \.isNewline).first { $0.hasPrefix("fatal: ") || $0.hasPrefix("error: ") }
    return reason.map { DeeplinkQuestion.oneLine(String($0.dropFirst("fatal: ".count)), limit: 200) }
      ?? "Git could not clone it."
  }
}

/// The sheet that asks what to clone. The parent clones, so that it goes on once the sheet is closed.
@Reducer
struct CloneRepositoryFormFeature {
  @ObservableState
  struct State: Equatable {
    var repositoryURL = ""
    var cloneLocationPath = ""
    /// Optional override for the destination leaf; empty means use the name
    /// derived from the url so the field's placeholder is the live default.
    var folderName = ""
    var branch = ""
    var depth = ""
    var showAdvancedOptions = false
    /// The clone whose server has not answered yet.
    var cloneID: UUID?
    var cloneFailureMessage: String?

    var isCloning: Bool { cloneID != nil }

    /// An edit of one of them clears the last failure.
    fileprivate var texts: [String] { [repositoryURL, cloneLocationPath, folderName, branch, depth] }
    var trimmedURL: String { repositoryURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedLocation: String { cloneLocationPath.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedFolderName: String { folderName.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedBranch: String { branch.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedDepth: String { depth.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The url-derived leaf, shown as the folder field's placeholder.
    var derivedFolderName: String { GitClient.humanishName(forCloneURL: trimmedURL) }
    var effectiveFolderName: String { trimmedFolderName.isEmpty ? derivedFolderName : trimmedFolderName }

    var parsedDepth: Int? { Int(trimmedDepth) }
    var isDepthValid: Bool { trimmedDepth.isEmpty || (parsedDepth ?? 0) > 0 }
    var depthValidationMessage: String? {
      guard !trimmedDepth.isEmpty, !isDepthValid else { return nil }
      return "Depth must be a positive whole number."
    }

    /// `<location>/<name>`; nil until both a location and a leaf are known.
    var destinationURL: URL? {
      guard !trimmedLocation.isEmpty, !effectiveFolderName.isEmpty else { return nil }
      return URL(fileURLWithPath: trimmedLocation)
        .appending(path: effectiveFolderName)
        .standardizedFileURL
    }

    var canSubmit: Bool { !trimmedURL.isEmpty && destinationURL != nil && isDepthValid && !isCloning }

    /// `text` when it can only be meant as the address of a repository.
    static func address(in text: String) -> String? {
      let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard text.count <= 500, !text.contains(where: \.isWhitespace) else { return nil }
      let isWebAddress = text.hasPrefix("https://") && text.hasSuffix(".git")
      return isWebAddress || text.hasPrefix("ssh://") || text.hasPrefix("git@") ? text : nil
    }
  }

  enum Action: BindableAction {
    case binding(BindingAction<State>)
    case opened(clipboard: String?)
    case locationSelected(URL)
    case submitButtonTapped
    case cancelButtonTapped
    case delegate(Delegate)

    @CasePathable
    enum Delegate: Equatable {
      case clone(RepositoryClone.Request)
      case cancel
    }
  }

  var body: some Reducer<State, Action> {
    BindingReducer()
      // A text field writes its unchanged text back when it gets the focus.
      .onChange(of: \.texts) { _, _ in
        Reduce { state, _ in
          state.cloneFailureMessage = nil
          return .none
        }
      }
    Reduce { state, action in
      switch action {
      case .binding(\.showAdvancedOptions):
        // What is wrong stays in sight.
        if !state.isDepthValid { state.showAdvancedOptions = true }
        return .none

      case .binding:
        return .none

      case .opened(let clipboard):
        if state.repositoryURL.isEmpty { state.repositoryURL = clipboard.flatMap(State.address) ?? "" }
        return .none

      case .locationSelected(let url):
        state.cloneLocationPath = url.path(percentEncoded: false)
        state.cloneFailureMessage = nil
        return .none

      case .cancelButtonTapped:
        return .send(.delegate(.cancel))

      case .submitButtonTapped:
        guard state.canSubmit, let destination = state.destinationURL else { return .none }
        state.cloneFailureMessage = nil
        let branch = state.trimmedBranch.isEmpty ? nil : state.trimmedBranch
        return .send(
          .delegate(
            .clone(
              .init(url: state.trimmedURL, destination: destination, branch: branch, depth: state.parsedDepth))))

      case .delegate:
        return .none
      }
    }
  }
}
