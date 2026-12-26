import SwiftUI

/// What stands in front of a row, a menu item, a message or a fact.
public nonisolated enum KitMark: Equatable, Sendable {
  case status(ActivityStatus)
  case icon(KitIcon.Name)
  /// A repository's colour; `nil` is gray.
  case stripe(RepositoryColor?)
  /// Keeps the place free, so that words stay below each other.
  case blank
}

/// Draws a `KitMark` in its 14 point place.
public struct KitMarkView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let mark: KitMark

  public init(_ mark: KitMark) { self.mark = mark }

  public var body: some View {
    Group {
      switch mark {
      case .status(let status): KitStatusMark(status)
      case .icon(let name): KitIcon(name).foregroundStyle(theme.text2)
      case .stripe(let color): KitStripe(color)
      case .blank: Color.clear
      }
    }
    .frame(width: metrics.icon, height: metrics.icon)
  }
}

/// The small stripe in a repository's or worktree's colour.
public struct KitStripe: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let color: RepositoryColor?
  private let width: CGFloat

  /// `width` is 3 beside a name and 10 as a sample in a colour menu.
  public init(_ color: RepositoryColor?, width: CGFloat = 3) {
    self.color = color
    self.width = width
  }

  public var body: some View {
    RoundedRectangle(cornerRadius: 1)
      .fill(theme.color(for: color))
      .frame(width: metrics.scaled(width), height: metrics.scaled(10))
      .accessibilityHidden(true)
  }

  private static var images: [Color: NSImage] = [:]

  /// A sample of the colour for a native menu, where a view cannot be drawn.
  public static func image(_ color: RepositoryColor?, theme: KitTheme) -> NSImage {
    let color = theme.color(for: color)
    if let image = images[color] { return image }
    let fill = NSColor(color)
    let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
      fill.setFill()
      NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
      return true
    }
    images[color] = image
    return image
  }
}

public nonisolated enum KitRowTitle: Equatable, Sendable {
  /// A branch: dimmed prefix, shortened in the middle. `tail` as in `KitName`.
  case name(String, tail: Int? = nil)
  /// A repository with one worktree: stripe, repository, then its branch.
  case repository(String, color: RepositoryColor?, branch: String)
  /// Any other words, cut at the end.
  case text(String)
  /// Words with their own attributes, such as bold search matches.
  case styled(AttributedString)
}

