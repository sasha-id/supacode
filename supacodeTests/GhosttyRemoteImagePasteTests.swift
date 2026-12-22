import AppKit
import ConcurrencyExtras
import Dependencies
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct GhosttyRemoteImagePasteTests {
  @Test func imageInSSHSessionPastesTheRemotePath() async throws {
    let harness = Harness()
    let pasteboard = Self.pasteboard([.png: Self.png])
    defer { pasteboard.releaseGlobally() }

    #expect(harness.paste.begin(from: pasteboard))
    await harness.paste.waitUntilIdle()

    #expect(harness.uploads.value == [Self.png])
    #expect(harness.inserted.value == ["/tmp/1.png"])
    #expect(harness.statuses.value == [.uploading, .finished])
  }

  @Test func tiffIsConvertedToPNG() async throws {
    let harness = Harness()
    let tiff = try #require(NSBitmapImageRep(data: Self.png)?.tiffRepresentation)
    let pasteboard = Self.pasteboard([.tiff: tiff])
    defer { pasteboard.releaseGlobally() }

    #expect(harness.paste.begin(from: pasteboard))
    await harness.paste.waitUntilIdle()

    let sent = try #require(harness.uploads.value.first)
    #expect(sent.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    #expect(harness.inserted.value == ["/tmp/1.png"])
  }

  @Test func otherClipboardContentsAreLeftAlone() {
    let harness = Harness()
    let text = Data("hello".utf8)
    let file = Data("file:///tmp/a.png".utf8)
    for contents: [NSPasteboard.PasteboardType: Data] in [
      [:], [.string: text], [.png: Self.png, .string: text], [.png: Self.png, .fileURL: file],
    ] {
      let pasteboard = Self.pasteboard(contents)
      defer { pasteboard.releaseGlobally() }
      #expect(!harness.paste.begin(from: pasteboard))
    }
    #expect(harness.uploads.value.isEmpty)
    #expect(harness.statuses.value.isEmpty)
  }

  @Test func imageOutsideSSHIsLeftAlone() {
    let harness = Harness()
    harness.session.setValue(nil)
    let pasteboard = Self.pasteboard([.png: Self.png])
    defer { pasteboard.releaseGlobally() }

    #expect(!harness.paste.begin(from: pasteboard))
    #expect(harness.uploads.value.isEmpty)
  }

  @Test func clipboardReplacedDuringTheLookupIsNotUploaded() {
    let pasteboard = Self.pasteboard([.png: Self.png])
    defer { pasteboard.releaseGlobally() }
    let name = pasteboard.name.rawValue
    let harness = Harness(onResolve: {
      let replaced = NSPasteboard(name: NSPasteboard.Name(name))
      replaced.clearContents()
      replaced.setData(Data("newer".utf8), forType: .png)
    })

    #expect(!harness.paste.begin(from: pasteboard))
    #expect(harness.uploads.value.isEmpty)
    #expect(harness.statuses.value.isEmpty)
  }

  @Test func heldChordUploadsOnce() async {
    let harness = Harness()
    let pasteboard = Self.pasteboard([.png: Self.png])
    defer { pasteboard.releaseGlobally() }

    #expect(harness.paste.begin(from: pasteboard))
    #expect(harness.paste.begin(from: pasteboard, isRepeat: true))
    await harness.paste.waitUntilIdle()

    #expect(harness.uploads.value.count == 1)
  }

  @Test func secondPasteWaitsForTheFirst() async {
    let (started, start) = AsyncStream<Void>.makeStream()
    let (released, release) = AsyncStream<Void>.makeStream()
    let second = Data("second".utf8)
    let harness = Harness(upload: { png in
      guard png != second else { return }
      start.finish()
      for await _ in released {}
    })
    let firstPasteboard = Self.pasteboard([.png: Self.png])
    let secondPasteboard = Self.pasteboard([.png: second])
    defer {
      firstPasteboard.releaseGlobally()
      secondPasteboard.releaseGlobally()
    }

    #expect(harness.paste.begin(from: firstPasteboard))
    #expect(harness.paste.begin(from: secondPasteboard))
    for await _ in started {}
    await Task.megaYield()
    #expect(harness.uploads.value == [Self.png])

    release.finish()
    await harness.paste.waitUntilIdle()
    #expect(harness.uploads.value == [Self.png, second])
    #expect(harness.inserted.value == ["/tmp/1.png", "/tmp/2.png"])
    #expect(harness.statuses.value == [.uploading, .finished])
  }

  @Test(arguments: [RemoteImageUploadError.tooLarge, .timedOut, .failed])
  func uploadFailureIsReportedAndPastesNothing(error: RemoteImageUploadError) async {
    let harness = Harness(upload: { _ in throw error })
    let pasteboard = Self.pasteboard([.png: Self.png])
    defer { pasteboard.releaseGlobally() }

    #expect(harness.paste.begin(from: pasteboard))
    await harness.paste.waitUntilIdle()

    #expect(harness.inserted.value.isEmpty)
    #expect(harness.statuses.value.count == 2)
    guard case .failed = harness.statuses.value.last else {
      Issue.record("Expected a failure status")
      return
    }
  }

  @Test func sessionEndingDuringUploadPastesNothing() async {
    let session = LockIsolated<ForegroundSSHSession?>(Self.session)
    let harness = Harness(session: session, upload: { _ in session.setValue(nil) })
    let pasteboard = Self.pasteboard([.png: Self.png])
    defer { pasteboard.releaseGlobally() }

    #expect(harness.paste.begin(from: pasteboard))
    await harness.paste.waitUntilIdle()

    #expect(harness.inserted.value.isEmpty)
    #expect(harness.statuses.value == [.uploading, .failed("Image not pasted: the ssh session ended.")])
  }

  @Test func closingThePaneDuringUploadPastesNothing() async {
    let (started, start) = AsyncStream<Void>.makeStream()
    let (cancelled, cancel) = AsyncStream<Void>.makeStream()
    let harness = Harness(upload: { _ in
      start.finish()
      defer { cancel.finish() }
      try await Task.never()
    })
    let pasteboard = Self.pasteboard([.png: Self.png])
    defer { pasteboard.releaseGlobally() }

    #expect(harness.paste.begin(from: pasteboard))
    for await _ in started {}
    harness.paste.cancel()
    for await _ in cancelled {}
    await Task.megaYield()

    #expect(harness.inserted.value.isEmpty)
    #expect(harness.statuses.value == [.uploading, .finished])
  }

  private nonisolated static let session = ForegroundSSHSession(
    processID: 1,
    startTime: .distantPast,
    target: SSHSessionTarget(connectionArguments: [], destination: "host"),
    workingDirectory: nil
  )

  private nonisolated static let png: Data = {
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    return bitmap?.representation(using: .png, properties: [:]) ?? Data()
  }()

  /// A private pasteboard, never the general one.
  private static func pasteboard(_ contents: [NSPasteboard.PasteboardType: Data]) -> NSPasteboard {
    let pasteboard = NSPasteboard.withUniqueName()
    pasteboard.declareTypes(Array(contents.keys), owner: nil)
    for (type, data) in contents { pasteboard.setData(data, forType: type) }
    return pasteboard
  }

  @MainActor
  private struct Harness {
    let session: LockIsolated<ForegroundSSHSession?>
    let uploads = LockIsolated<[Data]>([])
    let inserted = LockIsolated<[String]>([])
    let statuses = LockIsolated<[RemoteImagePaste.Status]>([])
    let paste: RemoteImagePaste

    init(
      session: LockIsolated<ForegroundSSHSession?> = LockIsolated(GhosttyRemoteImagePasteTests.session),
      onResolve: @escaping @Sendable () -> Void = {},
      upload: @escaping @Sendable (Data) async throws -> Void = { _ in }
    ) {
      self.session = session
      let uploads = uploads
      let inserted = inserted
      let statuses = statuses
      paste = withDependencies {
        $0.remoteImageUploadClient.upload = { png, _ in
          let count = uploads.withValue { value in
            value.append(png)
            return value.count
          }
          try await upload(png)
          return "/tmp/\(count).png"
        }
      } operation: {
        RemoteImagePaste(
          surfaceID: UUID(),
          resolveSession: {
            onResolve()
            return session.value
          },
          insertPath: { path in inserted.withValue { $0.append(path) } },
          onStatusChange: { status in statuses.withValue { $0.append(status) } }
        )
      }
    }
  }
}
