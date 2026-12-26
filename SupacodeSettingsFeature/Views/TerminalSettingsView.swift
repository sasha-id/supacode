import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The optional user-authored Ghostty config Supacode layers on top of (or in
/// place of) the standard Ghostty config.
enum GhosttyUserConfigFile {
  static var url: URL { SupacodePaths.ghosttyUserConfigURL }

  /// Mirrors the loader's rule (readable, non-empty) so the pane and the
  /// terminal agree on whether the file is in effect.
  static var hasContent: Bool {
    SupacodePaths.ghosttyUserConfigHasContent()
  }

  /// True when the config declares a `config-file` include. Supacode does not
  /// resolve these (see the tier note in GhosttyRuntime), so the pane warns.
  static var declaresConfigFileInclude: Bool {
    guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return false }
    for line in contents.split(whereSeparator: \.isNewline) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard !trimmed.hasPrefix("#"), let equals = trimmed.firstIndex(of: "=") else { continue }
      if trimmed[..<equals].trimmingCharacters(in: .whitespaces) == "config-file" { return true }
    }
    return false
  }

  /// A comment-only starter so the file is never zero-byte (an empty file counts as absent).
  static let template = """
    # Supacode Ghostty config.
    # In merge mode these settings are read after your main Ghostty config, so
    # they override conflicts and merge the rest. In exclusive mode this file is
    # read on its own. Anything Ghostty understands works here.
    # Example:
    # theme = catppuccin-mocha
    # font-size = 14
    """

  static func createWithTemplateIfNeeded() throws {
    guard !hasContent else { return }
    try FileManager.default.createDirectory(
      at: SupacodePaths.baseDirectory, withIntermediateDirectories: true)
    try (template + "\n").write(to: url, atomically: true, encoding: .utf8)
  }
}

public struct TerminalSettingsView: View {
  public static let searchEntries: [SettingsSearchEntry] = [
    entry("terminalThemeSyncEnabled", "Use Supacode’s colours", ["theme", "colors", "ghostty"]),
    entry("terminalTranslucencyEnabled", "Translucent background", ["transparent", "blur", "opacity"]),
    entry("hoverFocusMode", "Focus a pane when the pointer is over it", ["hover", "mouse", "split"]),
    entry(
      "terminalHibernationEnabled", "Free memory of terminals in the background", ["hibernate", "inactive", "ram"]),
    entry("confirmCloseTab", "Ask before closing a tab", ["confirm", "kill"]),
    entry("terminateSessionsOnQuit", "When quitting", ["kill", "stop", "sessions", "keep running", "zmx"]),
    entry("confirmQuitMode", "Ask before quitting", ["confirm", "quit", "exit"]),
    entry("remoteSessionPersistenceEnabled", "Keep remote sessions after a disconnect", ["ssh", "persist", "zmx"]),
    entry(remoteStatusID, "Receive agent status over SSH", ["remote", "forward", "socket", "advanced"]),
    entry("ghosttyConfig", "Your Ghostty settings", ["config", "file", "font"]),
    entry("supacodeGhosttyConfig", "Settings for Supacode only", ["ghostty", "config", "file", "font", "reload"]),
    entry("ghosttyUserConfigMode", "Ignore my Ghostty settings", ["config", "exclusive", "only"]),
  ]

  private static let remoteStatusID = "remoteAgentPresenceForwardingEnabled"

  private static func entry(_ id: String, _ title: String, _ words: [String]) -> SettingsSearchEntry {
    SettingsSearchEntry(id: id, title: title, words: words, section: .terminal)
  }

  @Environment(\.kitMetrics) private var metrics
  @Environment(\.markedSettingID) private var markedSettingID
  @Bindable var store: StoreOf<SettingsFeature>
  @State private var showsAdvanced = false
  let standardConfigPath: String?
  let reloadTerminalConfig: () -> Void

  /// `standardConfigPath` and `reloadTerminalConfig` are injected by the app
  /// layer (they reach GhosttyKit, which this module does not depend on).
  public init(
    store: StoreOf<SettingsFeature>,
    standardConfigPath: String?,
    reloadTerminalConfig: @escaping () -> Void
  ) {
    self.store = store
    self.standardConfigPath = standardConfigPath
    self.reloadTerminalConfig = reloadTerminalConfig
  }

  public var body: some View {
    SettingsPage {
      look
      behaviour
      closing
      remote
      GhosttyFilesSection(
        store: store, standardConfigPath: standardConfigPath, reloadTerminalConfig: reloadTerminalConfig)
    }
  }

  private var look: some View {
    KitSettingsSection("Look") {
      SettingsSwitchRow(
        label: "Use Supacode’s colours", id: "terminalThemeSyncEnabled",
        note: "Off: the colours of your Ghostty theme.", isOn: $store.terminalThemeSyncEnabled)
      SettingsSwitchRow(
        label: "Translucent background", id: "terminalTranslucencyEnabled", isOn: $store.terminalTranslucencyEnabled)
    }
  }

  private var behaviour: some View {
    KitSettingsSection("Behaviour") {
      let mode = $store.hoverFocusMode
      SettingsSwitchRow(
        label: "Focus a pane when the pointer is over it", id: "hoverFocusMode",
        isOn: Binding(
          get: { mode.wrappedValue == .terminals }, set: { mode.wrappedValue = $0 ? .terminals : .never }))
      SettingsSwitchRow(
        label: "Free memory of terminals in the background", id: "terminalHibernationEnabled",
        note: "Programs keep running. The text comes back when you open the tab.",
        isOn: $store.terminalHibernationEnabled)
    }
  }