/// One row of a list: mark, title, optional lines below, repository, age. Looks only; wrap it in a `Button` or put it
/// in a `List`, and add the context menu there.
public struct KitRow<End: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let title: KitRowTitle
  private let mark: KitMark?
  private let subtitle: String?
  private let note: String?
  private let noteLines: Int
  private let repository: String?
  private let age: String?
  private let height: CGFloat?
  private let level: Int
  private let isDimmed: Bool
  private let isSelected: Bool
  private let isFocused: Bool
  private let isTopAligned: Bool
  private let end: End

  /// `subtitle` is a dimmed second line, `note` a line in full colour below it (a question), `end` anything at the
  /// right edge. `height` defaults to the drawn row; pass `metrics.settingsSidebarRow` in settings.
  /// `level` counts the headings the row stands below; the ground keeps the whole width.
  /// A `.stripe` mark takes only its own width. `isFocused` draws the outline of keyboard selection.
  /// `isTopAligned` keeps mark and age beside the title.
  public init(
    _ title: KitRowTitle, mark: KitMark? = nil, subtitle: String? = nil, note: String? = nil,
    noteLines: Int = 1,
    repository: String? = nil, age: String? = nil, height: CGFloat? = nil, level: Int = 0,
    isDimmed: Bool = false, isSelected: Bool = false, isFocused: Bool = false, isTopAligned: Bool = false,
    @ViewBuilder end: () -> End = { EmptyView() }
  ) {
    self.title = title
    self.mark = mark
    self.subtitle = subtitle
    self.note = note
    self.noteLines = noteLines
    self.repository = repository
    self.age = age
    self.height = height
    self.level = level
    self.isDimmed = isDimmed
    self.isSelected = isSelected
    self.isFocused = isFocused
    self.isTopAligned = isTopAligned
    self.end = end()
  }

  public var body: some View {
    HStack(alignment: isTopAligned ? .top : .center, spacing: metrics.scaled(7)) {
      if case .stripe(let color) = mark { KitStripe(color) } else if let mark { KitMarkView(mark) }
      VStack(alignment: .leading, spacing: 0) {
        titleView
        if let subtitle { Text(subtitle).kitFont(.small).foregroundStyle(theme.text2).lineLimit(1) }
        if let note { Text(note).kitFont(.small).lineLimit(noteLines) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let repository {
        Text(repository)
          .foregroundStyle(theme.text2)
          .lineLimit(1)
          .frame(width: metrics.scaled(72), alignment: .leading)
      }
      if let age {
        Text(age)
          .kitFont(.mono)
          .foregroundStyle(theme.text2)
          .lineLimit(1)
          .frame(minWidth: metrics.scaled(26), alignment: .trailing)
      }
      end
    }
    .kitFont(.body)
    .foregroundStyle(isDimmed ? theme.text2 : theme.text)
    .padding(.leading, leading)
    .padding(.trailing, metrics.space2)
    .padding(.vertical, isTopAligned ? metrics.scaled(5) : 0)
    .frame(minHeight: height ?? (subtitle == nil && note == nil ? metrics.row : metrics.tallRow))
    .modifier(KitRowGround(isSelected: isSelected, isFocused: isFocused))
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var leading: CGFloat {
    if level == 0, case .repository = title { return metrics.scaled(5) }
    return metrics.rowIndent(level: level)
  }

  @ViewBuilder private var titleView: some View {
    if isDimmed { KitDimmedTitle(title: title) } else { KitRowTitleView(title: title, isDimmed: false) }
  }
}

private struct KitRowTitleView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let title: KitRowTitle
  let isDimmed: Bool

  var body: some View {
    content.foregroundStyle(isDimmed ? theme.text2 : theme.text)
  }

  @ViewBuilder private var content: some View {
    switch title {
    case .name(let name, let tail):
      KitName(name, tail: tail, isDimmed: isDimmed)
    case .repository(let name, let color, let branch):
      HStack(spacing: metrics.scaled(6)) {
        KitStripe(color)
        Text(name).lineLimit(1).layoutPriority(1)
        Text(branch).foregroundStyle(theme.text2).lineLimit(1)
      }
    case .text(let text):
      Text(text).lineLimit(1)
    case .styled(let text):
      Text(text).lineLimit(1)
    }
  }
}

/// In full colour under the pointer. Only this follows it, not the rest of the row.
private struct KitDimmedTitle: View {
  @Environment(\.isKitRowHovered) private var isHovered
  let title: KitRowTitle

  var body: some View { KitRowTitleView(title: title, isDimmed: !isHovered) }
}

extension EnvironmentValues {
  @Entry fileprivate var isKitRowHovered = false
}

/// Hover lives here and not in the row, so moving the pointer does not evaluate the row's content.
private struct KitRowGround: ViewModifier {
  @Environment(\.kitTheme) private var theme
  @State private var isHovered = false
  let isSelected: Bool
  let isFocused: Bool

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: KitMetrics.rowRadius)
    content
      .environment(\.isKitRowHovered, isHovered)
      .background(isSelected ? theme.selected : isHovered ? theme.hover : .clear, in: shape)
      .overlay { if isFocused { shape.strokeBorder(theme.text2, lineWidth: 2) } }
      .contentShape(.rect)
      .onHover { isHovered = $0 }
  }
}

extension View {
  /// Ground, hover and selection of a list row, for a row whose content is not a `KitRow`.
  public func kitRowGround(isSelected: Bool = false, isFocused: Bool = false) -> some View {
    modifier(KitRowGround(isSelected: isSelected, isFocused: isFocused))
  }
}

