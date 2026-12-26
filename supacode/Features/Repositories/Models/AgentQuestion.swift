import Foundation
import SupacodeSettingsShared

/// What a waiting agent asked, as far as it said so in a notification.
enum AgentQuestion {
  static func text(for agent: AgentStatus, in notifications: [WorktreeTerminalNotification]) -> String? {
    guard agent.state.status == .waiting else { return nil }
    let newest =
      notifications
      .filter { $0.surfaceID == agent.surfaceID }
      .max { $0.createdAt < $1.createdAt }
    guard let body = newest?.body.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else { return nil }
    return body
  }
}
