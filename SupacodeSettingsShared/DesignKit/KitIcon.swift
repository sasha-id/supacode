import SwiftUI

extension ActivityStatus {
  /// The drawings on the 16 x 16 grid.
  fileprivate nonisolated static let paths: [ActivityStatus: Path] = [
    .waiting: """
    M3.5 2.5h9A1.5 1.5 0 0114 4v5a1.5 1.5 0 01-1.5 1.5H8.3L5.5 13v-2.5h-2A1.5 1.5 0 012 9V4\
    a1.5 1.5 0 011.5-1.5zM8 4.7v2.1M8 8.5v.01
    """,
    .failed: "M5.4 2h5.2L14 5.4v5.2L10.6 14H5.4L2 10.6V5.4zM6.2 6.2l3.6 3.6M9.8 6.2L6.2 9.8",
    .finished: "M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM5.6 8.2l1.7 1.7 3.2-3.6",
    .working: "M13.5 8A5.5 5.5 0 118 2.5",
    .creating: "M2.5 5V2.5H5M11 2.5h2.5V5M13.5 11v2.5H11M5 13.5H2.5V11M8 5.5v5M5.5 8h5",
    .archiving: "M2.5 5.5h11v7.5h-11zM4 3h8M8 7.5v3.5M6.3 9.5L8 11l1.7-1.5",
    .deleting: "M3 4.5h10M6 4.5V3h4v1.5M4.2 4.5l.6 9h6.4l.6-9",
    .missing: "M2 12.5v-9h4.2l1.6 1.8H14v7.2zM6.3 7.3l3.4 3.4M9.7 7.3l-3.4 3.4",
    .idle: "M8 6a2 2 0 100 4 2 2 0 000-4z",
  ].mapValues(KitSVGPath.parse)
}

/// The mark of a state: shape and colour, still. Its word is the tooltip and the VoiceOver label.
public struct KitStatusMark: View {
  @Environment(\.kitTheme) private var theme
  private let status: ActivityStatus

  public init(_ status: ActivityStatus) { self.status = status }

  public var body: some View {
    KitGlyph(path: ActivityStatus.paths[status])
      .foregroundStyle(theme.color(for: status))
      .help(status.title)
      .accessibilityElement()
      .accessibilityAddTraits(.isImage)
      .accessibilityLabel(status.title)
  }
}

