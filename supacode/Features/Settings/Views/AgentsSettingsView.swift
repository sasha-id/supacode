import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

struct AgentsSettingsView: View {
  static let searchEntries =
    entries
    + SidebarStructure.HighlightKind.allCases.map { kind in
      entry(kind.settingID, "\(kind.title) at the top of the sidebar", ["show", "pin", "group", "sort", kind.note])
    }

  private static let entries: [SettingsSearchEntry] = [
    entry(
      "agentIntegrations", "Agent integrations",
      ["install", "uninstall", "hooks", "skills"] + SkillAgent.allCasesByDisplayName.map(\.displayName)),
    entry("commandLineTool", "supacode command", ["cli", "command line", "install", "terminal"]),
    entry("commandReference", "Commands and links", ["cli", "deeplink", "supacode://", "reference", "help"]),
    entry(
      "automatedActionPolicy", "Changes from the command line",
      ["permission", "ask first", "confirm", "links", "without asking"]),
  ]

  private static func entry(_ id: String, _ title: String, _ words: [String]) -> SettingsSearchEntry {
    SettingsSearchEntry(id: id, title: title, words: words, section: .developer)
  }

  @Environment(\.openWindow) private var openWindow
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Bindable var store: StoreOf<SettingsFeature>

  var body: some View {
    SettingsPage {
      IntegrationsSection(store: store)
      sidebar
      KitSettingsSection("Command line") {
        CommandLineToolRow(store: store)
        SettingsRow(
          "Commands and links", id: "commandReference", note: "All commands and supacode:// links, with examples."
        ) {
          KitButton("Open Reference") { openWindow(id: WindowID.reference) }
        }
      }
      permissions
    }
    .sheet(isPresented: $store.agentInstallSheetPresented.sending(\.setAgentInstallSheetPresented)) {
      InstallIntegrationsView(store: store)
    }
    .sheet(item: $store.agentUninstallQuestion.sending(\.agentUninstallQuestionChanged)) { agent in
      KitDialog(
        "Uninstall the \(agent.displayName) integration?",
        text: "\(agent.displayName) keeps working, but loses Supacode’s skills. "
          + "Supacode can no longer show when it works, finishes or needs you.",
        width: 430,
        actions: [
          .cancel { store.send(.agentUninstallQuestionChanged(nil)) },
          .destructive("Uninstall", hasKey: false) { store.send(.agentIntegrationUninstallTapped(agent)) },
        ])
    }
  }

  @ViewBuilder private var sidebar: some View {
    KitSettingsSection("Show at the top of the sidebar") {
      ForEach(SidebarStructure.HighlightKind.allCases, id: \.self) { kind in
        SettingsRow(kind.title, id: kind.settingID, note: kind.note) {
          SidebarGroupToggle(kind: kind).toggleStyle(.kitSwitch)
        }
      }
    }
    Text("A change of status moves a worktree only while its group is on. Its status icon shows it in any place.")
      .kitFont(.small)
      .foregroundStyle(theme.text2)
      .padding(.top, metrics.space1)
  }

  private var permissions: some View {
    KitSettingsSection("Permissions") {
      let label = "Changes from the command line"
      SettingsRow(
        label, id: "automatedActionPolicy",
        note: "Commands come from your own terminals. Links always ask, as they can come from any app or web page."
      ) {
        KitPicker(
          label, selection: $store.automatedActionPolicy.sending(\.setAutomatedActionPolicy),
          options: AutomatedActionPolicy.allCases, title: \.displayName)
      }
    }
  }
}

extension SidebarStructure.HighlightKind {
  fileprivate var settingID: String { "sidebarGroup.\(rawValue)" }
}

/// The agents with an integration, and one row for all others.
private struct IntegrationsSection: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<SettingsFeature>

  var body: some View {
    let agents = store.mainListAgentRows
    let missing = store.uninstalledAgents
    KitSettingsSection("Integrations") {
      ForEach(agents) { IntegrationRow(store: store, agent: $0) }
      if !missing.isEmpty {
        KitSettingsRow(
          "\(missing.count)\(agents.isEmpty ? "" : " more") \(missing.count == 1 ? "agent" : "agents")",
          note: missing.map(\.displayName).joined(separator: ", ")
        ) {
          KitButton("Install…") { store.send(.agentInstallSheetOpenTapped) }
          Color.clear.frame(width: metrics.toolWidth, height: 1)
        }
      }
    }
    .id("agentIntegrations")
    HStack(spacing: metrics.space2) {
      KitIcon(.remote)
      Text("For agents on an SSH host, install the integration on that host. Until then they show no status.")
        .fixedSize(horizontal: false, vertical: true)
    }
    .kitFont(.small)
    .foregroundStyle(theme.text2)
    .padding(.top, metrics.space1)
  }
}

