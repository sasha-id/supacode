import Foundation
import SupacodeSettingsShared

/// Why a tab stays after its program ended, and what the line at its bottom says. Never saved: after a relaunch the
/// tab starts a new shell, like Restart.
enum TabEnding: Equatable {
  case script(exitCode: Int, duration: Duration)
  case endedRightAway(exitCode: Int)
  case connectionLost(since: Date)

  var status: ActivityStatus {
    if case .script(exitCode: 0, _) = self { .finished } else { .failed }
  }

  var title: String {
    switch self {
    case .script(let exitCode, _): exitCode == 0 ? "Finished" : "Failed"
    case .endedRightAway: "Ended right away"
    case .connectionLost: "Connection lost"
    }
  }

  /// What follows the title: "exit 1, 2m 14s". Empty when there is nothing to add.
  func detail(now: Date) -> String {
    switch self {
    case .script(let exitCode, let duration):
      let time = Self.time(duration)
      return exitCode == 0 ? time : "exit \(exitCode), \(time)"
    case .endedRightAway(let exitCode):
      // `login` reports 0 for every program it starts, so 0 says nothing.
      return exitCode == 0 ? "" : "exit \(exitCode)"
    case .connectionLost(let since):
      let age = AgentList.ageText(since: since, now: now)
      return age == "now" ? "" : "\(age) ago"
    }
  }

  /// What the selected tab says after its title.
  var tabNote: String? {
    if case .script(let exitCode, _) = self, exitCode != 0 { "exit \(exitCode)" } else { nil }
  }

  /// "48s", "2m 14s", "1h 3m"
  private static func time(_ duration: Duration) -> String {
    let seconds = max(0, duration.components.seconds)
    return switch seconds {
    case ..<60: "\(seconds)s"
    case ..<3_600: "\(seconds / 60)m \(seconds % 60)s"
    default: "\(seconds / 3_600)h \(seconds % 3_600 / 60)m"
    }
  }
}
