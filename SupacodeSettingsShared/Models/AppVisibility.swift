/// Where Supacode shows up on the system: the Dock, the menu bar, or both.
/// Every case keeps at least one surface enabled (there is no "hidden
/// everywhere" case), so the app is never unreachable.
public enum AppVisibility: String, CaseIterable, Identifiable, Codable, Sendable {
  case dock
  case menuBar
  case dockAndMenuBar

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .dock: "Dock"
    case .menuBar: "Menu Bar"
    case .dockAndMenuBar: "Both"
    }
  }

  public var showsMenuBarIcon: Bool {
    self == .dockAndMenuBar || self == .menuBar
  }

  public var showsDockIcon: Bool {
    self != .menuBar
  }

  /// Hiding the Dock icon means running as an accessory app.
  public var hidesDockIcon: Bool {
    !showsDockIcon
  }
}
