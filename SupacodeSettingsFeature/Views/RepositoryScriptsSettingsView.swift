import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The scripts of one repository: those that run by themselves, and those he runs.
public struct RepositoryScriptsSettingsView: View {
  @Bindable var store: StoreOf<RepositorySettingsFeature>
  let settings: StoreOf<SettingsFeature>
  @Environment(\.markedSettingID) private var markedSettingID
  @State private var open: ScriptSlot?

  public init(store: StoreOf<RepositorySettingsFeature>, settings: StoreOf<SettingsFeature>) {
    self.store = store
    self.settings = settings
  }

  public var body: some View {
    RepositoryPage(store: store, settings: settings) {
      KitSettingsSection("Runs automatically") {
        ForEach(hooks, id: \.self) { hook in
          ScriptHookRow(hook: hook, note: hook.note, command: command(of: hook), saving: store.saving, open: $open)
        }
      }
      ScriptsSection(
        scripts: $store.settings.scripts, open: $open, settings: settings,
        emptyText: "No scripts yet. The first Run script gets \(runKey ?? "no key").",
        saving: store.saving, remove: { store.send(.removeScript($0)) }, add: { addMenu })
      global
    }
    .onChange(of: open) { store.send(.saveTypedText) }
    // The script a search led to opens.
    .onChange(of: markedSettingID, initial: true) {
      if let hook = hooks.first(where: { $0.settingID == markedSettingID }) { open = .hook(hook) }
    }
  }

  private var hooks: [ScriptHook] {
    ScriptHook.all(isGitRepository: store.isGitRepository, isRemote: store.host != nil)
  }

  private func command(of hook: ScriptHook) -> Binding<String> {
    let settings = $store.settings
    return Binding(
      get: { settings.wrappedValue[keyPath: hook.command] },
      set: { settings.wrappedValue[keyPath: hook.command] = $0 })
  }

  private var runKey: String? { AppShortcuts.runScript.effective(from: settings.shortcutOverrides)?.display }

  /// Every kind but Custom exists once.
  private var addMenu: some View {
    let used = Set(store.settings.scripts.map(\.kind))
    return Menu {
      ForEach(ScriptKind.allCases, id: \.self) { kind in
        let isUsed = kind != .custom && used.contains(kind)
        if kind == .custom { Divider() }
        Button {
          store.send(.addScript(kind))
        } label: {
          Label(kind.defaultName, kitIcon: kind.icon)
        }
        .badge(isUsed ? Text("Added") : nil)
        .disabled(isUsed)
      }
    } label: {
      KitIcon(.plus)
      Text("Add Script")
    }
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .buttonStyle(KitButtonStyle())
    .fixedSize()
    .help("Add a script to this repository")
  }

  /// A script of the repository hides the global one with its ID, as in the Run menu.
  @ViewBuilder private var global: some View {
    let own = Set(store.settings.scripts.map(\.id))
    let scripts = settings.globalScripts.filter { !own.contains($0.id) }
    if !scripts.isEmpty {
      KitSettingsSection("For every repository") {
        ForEach(scripts) { ScriptLine(icon: $0.kind.icon, name: $0.displayName, command: $0.command) }
      }
      .overlay(alignment: .topTrailing) {
        SectionEnd {
          KitButton("Edit Global Scripts", kind: .plain, help: "Open the scripts for every repository") {
            settings.send(.setSelection(.scripts))
          }
        }
      }
    }
  }
}
