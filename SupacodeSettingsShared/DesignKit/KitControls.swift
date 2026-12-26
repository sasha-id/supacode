import SwiftUI

public nonisolated enum KitButtonKind: Sendable {
  case regular
  /// The one button Return presses, or the main step of an empty state.
  case primary
  case destructive
  /// Words only, such as a link to settings.
  case plain
}

extension KeyboardShortcut {
  /// The key as the drawings write it: ⌃⌥⇧⌘ in the system's order, and "Esc" as a word.
  public var kitHint: String {
    var hint = ""
    if modifiers.contains(.control) { hint += "⌃" }
    if modifiers.contains(.option) { hint += "⌥" }
    if modifiers.contains(.shift) { hint += "⇧" }
    if modifiers.contains(.command) { hint += "⌘" }
    return hint + (key == .escape ? "Esc" : key.display)
  }
}

/// A key hint beside a word.
public struct KitKeyHint: View {
  @Environment(\.kitTheme) private var theme
  private let key: String

  public init(_ key: String) { self.key = key }

  public var body: some View {
    Self.text(key).kitFont(.mono).foregroundStyle(theme.text2).lineLimit(1).fixedSize()
  }

  /// The font draws ⇧ and ⌘ as wide as their place, so without more room they touch.
  static func text(_ key: String) -> Text { Text(key).tracking(1) }
}

/// A button with words, an optional icon and a key hint. `key` is only shown, also in the tooltip: the menu bar or
/// `KitDialog` owns the shortcut itself.
public struct KitButton: View {
  private let title: String
  private let kind: KitButtonKind
  private let icon: KitIcon.Name?
  private let key: String?
  private let help: String?
  private let action: () -> Void

  public init(
    _ title: String, kind: KitButtonKind = .regular, icon: KitIcon.Name? = nil, key: String? = nil,
    help: String? = nil, action: @escaping () -> Void
  ) {
    self.title = title
    self.kind = kind
    self.icon = icon
    self.key = key
    self.help = help
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      if let icon { KitIcon(icon) }
      Text(title)
      if let key { KitKeyHint.text(key).kitFont(.mono).opacity(0.75).accessibilityHidden(true) }
    }
    .buttonStyle(KitButtonStyle(kind))
    .help((help ?? title) + (key.map { " (\($0))" } ?? ""))
  }
}

/// The look of `KitButton`, for buttons with another label.
public struct KitButtonStyle: ButtonStyle {
  private let kind: KitButtonKind

  public init(_ kind: KitButtonKind = .regular) { self.kind = kind }

  public func makeBody(configuration: Configuration) -> some View {
    KitButtonBody(kind: kind, configuration: configuration)
  }
}

private struct KitButtonBody: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false
  let kind: KitButtonKind
  let configuration: ButtonStyle.Configuration

  var body: some View {
    let isActive = isHovered && isEnabled
    HStack(spacing: metrics.scaled(6)) { configuration.label }
      .kitFont(.body, weight: kind == .primary ? .medium : nil)
      .lineLimit(1)
      .fixedSize()
      .foregroundStyle(label(isActive: isActive))
      .padding(.horizontal, metrics.scaled(10))
      .frame(height: metrics.control)
      .background(fill(isActive: isActive), in: .rect(cornerRadius: KitMetrics.controlRadius))
      .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
      .contentShape(.rect)
      .onHover { isHovered = $0 }
  }

  private func label(isActive: Bool) -> Color {
    switch kind {
    case .regular: theme.text
    case .primary: theme.terminal
    case .destructive: theme.dangerText
    case .plain: isActive ? theme.text : theme.text2
    }
  }

  private func fill(isActive: Bool) -> Color {
    switch kind {
    case .regular: isActive ? theme.buttonHover : theme.selected
    case .primary: theme.strong
    case .destructive: theme.dangerFill
    case .plain: isActive ? theme.hover : .clear
    }
  }
}

/// A quiet button that gets a ground under the pointer: the pull request and the counts in the toolbar.
public struct KitChipButtonStyle: ButtonStyle {
  private let isOn: Bool
  private let height: CGFloat
  private let padding: CGFloat
  private let radius: CGFloat

  public init(isOn: Bool = false) {
    self.init(isOn: isOn, height: 24, padding: 8, radius: KitMetrics.controlRadius)
  }

  init(isOn: Bool, height: CGFloat, padding: CGFloat, radius: CGFloat) {
    self.isOn = isOn
    self.height = height
    self.padding = padding
    self.radius = radius
  }

  public func makeBody(configuration: Configuration) -> some View {
    KitChipBody(
      isOn: isOn, height: height, padding: padding, radius: radius, configuration: configuration)
  }
}

