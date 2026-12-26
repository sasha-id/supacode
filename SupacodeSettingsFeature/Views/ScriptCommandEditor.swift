import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsShared
import SwiftUI

/// The one script of a page whose editor is open.
enum ScriptSlot: Hashable {
  case hook(ScriptHook)
  case script(UUID)
}

enum ScriptSaving {
  case saved
  case pending
  case failed
}

extension RepositorySettingsFeature.State {
  var saving: ScriptSaving { hasUnsavedText ? .pending : hasFailedToSave ? .failed : .saved }
}

/// The button at the right of a section's title.
struct SectionEnd<Content: View>: View {
  @Environment(\.kitMetrics) private var metrics
  @ViewBuilder let content: Content

  var body: some View { content.padding(.top, metrics.scaled(12)) }
}

/// "Run by you": the scripts of the Run menu, in its order.
struct ScriptsSection<Add: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Binding var scripts: [ScriptDefinition]
  @Binding var open: ScriptSlot?
  let settings: StoreOf<SettingsFeature>
  let emptyText: String
  let saving: ScriptSaving
  let remove: (UUID) -> Void
  @ViewBuilder let add: Add

  var body: some View {
    KitSettingsSection("Run by you") {
      if scripts.isEmpty { ScriptNote(emptyText).padding(.top, metrics.scaled(10)) }
      ForEach($scripts) { $script in
        let slot = ScriptSlot.script(script.id)
        let key = script.id == scripts.primaryScript?.id ? runKey : nil
        ScriptLine(
          icon: script.kind.icon, color: theme.color(for: script.resolvedTintColor), name: script.displayName,
          command: script.command, key: key, isOpen: open == slot
        ) { open = open == slot ? nil : slot }
        .draggable(script.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
          guard let id = ids.first.flatMap(UUID.init(uuidString:)) else { return false }
          scripts.move(id, to: script.id)
          return true
        }
        .contextMenu {
          Button("Move Up") { move(script.id, by: -1) }.disabled(script.id == scripts.first?.id)
          Button("Move Down") { move(script.id, by: 1) }.disabled(script.id == scripts.last?.id)
          Divider()
          Button("Remove…", role: .destructive) { remove(script.id) }
        }
        if open == slot { editor($script, key: key) }
      }
    }
    // Without scripts it is only as wide as its note.
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .topTrailing) { SectionEnd { add } }
    // A new script opens.
    .onChange(of: scripts.map(\.id)) { old, new in
      if new.count == old.count + 1, let last = new.last, !old.contains(last) { open = .script(last) }
    }
  }

  private var runKey: String? { AppShortcuts.runScript.effective(from: settings.shortcutOverrides)?.display }

  private func editor(_ script: Binding<ScriptDefinition>, key: String?) -> some View {
    let value = script.wrappedValue
    return ScriptEditor(command: script.command, name: value.displayName, saving: saving) {
      KitTextField(value.kind.defaultName, text: script.name)
        .frame(width: metrics.scaled(170))
        .accessibilityLabel("Name")
      ColorSwatchRow(selected: value.resolvedTintColor) { script.tintColor.wrappedValue = $0 }
      Spacer(minLength: 0)
      if let key {
        Text("Shortcut").foregroundStyle(theme.text2)
        KitButton(key, help: "Record another shortcut on the Shortcuts page") {
          let id = "shortcut.\(AppShortcutID.runScript.codingKey.stringValue)"
          settings.send(.searchResultSelected(.init(title: "", section: .shortcuts, settingID: id)))
        }
      }
    } end: {
      KitButton("Remove…", kind: .plain, help: "Remove this script") { remove(value.id) }
    }
  }

  private func move(_ id: UUID, by step: Int) {
    guard let index = scripts.firstIndex(where: { $0.id == id }), scripts.indices.contains(index + step) else { return }
    scripts.move(id, to: scripts[index + step].id)
  }
}

/// One script: icon, name, the first line of its command, key. Without `toggle` it only shows.
struct ScriptLine: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let icon: KitIcon.Name
  var color: Color?
  let name: String
  let command: String
  var placeholder = "Not set"
  var key: String?
  var isOpen = false
  var toggle: (() -> Void)?

  var body: some View {
    if let toggle {
      Button(action: toggle) { line }
        .buttonStyle(.plain)
        .help(isOpen ? "Close \(name)" : "Edit \(name)")
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    } else {
      line
    }
  }

  private var line: some View {
    let first = command.split(whereSeparator: \.isNewline).first.map { String($0.prefix(200)) }
    return HStack(spacing: metrics.scaled(10)) {
      KitIcon(icon).foregroundStyle(color ?? theme.text2)
      Text(name).kitFont(.large).frame(width: metrics.scaled(132), alignment: .leading)
      Text(isOpen ? "" : first ?? placeholder)
        .kitFont(first == nil ? .body : .mono)
        .foregroundStyle(theme.text2)
        .frame(maxWidth: .infinity, alignment: .leading)
      if let key { KitKeyHint(key) }
      if toggle != nil { KitIcon(isOpen ? .down : .right).foregroundStyle(theme.text2) }
    }
    .lineLimit(1)
    .foregroundStyle(theme.text)
    .frame(minHeight: metrics.settingsRow)
    .overlay(alignment: .top) { theme.line.frame(height: 1) }
    .contentShape(.rect)
  }
}

