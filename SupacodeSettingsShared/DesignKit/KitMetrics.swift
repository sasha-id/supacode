import SwiftUI

/// Every size a screen may use. macOS does not resize text for Dynamic Type, so sizes grow with the app's own text
/// size (`appChromeTextSize`), the same one the fonts follow.
public nonisolated struct KitMetrics: Equatable, Sendable {
  public let scale: CGFloat

  public init(scale: CGFloat = 1) { self.scale = scale }

  /// A drawn size at the current text size, in whole points.
  public func scaled(_ size: CGFloat) -> CGFloat { (size * scale).rounded() }

  /// 4 points.
  public var space1: CGFloat { scaled(4) }
  /// 8 points.
  public var space2: CGFloat { scaled(8) }
  /// 12 points.
  public var space3: CGFloat { scaled(12) }
  /// 16 points.
  public var space4: CGFloat { scaled(16) }
  /// 24 points.
  public var space5: CGFloat { scaled(24) }

  public var icon: CGFloat { scaled(14) }
  public var smallIcon: CGFloat { scaled(11) }
  public var row: CGFloat { scaled(22) }
  /// A row with a second line below the name.
  public var tallRow: CGFloat { scaled(38) }
  /// A row in the settings sidebar.
  public var settingsSidebarRow: CGFloat { scaled(25) }
  /// Where a row starts below `level` headings.
  public func rowIndent(level: Int) -> CGFloat { level == 0 ? space2 : scaled(21) + scaled(14) * CGFloat(level - 1) }
  public var heading: CGFloat { scaled(25) }
  public var menuRow: CGFloat { scaled(23) }
  /// Buttons, tabs, chips and segmented controls.
  public var control: CGFloat { scaled(24) }
  public var toolWidth: CGFloat { scaled(26) }
  public var tabStrip: CGFloat { scaled(34) }
  public var toolbar: CGFloat { scaled(44) }
  public var settingsRow: CGFloat { scaled(36) }

  // Corner radii do not grow with the text.
  public static let rowRadius: CGFloat = 3
  public static let controlRadius: CGFloat = 4
  public static let panelRadius: CGFloat = 5
  public static let popoverRadius: CGFloat = 6
  public static let dialogRadius: CGFloat = 8
}

/// The type sizes of the drawings, as semantic styles that follow the app's text size.
public nonisolated enum KitFont: Sendable {
  /// 11 points: notes, second lines.
  case small
  /// 11 points, monospaced: numbers, ages, keys, paths.
  case mono
  /// 12 points: rows, tabs, buttons, menus.
  case body
  /// 13 points: dialog text, settings rows, the toolbar's title.
  case large
  /// 15 points, semibold: dialog titles.
  case title
  /// 17 points, semibold: settings page titles.
  case page

  var style: Font.TextStyle {
    switch self {
    case .small, .mono: .subheadline
    case .body: .callout
    case .large: .body
    case .title: .title3
    case .page: .title2
    }
  }

  var weight: Font.Weight? {
    switch self {
    case .title, .page: .semibold
    case .small, .mono, .body, .large: nil
    }
  }
}

extension EnvironmentValues {
  /// The sizes at the window's text size.
  public var kitMetrics: KitMetrics { KitMetrics(scale: uiChromeTextSize.scale) }
}

extension View {
  /// One of the drawn type sizes.
  public func kitFont(_ font: KitFont, weight: Font.Weight? = nil) -> some View {
    appFont(font.style, weight: weight ?? font.weight, monospaced: font == .mono)
  }
}