private struct KitChipBody: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false
  let isOn: Bool
  let height: CGFloat
  let padding: CGFloat
  let radius: CGFloat
  let configuration: ButtonStyle.Configuration

  var body: some View {
    let isActive = isHovered && isEnabled
    HStack(spacing: metrics.scaled(7)) { configuration.label }
      .kitFont(.body)
      .foregroundStyle(isOn || isActive ? theme.text : theme.text2)
      .padding(.horizontal, metrics.scaled(padding))
      .frame(height: metrics.scaled(height))
      .background(
        isOn ? theme.selected : isActive ? theme.hover : .clear, in: .rect(cornerRadius: radius)
      )
      .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
      .contentShape(.rect)
      .onHover { isHovered = $0 }
  }
}

/// A button with an icon alone, or an icon and a number. `label` is the tooltip and the VoiceOver label.
public struct KitToolButton: View {
  @Environment(\.kitMetrics) private var metrics
  private let mark: KitMark
  private let label: String
  private let key: String?
  private let count: Int?
  private let isOn: Bool
  private let action: () -> Void

  /// `count` nil or zero shows no number.
  public init(
    _ icon: KitIcon.Name, label: String, key: String? = nil, count: Int? = nil, isOn: Bool = false,
    action: @escaping () -> Void
  ) {
    self.init(mark: .icon(icon), label: label, key: key, count: count, isOn: isOn, action: action)
  }

  /// With a state instead of an icon.
  public init(
    status: ActivityStatus, label: String, key: String? = nil, count: Int? = nil, isOn: Bool = false,
    action: @escaping () -> Void
  ) {
    self.init(
      mark: .status(status), label: label, key: key, count: count, isOn: isOn, action: action)
  }

  private init(
    mark: KitMark, label: String, key: String?, count: Int?, isOn: Bool,
    action: @escaping () -> Void
  ) {
    self.mark = mark
    self.label = label
    self.key = key
    self.count = count == 0 ? nil : count
    self.isOn = isOn
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      HStack(spacing: metrics.scaled(5)) {
        switch mark {
        case .icon(let name): KitIcon(name)
        default: KitMarkView(mark)
        }
        if let count { Text(count, format: .number.grouping(.never)).kitFont(.mono) }
      }
      .padding(.horizontal, metrics.scaled(count == nil ? 0 : 6))
      .frame(minWidth: metrics.toolWidth)
    }
    .buttonStyle(
      KitChipButtonStyle(isOn: isOn, height: 24, padding: 0, radius: KitMetrics.controlRadius)
    )
    .help(label + (key.map { " (\($0))" } ?? ""))
    .accessibilityLabel(label)
    .accessibilityValue(count.map(String.init) ?? "")
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}

/// A `KitToolButton` that opens a native menu. `label` is what VoiceOver reads, and the tooltip without `help`.
public struct KitToolMenu<Items: View>: View {
  @Environment(\.kitMetrics) private var metrics
  private let icon: KitIcon.Name
  private let label: String
  private let help: String?
  private let items: Items

  public init(_ icon: KitIcon.Name, label: String, help: String? = nil, @ViewBuilder items: () -> Items) {
    self.icon = icon
    self.label = label
    self.help = help
    self.items = items()
  }

  public var body: some View {
    Menu {
      items
    } label: {
      KitIcon(icon).frame(width: metrics.toolWidth)
    }
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .buttonStyle(KitChipButtonStyle(isOn: false, height: 24, padding: 0, radius: KitMetrics.controlRadius))
    .fixedSize()
    .help(help ?? label)
    .accessibilityLabel(label)
  }
}

public nonisolated enum KitFieldSize: Sendable {
  /// Inside a list row, to rename in place.
  case row
  case regular
  /// The command palette and the worktree switcher.
  case large

  var height: CGFloat {
    switch self {
    case .row: 20
    case .regular: 26
    case .large: 32
    }
  }
}

/// A native text field on the kit's ground.
public struct KitTextField<End: View>: View {
  @Environment(\.kitTheme) private var theme
  @FocusState private var isFocused: Bool
  private let placeholder: String
  @Binding private var text: String
  private let icon: KitIcon.Name?
  private let isWrong: Bool
  private let size: KitFieldSize
  private let end: End

  /// `end` holds a key hint or a small button. Focus it from outside with `.focused(_:)`.
  public init(
    _ placeholder: String, text: Binding<String>, icon: KitIcon.Name? = nil, isWrong: Bool = false,
    size: KitFieldSize = .regular, @ViewBuilder end: () -> End = { EmptyView() }
  ) {
    self.placeholder = placeholder
    _text = text
    self.icon = icon
    self.isWrong = isWrong
    self.size = size
    self.end = end()
  }

