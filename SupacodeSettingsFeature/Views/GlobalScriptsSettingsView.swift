import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The scripts every repository has.
public struct GlobalScriptsSettingsView: View {
  public static let searchEntries: [SettingsSearchEntry] = [
    SettingsSearchEntry(
      id: "globalScripts", title: "Scripts for every repository", words: ["run", "command", "add script", "shell"],
      section: .scripts)
  ]

  @Environment(\.kitTheme) private var theme
  @Bindable var store: StoreOf<SettingsFeature>
  @State private var open: ScriptSlot?

  public init(store: StoreOf<SettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    SettingsPage {
      Text("These scripts are in the Run menu of every repository.")
        .kitFont(.large)
        .foregroundStyle(theme.text2)
      ScriptsSection(
        scripts: $store.globalScripts, open: $open, settings: store, emptyText: "No scripts yet.",
        saving: saving, remove: { store.send(.removeGlobalScript($0)) },
        add: {
          KitButton("Add Script", icon: .plus, help: "Add a script to every repository") {
            store.send(.addGlobalScript)
          }
        })
      KitSettingsSection("Runs automatically") {
        ScriptHookRow(
          hook: .openingFile, note: "Opens the file you click where a repository has no script of its own.",
          command: $store.openFileScript, saving: saving, open: $open)
      }
    }
    .onChange(of: open) { store.send(.saveTypedText) }
    .sheet(
      item: Binding(get: { store.globalScriptToRemove }, set: { if $0 == nil { answer(false) } })
    ) { RemoveScriptDialog(script: $0, place: "the settings on this Mac", answer: answer) }
  }

  private var saving: ScriptSaving { store.hasUnsavedText ? .pending : .saved }

  private func answer(_ isApproved: Bool) { store.send(.removeGlobalScriptAnswered(isApproved)) }
}
