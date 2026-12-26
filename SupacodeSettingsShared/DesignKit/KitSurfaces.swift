import SwiftUI

public nonisolated enum KitSurface: Sendable {
  case menu
  case popover
  case dialog
  case message

  var radius: CGFloat { self == .dialog ? KitMetrics.dialogRadius : KitMetrics.popoverRadius }

  var padding: CGFloat {
    switch self {
    case .menu: 4
    case .popover: 12
    case .dialog, .message: 0
    }
  }
}

private struct KitSurfaceModifier: ViewModifier {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let surface: KitSurface

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: surface.radius)
    content
      .kitFont(.body)
      .foregroundStyle(theme.text)
      .padding(metrics.scaled(surface.padding))
      .background {
        shape.fill(theme.raised)
          .shadow(color: theme.shadow, radius: theme.isDark ? 15 : 11, y: theme.isDark ? 10 : 8)
      }
      .overlay { shape.stroke(theme.line2).allowsHitTesting(false) }
  }
}

private struct KitPanelModifier: ViewModifier {
  @Environment(\.kitTheme) private var theme
  let isFocused: Bool

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: KitMetrics.panelRadius)
    content
      .background(theme.terminal)
      .clipShape(shape)
      .overlay { shape.strokeBorder(isFocused ? theme.line2 : theme.line).allowsHitTesting(false) }
  }
}

extension View {
  /// Ground, border, shadow and inner margin of something that lies on top of the window.
  public func kitSurface(_ surface: KitSurface) -> some View {
    modifier(KitSurfaceModifier(surface: surface))
  }

  /// Ground and border of a pane, the inspector or the settings page.
  public func kitPanel(isFocused: Bool = false) -> some View {
    modifier(KitPanelModifier(isFocused: isFocused))
  }
}

/// One entry of a list in a popover. Real menus stay native.
public struct KitMenuRow<End: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false
  private let title: String
  private let mark: KitMark?
  private let number: Int?
  private let key: String?
  private let isDestructive: Bool
  private let isHighlighted: Bool
  private let end: End
  private let action: () -> Void

  /// `isHighlighted` is the entry the arrow keys are on. Use `.icon(.check)` and `.blank` marks for choices.
  public init(
    _ title: String, mark: KitMark? = nil, number: Int? = nil, key: String? = nil, isDestructive: Bool = false,
    isHighlighted: Bool = false, action: @escaping () -> Void,
    @ViewBuilder end: () -> End = { EmptyView() }
  ) {
    self.title = title
    self.mark = mark
    self.number = number
    self.key = key
    self.isDestructive = isDestructive
    self.isHighlighted = isHighlighted
    self.action = action
    self.end = end()
  }

  public var body: some View {
    let isOver = isEnabled && (isHighlighted || isHovered)
    Button(action: action) {
      HStack(spacing: metrics.space2) {
        if let mark {
          if isDestructive, case .icon(let name) = mark { KitIcon(name) } else { KitMarkView(mark) }
        }
        if let number {
          Text(number, format: .number.grouping(.never))
            .kitFont(.mono)
            .foregroundStyle(isOver ? theme.text : theme.text2)
            .frame(minWidth: metrics.scaled(16), alignment: .trailing)
        }
        Text(title).lineLimit(1)
        Spacer(minLength: metrics.scaled(12))
        HStack(spacing: metrics.scaled(6)) {
          end
          if let key { KitKeyHint.text(key).kitFont(.mono) }
        }
        .foregroundStyle(!isEnabled ? theme.text3 : isOver ? theme.text : theme.text2)
      }
      .kitFont(.body)
      .foregroundStyle(!isEnabled ? theme.text3 : isDestructive ? theme.redText : theme.text)
      .padding(.horizontal, metrics.space2)
      .frame(height: metrics.menuRow)
      .background(isOver ? theme.selected : .clear, in: .rect(cornerRadius: KitMetrics.rowRadius))
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .accessibilityAddTraits(isHighlighted ? .isSelected : [])
  }
}