/// An icon in the drawn line. Takes the surrounding foreground style and is silent to VoiceOver: the control it sits
/// in carries the label.
public struct KitIcon: View {
  /// The raw value is the drawing on the 16 x 16 grid.
  public nonisolated enum Name: String, CaseIterable, Sendable {
    case list = "M2.5 4h.01M2.5 8h.01M2.5 12h.01M5.5 4H14M5.5 8H14M5.5 12H14"
    case bell = """
      M3.5 11.5h9c-1-1-1.3-2-1.3-4.3C11.2 4.8 10 3.3 8 3.3S4.8 4.8 4.8 7.2c0 2.3-.3 3.3-1.3 4.3zM6.8 13.5h2.4
      """
    case archive = "M2 3h12v3H2zM3 6v7h10V6M6.3 8.6h3.4"
    case gear = """
      M5.8 8a2.2 2.2 0 104.4 0a2.2 2.2 0 10-4.4 0zM8 1.8v2M8 12.2v2M1.8 8h2M12.2 8h2M3.6 3.6L5 5M11 11l1.4 1.4\
      M12.4 3.6L11 5M5 11l-1.4 1.4
      """
    case back = "M10 3.5L5.5 8l4.5 4.5"
    case forward = "M6 3.5L10.5 8 6 12.5"
    case down = "M4.5 6.5L8 10l3.5-3.5"
    case right = "M6.5 4.5L10 8l-3.5 3.5"
    case up = "M4.5 9.5L8 6l3.5 3.5"
    case updown = "M5 6.2L8 3.2l3 3M5 9.8l3 3 3-3"
    case search = "M7 2.8a4.2 4.2 0 100 8.4 4.2 4.2 0 000-8.4zM10.2 10.2l3.3 3.3"
    case plus = "M8 3v10M3 8h10"
    case close = "M4.5 4.5l7 7M11.5 4.5l-7 7"
    case check = "M3.5 8.5l3 3 6-6.5"
    case more = "M3.5 8h.01M8 8h.01M12.5 8h.01"
    case minus = "M3 8h10"
    case run = "M5 3l8 5-8 5z"
    case stop = "M4 4h8v8H4z"
    case refresh = "M13 8a5 5 0 11-1.6-3.7M13 2.5v2.8h-2.8"
    case undo = "M5.5 3L2.5 6l3 3M2.5 6H10a3.5 3.5 0 010 7H6"
    case filter = "M2.5 4h11M4.5 8h7M6.5 12h3"
    case sort = "M5 3v10M2.8 10.8L5 13l2.2-2.2M11 13V3M8.8 5.2L11 3l2.2 2.2"
    case files = "M2 3.5h12v9H2zM10 3.5v9"
    case sidebar = "M2 3.5h12v9H2zM6 3.5v9"
    case folder = "M2 12.5v-9h4.2l1.6 1.8H14v7.2z"
    case file = "M4 2h5l3 3v9H4zM9 2v3h3"
    case diff = "M4 2h5l3 3v9H4zM8 5.5v4M6 7.5h4M6 11.5h4"
    case branch = """
      M4.5 5.8v4.4M11.5 5.8c0 3-7 1.6-7 4.4M2.9 4a1.6 1.6 0 103.2 0a1.6 1.6 0 10-3.2 0zM9.9 4\
      a1.6 1.6 0 103.2 0a1.6 1.6 0 10-3.2 0zM2.9 12a1.6 1.6 0 103.2 0a1.6 1.6 0 10-3.2 0z
      """
    case pull = """
      M4.5 5.8v4.4M11.5 10.2V6.5c0-1.6-1-2.5-3-2.5M10 2.4L8.3 4 10 5.7M2.9 4a1.6 1.6 0 103.2 0\
      a1.6 1.6 0 10-3.2 0zM2.9 12a1.6 1.6 0 103.2 0a1.6 1.6 0 10-3.2 0zM9.9 12a1.6 1.6 0 103.2 0\
      a1.6 1.6 0 10-3.2 0z
      """
    case merge = """
      M4.5 5.8v4.4M4.5 6c0 2.5 2 3.5 5.3 3.5M2.9 4a1.6 1.6 0 103.2 0a1.6 1.6 0 10-3.2 0zM2.9 12\
      a1.6 1.6 0 103.2 0a1.6 1.6 0 10-3.2 0zM9.9 9.5a1.6 1.6 0 103.2 0a1.6 1.6 0 10-3.2 0z
      """
    case terminal = "M2 3h12v10H2zM4.5 6l2 2-2 2M8.5 10h3"
    case splitRight = "M2 3h12v10H2zM8 3v10"
    case splitDown = "M2 3h12v10H2zM2 8h12"
    case zoom = "M9.5 2.5h4v4M6.5 13.5h-4v-4M13.5 2.5L9 7M2.5 13.5L7 9"
    case window = "M2 3h12v10H2zM2 6h12"
    case detach = "M6.5 4.5H2.5v9h9V9.5M9 2.5h4.5V7M13.5 2.5L7.5 8.5"
    case trash = "M3 4.5h10M6 4.5V3h4v1.5M4.2 4.5l.6 9h6.4l.6-9"
    case copy = "M6 6h7.5v7.5H6zM10 6V2.5H2.5V10H6"
    case link = """
      M7 9.5a2.5 2.5 0 003.5 0l2-2A2.5 2.5 0 009 4l-.8.8M9 6.5a2.5 2.5 0 00-3.5 0l-2 2A2.5 2.5 0 007 12l.8-.8
      """
    case edit = "M3 13l.6-2.6L11 3l2 2-7.4 7.4zM9.5 4.5l2 2"
    case pin = "M5.5 2.5h5L10 7l2 2.5H4L6 7zM8 9.5v4"
    case eye = """
      M1.8 8C3.2 5.5 5.4 4 8 4s4.8 1.5 6.2 4c-1.4 2.5-3.6 4-6.2 4s-4.8-1.5-6.2-4zM6.2 8a1.8 1.8 0 103.6 0\
      a1.8 1.8 0 10-3.6 0z
      """
    case warning = "M8 2.5l6 10.5H2zM8 6.5v3M8 11.2v.01"
    case info = "M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM8 7.5V11M8 5.2v.01"
    case question =
      "M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM6.3 6.5c0-2.2 3.4-2.2 3.4 0C9.7 8 8 7.9 8 9.3M8 11.3v.01"
    case lock = "M4 7.5h8v6H4zM5.7 7.5V5.3a2.3 2.3 0 014.6 0v2.2"
    case remote = "M2.5 3h11v4h-11zM2.5 9h11v4h-11zM5 5h.01M5 11h.01"
    case cloud = "M4.8 12.5a2.8 2.8 0 01-.3-5.6 3.7 3.7 0 017.1-.4 3 3 0 01-.4 6z"
    case offline = "M2.5 3h11v4h-11zM2.5 9h11v4h-11zM2 14L14 2"
    case agent =
      "M3 5.5h10v7H3zM8 5.5V3M6 9v.01M10 9v.01M7.3 2.3a0.7 0.7 0 101.4 0a0.7 0.7 0 10-1.4 0z"
    case keyboard = "M1.5 4h13v8h-13zM5 10h6M4 6.5h.01M6.7 6.5h.01M9.3 6.5h.01M12 6.5h.01"
    case bolt = "M9 2L4 9h3.5L7 14l5-7H8.5z"
    case tag = "M2.5 2.5h5L14 9l-5 5-6.5-6.5zM5.2 5.2v.01"
    case clock = "M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM8 5v3.2l2 1.3"
    case sound = "M3 6.2v3.6h2.2L8.5 12.5v-9L5.2 6.2zM10.8 6a3 3 0 010 4"
    case mute = "M3 6.2v3.6h2.2L8.5 12.5v-9L5.2 6.2zM10.8 6.5l3 3M13.8 6.5l-3 3"
    case palette = """
      M8 2.5a5.5 5.5 0 100 11c1.2 0 1.2-1 .8-1.7-.5-1 .1-1.8 1.1-1.8h1.6c1.2 0 2-.9 2-2.2\
      C13.5 4.7 11 2.5 8 2.5zM5.2 7.5v.01M7 5.2v.01M10 5.4v.01
      """
    case external = "M7 3.5H3v9.5h9.5V9M9.5 2.5h4V6.5M13.5 2.5L8 8"
    case hammer = "M3 5.5l3-3 4 1.5 1.5 1.5-2 2L8 6M7.5 6.5L2.8 12l1.3 1.3L9 8.3"
    case download = "M8 2.5V10M5 7.3L8 10.3l3-3M2.5 13.2h11"

    fileprivate static let paths = Dictionary(
      uniqueKeysWithValues: allCases.map { ($0, KitSVGPath.parse($0.rawValue)) })
  }

