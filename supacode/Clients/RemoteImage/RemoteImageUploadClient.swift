import Dependencies
import Foundation
import SupacodeSettingsShared

/// Copies an image to the host of a running `ssh` session.
nonisolated struct RemoteImageUploadClient: Sendable {
  /// Uploads PNG bytes and returns the absolute path of the new remote file.
  /// Cancelling the task ends the transfer.
  var upload: @Sendable (_ png: Data, _ session: ForegroundSSHSession) async throws -> String
}

nonisolated enum RemoteImageUploadError: Error, Equatable {
  case tooLarge
  case timedOut
  case failed
}

nonisolated extension RemoteImageUploadClient: DependencyKey {
  static let liveValue = RemoteImageUploadClient { _, _ in throw RemoteImageUploadError.failed }
  static let testValue = RemoteImageUploadClient { _, _ in throw RemoteImageUploadError.failed }
}

extension DependencyValues {
  nonisolated var remoteImageUploadClient: RemoteImageUploadClient {
    get { self[RemoteImageUploadClient.self] }
    set { self[RemoteImageUploadClient.self] = newValue }
  }
}
