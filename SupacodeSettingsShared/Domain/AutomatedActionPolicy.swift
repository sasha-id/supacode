/// Whether commands from the terminal run without a question. A link always asks.
public enum AutomatedActionPolicy: String, Codable, Equatable, Sendable, CaseIterable {
  /// CLI commands received via socket run without confirmation.
  case cliOnly
  /// They ask too.
  case never

  /// Older versions could also let links run without a question.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    switch try container.decode(String.self) {
    case "always", Self.cliOnly.rawValue: self = .cliOnly
    case "deeplinksOnly", Self.never.rawValue: self = .never
    case let value:
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown policy: \(value)")
    }
  }

  /// Human-readable label for the settings picker.
  public var displayName: String {
    switch self {
    case .cliOnly: "Run without asking"
    case .never: "Ask first"
    }
  }

  /// Whether the given source is allowed to bypass confirmation.
  public func allowsBypass(from source: ActionSource) -> Bool {
    self == .cliOnly && source == .socket
  }
}
