import SwiftUI

/// One button of a `KitDialog`. Its kind decides its key:
///
/// - `confirm` is what Return does; where it stops running work it takes Cmd-Return instead.
/// - `destructive` never answers to Return, only to Cmd-Return, or to no key at all.
/// - `cancel` answers to Esc, and also to Return where staying is the safe answer (quitting).
/// - `other` has no key.
public struct KitDialogAction: Identifiable {
  public nonisolated enum Side: Sendable {
    case leading
    case trailing
  }

  public nonisolated enum ConfirmKey: Sendable {
    case returnKey
    case commandReturn
    /// For a dialog a link opened, so that typing cannot start anything.
    case none
  }

  public let id: String
  public let title: String
  public let kind: KitButtonKind
  public let side: Side
  public let isDisabled: Bool
  /// The first one is written on the button.
  public let shortcuts: [KeyboardShortcut]
  let action: () -> Void

  private init(
    _ title: String, kind: KitButtonKind, side: Side, isDisabled: Bool,
    shortcuts: [KeyboardShortcut],
    action: @escaping () -> Void
  ) {
    id = title
    self.title = title
    self.kind = kind
    self.side = side
    self.isDisabled = isDisabled
    self.shortcuts = shortcuts
    self.action = action
  }

  public static func confirm(
    _ title: String, key: ConfirmKey = .returnKey, isDisabled: Bool = false,
    action: @escaping () -> Void
  ) -> KitDialogAction {
    let shortcuts: [KeyboardShortcut] =
      switch key {
      case .returnKey: [returnKey]
      case .commandReturn: [commandReturn]
      case .none: []
      }
    return KitDialogAction(
      title, kind: .primary, side: .trailing, isDisabled: isDisabled, shortcuts: shortcuts,
      action: action)
  }

  /// `hasKey` is false beside a safer default ("Quit and Stop All Agents") and in a dialog a link opened.
  public static func destructive(
    _ title: String, hasKey: Bool = true, side: Side = .trailing, isDisabled: Bool = false,
    action: @escaping () -> Void
  ) -> KitDialogAction {
    KitDialogAction(
      title, kind: .destructive, side: side, isDisabled: isDisabled,
      shortcuts: hasKey ? [commandReturn] : [],
      action: action)
  }

  public static func cancel(
    _ title: String = "Cancel", isDefault: Bool = false, action: @escaping () -> Void
  ) -> KitDialogAction {
    KitDialogAction(
      title, kind: isDefault ? .primary : .regular, side: .trailing, isDisabled: false,
      shortcuts: isDefault ? [returnKey, escape] : [escape], action: action)
  }

  /// A safer way out ("Archive Instead"), or another step. `isPlain` is for a link to settings.
  public static func other(
    _ title: String, side: Side = .leading, isPlain: Bool = false, isDisabled: Bool = false,
    action: @escaping () -> Void
  ) -> KitDialogAction {
    KitDialogAction(
      title, kind: isPlain ? .plain : .regular, side: side, isDisabled: isDisabled, shortcuts: [],
      action: action)
  }

  private static let returnKey = KeyboardShortcut(.return, modifiers: [])
  private static let commandReturn = KeyboardShortcut(.return, modifiers: .command)
  private static let escape = KeyboardShortcut(.escape, modifiers: [])
}

