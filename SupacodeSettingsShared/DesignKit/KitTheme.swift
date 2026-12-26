import AppKit
import SwiftUI

/// Every colour a screen may use. Greys are mixed from the terminal's background and text, hues are system colours
/// pulled toward gray (and toward black on a light ground), like `GitStatusPalette`.
///
/// All mixing happens in `init`, so a view body only reads finished colours. Build one per theme change and publish it
/// at the window root with `kitTheme(_:)`.
public nonisolated final class KitTheme: Equatable, Sendable {
  private let background: Color.Resolved
  private let foreground: Color.Resolved
  /// True when the terminal's background is dark. The hues follow it, not the system appearance.
  public let isDark: Bool

  // Grounds, from the back to the front.
  /// The window behind the panes: sidebar, toolbar, sticky headings.
  public let frame: Color
  /// The terminal's own background: panes, inspector, settings page.
  public let terminal: Color
  /// Menus, popovers, dialogs and floating messages.
  public let raised: Color

  // Text, from strong to weak.
  public let text: Color
  public let text2: Color
  public let text3: Color

  /// Separators inside a surface.
  public let line: Color
  /// Borders of a surface, and the separator between groups.
  public let line2: Color
  /// Fill under the pointer; also the ground of fields.
  public let hover: Color
  /// Fill of the selected or switched-on part; also the ground of buttons.
  public let selected: Color
  /// Fill of a button under the pointer.
  public let buttonHover: Color
  /// Fill of the primary button and of a ticked checkbox. Text on it is `terminal`.
  public let strong: Color
  /// Fill of a switch that is on.
  public let switchOn: Color
  /// Lies over the window behind a dialog.
  public let shade: Color
  /// Shadow under things on top.
  public let shadow: Color

  public let green: Color
  public let yellow: Color
  public let orange: Color
  public let red: Color
  public let teal: Color
  public let blue: Color
  public let purple: Color
  public let gray: Color

  // Coloured words, readable at text size.
  public let greenText: Color
  public let yellowText: Color
  public let redText: Color
  public let blueText: Color
  /// Fill and label of a destructive button.
  public let dangerFill: Color
  public let dangerText: Color

  let idle: Color

  /// The one entry point for the app: the terminal's background and text colour. A pair too close to read gives way to
  /// the system's.
  public init(background: NSColor, foreground: NSColor) {
    var environment = EnvironmentValues()
    var ground = Color(nsColor: background.usingColorSpace(.sRGB) ?? .black)
    var ink = Color(nsColor: foreground.usingColorSpace(.sRGB) ?? .white)
    var groundResolved = ground.resolve(in: environment)
    var inkResolved = ink.resolve(in: environment)
    let luminance =
      0.299 * groundResolved.red + 0.587 * groundResolved.green + 0.114 * groundResolved.blue
    let isDark = luminance <= 0.5
    environment.colorScheme = isDark ? .dark : .light
    if Self.contrast(groundResolved, inkResolved) < 3 {
      ground = Color(nsColor: .textBackgroundColor)
      ink = Color(nsColor: .textColor)
      groundResolved = ground.resolve(in: environment)
      inkResolved = ink.resolve(in: environment)
      ground = Color(groundResolved)
      ink = Color(inkResolved)
    }

    func mix(
      _ base: Color, _ other: Color, _ share: Double, in space: Gradient.ColorSpace = .perceptual
    ) -> Color {
      Color(base.mix(with: other, by: share, in: space).resolve(in: environment))
    }
    func grey(_ share: Double) -> Color { mix(ground, ink, share) }
    func hue(_ color: Color, gray share: Double) -> Color {
      mix(mix(color, .gray, share), .black, isDark ? 0 : 0.25)
    }

    self.background = groundResolved
    self.foreground = inkResolved
    self.isDark = isDark

    frame =
      isDark
      ? mix(ground, .black, 0.22, in: .device)
      : mix(
        ground, Color(.sRGB, red: 0x1b / 255, green: 0x1b / 255, blue: 0x4a / 255), 0.06,
        in: .device)
    terminal = ground
    raised = isDark ? grey(0.05) : ground
    text = ink
    text2 = grey(isDark ? 0.73 : 0.76)
    text3 = grey(0.52)
    idle = grey(0.62)
    line = grey(0.15)
    line2 = grey(0.32)
    hover = ink.opacity(0.05)
    selected = ink.opacity(0.09)
    buttonHover = ink.opacity(0.16)
    strong = grey(0.84)
    switchOn = grey(0.72)
    shade = frame.opacity(0.55)
    shadow = .black.opacity(isDark ? 0.35 : 0.16)

    green = hue(.green, gray: 0.5)
    yellow = hue(.yellow, gray: 0.55)
    orange = hue(.orange, gray: 0.5)
    red = hue(.red, gray: 0.4)
    teal = hue(.teal, gray: 0.5)
    blue = hue(.blue, gray: 0.5)
    purple = hue(.purple, gray: 0.45)
    gray = hue(.gray, gray: 0)

    greenText = mix(green, ink, 0.4)
    yellowText = mix(yellow, ink, 0.3)
    redText = mix(red, ink, 0.28)
    blueText = mix(blue, ink, 0.35)
    dangerFill = red.opacity(0.18)
    dangerText = mix(red, ink, 0.38)
  }

  public static func == (lhs: KitTheme, rhs: KitTheme) -> Bool {
    lhs.background == rhs.background && lhs.foreground == rhs.foreground
  }

  /// The contrast ratio of WCAG, from 1 to 21.
  private static func contrast(_ first: Color.Resolved, _ second: Color.Resolved) -> Float {
    func light(_ color: Color.Resolved) -> Float {
      0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue + 0.05
    }
    return max(light(first), light(second)) / min(light(first), light(second))
  }

  /// Used while no terminal theme is known.
  public static func system(_ scheme: ColorScheme) -> KitTheme {
    scheme == .dark ? systemDark : systemLight
  }

  private static let systemDark = system(.darkAqua)
  private static let systemLight = system(.aqua)

  private static func system(_ name: NSAppearance.Name) -> KitTheme {
    var theme: KitTheme?
    NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
      theme = KitTheme(background: .textBackgroundColor, foreground: .textColor)
    }
    return theme ?? KitTheme(background: .black, foreground: .white)
  }

  public func color(for status: ActivityStatus) -> Color {
    switch status {
    case .waiting: orange
    case .failed: red
    case .finished: blue
    case .missing: yellow
    case .idle: idle
    case .working, .creating, .archiving, .deleting: gray
    }
  }

  /// The muted hue of a repository or worktree colour; a colour the person picked themselves stays as picked.
  public func color(for color: RepositoryColor?) -> Color {
    switch color {
    case .red: red
    case .orange: orange
    case .yellow: yellow
    case .green: green
    case .teal: teal
    case .blue: blue
    case .purple: purple
    case .custom: color?.color ?? gray
    case nil: gray
    }
  }
}

extension EnvironmentValues {
  @Entry private var publishedKitTheme: KitTheme?

  /// The colours of this window. Follows the system appearance until a terminal theme is published.
  public var kitTheme: KitTheme {
    get { publishedKitTheme ?? .system(colorScheme) }
    set { publishedKitTheme = newValue }
  }
}

extension View {
  /// Publishes the colours at a window root and makes them the default text colour and tint.
  /// `nil` means no terminal theme is known.
  @ViewBuilder
  public func kitTheme(_ theme: KitTheme?) -> some View {
    modifier(KitThemeModifier(theme: theme))
  }
}

private struct KitThemeModifier: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme
  let theme: KitTheme?

  func body(content: Content) -> some View {
    let theme = theme ?? .system(colorScheme)
    content
      .environment(\.kitTheme, theme)
      .foregroundStyle(theme.text)
      .tint(theme.text2)
  }
}
