import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The worktree switcher (⌘P): a field and below it every worktree with its state.
struct WorktreeSwitcherView: View {
  static let width: CGFloat = 700
  private static let listHeight: CGFloat = 486
  private static let rowHeight: CGFloat = 26
  private static let newWorktreeID = "new-worktree"

  @Bindable var store: StoreOf<CommandPaletteFeature>
  let activities: [Worktree.ID: ActivityState]
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.kitTheme) private var theme
  @FocusState private var isQueryFocused: Bool
  @Shared(.settingsFile) private var settingsFile

  /// The tallest it gets, for the window around it.
  static func height(_ metrics: KitMetrics) -> CGFloat {
    2 * metrics.space2 + metrics.scaled(32) + metrics.scaled(6) + metrics.scaled(listHeight)
  }

  var body: some View {
    VStack(spacing: metrics.scaled(6)) {
      KitTextField("Go to worktree", text: $store.query, icon: .search, size: .large) {
        KitKeyHint("Esc")
      }
      .focused($isQueryFocused)
      .onExitCommand { store.send(.setPresented(false)) }
      .onSubmit {
        guard let selectedIndex = store.selectedIndex else { return }
        store.send(.activateSwitcherRow(selectedIndex))
      }
      list
    }
    // The surface adds the other half of the drawn 8 points.
    .padding(metrics.space1)
    .frame(width: metrics.scaled(Self.width) - 2 * metrics.space1)
    .kitSurface(.menu)
    .task { isQueryFocused = true }
  }

  private var list: some View {
    let switcher = store.switcher
    let rows = switcher.matches
    let dividers = rows.indices.count(where: switcher.startsGroup(at:))
    let isEmpty = rows.isEmpty && switcher.newWorktreeName != nil
    let height =
      CGFloat(switcher.count) * metrics.scaled(Self.rowHeight) + CGFloat(dividers) * (1 + 2 * metrics.space1)
      + (isEmpty ? noMatchHeight : 0)
    return ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            VStack(spacing: 0) {
              if switcher.startsGroup(at: index) { KitMenuDivider() }
              WorktreeSwitcherRow(
                row: row,
                activity: activities[row.id] ?? row.activity,
                words: switcher.words,
                shortcut: index < 5 ? "⌘\(index + 1)" : nil,
                isSelected: store.selectedIndex == index,
                height: metrics.scaled(Self.rowHeight)
              ) {
                store.send(.activateSwitcherRow(index))
              }
            }
          }
          if let name = switcher.newWorktreeName {
            if isEmpty {
              Text("No worktree matches “\(name)”.")
                .kitFont(.body)
                .foregroundStyle(theme.text2)
                .lineLimit(1)
                .padding(.horizontal, metrics.space2)
                .frame(height: noMatchHeight)
            }
            NewWorktreeRow(
              name: name,
              key: AppShortcuts.newWorktree.effective(from: settingsFile.global.shortcutOverrides)?.display,
              isSelected: store.selectedIndex == rows.count,
              height: metrics.scaled(Self.rowHeight)
            ) {
              store.send(.activateSwitcherRow(rows.count))
            }
            .id(Self.newWorktreeID)
          }
        }
      }
      .frame(height: min(height, metrics.scaled(Self.listHeight)))
      .kitScrollLine()
      .onChange(of: selectedID) { _, id in
        if let id { proxy.scrollTo(id) } else { proxy.scrollTo(Self.newWorktreeID) }
      }
    }
  }

  private var noMatchHeight: CGFloat { metrics.scaled(15) + 2 * metrics.space2 }

  /// Follows the arrow keys, and the first match while typing. `nil` on the row for a new worktree.
  private var selectedID: Worktree.ID? {
    guard let index = store.selectedIndex, store.switcher.matches.indices.contains(index) else { return nil }
    return store.switcher.matches[index].id
  }
}

private struct WorktreeSwitcherRow: View {
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.kitTheme) private var theme
  let row: WorktreeSwitcher.Row
  let activity: ActivityState
  let words: [String]
  let shortcut: String?
  let isSelected: Bool
  let height: CGFloat
  let activate: () -> Void

  var body: some View {
    // The dimmed words would sink into the ground of the selected row.
    let second = isSelected ? theme.strong : theme.text2
    Button(action: activate) {
      HStack(spacing: metrics.scaled(9)) {
        KitMarkView(.status(activity.status)).accessibilityHidden(true)
        name(second: second).frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: metrics.scaled(6)) {
          KitStripe(row.color)
          if let repository = row.repository { highlighted(repository) }
          if let host = row.host { highlighted(host) }
        }
        .foregroundStyle(second)
        .frame(width: metrics.scaled(164), alignment: .leading)
        Text(activity.status.title)
          .foregroundStyle(activity.status == .waiting ? theme.color(for: .waiting) : second)
          .frame(width: metrics.scaled(86), alignment: .leading)
        Text(WorktreeSwitcher.age(since: activity.since, now: .now))
          .kitFont(.mono)
          .foregroundStyle(second)
          .frame(width: metrics.scaled(26), alignment: .trailing)
        Text(shortcut ?? "")
          .kitFont(.mono)
          .foregroundStyle(second)
          .frame(width: metrics.scaled(22), alignment: .trailing)
          .accessibilityHidden(true)
      }
      .kitFont(.body)
      .lineLimit(1)
      .padding(.horizontal, metrics.space2)
      .frame(height: height)
      .kitRowGround(isSelected: isSelected)
    }
    .buttonStyle(.plain)
    .help("Go to \(row.name)" + (shortcut.map { " (\($0))" } ?? ""))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  @ViewBuilder private func name(second: Color) -> some View {
    if let title = row.title {
      HStack(spacing: metrics.space2) {
        highlighted(title).layoutPriority(1)
        highlighted(row.name).foregroundStyle(second)
      }
    } else if words.isEmpty {
      KitName(row.name, tail: row.nameTail)
    } else {
      let cut = row.name.firstIndex(of: "/").map(row.name.index(after:)) ?? row.name.startIndex
      Text(
        """
        \(highlighted(String(row.name[..<cut])).foregroundStyle(second))\
        \(highlighted(String(row.name[cut...])))
        """)
    }
  }

  /// The first place of every typed word in semibold.
  private func highlighted(_ text: String) -> Text {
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
    return hits.isEmpty ? Text(verbatim: text) : Text("\(result)\(Text(verbatim: String(text[start...])))")
  }
}

private struct NewWorktreeRow: View {
  @Environment(\.kitMetrics) private var metrics
  let name: String
  let key: String?
  let isSelected: Bool
  let height: CGFloat
  let activate: () -> Void

  var body: some View {
    Button(action: activate) {
      HStack(spacing: metrics.scaled(9)) {
        KitMarkView(.icon(.branch))
        Text("New Worktree “\(name)”…").kitFont(.body).lineLimit(1)
        Spacer(minLength: 0)
        if let key { KitKeyHint(key) }
      }
      .padding(.horizontal, metrics.space2)
      .frame(height: height)
      .kitRowGround(isSelected: isSelected)
    }
    .buttonStyle(.plain)
    .help("New Worktree" + (key.map { " (\($0))" } ?? ""))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}
