import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// What the panel's window holds: one of the two surfaces at its top, the rest is clear.
struct CommandPaletteOverlayView: View {
  /// Room for the surface's shadow.
  static let margin: CGFloat = 40

  let store: StoreOf<CommandPaletteFeature>
  let content: CommandPaletteFeature.PanelContent
  /// Passed on, because the panel is a window of its own.
  let theme: KitTheme
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    Group {
      switch content {
      case .commands(let terminalCommands):
        CommandPaletteView(store: store, terminalCommands: terminalCommands)
      case .worktrees(let activities):
        WorktreeSwitcherView(store: store, activities: activities)
      }
    }
    .padding(Self.margin)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    // The palette hosts in its own `NSHostingView`, so republish the chrome
    // text size here to reach the query field and rows.
    .appChromeTextSize(settingsFile.global.chromeTextSize)
    .kitTheme(theme)
  }
}

/// The field on top of either surface. It has the keyboard as long as the panel is open.
struct CommandPaletteField: View {
  @Bindable var store: StoreOf<CommandPaletteFeature>
  let placeholder: String
  let onSubmit: () -> Void
  @FocusState private var isFocused: Bool

  var body: some View {
    KitTextField(placeholder, text: $store.query, icon: .search, size: .large) {
      KitKeyHint("Esc")
    }
    .focused($isFocused)
    .onExitCommand { store.send(.setPresented(false)) }
    .onSubmit(onSubmit)
    .onArrivalInWindow { isFocused = true }
  }
}

extension Text {
  /// The first place of every typed word in semibold.
  init(_ text: String, semibold words: [String]) {
    let hits =
      words
      .compactMap { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }
      .sorted { $0.lowerBound < $1.lowerBound }
    var result = Text(verbatim: "")
    var start = text.startIndex
    for hit in hits where hit.lowerBound >= start {
      let plain = Text(verbatim: String(text[start..<hit.lowerBound]))
      result = Text("\(result)\(plain)\(Text(verbatim: String(text[hit])).fontWeight(.semibold))")
      start = hit.upperBound
    }
    self = hits.isEmpty ? Text(verbatim: text) : Text("\(result)\(Text(verbatim: String(text[start...])))")
  }
}
