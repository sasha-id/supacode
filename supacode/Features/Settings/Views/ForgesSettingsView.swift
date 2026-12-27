import AppKit
import ComposableArchitecture
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

/// What the command of a service says about its account.
enum ForgeAccount: Equatable {
  case checking
  case signedIn(String)
  /// Something has to be run in a terminal first.
  case needs(String, command: String)
  case failed(String)

  static func github() async -> ForgeAccount {
    @Dependency(GithubCLIClient.self) var githubCLI
    do {
      guard let account = try await githubCLI.authStatus() else {
        return .needs("Not signed in. Run this in a terminal.", command: "gh auth login")
      }
      return .signedIn(account.host == "github.com" ? account.username : "\(account.username) on \(account.host)")
    } catch GithubCLIError.outdated {
      return .needs("The gh command is too old. Update it.", command: "brew upgrade gh")
    } catch GithubCLIError.unavailable {
      return .needs("The gh command is missing. Install it.", command: "brew install gh")
    } catch {
      return .failed(error.localizedDescription)
    }
  }

  static func gitlab() async -> ForgeAccount {
    @Dependency(GitLabCLIClient.self) var gitlabCLI
    guard await gitlabCLI.isAvailable() else {
      return .needs("The glab command is missing. Install it.", command: "brew install glab")
    }
    let hosts = await gitlabCLI.authenticatedHosts().sorted()
    guard !hosts.isEmpty else {
      return .needs("Not signed in. Run this in a terminal.", command: "glab auth login")
    }
    return .signedIn(hosts.joined(separator: ", "))
  }
}

struct ForgesSettingsView: View {
  static let searchEntries: [SettingsSearchEntry] = [
    entry("githubIntegrationEnabled", "GitHub", ["account", "sign in", "gh", "pull request"]),
    entry("gitlabIntegrationEnabled", "GitLab", ["account", "sign in", "glab", "merge request"]),
    entry("pullRequestMergeStrategy", "Merge method", ["squash", "rebase", "strategy", "pull request"]),
    entry(
      "automaticRepositoryRefreshEnabled", "Check for changes in the background",
      ["refresh", "automatic", "fetch", "update"]),
  ]

  private static func entry(_ id: String, _ title: String, _ words: [String]) -> SettingsSearchEntry {
    SettingsSearchEntry(id: id, title: title, words: words, section: .forges)
  }

  @Environment(\.kitTheme) private var theme
  @Bindable var store: StoreOf<SettingsFeature>
  @State private var checks = 0

  var body: some View {
    SettingsPage {
      KitSettingsSection {
        HStack(spacing: 0) {
          Text("Accounts")
            .kitFont(.body, weight: .medium)
            .foregroundStyle(theme.text2)
            .accessibilityAddTraits(.isHeader)
          Spacer(minLength: 0)
          KitButton("Check Again", icon: .refresh) { checks += 1 }
        }
        ForgeAccountRow(
          name: "GitHub", id: "githubIntegrationEnabled", isOn: $store.githubIntegrationEnabled, checks: checks
        ) { await ForgeAccount.github() }
        ForgeAccountRow(
          name: "GitLab", id: "gitlabIntegrationEnabled", isOn: $store.gitlabIntegrationEnabled, checks: checks
        ) { await ForgeAccount.gitlab() }
      }
      PullRequestDefaultsView(store: store)
    }
  }
}

/// A service: its account, or what has to be done, and whether Supacode uses it.
private struct ForgeAccountRow: View {
  private struct CheckID: Equatable {
    let isOn: Bool
    let checks: Int
  }

  @Environment(\.kitTheme) private var theme
  let name: String
  let id: String
  @Binding var isOn: Bool
  let checks: Int
  let check: @MainActor () async -> ForgeAccount
  @State private var account = ForgeAccount.checking

  var body: some View {
    SettingsRow(name, id: id, note: note, error: error) {
      if !isOn {
        state("Not in use")
      } else {
        switch account {
        case .checking: state("Checking…")
        case .signedIn: state("Signed in")
        case .failed: state("Could not check")
        case .needs(_, let command):
          Text(command).kitFont(.mono).textSelection(.enabled).lineLimit(1)
          KitToolButton(.copy, label: "Copy Command") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
          }
        }
      }
      Toggle(name, isOn: $isOn).toggleStyle(.kitSwitch)
    }
    .task(id: CheckID(isOn: isOn, checks: checks)) {
      guard isOn else { return }
      account = .checking
      let result = await check()
      if !Task.isCancelled { account = result }
    }
  }

  private var note: String? {
    guard isOn else { return nil }
    return switch account {
    case .signedIn(let name): Self.oneLine(name)
    case .needs(let what, _): what
    case .checking, .failed: nil
    }
  }

  private var error: String? {
    guard isOn, case .failed(let message) = account else { return nil }
    return Self.oneLine(message)
  }

  /// What the commands print can be long.
  private static func oneLine(_ text: String) -> String {
    String(text.prefix { !$0.isNewline }.prefix(200))
  }

  private func state(_ text: String) -> some View {
    Text(text).kitFont(.body).foregroundStyle(theme.text2).lineLimit(1)
  }
}