/// The content of a native sheet: title, text, what the caller adds, buttons. Present it with `.sheet`, which brings
/// focus, VoiceOver and the window's own shadow.
public struct KitDialog<Content: View, Accessory: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let title: String
  private let text: String?
  private let width: CGFloat
  private let actions: [KitDialogAction]
  private let content: Content
  private let accessory: Accessory

  /// `accessory` stands at the left of the buttons: a checkbox, or what is going on. Width is 420, or 460 with facts.
  public init(
    _ title: String, text: String? = nil, width: CGFloat = 420, actions: [KitDialogAction],
    @ViewBuilder content: () -> Content = { EmptyView() },
    @ViewBuilder accessory: () -> Accessory = { EmptyView() }
  ) {
    self.title = title
    self.text = text
    self.width = width
    self.actions = actions
    self.content = content()
    self.accessory = accessory()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: metrics.scaled(14)) {
      Text(title).kitFont(.title).fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      if let text {
        Text(text).kitFont(.large).foregroundStyle(theme.text2).fixedSize(
          horizontal: false, vertical: true)
      }
      content
      HStack(spacing: metrics.space2) {
        accessory
        buttons(on: .leading)
        Spacer(minLength: 0)
        buttons(on: .trailing)
      }
      .padding(.top, metrics.space1)
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(metrics.scaled(20))
    .frame(width: metrics.scaled(width), alignment: .leading)
    .presentationBackground(theme.raised)
  }

  private func buttons(on side: KitDialogAction.Side) -> some View {
    ForEach(actions.filter { $0.side == side }) { item in
      KitButton(
        item.title, kind: item.kind, key: item.shortcuts.first?.kitHint, action: item.action
      )
      .keyboardShortcut(item.shortcuts.first)
      .background {
        // A button takes one shortcut, so a further one sits on an unseen twin.
        ForEach(item.shortcuts.dropFirst(), id: \.self) { shortcut in
          Button("", action: item.action).keyboardShortcut(shortcut).opacity(0).accessibilityHidden(
            true)
        }
      }
      .disabled(item.isDisabled)
    }
  }
}

/// One thing a dialog names: what is lost, or who is stopped.
public nonisolated struct KitFact: Equatable, Identifiable, Sendable {
  public let mark: KitMark
  public let title: String
  public let detail: String?
  /// File names and paths.
  public let isMonospaced: Bool
  public var id: String { title }

  public init(_ title: String, mark: KitMark, detail: String? = nil, isMonospaced: Bool = false) {
    self.title = title
    self.mark = mark
    self.detail = detail
    self.isMonospaced = isMonospaced
  }
}

/// Facts below each other, with lines between them.
public struct KitFactList: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let facts: [KitFact]

  public init(_ facts: [KitFact]) { self.facts = facts }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(facts) { fact in
        theme.line.frame(height: 1)
        HStack(alignment: .top, spacing: metrics.space2) {
          KitMarkView(fact.mark)
          VStack(alignment: .leading, spacing: 2) {
            Text(fact.title)
            if let detail = fact.detail {
              Text(detail).kitFont(fact.isMonospaced ? .mono : .body).foregroundStyle(theme.text2)
            }
          }
          .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, metrics.space2)
        .accessibilityElement(children: .combine)
      }
      theme.line.frame(height: 1)
    }
    .kitFont(.body)
  }
}

/// Labels at the right, fields at the left. Holds `KitFormRow` and `KitFormNote`.
public struct KitForm<Content: View>: View {
  @Environment(\.kitMetrics) private var metrics
  private let content: Content

  public init(@ViewBuilder content: () -> Content) { self.content = content() }

  public var body: some View {
    Grid(
      alignment: .leading, horizontalSpacing: metrics.space3, verticalSpacing: metrics.scaled(10)
    ) { content }
  }
}

public struct KitFormRow<Control: View>: View {
  @Environment(\.kitTheme) private var theme
  private let label: String
  private let control: Control

  public init(_ label: String, @ViewBuilder control: () -> Control) {
    self.label = label
    self.control = control()
  }

  public var body: some View {
    GridRow {
      Text(label).kitFont(.body).foregroundStyle(theme.text2).gridColumnAlignment(.trailing)
      control.accessibilityLabel(label)
    }
  }
}

/// What stands under a field: a path, a hint, or what is wrong and how to mend it.
public struct KitFormNote: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let text: String?
  private let error: String?
  private let isMonospaced: Bool

  public init(_ text: String, isMonospaced: Bool = false) {
    self.text = text
    self.isMonospaced = isMonospaced
    error = nil
  }

  public init(error: String, fix: String? = nil) {
    self.error = error
    text = fix
    isMonospaced = false
  }

  public var body: some View {
    GridRow {
      // A cell that can grow would take half of the width from the fields.
      Color.clear.frame(width: 0, height: 0)
      VStack(alignment: .leading, spacing: 0) {
        if let error { Text(error).foregroundStyle(theme.redText) }
        if let text {
          Text(text).kitFont(isMonospaced ? .mono : .body).foregroundStyle(theme.text2)
        }
      }
      .kitFont(.body)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, -metrics.scaled(5))
    }
  }
}
