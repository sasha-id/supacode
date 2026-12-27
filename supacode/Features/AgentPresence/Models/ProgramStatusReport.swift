import Foundation
import SupacodeSettingsShared

/// What an agent in the terminal says it is doing: one OSC 7501 report (Program
/// Status Protocol). Each report replaces the one before it.
nonisolated struct ProgramStatusReport: Equatable, Sendable {
  enum State: String, CaseIterable, Sendable {
    case idle, working, done, blocked, error
    /// Not a state: the program is gone.
    case clear
  }

  /// What a `blocked` agent needs from the user.
  enum Kind: String, CaseIterable, Sendable {
    case permission, question, auth
  }

  var state: State
  /// Nil only for `clear`, which need not name the program.
  var agent: SkillAgent?
  var kind: Kind?
  /// Text from the program: at most 2048 bytes and without control characters.
  var message: String?

  static let clear = Self(state: .clear)
}

nonisolated extension ProgramStatusReport {
  private static let agentsByApp: [String: SkillAgent] = [
    "claude-code": .claude, "codex": .codex, "omp": .omp, "opencode": .opencode, "pi": .pi,
  ]

  /// Nil for a report that is not an agent's own state: one about a part of its
  /// work, which carries an `id`, or one from a program that is no known agent.
  init?(state: State, id: String?, app: String?, kind: Kind?, message: String?) {
    let agent = app.flatMap { Self.agentsByApp[$0] }
    guard id == nil, agent != nil || (state == .clear && app == nil) else { return nil }
    self.init(state: state, agent: agent, kind: state == .blocked ? kind : nil, message: message)
  }

  /// Reads the text after `ESC ] 7501 ;` for a hibernated session, whose output
  /// libghostty does not see. Size limits are the specification's; a report that
  /// breaks one is dropped whole. The `?` support query is no report.
  static func parse(_ payload: String) -> Self? {
    guard payload.utf8.count <= 4087 else { return nil }
    var values: [String: String] = [:]
    for pair in payload.split(separator: ":") {
      guard let equals = pair.firstIndex(of: "=") else { continue }
      let key = pair[..<equals].trimmingCharacters(in: .whitespaces)
      values[key] = pair[pair.index(after: equals)...].trimmingCharacters(in: .whitespaces)
    }
    guard let state = values["state"].flatMap(State.init(rawValue:)) else { return nil }
    var message: String?
    if let encoded = values["msg"], !encoded.isEmpty {
      guard let text = decodeText(encoded) else { return nil }
      message = text
    }
    return Self(
      state: state, id: values["id"], app: values["app"], kind: values["kind"].flatMap(Kind.init(rawValue:)),
      message: message)
  }

  /// Base64 whose padding is optional.
  private static func decodeText(_ encoded: String) -> String? {
    let padding = String(repeating: "=", count: (4 - encoded.utf8.count % 4) % 4)
    guard let data = Data(base64Encoded: encoded + padding), data.count <= 2048,
      let text = String(data: data, encoding: .utf8),
      !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
    else { return nil }
    return text
  }
}
