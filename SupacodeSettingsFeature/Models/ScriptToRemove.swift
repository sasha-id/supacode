import Foundation
import SupacodeSettingsShared

/// A script as he saw it when he was asked.
public enum ScriptToRemove: Equatable, Identifiable {
  case script(ScriptDefinition)
  case openFile(command: String)

  public var id: String {
    switch self {
    case .script(let script): script.id.uuidString
    case .openFile: "openFileScript"
    }
  }

  var name: String {
    switch self {
    case .script(let script): script.displayName
    case .openFile: ScriptHook.openingFile.title
    }
  }
}
