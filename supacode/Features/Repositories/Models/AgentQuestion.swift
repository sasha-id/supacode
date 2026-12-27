import Foundation
import SupacodeSettingsShared

/// What a waiting agent asked, as far as it said so in a notification.
enum AgentQuestion {
  /// The message and the state travel separately and the message can come first.
  private static let messageLead: TimeInterval = 1

  static func text(for agent: AgentStatus, in notifications: [WorktreeTerminalNotification]) -> String? {
    // An older message belongs to an earlier turn; without a start none can be told to belong here.
    guard agent.state.status == .waiting, let since = agent.state.since else { return nil }
    let earliest = since.addingTimeInterval(-messageLead)
    let newest =
      notifications
      .filter { $0.surfaceID == agent.surfaceID && $0.createdAt >= earliest }
      .max { $0.createdAt < $1.createdAt }
    guard let body = newest?.body.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else { return nil }
    return body
  }
}
