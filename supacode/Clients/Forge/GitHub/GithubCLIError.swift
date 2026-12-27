import Foundation

nonisolated enum GithubCLIError: LocalizedError, Equatable {
  case unavailable
  case outdated
  case gatewayTimeout
  /// The text is for people, `allOutput` for `output`.
  case commandFailed(String, allOutput: String? = nil)

  /// Everything the tool said, to tell failures apart.
  var output: String? {
    guard case .commandFailed(let message, let allOutput) = self else { return nil }
    return allOutput ?? message
  }

  var errorDescription: String? {
    switch self {
    case .unavailable:
      return "GitHub CLI is unavailable"
    case .outdated:
      return "GitHub CLI is outdated. Update to the latest version."
    case .gatewayTimeout:
      return "GitHub returned a gateway timeout (HTTP 504)."
    case .commandFailed(let message, _):
      return message
    }
  }
}
