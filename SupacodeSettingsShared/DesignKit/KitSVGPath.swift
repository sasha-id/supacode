import SwiftUI

/// Reads the path syntax the drawings use: M L H V C S A Z in both cases, with circular arcs only.
nonisolated enum KitSVGPath {
  static func parse(_ text: String) -> Path {
    var reader = Reader(text: Array(text.utf8))
    var path = Path()
    var point = CGPoint.zero
    var start = CGPoint.zero
    var control: CGPoint?
    var command: UInt8 = 0

    while let next = reader.command(after: command) {
      command = next
      let isRelative = command >= UInt8(ascii: "a")
      let origin = isRelative ? point : .zero
      func readPoint() -> CGPoint {
        let horizontal = reader.number()
        return CGPoint(x: origin.x + horizontal, y: origin.y + reader.number())
      }
      var nextControl: CGPoint?
      switch command & ~0x20 {
      case UInt8(ascii: "M"):
        point = readPoint()
        start = point
        path.move(to: point)
        // Further pairs after a move are lines.
        command = isRelative ? UInt8(ascii: "l") : UInt8(ascii: "L")
      case UInt8(ascii: "L"):
        point = readPoint()
        path.addLine(to: point)
      case UInt8(ascii: "H"):
        point.x = origin.x + reader.number()
        path.addLine(to: point)
      case UInt8(ascii: "V"):
        point.y = origin.y + reader.number()
        path.addLine(to: point)
      case UInt8(ascii: "C"), UInt8(ascii: "S"):
        let isSmooth = command & ~0x20 == UInt8(ascii: "S")
        let mirrored =
          control.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
        let first = isSmooth ? mirrored : readPoint()
        let second = readPoint()
        point = readPoint()
        path.addCurve(to: point, control1: first, control2: second)
        nextControl = second
      case UInt8(ascii: "A"):
        let radius = reader.number()
        _ = reader.number()
        _ = reader.number()
        let isLarge = reader.flag()
        let isClockwise = reader.flag()
        let end = readPoint()
        Arc(start: point, end: end, radius: radius, isLarge: isLarge, isClockwise: isClockwise).add(to: &path)
        point = end
      default:
        path.closeSubpath()
        point = start
      }
      control = nextControl
    }
    return path
  }

  private struct Arc {
    let start: CGPoint
    let end: CGPoint
    let radius: CGFloat
    let isLarge: Bool
    let isClockwise: Bool

    func add(to path: inout Path) {
      let half = CGVector(dx: (end.x - start.x) / 2, dy: (end.y - start.y) / 2)
      let halfLength = hypot(half.dx, half.dy)
      guard halfLength > 0 else { return }
      let radius = max(radius, halfLength)
      // The centre lies on the perpendicular through the middle of the chord.
      let distance = (radius * radius - halfLength * halfLength).squareRoot() / halfLength
      let side: CGFloat = isLarge == isClockwise ? 1 : -1
      let center = CGPoint(
        x: start.x + half.dx + side * distance * half.dy,
        y: start.y + half.dy - side * distance * half.dx)
      path.addArc(
        center: center,
        radius: radius,
        startAngle: .radians(atan2(start.y - center.y, start.x - center.x)),
        endAngle: .radians(atan2(end.y - center.y, end.x - center.x)),
        // The grid's y axis points down, where SwiftUI's "clockwise" is the other way round.
        clockwise: !isClockwise)
    }
  }

  private struct Reader {
    let text: [UInt8]
    var index = 0

    /// The next command letter, or the running one again while numbers follow it.
    mutating func command(after running: UInt8) -> UInt8? {
      skipSeparators()
      guard index < text.count else { return nil }
      guard text[index] | 0x20 >= UInt8(ascii: "a") else { return running }
      index += 1
      return text[index - 1]
    }

    mutating func number() -> CGFloat {
      skipSeparators()
      guard index < text.count else { return 0 }
      let start = index
      var hasPoint = false
      while index < text.count {
        let byte = text[index]
        if byte == UInt8(ascii: ".") {
          guard !hasPoint else { break }
          hasPoint = true
        } else if byte == UInt8(ascii: "-") {
          guard index == start else { break }
        } else if !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) {
          break
        }
        index += 1
      }
      // A character that is no number would otherwise stop the reader in place forever.
      if index == start { index += 1 }
      return CGFloat(Double(String(bytes: text[start..<index], encoding: .utf8) ?? "") ?? 0)
    }

    mutating func flag() -> Bool {
      skipSeparators()
      guard index < text.count else { return false }
      index += 1
      return text[index - 1] == UInt8(ascii: "1")
    }

    private mutating func skipSeparators() {
      let separators = [UInt8(ascii: " "), UInt8(ascii: ",")]
      while index < text.count, separators.contains(text[index]) { index += 1 }
    }
  }
}
