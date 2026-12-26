import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The command palette (⇧⌘P): a field and below it the commands in their groups.
struct CommandPaletteView: View {
  private static let width: CGFloat = 600
  private static let headingHeight: CGFloat = 26

  let store: StoreOf<CommandPaletteFeature>
  let terminalCommands: [GhosttyCommand]
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.kitTheme) private var theme

  var body: some View {
    let rows = store.commands.rows
    VStack(alignment: .leading, spacing: metrics.scaled(2)) {
      CommandPaletteField(store: store, placeholder: "Search commands") {
        guard let index = store.selectedIndex, rows.indices.contains(index) else { return }
        store.send(.activateItem(rows[index].item))
      }
      if rows.isEmpty {
        Text("No command matches “\(store.query)”.")
          .kitFont(.body)
          .foregroundStyle(theme.text2)
          .lineLimit(1)
          .padding(metrics.space2)
      } else {
        list(rows)
      }
      if store.selectedIndex == nil, !rows.isEmpty { footer }
    }
    // The surface adds the other half of the drawn 8 points.
    .padding(metrics.space1)
    .frame(width: metrics.scaled(Self.width) - 2 * metrics.space1)
    .kitSurface(.menu)
    .task(id: terminalCommands) { store.send(.terminalCommandsLoaded(terminalCommands)) }
  }

  private func list(_ rows: [CommandPalette.Row]) -> some View {
    let commands = store.commands
    let headings = rows.indices.count(where: commands.startsGroup(at:))
    let rowsHeight: CGFloat = rows.reduce(0) { $0 + CommandPaletteRow.height($1.item) }
    let height = rowsHeight + CGFloat(headings) * Self.headingHeight
    return ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            VStack(spacing: 0) {
              if commands.startsGroup(at: index) { heading(row.group, place: commands.place) }
              CommandPaletteRow(row: row, words: commands.words, isSelected: store.selectedIndex == index) {
                store.send(.activateItem(row.item))
              }
            }
          }
        }
      }
      .frame(height: metrics.scaled(min(height, WorktreeSwitcherView.listHeight)))
      .kitScrollLine()
      .onChange(of: store.selectedIndex) { _, index in
        if let index, store.commands.rows.indices.contains(index) { proxy.scrollTo(store.commands.rows[index].id) }
      }
    }
  }

  private func heading(_ group: CommandPalette.Group, place: String?) -> some View {
    HStack(spacing: metrics.space2) {
      Text(group.title).fixedSize().accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      if group == .worktree, let place { Text(place).lineLimit(1).truncationMode(.middle) }
    }
    .kitFont(.small)
    .foregroundStyle(theme.text2)
    .padding(.horizontal, metrics.space2)
    .padding(.bottom, metrics.space1)
    .frame(height: metrics.scaled(Self.headingHeight), alignment: .bottom)
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: metrics.space2) {
      theme.line.frame(height: 1).padding(.horizontal, -metrics.space2)
      HStack(spacing: metrics.space1) {
        Text("Nothing is chosen yet. Press")
        KitKeyHint("↓")
        Text("first.")
      }
      .kitFont(.body)
      .foregroundStyle(theme.text2)
      .padding(.horizontal, metrics.space2)
      .accessibilityElement(children: .combine)
    }
    .padding(.top, metrics.space1)
  }
}

private struct CommandPaletteRow: View {
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.kitTheme) private var theme
  let row: CommandPalette.Row
  let words: [String]
  let isSelected: Bool
  let activate: () -> Void

  static func height(_ item: CommandPaletteItem) -> CGFloat { item.subtitle == nil ? 26 : 40 }

  var body: some View {
    let item = row.item
    // The dimmed words would sink into the ground of the selected row.
    let second = isSelected ? theme.strong : theme.text2
    Button(action: activate) {
      HStack(spacing: metrics.scaled(9)) {
        KitMarkView(.icon(item.icon))
        VStack(alignment: .leading, spacing: 0) {
          Text(item.title, semibold: words)
          if let subtitle = item.subtitle { Text(verbatim: subtitle).foregroundStyle(second) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let note = item.note { Text(verbatim: note).foregroundStyle(second).fixedSize() }
        if let key = row.key { Text(verbatim: key).kitFont(.mono).foregroundStyle(second).fixedSize() }
      }
      .kitFont(.body)
      .lineLimit(1)
      .padding(.horizontal, metrics.space2)
      .frame(height: metrics.scaled(Self.height(item)))
      .kitRowGround(isSelected: isSelected)
    }
    .buttonStyle(.plain)
    .help(item.title + (row.key.map { " (\($0))" } ?? ""))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}