extension StatusFilter {
  /// The mark on the chip; "All" has none.
  fileprivate var status: ActivityStatus? {
    switch self {
    case .all: nil
    case .waiting: .waiting
    case .failed: .failed
    case .working: .working
    case .finished: .finished
    }
  }
}

/// Marks with their numbers in one line; what counts zero is left out.
public struct KitStatusCounts: View {
  @Environment(\.kitMetrics) private var metrics
  private let counts: StatusCounts
  private let filters: [StatusFilter]

  /// `showing` limits it, for example to `[.waiting, .failed]` in the toolbar.
  public init(_ counts: StatusCounts, showing filters: [StatusFilter] = [.waiting, .failed, .working, .finished]) {
    self.counts = counts
    self.filters = filters
  }

  public var body: some View {
    HStack(spacing: metrics.scaled(6)) {
      ForEach(filters.filter { counts[$0] > 0 }, id: \.self) { filter in
        HStack(spacing: metrics.space1) {
          if let status = filter.status { KitStatusMark(status) }
          Text(counts[filter], format: .number.grouping(.never)).kitFont(.mono)
        }
        .accessibilityElement(children: .combine)
      }
    }
  }
}

/// The heading of a group of rows. Opaque, so it can be pinned as a section header.
public struct KitHeading<End: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let title: String
  private let count: Int?
  private let repository: RepositoryColor??
  private let isExpanded: Binding<Bool>?
  private let isOpaque: Bool
  private let end: End

  /// With `isExpanded` the heading shows an arrow and is a button that opens and closes the group.
  /// `end` stands at the right: a key, `KitStatusCounts`, a small button.
  /// `isOpaque` is false inside menus, popovers and dialogs.
  public init(
    _ title: String, count: Int? = nil, isExpanded: Binding<Bool>? = nil, isOpaque: Bool = true,
    @ViewBuilder end: () -> End = { EmptyView() }
  ) {
    self.title = title
    self.count = count
    self.repository = nil
    self.isExpanded = isExpanded
    self.isOpaque = isOpaque
    self.end = end()
  }

  /// The heading of a repository, with its stripe; `color` nil is gray.
  public init(
    repository title: String, color: RepositoryColor?, count: Int? = nil, isExpanded: Binding<Bool>? = nil,
    isOpaque: Bool = true,
    @ViewBuilder end: () -> End = { EmptyView() }
  ) {
    self.title = title
    self.count = count
    self.repository = .some(color)
    self.isExpanded = isExpanded
    self.isOpaque = isOpaque
    self.end = end()
  }

  public var body: some View {
    HStack(spacing: metrics.scaled(6)) {
      if let isExpanded {
        Button {
          isExpanded.wrappedValue.toggle()
        } label: {
          label.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isExpanded.wrappedValue ? "Collapse \(title)" : "Expand \(title)")
        .accessibilityValue(isExpanded.wrappedValue ? "Expanded" : "Collapsed")
      } else {
        label
      }
      end.kitFont(.small)
    }
    .foregroundStyle(theme.text2)
    .padding(.leading, metrics.scaled(repository == nil ? 8 : 6))
    .padding(.trailing, metrics.space2)
    .padding(.bottom, metrics.space1)
    .frame(height: metrics.heading, alignment: .bottom)
    .background(isOpaque ? theme.frame : .clear)
  }

  private var label: some View {
    HStack(spacing: metrics.scaled(6)) {
      if let isExpanded { KitIcon(isExpanded.wrappedValue ? .down : .right, size: 12) }
      if let repository { KitStripe(repository) }
      Text(title).kitFont(.body).foregroundStyle(repository == nil ? theme.text2 : theme.text)
        .lineLimit(1)
      if let count { Text(count, format: .number.grouping(.never)).kitFont(.mono) }
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

/// The line between groups of rows.
public struct KitDivider: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  public init() {}

  public var body: some View {
    theme.line2
      .frame(height: 1)
      .padding(.top, metrics.scaled(6))
      .padding(.bottom, metrics.space1)
      .accessibilityHidden(true)
  }
}

/// "All" and one chip per state with its number; pressing the chosen one again shows all.
public struct KitFilterBar: View {
  @Environment(\.kitMetrics) private var metrics
  private let counts: StatusCounts
  @Binding private var selection: StatusFilter

  public init(counts: StatusCounts, selection: Binding<StatusFilter>) {
    self.counts = counts
    _selection = selection
  }

  public var body: some View {
    KitFilterBarLayout(spacing: metrics.scaled(2)) {
      ForEach(StatusFilter.allCases, id: \.self) { filter in
        let isOn = selection == filter
        let help = filter.status.map { "Show only: \($0.title)" } ?? "Show all"
        Button {
          selection = isOn ? .all : filter
        } label: {
          KitFilterChipLayout(gap: metrics.scaled(5), narrowGap: filter.status == nil ? nil : metrics.scaled(2)) {
            if let status = filter.status { KitStatusMark(status) } else { Text("All") }
            Text(counts[filter], format: .number.grouping(.never)).kitFont(.mono)
          }
        }
        .buttonStyle(KitChipButtonStyle(isOn: isOn, height: 22, padding: 2, radius: KitMetrics.rowRadius))
        .help(help)
        .accessibilityLabel("\(help), \(counts[filter])")
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
    }
  }
}

/// The chips side by side, equally wide where they can be. In a narrow sidebar the word of the first one goes, then
/// the gaps shrink, so that every number stays. Measures a chip once per change of its content: stacks and
/// `ViewThatFits` ask again for every size the sidebar tries, a third of the main thread's work at launch.
nonisolated struct KitFilterBarLayout: Layout {
  let spacing: CGFloat

  struct Chips {
    var full: [CGFloat] = []
    var least: [CGFloat] = []
    var height: CGFloat = 0
  }

  /// `room` is without the space between the chips.
  static func widths(full: [CGFloat], least: [CGFloat], room: CGFloat) -> [CGFloat] {
    let withoutWord = Array(least.prefix(1) + full.dropFirst())
    let needed = [full, withoutWord].first { $0.reduce(0, +) <= room } ?? least
    var widths = needed
    var left = room
    // The widest first: what it takes beyond an equal share is missing for the others.
    for (place, index) in needed.indices.sorted(by: { needed[$0] > needed[$1] }).enumerated() {
      widths[index] = max(needed[index], left / CGFloat(needed.count - place))
      left -= widths[index]
    }
    return widths
  }

  func makeCache(subviews: Subviews) -> Chips {
    let full = subviews.map { $0.sizeThatFits(.unspecified) }
    return Chips(
      full: full.map(\.width),
      least: subviews.map { $0.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width },
      height: full.map(\.height).max() ?? 0)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Chips) -> CGSize {
    let gaps = gaps(subviews.count)
    let width = proposal.width.map { max($0, cache.least.reduce(gaps, +)) } ?? cache.full.reduce(gaps, +)
    return CGSize(width: width, height: cache.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Chips) {
    let room = bounds.width - gaps(subviews.count)
    var left = bounds.minX
    for (subview, width) in zip(subviews, Self.widths(full: cache.full, least: cache.least, room: room)) {
      subview.place(
        at: CGPoint(x: left, y: bounds.midY), anchor: .leading,
        proposal: ProposedViewSize(width: width, height: cache.height))
      left += width + spacing
    }
  }

  // Without these every stack around the bar asks each chip where its middle is.
  func explicitAlignment(
    of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
    cache: inout Chips
  ) -> CGFloat? { nil }

  func explicitAlignment(
    of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
    cache: inout Chips
  ) -> CGFloat? { nil }

  private func gaps(_ count: Int) -> CGFloat { spacing * CGFloat(max(count - 1, 0)) }
}

/// The mark or word and the number of a chip, in its middle.
private nonisolated struct KitFilterChipLayout: Layout {
  let gap: CGFloat
  /// `nil` when what stands before the number goes instead.
  let narrowGap: CGFloat?

  func makeCache(subviews: Subviews) -> [CGSize] { subviews.map { $0.sizeThatFits(.unspecified) } }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
    guard cache.count == 2 else { return .zero }
    let least = cache[1].width + (narrowGap.map { cache[0].width + $0 } ?? 0)
    let full = cache[0].width + gap + cache[1].width
    return CGSize(width: proposal.width.map { max($0, least) } ?? full, height: max(cache[0].height, cache[1].height))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
    guard cache.count == 2 else { return }
    let (lead, number) = (cache[0].width, cache[1].width)
    // The padding around the label is added and taken off again, which can lose a trace.
    let isFull = lead + gap + number <= bounds.width + 0.01
    let shownGap = isFull ? gap : narrowGap
    let width = number + (shownGap.map { lead + $0 } ?? 0)
    let start = bounds.midX - width / 2
    // Gone is outside the window.
    subviews[0].place(
      at: CGPoint(x: shownGap == nil ? bounds.minX - 10_000 : start, y: bounds.midY), anchor: .leading,
      proposal: .unspecified)
    subviews[1].place(
      at: CGPoint(x: start + width - number, y: bounds.midY), anchor: .leading, proposal: .unspecified)
  }
}

/// The look of one tab: mark, number, title. The strip adds clicking, dragging and closing.
public struct KitTab<End: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var isHovered = false
  private let title: String
  private let number: Int
  private let status: ActivityStatus
  private let isSelected: Bool
  private let isPaneFocused: Bool
  private let help: String?
  private let end: End

  /// Only the pane you type in fills its selected tab. `end` holds a close button or a hint.
  public init(
    _ title: String, number: Int, status: ActivityStatus, isSelected: Bool, isPaneFocused: Bool = true,
    help: String? = nil, @ViewBuilder end: () -> End = { EmptyView() }
  ) {
    self.title = title
    self.number = number
    self.status = status
    self.isSelected = isSelected
    self.isPaneFocused = isPaneFocused
    self.help = help
    self.end = end()
  }

  public var body: some View {
    HStack(spacing: metrics.scaled(6)) {
      KitStatusMark(status)
      Text(number, format: .number.grouping(.never)).kitFont(.mono)
      Text(title).kitFont(.body).lineLimit(1)
      end
    }
    .foregroundStyle(isSelected ? theme.text : theme.text2)
    .padding(.horizontal, metrics.space2)
    .frame(height: metrics.control)
    .background(
      isSelected && isPaneFocused ? theme.selected : isHovered ? theme.hover : .clear,
      in: .rect(cornerRadius: KitMetrics.controlRadius)
    )
    .contentShape(.rect)
    .onHover { isHovered = $0 }
    .help(help ?? "\(title), tab \(number), \(status.title.lowercased())")
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

/// Added and removed lines, as in "+412 −96".
public struct KitLineCounts: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let added: Int
  private let removed: Int

  public init(added: Int, removed: Int) {
    self.added = added
    self.removed = removed
  }

  public var body: some View {
    HStack(spacing: metrics.scaled(6)) {
      Text(verbatim: "+\(added)").foregroundStyle(theme.green)
      Text(verbatim: "−\(removed)").foregroundStyle(theme.red)
    }
    .kitFont(.mono)
    .fixedSize()
    .accessibilityElement()
    .accessibilityLabel("\(added) lines added, \(removed) removed")
  }
}

/// A pull request's number, as in "#318", or "!318" on GitLab.
public struct KitPullRequestNumber: View {
  @Environment(\.kitTheme) private var theme
  private let number: Int
  private let sigil: String

  public init(_ number: Int, sigil: String) {
    self.number = number
    self.sigil = sigil
  }

  public var body: some View {
    Text(verbatim: "\(sigil)\(number)")
      .kitFont(.mono)
      .foregroundStyle(theme.text2)
      .lineLimit(1)
      .accessibilityLabel("\(sigil == "!" ? "Merge" : "Pull") request \(number)")
  }
}
