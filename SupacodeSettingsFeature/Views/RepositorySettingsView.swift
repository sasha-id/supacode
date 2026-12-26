import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsShared
import SwiftUI

/// The settings of one repository: each follows the global value, or says that it does not and can be put back.
public struct RepositorySettingsView: View {
  @Bindable var store: StoreOf<RepositorySettingsFeature>
  let settings: StoreOf<SettingsFeature>

  public init(store: StoreOf<RepositorySettingsFeature>, settings: StoreOf<SettingsFeature>) {
    self.store = store
    self.settings = settings
  }

  public var body: some View {
    RepositoryPage(store: store, settings: settings) {
      RepositoryFileLine(store: store)
      KitSettingsSection("Creating") {
        BaseBranchRow(store: store)
        if store.host == nil { RepositoryFolderRow(store: store) }
        CopyRow(store: store)
      }
      KitSettingsSection("After a merge") {
        OverrideChoiceRow(
          setting: .afterMerge, store: store, global: store.globalMergedWorktreeAction.choice,
          selection: $store.settings.mergedWorktreeAction, options: MergedWorktreeAction.allCases, title: \.choice)
      }
      KitSettingsSection("Git hosting") {
        KitSettingsRow("Service") {
          KitPicker(
            "Service", selection: $store.settings.forgeID, options: [nil, "github", "gitlab", "none"],
            title: Self.service)
          UndoSlot()
        }
        OverrideChoiceRow(
          setting: .mergeMethod, store: store, global: store.globalPullRequestMergeStrategy.title,
          selection: $store.settings.pullRequestMergeStrategy, options: PullRequestMergeStrategy.allCases,
          title: \.title)
      }
      KitSettingsSection("Opening files") {
        editor
        openFiles
      }
    }
  }

  private static func service(_ id: String?) -> String {
    switch id {
    case nil: "Automatic"
    case "github": "GitHub"
    case "gitlab": "GitLab"
    case "none": "None"
    case let other?: other
    }
  }

  private var editor: some View {
    let installed = settings.installedOpenActions
    let global = OpenWorktreeAction.normalizedDefaultEditorID(settings.defaultEditorID, installed: installed)
    let settingsID = $store.settings.openActionID
    let isSet = SettingOverride.editor.isSet(in: store.settings)
    return OverrideChoiceRow(
      setting: .editor, store: store, global: OpeningFilesSection.title(of: global, installed: installed),
      selection: Binding(
        get: { isSet ? settingsID.wrappedValue : nil },
        set: { settingsID.wrappedValue = $0 ?? OpenWorktreeAction.automaticSettingsID }),
      options: installed.map(\.settingsID),
      title: { OpeningFilesSection.title(of: $0, installed: installed) })
  }

  private var openFiles: some View {
    let isSet = SettingOverride.openFiles.isSet(in: store.settings)
    let global = settings.openFileScript.allSatisfy(\.isWhitespace) ? "Default app" : "Your script"
    return OverrideRow(setting: .openFiles, store: store, global: global) {
      KitPopup(SettingOverride.openFiles.label, value: isSet ? "Your script" : "Global: \(global)") {
        Button(isSet ? "Edit Script…" : "Use Another Script…") {
          if let id = settings.selection?.repositoryID { settings.send(.setSelection(.repositoryScripts(id))) }
        }
      }
    }
  }
}

/// What both pages of a repository share: the message about a broken file, and the questions.
struct RepositoryPage<Content: View>: View {
  @Environment(\.appearsActive) private var appearsActive
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<RepositorySettingsFeature>
  let settings: StoreOf<SettingsFeature>
  @ViewBuilder let content: Content

  var body: some View {
    SettingsPage {
      if case .broken(let problem, let usesLastGood) = store.file {
        KitMessage(
          problem,
          detail: (usesLastGood ? "Your last good settings are used." : "It is not used.")
            + " Changes are off until it is fixed.",
          mark: .icon(.warning), isInline: true
        ) {
          KitButton("Open File", help: "Open supacode.json in the app for JSON files") {
            NSWorkspace.shared.open(SupacodePaths.repositorySettingsURL(for: store.rootURL))
          }
        }
        .padding(.top, metrics.scaled(14))
      }
      Group { content }.disabled(store.file?.isBroken == true)
    }
    .task { store.send(.task) }
    .onChange(of: appearsActive) { if appearsActive { store.send(.windowActivated) } }
    .sheet(item: Binding(get: { store.question }, set: { if $0 == nil { answer(false) } })) { dialog(for: $0) }
  }

  private static var list: ListFormatStyle<StringStyle, [String]> {
    .list(memberStyle: StringStyle(), type: .and).locale(Locale(identifier: "en_GB"))
  }