/// One agent: its state in words, at most one button, and the rest in the menu.
private struct IntegrationRow: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<SettingsFeature>
  let agent: SkillAgent
  /// In the list of missing agents, which only installs.
  var isInstalling = false

  var body: some View {
    let state = store.agentIntegrationStates[agent] ?? .checking
    KitSettingsRow(agent.displayName, note: note, error: state.errorMessage) {
      if isInstalling, state == .ready(.installed) {
        KitIcon(.check).foregroundStyle(theme.text2)
        Text("Installed").kitFont(.body).foregroundStyle(theme.text2)
      } else if !state.isNotInstalled {
        Text(state.words).kitFont(.body).foregroundStyle(color(of: state))
      }
      button(for: state)
      if !isInstalling {
        if state.isSettled { menu(for: state) } else { Color.clear.frame(width: metrics.toolWidth, height: 1) }
      }
    }
  }

  /// Without this step Codex never runs the hooks.
  private var note: String? {
    isInstalling && agent == .codex ? "After installing, trust the hooks in Codex." : nil
  }

  private func color(of state: AgentIntegrationRowState) -> Color {
    switch state {
    case .ready(.outdated): theme.yellowText
    case .failed, .failedTransient, .undetermined: theme.redText
    case .ready, .checking, .installing, .uninstalling: theme.text2
    }
  }

  @ViewBuilder private func button(for state: AgentIntegrationRowState) -> some View {
    switch state {
    case .ready(.outdated): KitButton("Update", action: install)
    case .ready(.notInstalled): KitButton("Install", action: install)
    case .failed(_, uninstalling: true): KitButton("Try Again", action: askToUninstall)
    case .failed, .failedTransient: KitButton("Try Again", action: install)
    case .undetermined:
      if let file = file(for: state) { KitButton("Show File") { show(file) } }
    case .ready(.installed), .checking, .installing, .uninstalling: EmptyView()
    }
  }

  @ViewBuilder private func menu(for state: AgentIntegrationRowState) -> some View {
    KitToolMenu(.more, label: "More for \(agent.displayName)") {
      if let file = file(for: state) {
        let path = file.path(percentEncoded: false)
        Section((path as NSString).abbreviatingWithTildeInPath) {
          Button {
            show(file)
          } label: {
            Label(state.isUndetermined ? "Show File" : "Show Hook File in Finder", kitIcon: .folder)
          }
          Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
          } label: {
            Label("Copy Path", kitIcon: .copy)
          }
        }
      }
      if state.isUndetermined {
        Button {
          store.send(.refreshAgentIntegrationStates)
        } label: {
          Label("Check Again", kitIcon: .refresh)
        }
      } else {
        Button(action: install) { Label("Install Again", kitIcon: .refresh) }
        Divider()
        Button(role: .destructive, action: askToUninstall) { Label("Uninstall…", kitIcon: .trash) }
      }
    }
  }

  private func file(for state: AgentIntegrationRowState) -> URL? { state.unreadableFile ?? agent.hookFileURL }

  private func install() { store.send(.agentIntegrationInstallTapped(agent)) }

  private func askToUninstall() { store.send(.agentUninstallQuestionChanged(agent)) }

  private func show(_ file: URL) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
}

/// Installs the agents that were missing when it opened.
private struct InstallIntegrationsView: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<SettingsFeature>

  var body: some View {
    let agents = store.agentInstallSheetAgents
    let isInstalling = store.isInstallingAgents
    KitDialog(
      "Install integrations",
      text: "Supacode adds a small hook to each agent, so it can show when the agent works, finishes or needs you.",
      width: 430,
      actions: [
        .other("Install All", isDisabled: store.installableAgents.isEmpty) {
          store.send(.agentInstallAllTapped)
        },
        .confirm("Done", isDisabled: isInstalling) { store.send(.setAgentInstallSheetPresented(false)) },
      ]
    ) {
      ShortList {
        VStack(spacing: 0) {
          ForEach(agents) { IntegrationRow(store: store, agent: $0, isInstalling: true) }
        }
        .padding(.trailing, metrics.scaled(14))
      }
      // The scroll line stands beside the buttons, in the margin of the sheet.
      .padding(.trailing, -metrics.scaled(14))
    }
    .interactiveDismissDisabled(isInstalling)
  }
}

private struct CommandLineToolRow: View {
  @Environment(\.kitTheme) private var theme
  let store: StoreOf<SettingsFeature>

  var body: some View {
    SettingsRow(
      "supacode command", id: "commandLineTool", note: "Lets scripts and agents open worktrees and tabs.",
      error: store.cliInstallState.errorMessage
    ) {
      switch store.cliInstallState {
      case .checking: words("Checking…")
      case .installing: words("Installing…")
      case .uninstalling: words("Uninstalling…")
      case .notInstalled, .failed: KitButton("Install") { store.send(.cliInstallTapped) }
      case .installed:
        words("Installed")
        KitToolMenu(.more, label: "More for the supacode command") {
          Button(role: .destructive) {
            store.send(.cliUninstallTapped)
          } label: {
            Label("Uninstall", kitIcon: .trash)
          }
        }
      }
    }
  }

  private func words(_ text: String) -> some View {
    Text(text).kitFont(.body).foregroundStyle(theme.text2)
  }
}
