import Darwin
import Foundation
import Testing

@testable import supacode

/// In-process Unix-socket servers exercising the native session probe against
/// the frozen zmx wire shape (`ThirdParty/zmx/src/ipc.zig`).
nonisolated struct ZmxSessionProbeTests {
  private static func temporarySocketPath() -> String {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("probe-\(UUID().uuidString.prefix(8)).sock").path
  }

  /// Binds a listening socket, serves one connection on a background thread,
  /// and hands the accepted fd to `serve`. The caller owns unlinking.
  private static func listen(
    at path: String,
    serve: @escaping @Sendable (Int32) -> Void
  ) -> Int32 {
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    precondition(server >= 0)
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { sunPath in
      sunPath.copyBytes(from: Array(path.utf8))
    }
    let bound = withUnsafePointer(to: &addr) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    precondition(bound == 0, "bind failed errno=\(errno)")
    precondition(Darwin.listen(server, 1) == 0)
    Thread.detachNewThread {
      let client = accept(server, nil, nil)
      guard client >= 0 else { return }
      serve(client)
      close(client)
    }
    return server
  }

  private static func message(tag: UInt8, payload: [UInt8]) -> [UInt8] {
    var bytes: [UInt8] = [tag, 1, 0, 0]
    let length = UInt32(payload.count)
    for index in 0..<4 {
      bytes.append(UInt8((length >> (8 * UInt32(index))) & 0xFF))
    }
    return bytes + payload
  }

  private static func infoPayload(otherClients: UInt64, rootPID: Int32 = 0) -> [UInt8] {
    var payload = [UInt8](repeating: 0, count: ZmxSessionProbe.infoPayloadSize)
    for index in 0..<8 {
      payload[index] = UInt8((otherClients >> (8 * UInt64(index))) & 0xFF)
    }
    for index in 0..<4 {
      payload[8 + index] = UInt8((UInt32(bitPattern: rootPID) >> (8 * UInt32(index))) & 0xFF)
    }
    return payload
  }

  /// Reads and discards the probe's 8-byte Info request.
  private static func drainRequest(_ client: Int32) {
    var request = [UInt8](repeating: 0, count: ZmxIPCFrameDecoder.headerSize)
    var received = 0
    while received < request.count {
      let count = request.withUnsafeMutableBytes { buffer in
        read(client, buffer.baseAddress! + received, buffer.count - received)
      }
      guard count > 0 else { return }
      received += count
    }
  }

  @Test func missingSocketFileReportsDead() {
    #expect(ZmxSessionProbe.probe(socketPath: Self.temporarySocketPath()) == .dead)
  }

  @Test func socketFileWithoutListenerReportsDead() {
    let path = Self.temporarySocketPath()
    defer { unlink(path) }
    // Bind then close: the file survives, nothing listens — a crashed daemon.
    let orphan = socket(AF_UNIX, SOCK_STREAM, 0)
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { sunPath in
      sunPath.copyBytes(from: Array(path.utf8))
    }
    _ = withUnsafePointer(to: &addr) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(orphan, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    close(orphan)

    #expect(ZmxSessionProbe.probe(socketPath: path) == .dead)
  }

  @Test func respondingDaemonReportsClientCount() {
    let path = Self.temporarySocketPath()
    let server = Self.listen(at: path) { client in
      Self.drainRequest(client)
      let reply = Self.message(tag: ZmxIPCTag.info, payload: Self.infoPayload(otherClients: 2))
      _ = reply.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
    }
    defer {
      close(server)
      unlink(path)
    }

    #expect(Self.probe(path) == .alive(otherClients: 2))
  }

  @Test func broadcastNoiseBeforeInfoIsSkipped() {
    let path = Self.temporarySocketPath()
    let server = Self.listen(at: path) { client in
      Self.drainRequest(client)
      // `zmx print` pushes Output to every accepted connection.
      let noise = Self.message(tag: 1, payload: Array("prompt$ ".utf8))
      let reply = Self.message(tag: ZmxIPCTag.info, payload: Self.infoPayload(otherClients: 0))
      let combined = noise + reply
      _ = combined.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
    }
    defer {
      close(server)
      unlink(path)
    }

    #expect(Self.probe(path) == .alive(otherClients: 0))
  }

  @Test func daemonFromBeforeTheVersionedHeaderReportsUnknown() {
    let payload = Self.infoPayload(otherClients: 0, rootPID: 42)
    // zmx 0.x: tag, length at bytes 1-4, padding.
    let reply: [UInt8] = [6, 0x28, 0x02, 0, 0, 0, 0, 0] + payload

    #expect(Self.withDaemon(replying: reply) { Self.probe($0) } == .unknown)
    #expect(Self.withDaemon(replying: reply) { Self.rootPID($0) } == nil)
  }

  @Test func silentDaemonReportsUnknown() {
    let path = Self.temporarySocketPath()
    // Accepts, then holds the connection open without ever replying — the
    // shape of a daemon stuck in its teardown grace period.
    let gate = DispatchSemaphore(value: 0)
    let server = Self.listen(at: path) { _ in gate.wait() }
    defer {
      gate.signal()
      close(server)
      unlink(path)
    }

    let outcome = ZmxSessionProbe.probe(socketPath: path, timeout: .milliseconds(40))
    #expect(outcome == .unknown)
  }

  @Test func oversizedSocketPathReportsUnknown() {
    let path = "/tmp/" + String(repeating: "x", count: 120)
    #expect(ZmxSessionProbe.probe(socketPath: path) == .unknown)
  }

  // The daemons that answer get the long wait; only `silentDaemonReportsUnknown` tests the limit.
  private static func probe(_ path: String) -> ZmxSessionProbe.Outcome {
    ZmxSessionProbe.probe(socketPath: path, timeout: HangGuard.duration)
  }

  private static func rootPID(_ path: String) -> Int32? {
    ZmxSessionProbe.sessionRootPID(socketPath: path, timeout: HangGuard.duration)
  }

  /// Runs `body` against a daemon that answers one Info request with `reply`.
  private static func withDaemon<Result>(replying reply: [UInt8], _ body: (_ path: String) -> Result) -> Result {
    let path = temporarySocketPath()
    let server = listen(at: path) { client in
      drainRequest(client)
      _ = reply.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
    }
    defer {
      close(server)
      unlink(path)
    }
    return body(path)
  }

  @Test func infoReplyCarriesTheSessionRootPID() {
    let payload = Self.infoPayload(otherClients: 0xFFFF_FFFF_FFFF_FFFF, rootPID: 0x0102_0304)
    let reply = Self.message(tag: 1, payload: Array("$ ".utf8)) + Self.message(tag: 6, payload: payload)

    #expect(Self.withDaemon(replying: reply) { Self.rootPID($0) } == 0x0102_0304)
  }

  @Test(arguments: [0, -1, Int32.min])
  func unusableRootPIDReportsNil(rootPID: Int32) {
    let reply = Self.message(tag: 6, payload: Self.infoPayload(otherClients: 1, rootPID: rootPID))

    #expect(Self.withDaemon(replying: reply) { Self.rootPID($0) } == nil)
    // The liveness answer never depends on the pid.
    #expect(Self.withDaemon(replying: reply) { Self.probe($0) } == .alive(otherClients: 1))
  }

  @Test func sessionNobodyShowsHasNoRootPID() {
    let reply = Self.message(tag: 6, payload: Self.infoPayload(otherClients: 0, rootPID: 42))

    #expect(Self.withDaemon(replying: reply) { Self.rootPID($0) } == nil)
  }

  @Test func unreachableDaemonHasNoRootPID() {
    #expect(ZmxSessionProbe.sessionRootPID(socketPath: Self.temporarySocketPath()) == nil)
    #expect(ZmxSessionProbe.sessionRootPID(socketPath: "/tmp/" + String(repeating: "x", count: 120)) == nil)
    #expect(Self.withDaemon(replying: []) { Self.rootPID($0) } == nil)
  }
}
