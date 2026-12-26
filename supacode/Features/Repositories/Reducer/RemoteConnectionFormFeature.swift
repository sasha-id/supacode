import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Why a remote folder could not be opened.
nonisolated enum RemoteConnectionProblem: Error, Equatable {
  case unknownHost
  case refusedKey
  case noAnswer
  case noFolder
  /// One line of what ssh or the host said.
  case other(String)

  init(_ error: any Error) {
    guard let error = error as? ShellClientError else {
      self = .other(Self.line(error.localizedDescription))
      return
    }
    // 255 is ssh's own exit code; any other comes from the host.
    let saysSSH = error.exitCode == 255
    if saysSSH, error.stderr.contains("Could not resolve hostname") {
      self = .unknownHost
    } else if saysSSH,
      error.stderr.contains("Permission denied (") || error.stderr.contains("Too many authentication failures")
    {
      self = .refusedKey
    } else if saysSSH, error.stderr.contains("timed out") || error.stderr.contains("not responding") {
      self = .noAnswer
    } else {
      let said = RepositoriesFeature.lastNonEmptyLine(of: error.stderr)
      self = .other(said.isEmpty ? "ssh ended with code \(error.exitCode)." : Self.line(said))
    }
  }

  private static func line(_ text: String) -> String {
    let characters = text.prefix(200).map { character -> Character in
      character.unicodeScalars.contains { $0.properties.generalCategory == .control } ? " " : character
    }
    return String(characters)
  }
}

/// Add / edit form for a remote (SSH) repository connection. The connection is tried in-feature, so that what is
/// wrong stands at its field and the sheet stays open. The display name is intentionally absent: a remote repo is
/// renamed in the sidebar like any other.
@Reducer
struct RemoteConnectionFormFeature {
  @ObservableState
  struct State: Equatable {
    enum Mode: Equatable {
      case add
      /// Editing an existing remote, keyed by its self-descriptive repository id.
      /// The original id is kept so the parent can replace it and move its
      /// customization when a host/path change re-keys the repo.
      case edit(originalRepositoryID: Repository.ID)
    }

    /// What is wrong, and what to do about it.
    struct Note: Equatable {
      let error: String
      let fix: String
    }

    var mode: Mode
    var server: String
    var port: String
    var username: String
    var remotePath: String
    var showsAdvanced: Bool
    var problem: RemoteConnectionProblem?
    var isValidating = false
    /// From the SSH config.
    var hosts: [SSHConfigHost] = []

    init(
      mode: Mode = .add,
      server: String = "",
      port: String = "",
      username: String = "",
      remotePath: String = "~"
    ) {
      self.mode = mode
      self.server = server
      self.port = port
      self.username = username
      self.remotePath = remotePath
      showsAdvanced = !port.isEmpty || !username.isEmpty
    }

    /// Seed an edit form from an existing remote host + path.
    static func editing(host: RemoteHost, remotePath: String, repositoryID: Repository.ID) -> State {
      State(
        mode: .edit(originalRepositoryID: repositoryID),
        server: host.alias,
        port: host.port.map(String.init) ?? "",
        username: host.username ?? "",
        remotePath: remotePath
      )
    }

