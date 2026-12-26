import AppKit
import SwiftUI

/// Shortens names in the middle. A name is a prefix up to the first slash, a head that may be cut, and a tail that
/// stays because it tells the name from its neighbours.
public nonisolated enum KitNameShortener {
  public struct Short: Equatable, Sendable {
    public var prefix: String
    public var rest: String

    public init(prefix: String, rest: String) {
      self.prefix = prefix
      self.rest = rest
    }
  }

  /// How many characters at the end stay, for a name on its own: the last words, about ten characters.
  public static func tailLength(of name: String) -> Int {
    let rest = Array(split(name).rest)
    let from = max(0, rest.count - 10)
    guard from > 0 else { return rest.count }
    return rest.count - afterDash(in: rest, from: from)
  }

  /// The same for names shown together: what differs from the nearest neighbour stays too.
  /// Sorts the names, so call it when the list changes, never in a view body.
  public static func tailLengths(in names: [String]) -> [String: Int] {
    let sorted = Set(names).map { (name: $0, characters: Array($0)) }
      .sorted { $0.characters.lexicographicallyPrecedes($1.characters) }
    var shared = [Int](repeating: 0, count: sorted.count)
    // In sorted order the nearest neighbour is always the one before or after.
    for index in sorted.indices.dropFirst() {
      let common = zip(sorted[index - 1].characters, sorted[index].characters).prefix { $0 == $1 }
        .count
      shared[index - 1] = max(shared[index - 1], common)
      shared[index] = max(shared[index], common)
    }
    var lengths: [String: Int] = [:]
    for (entry, common) in zip(sorted, shared) {
      let parts = split(entry.name)
      let rest = Array(parts.rest)
      let sharedRest = common - parts.prefix.count
      let isClose = sharedRest > 10
      let wordStart =
        isClose ? (rest[..<min(sharedRest, rest.count)].lastIndex(of: "-") ?? -1) + 1 : 0
      var from = max(0, wordStart, rest.count - (isClose ? 20 : 10))
      if from > 0, rest[from - 1] != "-" { from = afterDash(in: rest, from: from) }
      lengths[entry.name] = rest.count - from
    }
    return lengths
  }

  /// The name as it fits in `width`: whole, else with a one-letter prefix, else also cut after a word,
  /// else only the end of the tail.
  public static func shorten(
    _ name: String, tail tailLength: Int, width: CGFloat, measure: (String) -> CGFloat
  ) -> Short {
    let (prefix, rest) = split(name)
    guard measure(name) > width else { return Short(prefix: prefix, rest: rest) }
    let head = Array(rest.dropLast(tailLength))
    let tail = String(rest.suffix(tailLength))
    let shortPrefix = prefix.first.map { "\($0)/" } ?? ""
    let room = width - measure(tail) - measure(shortPrefix) - 2
    guard measure(String(head)) > room else { return Short(prefix: shortPrefix, rest: rest) }

    var fitting = 1
    var tooLong = max(head.count, 1)
    while fitting + 1 < tooLong {
      let middle = (fitting + tooLong) / 2
      if measure(String(head[..<middle]) + "…") > room {
        tooLong = middle
      } else {
        fitting = middle
      }
    }
    let dash = head.prefix(fitting + 1).lastIndex(of: "-") ?? 0
    // A cut at a word is worth up to half of what would fit.
    let cut = dash > fitting / 2 ? dash : fitting
    let cutHead = Short(prefix: shortPrefix, rest: String(head.prefix(cut)) + "…" + tail)
    guard measure(cutHead.prefix + cutHead.rest) > width else { return cutHead }
    // Not even one letter fits before the tail: keep the tail's end, which tells the names apart.
    var end = tail[...]
    while end.count > 1, measure(shortPrefix + "…" + end) > width { end.removeFirst() }
    return Short(prefix: shortPrefix, rest: "…" + end)
  }

  static func split(_ name: String) -> (prefix: String, rest: String) {
    guard let slash = name.firstIndex(of: "/") else { return ("", name) }
    return (String(name[...slash]), String(name[name.index(after: slash)...]))
  }

  private static func afterDash(in characters: [Character], from: Int) -> Int {
    characters[from...].firstIndex(of: "-").map { $0 + 1 } ?? from
  }
}

/// A branch or other name on one line: dimmed prefix, shortened in the middle to the room it gets, whole name as the
/// tooltip. Takes its natural width where there is room.
public struct KitName: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let name: String
  private let tail: Int?
  private let isDimmed: Bool
  private let isLarge: Bool
  private let weight: NSFont.Weight

  /// `tail` comes from `KitNameShortener.tailLengths(in:)` where similar names stand below each other.
  /// `isLarge` is the toolbar's size.
  public init(
    _ name: String, tail: Int? = nil, isDimmed: Bool = false, isLarge: Bool = false,
    weight: NSFont.Weight = .regular
  ) {
    self.name = name
    self.tail = tail
    self.isDimmed = isDimmed
    self.isLarge = isLarge
    self.weight = weight
  }

  public var body: some View {
    let font = KitNameCache.font(size: metrics.scaled(isLarge ? 13 : 12), weight: weight)
    let full = KitNameCache.width(of: name, font: font)
    Canvas { context, size in
      let short = KitNameCache.short(name, tail: tail, width: size.width, font: font)
      var text = AttributedString(short.prefix)
      text.foregroundColor = theme.text2
      var rest = AttributedString(short.rest)
      rest.foregroundColor = isDimmed ? theme.text2 : theme.text
      text.append(rest)
      text.font = Font(font)
      context.draw(Text(text), at: CGPoint(x: 0, y: size.height / 2), anchor: .leading)
    }
    .frame(minWidth: 0, idealWidth: full, maxWidth: full)
    .frame(height: metrics.scaled(isLarge ? 18 : 15))
    .help(name)
    .accessibilityElement()
    .accessibilityAddTraits(.isStaticText)
    .accessibilityLabel(name)
  }
}

/// Measured widths and shortened names, so that a row that is drawn again measures nothing.
private enum KitNameCache {
  private struct Key: Hashable {
    let name: String
    let font: NSFont
    var tail: Int?
    var width: CGFloat?
  }

  private static let limit = 4_000
  private static var fonts: [CGFloat: [NSFont.Weight: NSFont]] = [:]
  private static var widths: [Key: CGFloat] = [:]
  private static var shorts: [Key: KitNameShortener.Short] = [:]

  static func font(size: CGFloat, weight: NSFont.Weight) -> NSFont {
    if let font = fonts[size]?[weight] { return font }
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    fonts[size, default: [:]][weight] = font
    return font
  }

  static func width(of name: String, font: NSFont) -> CGFloat {
    let key = Key(name: name, font: font)
    if let width = widths[key] { return width }
    if widths.count >= limit { widths.removeAll() }
    let width = measure(name, font: font).rounded(.up)
    widths[key] = width
    return width
  }

  static func short(_ name: String, tail: Int?, width: CGFloat, font: NSFont)
    -> KitNameShortener.Short
  {
    let key = Key(name: name, font: font, tail: tail, width: width)
    if let short = shorts[key] { return short }
    if shorts.count >= limit { shorts.removeAll() }
    let short = KitNameShortener.shorten(
      name, tail: tail ?? KitNameShortener.tailLength(of: name), width: width
    ) {
      measure($0, font: font)
    }
    shorts[key] = short
    return short
  }

  private static func measure(_ text: String, font: NSFont) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: font]).width
  }
}
