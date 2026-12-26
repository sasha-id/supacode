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
        hasFailedToSave: false, remove: { store.send(.removeGlobalScript($0)) },
        add: {
          KitButton("Add Script", icon: .plus, help: "Add a script to every repository") {
            store.send(.addGlobalScript)
          }
        })
      KitSettingsSection("Runs automatically") {
        let hook = ScriptHook.openingFile
        let slot = ScriptSlot.hook(hook)
        ScriptLine(icon: hook.icon, name: hook.title, command: store.openFileScript, isOpen: open == slot) {
          open = open == slot ? nil : slot
        }
        if open == slot {
          ScriptEditor(
            command: $store.openFileScript, name: hook.title, hasFailedToSave: false,
            variables: ScriptVariable.forFile
          ) {
            ScriptNote("Opens the file you click where a repository has no script of its own.")
          } end: {
            EmptyView()
          }
        }
      }
    }
    .sheet(
      item: Binding(get: { store.globalScriptToRemove }, set: { if $0 == nil { answer(false) } })
    ) { RemoveScriptDialog($0.displayName, from: "the settings on this Mac", answer: answer) }
  }

  private func answer(_ isApproved: Bool) { store.send(.removeGlobalScriptAnswered(isApproved)) }
}
