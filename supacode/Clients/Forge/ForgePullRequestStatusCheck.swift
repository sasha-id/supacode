import Foundation

nonisolated struct ForgePullRequestStatusCheck: Decodable, Equatable, Hashable {
  let name: String?
  let detailsUrl: String?
  let status: String?
  let conclusion: String?
  let state: String?
  let startedAt: Date?
  let completedAt: Date?

  init(
    name: String? = nil,
    detailsUrl: String? = nil,
    status: String? = nil,
    conclusion: String? = nil,
    state: String? = nil,
    startedAt: Date? = nil,
    completedAt: Date? = nil
  ) {
    self.name = name
    self.detailsUrl = detailsUrl
    self.status = status
    self.conclusion = conclusion
    self.state = state
    self.startedAt = startedAt
    self.completedAt = completedAt
  }

  enum CodingKeys: String, CodingKey {
    case name
    case context
    case detailsUrl
    case targetUrl
    case status
    case conclusion
    case state
    case startedAt
    case completedAt
  }

  nonisolated init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let name = try container.decodeIfPresent(String.self, forKey: .name)
    let context = try container.decodeIfPresent(String.self, forKey: .context)
    self.name = name ?? context
    let detailsUrl = try container.decodeIfPresent(String.self, forKey: .detailsUrl)
    let targetUrl = try container.decodeIfPresent(String.self, forKey: .targetUrl)
    self.detailsUrl = detailsUrl ?? targetUrl
    self.status = try container.decodeIfPresent(String.self, forKey: .status)
    self.conclusion = try container.decodeIfPresent(String.self, forKey: .conclusion)
    self.state = try container.decodeIfPresent(String.self, forKey: .state)
    // Only shown, so a date that cannot be read must not lose the pull request.
    self.startedAt = try? container.decodeIfPresent(Date.self, forKey: .startedAt)
    self.completedAt = try? container.decodeIfPresent(Date.self, forKey: .completedAt)
  }

  var checkState: ForgePullRequestCheckState {
    if let status, status.uppercased() != "COMPLETED" {
      return .inProgress
    }
    if let state {
      switch state.uppercased() {
      case "SUCCESS":
        return .success
      case "FAILURE", "ERROR":
        return .failure
      case "EXPECTED":
        return .expected
      default:
        return .inProgress
      }
    }
    if let conclusion {
      switch conclusion.uppercased() {
      case "SUCCESS", "NEUTRAL":
        return .success
      case "CANCELLED", "SKIPPED":
        return .skipped
      case "FAILURE", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE", "STALE":
        return .failure
      default:
        return .inProgress
      }
    }
    return .inProgress
  }

  var displayName: String {
    name ?? "Check"
  }

  /// How long it ran, as in "4m 03s", or in whole minutes while it still runs.
  /// Nil where the forge gives no times.
  func duration(now: Date) -> String? {
    guard let startedAt, checkState != .skipped else { return nil }
    let end = checkState == .inProgress ? now : completedAt
    guard let end, end >= startedAt else { return nil }
    let seconds = Int(end.timeIntervalSince(startedAt))
    let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
    if hours > 0 { return "\(hours)h \(Self.twoDigits(minutes))m" }
    if checkState == .inProgress { return minutes == 0 ? "<1m" : "\(minutes)m" }
    return minutes == 0 ? "\(seconds)s" : "\(minutes)m \(Self.twoDigits(seconds % 60))s"
  }

  private static func twoDigits(_ number: Int) -> String {
    number < 10 ? "0\(number)" : "\(number)"
  }
}

nonisolated struct ForgePullRequestStatusCheckRollup: Decodable, Equatable, Hashable {
  let checks: [ForgePullRequestStatusCheck]

  init(checks: [ForgePullRequestStatusCheck]) {
    self.checks = checks
  }

  init(from decoder: Decoder) throws {
    if let checks = try? [ForgePullRequestStatusCheck](from: decoder) {
      self.checks = checks
      return
    }
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if let checks = try? container.decode([ForgePullRequestStatusCheck].self, forKey: .contexts) {
      self.checks = checks
      return
    }
    if let contexts = try? container.decode(ForgePullRequestStatusCheckContexts.self, forKey: .contexts) {
      self.checks = contexts.nodes
      return
    }
    self.checks = []
  }

  private enum CodingKeys: String, CodingKey {
    case contexts
  }
}

nonisolated private struct ForgePullRequestStatusCheckContexts: Decodable, Equatable {
  let nodes: [ForgePullRequestStatusCheck]
}

nonisolated struct PullRequestCheckBreakdown: Equatable {
  let passed: Int
  let failed: Int
  let inProgress: Int
  let expected: Int
  let skipped: Int

  var total: Int {
    passed + failed + inProgress + expected + skipped
  }

  /// Running, or not reported yet.
  var unfinished: Int { inProgress + expected }

  var summaryText: String {
    var parts: [String] = []
    if failed > 0 {
      parts.append("\(failed) failed")
    }
    if inProgress > 0 {
      parts.append("\(inProgress) in progress")
    }
    if skipped > 0 {
      parts.append("\(skipped) skipped")
    }
    if expected > 0 {
      parts.append("\(expected) expected")
    }
    if total > 0 {
      parts.append("\(passed) successful")
    }
    if parts.isEmpty {
      return ""
    }
    return parts.joined(separator: ", ")
  }

  init(checks: [ForgePullRequestStatusCheck]) {
    var passed = 0
    var failed = 0
    var inProgress = 0
    var expected = 0
    var skipped = 0
    for check in checks {
      switch check.checkState {
      case .success:
        passed += 1
      case .failure:
        failed += 1
      case .inProgress:
        inProgress += 1
      case .expected:
        expected += 1
      case .skipped:
        skipped += 1
      }
    }
    self.passed = passed
    self.failed = failed
    self.inProgress = inProgress
    self.expected = expected
    self.skipped = skipped
  }
}