struct ScriptHookRow: View {
  let hook: ScriptHook
  let note: String
  @Binding var command: String
  let saving: ScriptSaving
  @Binding var open: ScriptSlot?

  var body: some View {
    let slot = ScriptSlot.hook(hook)
    ScriptLine(
      icon: hook.icon, name: hook.title, command: hook.runs ? command : "",
      placeholder: hook.runs ? "Not set" : "Does not run on another machine", isOpen: open == slot
    ) { open = open == slot ? nil : slot }
    .id(hook.settingID)
    if open == slot {
      ScriptEditor(
        command: $command, name: hook.title, saving: saving,
        variables: hook == .openingFile ? ScriptVariable.forFile : ScriptVariable.common
      ) {
        ScriptNote(note)
      } end: {
        EmptyView()
      }
    }
  }
}

struct ScriptNote: View {
  @Environment(\.kitTheme) private var theme
  private let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text).kitFont(.body).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
  }
}

/// What stands below an open `ScriptLine`. Text is saved after a pause.
struct ScriptEditor<Header: View, End: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var showsVariables = false
  @Binding var command: String
  let name: String
  let saving: ScriptSaving
  var variables = ScriptVariable.common
  @ViewBuilder let header: Header
  @ViewBuilder let end: End

  var body: some View {
    // Grows with the script up to 20 lines, then scrolls.
    let lines = min(max(command.count(where: \.isNewline) + 1, 3), 20)
    VStack(alignment: .leading, spacing: metrics.scaled(10)) {
      HStack(spacing: metrics.space2) { header }
      PlainTextEditor(text: $command, fontSize: metrics.scaled(12), color: theme.text, numberColor: theme.text2)
        .frame(height: metrics.scaled(15) * CGFloat(lines) + 2 * PlainTextEditor.inset)
        .kitField(isFocused: true)
        .accessibilityLabel("Command of \(name)")
      HStack(spacing: metrics.space2) {
        KitButton("Variables", icon: .tag, help: "Show what the script can use") { showsVariables = true }
          .popover(isPresented: $showsVariables, arrowEdge: .bottom) { ScriptVariablesList(variables: variables) }
        switch saving {
        case .saved: Text("Saved").foregroundStyle(theme.text2)
        case .pending: EmptyView()
        case .failed: Text("Not saved").foregroundStyle(theme.redText)
        }
        Spacer(minLength: 0)
        end
      }
    }
    .kitFont(.body)
    .padding(.top, 2)
    .padding(.bottom, metrics.scaled(14))
    .padding(.leading, metrics.space5)
  }
}

struct ScriptVariable: Identifiable {
  let name: String
  let text: String

  var id: String { name }

  static let common = [
    ScriptVariable(name: "SUPACODE_WORKTREE_PATH", text: "The folder of this worktree"),
    ScriptVariable(name: "SUPACODE_ROOT_PATH", text: "The folder of the repository"),
  ]
  static let forFile = [ScriptVariable(name: "SUPACODE_FILE_PATH", text: "The file to open")] + common
}

private struct ScriptVariablesList: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let variables: [ScriptVariable]

  var body: some View {
    VStack(alignment: .leading, spacing: metrics.scaled(6)) {
      Text("Variables").kitFont(.body, weight: .semibold)
      ForEach(variables) { variable in
        theme.line.frame(height: 1)
        HStack(spacing: metrics.space2) {
          VStack(alignment: .leading, spacing: 0) {
            Text(variable.name).kitFont(.mono)
            Text(variable.text).kitFont(.small).foregroundStyle(theme.text2)
          }
          Spacer(minLength: 0)
          KitToolButton(.copy, label: "Copy \(variable.name)") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(variable.name, forType: .string)
          }
        }
      }
    }
    .foregroundStyle(theme.text)
    .padding(metrics.space3)
    .frame(width: metrics.scaled(300))
    .presentationBackground(theme.raised)
  }
}

extension ScriptKind {
  var icon: KitIcon.Name {
    switch self {
    case .run: .run
    case .test: .check
    case .deploy: .bolt
    case .lint: .warning
    case .format: .list
    case .custom: .edit
    }
  }
}