  private let name: Name
  private let size: CGFloat
  private let lineWidth: CGFloat

  /// `size` and `lineWidth` are the drawn ones; they grow with the text size.
  public init(_ name: Name, size: CGFloat = 14, lineWidth: CGFloat = 1.2) {
    self.name = name
    self.size = size
    self.lineWidth = lineWidth
  }

  public var body: some View {
    KitGlyph(path: Name.paths[name], size: size, lineWidth: name == .more ? 2 : lineWidth)
      .accessibilityHidden(true)
  }

  private static var images: [Name: NSImage] = [:]

  /// The same drawing as a template image, for `NSMenuItem`. SwiftUI menus use `Label(_:kitIcon:)`.
  public static func image(_ name: Name) -> NSImage {
    if let image = images[name] { return image }
    let path = Name.paths[name]?.cgPath
    let image = KitTemplateImage(size: NSSize(width: 16, height: 16), flipped: true) { _ in
      guard let path, let context = NSGraphicsContext.current?.cgContext else { return false }
      context.addPath(path)
      context.setLineWidth(name == .more ? 2 : 1.2)
      context.setLineCap(.round)
      context.setLineJoin(.round)
      context.strokePath()
      return true
    }
    images[name] = image
    return image
  }
}

/// Always a template. Below a `tint`, SwiftUI gives a menu a copy that is none; that colours symbols, but leaves any
/// other image black.
private nonisolated final class KitTemplateImage: NSImage, @unchecked Sendable {
  override var isTemplate: Bool {
    get { true }
    set {}
  }
}

extension Label where Title == Text, Icon == Image {
  /// An entry of a native menu with an icon of the kit.
  public init(_ title: String, kitIcon name: KitIcon.Name) {
    self.init {
      Text(title)
    } icon: {
      Image(nsImage: KitIcon.image(name))
    }
  }
}

/// Draws a parsed path of the 16 x 16 grid with a round line.
struct KitGlyph: View {
  @Environment(\.kitMetrics) private var metrics
  let path: Path?
  var size: CGFloat = 14
  var lineWidth: CGFloat = 1.2

  var body: some View {
    let side = metrics.scaled(size)
    Outline(path: path ?? Path())
      .stroke(
        style: StrokeStyle(lineWidth: lineWidth * side / 16, lineCap: .round, lineJoin: .round)
      )
      .frame(width: side, height: side)
  }

  private struct Outline: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
      path.applying(CGAffineTransform(scaleX: rect.width / 16, y: rect.height / 16))
    }
  }
}