  private var closing: some View {
    KitSettingsSection("Closing and quitting") {
      SettingsRow("Ask before closing a tab", id: "confirmCloseTab") {
        KitPicker(
          "Ask before closing a tab", selection: $store.confirmCloseTab, options: ConfirmCloseTabMode.allCases,
          title: \.label)
      }
      SettingsRow("When quitting", id: "terminateSessionsOnQuit") {
        KitPicker("When quitting", selection: $store.terminateSessionsOnQuit, options: [false, true]) {
          $0 ? "Stop all terminals" : "Keep agents running"
        }
      }
      SettingsRow(
        "Ask before quitting", id: "confirmQuitMode",
        note: store.confirmQuitMode == .auto
          ? "If an agent is working or needs you, or a script is running." : nil
      ) {
        KitPicker(
          "Ask before quitting", selection: $store.confirmQuitMode, options: ConfirmQuitMode.allCases, title: \.label)
      }
    }
  }

  private var remote: some View {
    KitSettingsSection("Remote hosts") {
      SettingsSwitchRow(
        label: "Keep remote sessions after a disconnect", id: "remoteSessionPersistenceEnabled",
        note: "Only on hosts that have zmx installed.", isOn: $store.remoteSessionPersistenceEnabled)
      let isMarked = markedSettingID == Self.remoteStatusID
      KitDisclosure(
        "Advanced", isExpanded: Binding(get: { showsAdvanced || isMarked }, set: { showsAdvanced = $0 })
      )
      .frame(minHeight: metrics.settingsRow)
      if showsAdvanced || isMarked {
        SettingsSwitchRow(
          label: "Receive agent status over SSH", id: Self.remoteStatusID,
          note: "Shows working, finished and needs you for agents on the host.",
          isOn: $store.remoteAgentPresenceForwardingEnabled)
      }
    }
  }
}

/// Where Ghostty's settings are read from: the user's own file, then one for Supacode alone.
private struct GhosttyFilesSection: View {
  @Environment(\.appearsActive) private var appearsActive
  @Bindable var store: StoreOf<SettingsFeature>
  let standardConfigPath: String?
  let reloadTerminalConfig: () -> Void
  @State private var hasStandardFile = false
  @State private var hasOwnFile = false
  @State private var hasInclude = false
  @State private var problem: String?

  var body: some View {
    let ownURL = GhosttyUserConfigFile.url
    let mode = $store.ghosttyUserConfigMode
    let isExclusive = mode.wrappedValue == .exclusive
    KitSettingsSection("Ghostty files") {
      SettingsRow(
        "Your Ghostty settings", id: "ghosttyConfig",
        note: hasStandardFile ? standardConfigPath.map { Self.shortened($0) } : "Not created yet"
      ) {
        if hasStandardFile, let standardConfigPath { fileButtons(URL(filePath: standardConfigPath)) }
      }
      SettingsRow(
        "Settings for Supacode only", id: "supacodeGhosttyConfig",
        note: hasOwnFile
          ? "\(Self.shortened(ownURL.path)), read \(isExclusive ? "instead of" : "after") your Ghostty settings"
          : "For terminal settings that apply only here.",
        error: problem
          ?? (hasInclude ? "“config-file” does not work in this file. Put the settings here instead." : nil)
      ) {
        if hasOwnFile {
          KitButton("Reload", help: "Read the Ghostty files again", action: reloadTerminalConfig)
          fileButtons(ownURL)
        } else {
          KitButton("Create and Open", help: "Create \(Self.shortened(ownURL.path)) and open it", action: create)
        }
      }
      SettingsSwitchRow(
        label: "Ignore my Ghostty settings", id: "ghosttyUserConfigMode",
        note: hasOwnFile ? nil : "Needs a file for Supacode only.",
        isOn: Binding(
          get: { isExclusive },
          set: { mode.wrappedValue = $0 ? .exclusive : .mergeAfterDefault })
      )
      .disabled(!hasOwnFile)
    }
    // Also after he was in the editor.
    .onChange(of: appearsActive, initial: true) { refresh() }
  }

  @ViewBuilder private func fileButtons(_ url: URL) -> some View {
    KitButton("Open", help: "Open this file") { open(url) }
    KitToolButton(.folder, label: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
  }

  private static func shortened(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

  private func refresh() {
    hasStandardFile = standardConfigPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
    hasOwnFile = GhosttyUserConfigFile.hasContent
    hasInclude = hasOwnFile && GhosttyUserConfigFile.declaresConfigFileInclude
  }

  private func create() {
    do {
      try GhosttyUserConfigFile.createWithTemplateIfNeeded()
    } catch {
      problem = "The file could not be created: \(error.localizedDescription)"
      SupaLogger("Settings").error(
        "Failed to create Supacode Ghostty config: \(error.localizedDescription)")
      return
    }
    problem = nil
    refresh()
    // Rebuild so the new file takes effect (in exclusive mode its presence now
    // suppresses the standard config).
    reloadTerminalConfig()
    open(GhosttyUserConfigFile.url)
  }

  /// A bare config file often has no default app; reveal it rather than fail silently.
  private func open(_ url: URL) {
    if !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
  }
}
