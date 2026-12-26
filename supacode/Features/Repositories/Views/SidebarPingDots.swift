import SupacodeSettingsShared
import SwiftUI

/// Multi-color ringed dot used by leaf rows for running-script indicators
/// and by collapsed group headers for aggregated indicators. Multiple colors
/// cycle, or hold the first one in an inactive window or when animations are off.
struct SidebarPingMultiColorDot: View {
  let colors: [RepositoryColor]
  let isEmphasized: Bool
  let size: CGFloat
  let showsSolidCenter: Bool
  @Environment(\.controlActiveState) private var controlActiveState

  private var uniqueColors: [Color] {
    guard !isEmphasized else { return [.primary] }
    var seen = Set<RepositoryColor>()
    return colors.compactMap { tint in
      guard seen.insert(tint).inserted else { return nil }
      return tint.color
    }
  }

  var body: some View {
    let resolved = uniqueColors
    if resolved.count <= 1 || MotionPreference.reduceMotion || controlActiveState == .inactive {
      SidebarPingDot(color: resolved.first ?? .green, size: size, showsSolidCenter: showsSolidCenter)
    } else {
      SidebarPingCyclingDot(colors: resolved, size: size, showsSolidCenter: showsSolidCenter)
    }
  }
}

struct SidebarPingCyclingDot: View {
  let colors: [Color]
  let size: CGFloat
  let showsSolidCenter: Bool

  var body: some View {
    TimelineView(.periodic(from: .now, by: 2.0)) { timeline in
      let index = Self.colorIndex(for: timeline.date, count: colors.count)
      SidebarPingDot(color: colors[index], size: size, showsSolidCenter: showsSolidCenter)
        .animation(.easeInOut(duration: 0.6), value: index)
    }
  }

  private static func colorIndex(for date: Date, count: Int) -> Int {
    guard count > 0 else { return 0 }
    let seconds = Int(date.timeIntervalSinceReferenceDate)
    return (seconds / 2) % count
  }
}

struct SidebarPingDot: View {
  let color: Color
  let size: CGFloat
  let showsSolidCenter: Bool
  @Environment(\.pixelLength) private var pixelLength

  var body: some View {
    ZStack {
      // Wider than the dot, so it still shows around an unread notification's dot.
      Circle()
        .stroke(color, lineWidth: pixelLength)
        .frame(width: size, height: size)
        .scaleEffect(1.5)
        .opacity(0.6)
      if showsSolidCenter {
        Circle()
          .fill(color)
          .frame(width: size, height: size)
      }
    }
    .accessibilityLabel("Run script active")
  }
}
