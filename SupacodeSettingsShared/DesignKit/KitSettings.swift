import SwiftUI

/// A titled group of `KitSettingsRow`s.
public struct KitSettingsSection<Rows: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let title: String?
  private let rows: Rows

  public init(_ title: String? = nil, @ViewBuilder rows: () -> Rows) {
    self.title = title
    self.rows = rows()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let title {
        Text(title)
          .kitFont(.body, weight: .medium)
          .foregroundStyle(theme.text2)
          .padding(.bottom, metrics.space1)
          .accessibilityAddTraits(.isHeader)
      }
      rows
    }
    .padding(.top, metrics.scaled(18))
  }
}

/// One setting: label, optional note below it, control at the right.
public struct KitSettingsRow<Control: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let label: String
  private let note: String?
  private let error: String?
  private let isMarked: Bool
  private let control: Control

  /// `isMarked` is the row a search led to; `error` says below the setting what is wrong with it.
  public init(
    _ label: String, note: String? = nil, error: String? = nil, isMarked: Bool = false,
    @ViewBuilder control: () -> Control = { EmptyView() }
  ) {
    self.label = label
    self.note = note
    self.error = error
    self.isMarked = isMarked
    self.control = control()
  }

  public var body: some View {
    HStack(spacing: metrics.scaled(10)) {
      VStack(alignment: .leading, spacing: 0) {
        Text(label).kitFont(.large)
        if let note { Text(note).kitFont(.small).foregroundStyle(theme.text2) }
        if let error { Text(error).kitFont(.small).foregroundStyle(theme.redText) }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      control
    }
    .foregroundStyle(theme.text)
    .padding(.vertical, metrics.scaled(6))
    .frame(minHeight: metrics.settingsRow)
    .overlay(alignment: .top) { theme.line.frame(height: 1) }
    .background {
      if isMarked {
        RoundedRectangle(cornerRadius: KitMetrics.controlRadius).fill(theme.selected)
          .padding(.horizontal, -metrics.space3)
      }
    }
  }
}