  public var body: some View {
    HStack(spacing: 7) {
      if let icon { KitIcon(icon).foregroundStyle(theme.text2) }
      // The field draws a prompt in its own text colour, so the placeholder is a view of its own.
      TextField(placeholder, text: $text, prompt: Text(verbatim: ""))
        .textFieldStyle(.plain)
        .focused($isFocused)
        .background(alignment: .leading) {
          if text.isEmpty {
            Text(placeholder).foregroundStyle(theme.text2).lineLimit(1).accessibilityHidden(true)
          }
        }
      end
    }
    .kitField(isFocused: isFocused, isWrong: isWrong, size: size)
  }
}

/// A text field to search or filter with; shows its key while empty and a button to clear it while not.
public struct KitSearchField: View {
  @Environment(\.kitTheme) private var theme
  private let placeholder: String
  @Binding private var text: String
  private let key: String?
  private let size: KitFieldSize

  public init(_ placeholder: String, text: Binding<String>, key: String? = nil, size: KitFieldSize = .regular) {
    self.size = size
    self.placeholder = placeholder
    _text = text
    self.key = key
  }

  public var body: some View {
    KitTextField(placeholder, text: $text, icon: .search, size: size) {
      if text.isEmpty {
        if let key { KitKeyHint(key) }
      } else {
        Button {
          text = ""
        } label: {
          KitIcon(.close, size: 11).foregroundStyle(theme.text2).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Clear")
        .accessibilityLabel("Clear")
      }
    }
  }
}

private struct KitFieldGround: ViewModifier {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let isFocused: Bool
  let isWrong: Bool
  let size: KitFieldSize

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: KitMetrics.controlRadius)
    content
      .kitFont(size == .large ? .large : .body)
      .foregroundStyle(theme.text)
      .padding(.horizontal, metrics.scaled(size == .row ? 5 : size == .large ? 10 : 8))
      .frame(minHeight: metrics.scaled(size.height))
      .background(theme.hover, in: shape)
      .overlay {
        shape.strokeBorder(isWrong ? theme.red : isFocused ? theme.text2 : theme.line)
          .allowsHitTesting(false)
      }
  }
}

extension View {
  /// The ground of a field, for something that only looks like one ("Go to worktree") or holds more than one line.
  public func kitField(
    isFocused: Bool = false, isWrong: Bool = false, size: KitFieldSize = .regular
  ) -> some View {
    modifier(KitFieldGround(isFocused: isFocused, isWrong: isWrong, size: size))
  }
}

/// A button that shows a value and opens a native menu.
public struct KitPopup<Items: View>: View {
  @Environment(\.kitTheme) private var theme
  private let label: String
  private let value: String
  private let items: Items

  /// `label` says what is chosen; it is read out and not drawn.
  public init(_ label: String, value: String, @ViewBuilder items: () -> Items) {
    self.label = label
    self.value = value
    self.items = items()
  }

  public var body: some View {
    Menu {
      items
    } label: {
      Text(value)
      KitIcon(.updown, size: 11).foregroundStyle(theme.text2)
    }
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .buttonStyle(KitButtonStyle())
    .accessibilityLabel(label)
    .accessibilityValue(value)
  }
}

/// A `KitPopup` that picks one of a few values.
public struct KitPicker<Value: Hashable>: View {
  private let label: String
  @Binding private var selection: Value
  private let options: [Value]
  private let title: (Value) -> String

  public init(
    _ label: String, selection: Binding<Value>, options: [Value], title: @escaping (Value) -> String
  ) {
    self.label = label
    _selection = selection
    self.options = options
    self.title = title
  }

  public var body: some View {
    KitPopup(label, value: title(selection)) {
      Picker(label, selection: $selection) {
        ForEach(options, id: \.self) { Text(title($0)).tag($0) }
      }
      .pickerStyle(.inline)
      .labelsHidden()
    }
  }
}

