import SwiftUI

/// A button that shows a branch and opens a list to search in.
public struct KitBranchPicker<Option: Hashable>: View {
  @State private var isPresented = false
  private let label: String
  private let value: String
  private let selection: Option
  private let others: [Option]
  private let branches: () -> [Option]?
  private let title: (Option) -> String
  private let onSelect: (Option) -> Void

  /// `others` stand above the branches. `branches` is asked only while the list is open, and `nil` while they load.
  public init(
    _ label: String, value: String, selection: Option, others: [Option] = [],
    branches: @escaping () -> [Option]?, title: @escaping (Option) -> String,
    onSelect: @escaping (Option) -> Void
  ) {
    self.label = label
    self.value = value
    self.selection = selection
    self.others = others
    self.branches = branches
    self.title = title
    self.onSelect = onSelect
  }

  public var body: some View {
    Button {
      isPresented = true
    } label: {
      KitBranchPickerLabel(value: value)
    }
    .buttonStyle(KitButtonStyle())
    .help(value)
    .accessibilityLabel(label)
    .accessibilityValue(value)
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      KitBranchPickerList(selection: selection, others: others, branches: branches, title: title) { option in
        isPresented = false
        onSelect(option)
      }
    }
  }
}

public struct KitBranchPickerLabel: View {
  @Environment(\.kitTheme) private var theme
  let value: String

  public var body: some View {
    Text(Self.shortened(value))
    KitIcon(.updown, size: 11).foregroundStyle(theme.text2)
  }

  /// Kit buttons are as wide as their words, and a long name would leave the sheet.
  public static func shortened(_ value: String) -> String {
    value.count <= 40 ? value : "\(value.prefix(18))…\(value.suffix(21))"
  }
}

private struct KitBranchPickerList<Option: Hashable>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @FocusState private var isSearchFocused: Bool
  @State private var query = ""
  @State private var highlighted = 0
  /// Kept, as a long list would otherwise be searched again for every arrow key.
  @State private var matches: [Option] = []
  @State private var foundBranches = 0
  let selection: Option
  let others: [Option]
  let branches: () -> [Option]?
  let title: (Option) -> String
  let onSelect: (Option) -> Void

  var body: some View {
    let branches = branches()
    VStack(alignment: .leading, spacing: 0) {
      KitSearchField("Find a branch", text: $query)
        .focused($isSearchFocused)
        .onKeyPress(.downArrow) { move(by: 1) }
        .onKeyPress(.upArrow) { move(by: -1) }
        .onKeyPress(.return) { choose() }
      list
        .padding(.top, metrics.space2)
        .padding(.horizontal, -metrics.space1)
      Text(branches.map { "\(foundBranches) of \($0.count) branches" } ?? "Loading branches…")
        .foregroundStyle(theme.text2)
        .padding(.top, metrics.scaled(6))
        .padding(.horizontal, metrics.space1)
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(metrics.scaled(12))
    .frame(width: metrics.scaled(290))
    .presentationBackground(theme.raised)
    .task { isSearchFocused = true }
    .onChange(of: query, initial: true) { search(branches ?? []) }
    .onChange(of: branches) { search(branches ?? []) }
  }

  private var list: some View {
    let current = matches.indices.contains(highlighted) ? matches[highlighted] : nil
    return ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(matches, id: \.self) { option in
            KitMenuRow(
              title(option), mark: option == selection ? .icon(.check) : .blank, isHighlighted: option == current
            ) { onSelect(option) }
            .truncationMode(.middle)
            .help(title(option))
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .kitScrollLine()
      .frame(height: metrics.menuRow * CGFloat(min(matches.count, 10)))
      .onChange(of: highlighted) {
        if matches.indices.contains(highlighted) { proxy.scrollTo(matches[highlighted]) }
      }
    }
  }

  private func search(_ branches: [Option]) {
    let found = matching(branches)
    matches = matching(others) + found
    foundBranches = found.count
    highlighted = 0
  }

  private func matching(_ options: [Option]) -> [Option] {
    let query = query.trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return options }
    return options.filter { title($0).localizedCaseInsensitiveContains(query) }
  }

  private func move(by step: Int) -> KeyPress.Result {
    guard !matches.isEmpty else { return .handled }
    highlighted = min(max(highlighted + step, 0), matches.count - 1)
    return .handled
  }

  private func choose() -> KeyPress.Result {
    if matches.indices.contains(highlighted) { onSelect(matches[highlighted]) }
    return .handled
  }
}