  @ViewBuilder private func dialog(for question: RepositorySettingsFeature.Question) -> some View {
    switch question {
    case .reset(let overrides):
      let count = overrides.count == 1 ? "1 setting" : "\(overrides.count) settings"
      KitDialog(
        "Reset \(name) to the global values?",
        text: "Changes \(count): \(overrides.map(\.label).formatted(Self.list)). Scripts stay.",
        actions: [
          .cancel { answer(false) },
          .confirm("Reset \(count.capitalized)") { answer(true) },
        ])
    case .removeScript(let script): RemoveScriptDialog(script.displayName, from: place, answer: answer)
    case .removeOpenFileScript: RemoveScriptDialog(ScriptHook.openingFile.title, from: place, answer: answer)
    }
  }

  private var name: String {
    settings.repositorySummaries.first { $0.id == settings.selection?.repositoryID }?.name ?? "this repository"
  }

  private var place: String { store.file == .shared ? "supacode.json" : "the settings on this Mac" }

  private func answer(_ isApproved: Bool) { store.send(.questionAnswered(isApproved)) }
}

struct RemoveScriptDialog: View {
  private let name: String
  private let place: String
  private let answer: (Bool) -> Void

  init(_ name: String, from place: String, answer: @escaping (Bool) -> Void) {
    self.name = name
    self.place = place
    self.answer = answer
  }

  var body: some View {
    KitDialog(
      "Remove “\(name)”?", text: "The command is deleted from \(place). This cannot be undone here.",
      actions: [
        .cancel { answer(false) },
        .destructive("Remove Script", hasKey: false) { answer(true) },
      ])
  }
}

/// Where changes go, how many settings are overridden, and the way back for all of them.
private struct RepositoryFileLine: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<RepositorySettingsFeature>

  var body: some View {
    let overridden = SettingOverride.overridden(in: store.state)
    HStack(spacing: metrics.space2) {
      if store.hasFailedToSave {
        KitIcon(.warning)
        Text("The last change could not be saved in supacode.json.").foregroundStyle(theme.redText)
      } else if let file = store.file, !file.isBroken {
        KitIcon(.file)
        Text(file == .shared ? "Saved in supacode.json and shared through git." : "Saved on this Mac only.")
      }
      Spacer(minLength: 0)
      Text(overridden.isEmpty ? "Nothing overridden" : "\(overridden.count) overridden")
      if overridden.contains(where: { $0 != .openFiles }) {
        KitButton("Reset All…", help: "Go back to the global values; scripts stay") { store.send(.resetAll) }
      }
    }
    .kitFont(.body)
    .foregroundStyle(theme.text2)
    .frame(minHeight: metrics.control)
    .padding(.top, metrics.scaled(14))
  }
}

// MARK: - Rows

/// Keeps controls below each other in rows without the undo button.
private struct UndoSlot: View {
  @Environment(\.kitMetrics) private var metrics

  var body: some View { Color.clear.frame(width: metrics.toolWidth, height: 0) }
}

/// The control shows "Global: …" while the setting follows the global value.
private struct OverrideRow<Control: View>: View {
  let setting: SettingOverride
  let store: StoreOf<RepositorySettingsFeature>
  let global: String
  var error: String?
  @ViewBuilder let control: Control

  var body: some View {
    let isSet = setting.isSet(in: store.settings)
    KitSettingsRow(setting.label, note: isSet ? "Global: \(global)" : nil, error: error) {
      if isSet {
        Text("Overridden").kitFont(.small)
        control
        KitToolButton(.undo, label: "Reset to global: \(global)") { store.send(.reset(setting)) }
      } else {
        control.help("Uses the global value")
        UndoSlot()
      }
    }
  }
}

/// The first choice always follows the global value.
private struct OverrideChoices<Value: Hashable>: View {
  let global: String
  @Binding var selection: Value?
  let options: [Value]
  let title: (Value) -> String

  var body: some View {
    Picker("Value", selection: $selection) {
      Text("Use global: \(global)").tag(Value?.none)
      Divider()
      ForEach(options, id: \.self) { Text(title($0)).tag(Value?.some($0)) }
    }
    .pickerStyle(.inline)
    .labelsHidden()
  }
}

private struct OverrideChoiceRow<Value: Hashable>: View {
  let setting: SettingOverride
  let store: StoreOf<RepositorySettingsFeature>
  let global: String
  @Binding var selection: Value?
  let options: [Value]
  let title: (Value) -> String

  var body: some View {
    OverrideRow(setting: setting, store: store, global: global) {
      KitPopup(setting.label, value: selection.map(title) ?? "Global: \(global)") {
        OverrideChoices(global: global, selection: $selection, options: options, title: title)
      }
    }
  }
}

private struct BaseBranchRow: View {
  @Environment(\.kitTheme) private var theme
  @Bindable var store: StoreOf<RepositorySettingsFeature>

