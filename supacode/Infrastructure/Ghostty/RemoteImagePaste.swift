import AppKit
import Dependencies

/// Pastes a clipboard image into an `ssh` session: copies it to the remote host,
/// then inserts the path of the copy. A program over there can't read this Mac's
/// clipboard, and tmux drops the protocols that would carry the image inline.
@MainActor
final class RemoteImagePaste {
  enum Status: Equatable, Sendable {
    case uploading
    case finished
    case failed(String)
  }

  private let resolveSession: @Sendable () -> ForegroundSSHSession?
  private let upload: @Sendable (Data, ForegroundSSHSession) async throws -> String
  private let insertPath: (String) -> Void
  private let onStatusChange: (Status) -> Void
  private var pending: [UUID: Task<Void, Never>] = [:]
  private var latest: Task<Void, Never>?

  init(
    surfaceID: UUID,
    resolveSession: (@Sendable () -> ForegroundSSHSession?)? = nil,
    insertPath: @escaping (String) -> Void,
    onStatusChange: @escaping (Status) -> Void
  ) {
    @Dependency(\.remoteImageUploadClient) var client
    self.resolveSession = resolveSession ?? { ForegroundSSHSession.resolve(surfaceID: surfaceID) }
    self.upload = client.upload
    self.insertPath = insertPath
    self.onStatusChange = onStatusChange
  }

  /// Takes over the paste when `pasteboard` holds only an image and the surface
  /// shows an `ssh` session. `false` leaves the paste to the caller.
  func begin(from pasteboard: NSPasteboard, isRepeat: Bool = false) -> Bool {
    let changeCount = pasteboard.changeCount
    guard GhosttySurfaceView.isImageOnlyPasteboard(pasteboard.types) else { return false }
    guard let session = resolveSession() else { return false }
    // A held chord must not upload the same image over and over.
    guard !isRepeat else { return true }
    // Another app may have replaced the contents checked above.
    guard let image = Self.imageData(from: pasteboard), pasteboard.changeCount == changeCount else { return false }

    let id = UUID()
    let previous = latest
    if pending.isEmpty { onStatusChange(.uploading) }
    let task = Task {
      // One at a time, so paths arrive in the order the images were pasted.
      await previous?.value
      let failure = await deliver(image, to: session)
      // `cancel()` already reported the end.
      guard pending.removeValue(forKey: id) != nil else { return }
      if let failure {
        onStatusChange(.failed(failure))
      } else if pending.isEmpty {
        onStatusChange(.finished)
      }
    }
    pending[id] = task
    latest = task
    return true
  }

  func cancel() {
    guard !pending.isEmpty else { return }
    let tasks = pending.values
    pending.removeAll()
    latest = nil
    for task in tasks { task.cancel() }
    onStatusChange(.finished)
  }

  func waitUntilIdle() async {
    await latest?.value
  }

  /// Returns the message to show when nothing was pasted.
  private func deliver(_ image: ImageData, to session: ForegroundSSHSession) async -> String? {
    guard !Task.isCancelled else { return nil }
    guard let png = await image.png() else { return "Couldn't read the image on the clipboard." }
    do {
      let path = try await upload(png, session)
      let current = await Task.detached { [resolveSession] in resolveSession() }.value
      guard !Task.isCancelled else { return nil }
      guard current == session else { return "Image not pasted: the ssh session ended." }
      insertPath(path)
      return nil
    } catch RemoteImageUploadError.tooLarge {
      return "The image is too large to upload."
    } catch RemoteImageUploadError.timedOut {
      return "Uploading the image timed out."
    } catch {
      return "Couldn't upload the image over ssh."
    }
  }

  private static func imageData(from pasteboard: NSPasteboard) -> ImageData? {
    if let png = pasteboard.data(forType: .png) { return .png(png) }
    let types = pasteboard.types ?? []
    guard let type = types.first(where: GhosttySurfaceView.isImagePasteboardType) else { return nil }
    return pasteboard.data(forType: type).map(ImageData.other)
  }

  private nonisolated enum ImageData: Sendable {
    case png(Data)
    case other(Data)

    @concurrent
    func png() async -> Data? {
      switch self {
      case .png(let data): data
      case .other(let data): NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
      }
    }
  }
}