    var trimmedServer: String { server.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedPath: String { remotePath.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedPort: String { port.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEditing: Bool { if case .edit = mode { true } else { false } }
    var canSubmit: Bool { !trimmedServer.isEmpty && !trimmedPath.isEmpty && portNote == nil && !isValidating }

    var submitTitle: String { problem != nil ? "Try Again" : isEditing ? "Save" : "Connect" }

    /// What the SSH config says about the typed host.
    var configHost: SSHConfigHost? { hosts.first { $0.alias == trimmedServer } }

    /// The hosts to pick from; none once the typed name is one of them.
    var suggestions: [SSHConfigHost] {
      guard problem == nil, !isValidating, configHost == nil else { return [] }
      let typed = trimmedServer
      return typed.isEmpty ? hosts : hosts.filter { $0.alias.localizedCaseInsensitiveContains(typed) }
    }

    var hostNote: Note? {
      switch problem {
      case nil, .noFolder: nil
      case .unknownHost:
        Note(
          error: "No host with this name.",
          fix: "Check the spelling" + (hosts.isEmpty ? "." : ", or pick one from your SSH config."))
      case .refusedKey:
        Note(
          error: "\(trimmedServer) did not accept your SSH key.",
          fix: "Load the key with ssh-add, or check the user under Advanced.")
      case .noAnswer:
        Note(
          error: "\(trimmedServer) did not answer within 10 seconds.",
          fix: "Is it switched on? Does it need a VPN?")
      case .other(let said):
        Note(error: "Connecting to \(trimmedServer) did not work.", fix: said)
      }
    }

    var folderNote: Note? {
      guard problem == .noFolder else { return nil }
      return Note(
        error: "\(trimmedServer) has no such folder.", fix: "The connection works. Only the folder is wrong.")
    }

    var portNote: Note? {
      let typed = trimmedPort
      let isDigits = typed.allSatisfy { $0.isASCII && $0.isNumber }
      guard !typed.isEmpty, !isDigits || !(1...65_535).contains(Int(typed) ?? 0) else { return nil }
      return Note(error: "A port is a number from 1 to 65535.", fix: "Leave it blank to use the SSH config.")
    }

    func makeHost() -> RemoteHost {
      let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
      return RemoteHost(
        alias: trimmedServer,
        username: trimmedUser.isEmpty ? nil : trimmedUser,
        port: Int(trimmedPort)
      )
    }
  }

  enum Action: BindableAction {
    case binding(BindingAction<State>)
    case task
    case hostsLoaded([SSHConfigHost])
    case submitButtonTapped
    case cancelButtonTapped
    /// The absolute path on the host, or why there is none.
    case resolutionFinished(Result<String, RemoteConnectionProblem>)
    case delegate(Delegate)

    enum Delegate: Equatable {
      /// A validated host + resolved absolute path; the parent derives the id,
      /// persists it (add or replace), and dismisses.
      case save(host: RemoteHost, remotePath: String)
      case cancel
    }
  }

  @Dependency(SSHConfigHosts.self) private var sshConfigHosts
  @Dependency(ShellClient.self) private var shellClient
  @Dependency(\.continuousClock) private var clock

  var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding(\.showsAdvanced):
        return .none

      case .binding:
        // Any edit clears the last failure so a stale message doesn't linger.
        state.problem = nil
        return .none

      case .task:
        return .run { [sshConfigHosts] send in
          await send(.hostsLoaded(await sshConfigHosts.load()))
        }

      case .hostsLoaded(let hosts):
        state.hosts = hosts
        return .none

      case .cancelButtonTapped:
        return .send(.delegate(.cancel))

      case .submitButtonTapped:
        guard state.canSubmit else { return .none }
        let host = state.makeHost()
        // Such a name cannot exist: ssh would read it as an option, or its id could not be read back.
        let authority = host.authority
        guard !authority.hasPrefix("-"), !authority.contains(where: { $0.isWhitespace || $0 == "/" }) else {
          state.problem = .unknownHost
          return .none
        }
        state.isValidating = true
        state.problem = nil
        let path = state.trimmedPath
        return .run { [clock, shellClient] send in
          let result = await RepositoriesFeature.resolveRemotePath(
            path, host: host, shell: .ssh(host: host, base: shellClient), clock: clock)
          await send(.resolutionFinished(result))
        }

      case .resolutionFinished(.failure(let problem)):
        state.isValidating = false
        state.problem = problem
        return .none

      case .resolutionFinished(.success(let absolutePath)):
        state.isValidating = false
        return .send(.delegate(.save(host: state.makeHost(), remotePath: absolutePath)))

      case .delegate:
        return .none
      }
    }
  }
}