  var body: some View {
    KitSettingsRow("Base branch") {
      if store.branches == .failed {
        Text("Could not be read" + (store.host.map { " from \($0.alias)" } ?? ""))
          .kitFont(.body)
          .foregroundStyle(theme.redText)
        KitButton("Try Again", help: "Read the branches again") { store.send(.loadBranchesAgain) }
      } else {
        let selection = $store.settings.worktreeBaseRef
        let automatic = store.defaultWorktreeBaseRef.map { "Automatic (\($0))" } ?? "Automatic"
        KitBranchPicker(
          "Base branch", value: selection.wrappedValue ?? automatic,
          selection: selection.wrappedValue, others: [nil], branches: { branches }, title: { $0 ?? automatic },
          onSelect: { selection.wrappedValue = $0 })
      }
      UndoSlot()
    }
  }

  private var branches: [String?]? {
    guard case .loaded(let branches) = store.branches else { return nil }
    // One that is gone stays in the list while it is chosen.
    let missing = store.settings.worktreeBaseRef.flatMap { branches.contains($0) ? nil : $0 }
    return (branches + [missing].compactMap(\.self)).map(Optional.some)
  }
}

private struct RepositoryFolderRow: View {
  let store: StoreOf<RepositorySettingsFeature>
  @State private var isEntering = false

  var body: some View {
    let own = store.settings.worktreeBaseDirectoryPath
    let global = SupacodePaths.worktreeBaseDirectory(
      for: store.rootURL, globalDefaultPath: store.globalDefaultWorktreeBaseDirectoryPath, repositoryOverridePath: nil
    ).path(percentEncoded: false)
    let title = WorktreeFolderField.shortened(global)
    let current = own.map(WorktreeFolderField.shortened) ?? title
    let problem = "This folder cannot be used. New worktrees still go to \(current)."
    OverrideRow(
      setting: .folder, store: store, global: title, error: store.refusedWorktreeFolder == nil ? nil : problem
    ) {
      if own != nil || isEntering || store.refusedWorktreeFolder != nil {
        WorktreeFolderField(
          folder: store.refusedWorktreeFolder ?? own ?? "", placeholder: global,
          isWrong: store.refusedWorktreeFolder != nil, startsFocused: isEntering
        ) {
          if $0.isEmpty { isEntering = false }
          store.send(.worktreeFolderEntered($0))
        }
      } else {
        KitPopup(SettingOverride.folder.label, value: "Global: \(KitBranchPickerLabel.shortened(title))") {
          Button("Use Another Folder…") { isEntering = true }
        }
      }
    }
    .onChange(of: own) { isEntering = false }
  }
}

private struct CopyRow: View {
  @Environment(\.kitTheme) private var theme
  let store: StoreOf<RepositorySettingsFeature>

  private struct Files: Hashable {
    let ignored: Bool
    let untracked: Bool

    static let choices = [
      Files(ignored: false, untracked: false), Files(ignored: true, untracked: false),
      Files(ignored: false, untracked: true), Files(ignored: true, untracked: true),
    ]

    var title: String {
      switch (ignored, untracked) {
      case (false, false): "Nothing"
      case (true, false): "Ignored files"
      case (false, true): "Untracked files"
      case (true, true): "Ignored and untracked files"
      }
    }
  }

  var body: some View {
    if store.host != nil || store.isBareRepository {
      KitSettingsRow(SettingOverride.copy.label) {
        Text(store.host != nil ? "Not possible over SSH" : "Not possible for a bare repository")
          .kitFont(.body)
          .foregroundStyle(theme.text2)
        UndoSlot()
      }
    } else {
      let settings = store.settings
      let global = Files(
        ignored: store.globalCopyIgnoredOnWorktreeCreate, untracked: store.globalCopyUntrackedOnWorktreeCreate)
      let files = Files(
        ignored: settings.copyIgnoredOnWorktreeCreate ?? global.ignored,
        untracked: settings.copyUntrackedOnWorktreeCreate ?? global.untracked)
      OverrideRow(setting: .copy, store: store, global: global.title) {
        if SettingOverride.copy.isSet(in: settings) {
          Toggle(
            "Ignored files",
            isOn: Binding(get: { files.ignored }, set: { choose(Files(ignored: $0, untracked: files.untracked)) }))
          Toggle(
            "Untracked files",
            isOn: Binding(get: { files.untracked }, set: { choose(Files(ignored: files.ignored, untracked: $0)) }))
        } else {
          KitPopup(SettingOverride.copy.label, value: "Global: \(global.title)") {
            OverrideChoices(
              global: global.title, selection: Binding(get: { nil }, set: { if let files = $0 { choose(files) } }),
              options: Files.choices, title: \.title)
          }
        }
      }
      .toggleStyle(.kitCheckbox)
    }
  }

  private func choose(_ files: Files) {
    store.send(.filesToCopyChosen(ignored: files.ignored, untracked: files.untracked))
  }
}