/// The small word above a group of `KitMenuRow`s.
public struct KitMenuHeading: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let title: String

  public init(_ title: String) { self.title = title }

  public var body: some View {
    Text(title)
      .kitFont(.small)
      .foregroundStyle(theme.text2)
      .padding(
        EdgeInsets(
          top: metrics.scaled(6), leading: metrics.space2, bottom: 3, trailing: metrics.space2)
      )
      .accessibilityAddTraits(.isHeader)
  }
}

/// The line between groups of `KitMenuRow`s.
public struct KitMenuDivider: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  public init() {}

  public var body: some View {
    theme.line.frame(height: 1).padding(.horizontal, metrics.space2).padding(
      .vertical, metrics.space1
    )
    .accessibilityHidden(true)
  }
}

/// A message that does not take the keyboard: floating, or inside a pane or list.
public struct KitMessage<Actions: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let text: String
  private let note: String?
  private let name: String?
  private let repository: String?
  private let detail: String?
  private let mark: KitMark?
  private let isInline: Bool
  private let onDismiss: (() -> Void)?
  private let actions: Actions

  /// `note` follows the text, dimmed, and makes the text strong, also when it is empty. `name` is the worktree
  /// it is about, on a line of its own; the text then has one line too. `detail` is dimmed below, three lines at most.
  /// Without `onDismiss` there is no close button.
  public init(
    _ text: String, note: String? = nil, name: String? = nil, repository: String? = nil, detail: String? = nil,
    mark: KitMark? = nil, isInline: Bool = false,
    @ViewBuilder actions: () -> Actions = { EmptyView() }, onDismiss: (() -> Void)? = nil
  ) {
    self.text = text
    self.note = note
    self.name = name
    self.repository = repository
    self.detail = detail
    self.mark = mark
    self.isInline = isInline
    self.onDismiss = onDismiss
    self.actions = actions()
  }

  public var body: some View {
    let bar = HStack(spacing: metrics.scaled(9)) {
      if let mark { KitMarkView(mark) }
      VStack(alignment: .leading, spacing: 0) {
        Group {
          if let note {
            let strong = Text(text).fontWeight(.semibold)
            Text("\(strong) \(Text(note).foregroundStyle(theme.text2))")
          } else {
            Text(text)
          }
        }
        .lineLimit(name == nil ? nil : 1)
        .help(name == nil ? "" : text)
        if let name {
          HStack(spacing: metrics.space1) {
            if let repository { Text("\(repository) /").foregroundStyle(theme.text2).lineLimit(1) }
            KitName(name, isDimmed: true)
          }
        }
        if let detail { Text(detail).foregroundStyle(theme.text2).lineLimit(3).help(detail) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      actions
      if let onDismiss { KitToolButton(.close, label: "Dismiss", action: onDismiss) }
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(.vertical, metrics.scaled(5))
    .padding(.leading, metrics.scaled(11))
    .padding(.trailing, metrics.scaled(6))
    .frame(minHeight: metrics.scaled(34))
    if isInline {
      let shape = RoundedRectangle(cornerRadius: KitMetrics.popoverRadius)
      bar.background(theme.hover, in: shape).overlay {
        shape.strokeBorder(theme.line).allowsHitTesting(false)
      }
    } else {
      bar.kitSurface(.message)
    }
  }
}

/// What an empty list or pane says, with the next step. Fills the room it gets.
public struct KitEmptyState<Actions: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let title: String
  private let text: String?
  private let icon: KitIcon.Name?
  private let actions: Actions

  public init(
    _ title: String, text: String? = nil, icon: KitIcon.Name? = nil,
    @ViewBuilder actions: () -> Actions = { EmptyView() }
  ) {
    self.title = title
    self.text = text
    self.icon = icon
    self.actions = actions()
  }

  public var body: some View {
    VStack(spacing: metrics.scaled(6)) {
      if let icon {
        KitIcon(icon, size: 22, lineWidth: 1).foregroundStyle(theme.text2).padding(
          .bottom, metrics.space1)
      }
      Text(title).kitFont(.large, weight: .semibold)
      if let text {
        Text(text).foregroundStyle(theme.text2).frame(maxWidth: metrics.scaled(300))
      }
      HStack(spacing: metrics.space2) { actions }.padding(.top, metrics.space2)
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .multilineTextAlignment(.center)
    .padding(metrics.space5)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