/// Two to four choices side by side.
public struct KitSegmented<Value: Hashable>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let label: String
  @Binding private var selection: Value
  private let options: [Value]
  private let title: (Value) -> String

  /// `label` is read out and not drawn.
  public init(
    _ label: String, selection: Binding<Value>, options: [Value], title: @escaping (Value) -> String
  ) {
    self.label = label
    _selection = selection
    self.options = options
    self.title = title
  }

  public var body: some View {
    HStack(spacing: 1) {
      ForEach(options, id: \.self) { option in
        let isOn = option == selection
        Button {
          selection = option
        } label: {
          Text(title(option))
            .kitFont(.body)
            .lineLimit(1)
            .foregroundStyle(isOn ? theme.text : theme.text2)
            .padding(.horizontal, metrics.scaled(9))
            .frame(maxHeight: .infinity)
            .background(
              isOn ? theme.selected : .clear, in: .rect(cornerRadius: KitMetrics.rowRadius)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(2)
    .frame(height: metrics.control)
    .background(theme.hover, in: .rect(cornerRadius: KitMetrics.controlRadius))
    .fixedSize()
    .accessibilityRepresentation {
      Picker(label, selection: $selection) {
        ForEach(options, id: \.self) { Text(title($0)).tag($0) }
      }
      .pickerStyle(.segmented)
    }
  }
}

/// A switch. It does not draw its label, because the settings row does; the label is what VoiceOver reads.
public struct KitSwitchStyle: ToggleStyle {
  public init() {}

  public func makeBody(configuration: Configuration) -> some View {
    KitSwitchBody(isOn: configuration.isOn) { configuration.isOn.toggle() }
      .accessibilityRepresentation {
        Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
      }
  }
}

private struct KitSwitchBody: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.isEnabled) private var isEnabled
  let isOn: Bool
  let toggle: () -> Void

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: KitMetrics.controlRadius)
    Button(action: toggle) {
      RoundedRectangle(cornerRadius: 2)
        .fill(isOn ? theme.terminal : theme.text2)
        .frame(width: metrics.scaled(10), height: metrics.scaled(10))
        .padding(.horizontal, metrics.scaled(3))
        .frame(
          width: metrics.scaled(28), height: metrics.scaled(16),
          alignment: isOn ? .trailing : .leading
        )
        .background(isOn ? theme.switchOn : theme.selected, in: shape)
        .overlay { if !isOn { shape.strokeBorder(theme.text3) } }
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }
}

/// A box, or a circle for one choice of several, with its label behind it.
public struct KitCheckboxStyle: ToggleStyle {
  private let isRadio: Bool

  public init(isRadio: Bool = false) { self.isRadio = isRadio }

  public func makeBody(configuration: Configuration) -> some View {
    KitCheckboxBody(isRadio: isRadio, configuration: configuration)
      .accessibilityRepresentation {
        Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
      }
  }
}

private struct KitCheckboxBody: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.isEnabled) private var isEnabled
  let isRadio: Bool
  let configuration: ToggleStyle.Configuration

  var body: some View {
    let side = metrics.icon
    let isOn = configuration.isOn
    let shape = RoundedRectangle(cornerRadius: isRadio ? side / 2 : KitMetrics.rowRadius)
    Button {
      configuration.isOn = isRadio || !isOn
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: metrics.scaled(7)) {
        ZStack {
          if isOn, isRadio {
            Circle().fill(theme.terminal).frame(width: metrics.scaled(5), height: metrics.scaled(5))
          } else if isOn {
            KitIcon(.check, size: 11, lineWidth: 1.8).foregroundStyle(theme.terminal)
          }
        }
        .frame(width: side, height: side)
        .background(isOn ? theme.strong : .clear, in: shape)
        .overlay { if !isOn { shape.strokeBorder(theme.text3) } }
        .alignmentGuide(.firstTextBaseline) { [drop = metrics.scaled(3)] in $0[.bottom] - drop }
        configuration.label.kitFont(.body).foregroundStyle(theme.text)
      }
      .opacity(isEnabled ? 1 : 0.45)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }
}

extension ToggleStyle where Self == KitSwitchStyle {
  public static var kitSwitch: KitSwitchStyle { KitSwitchStyle() }
}

extension ToggleStyle where Self == KitCheckboxStyle {
  public static var kitCheckbox: KitCheckboxStyle { KitCheckboxStyle() }
  public static var kitRadio: KitCheckboxStyle { KitCheckboxStyle(isRadio: true) }
}

/// "Advanced" with an arrow: opens and closes what the caller draws below it.
public struct KitDisclosure: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let title: String
  @Binding private var isExpanded: Bool

  public init(_ title: String, isExpanded: Binding<Bool>) {
    self.title = title
    _isExpanded = isExpanded
  }

  public var body: some View {
    Button {
      isExpanded.toggle()
    } label: {
      HStack(spacing: metrics.scaled(6)) {
        KitIcon(isExpanded ? .down : .right)
        Text(title).kitFont(.body)
      }
      .foregroundStyle(theme.text2)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .help(isExpanded ? "Hide \(title)" : "Show \(title)")
    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
  }
}
