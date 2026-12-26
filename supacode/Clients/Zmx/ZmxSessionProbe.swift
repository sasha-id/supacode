import Darwin

/// Native probe of a single zmx session daemon over its Unix socket.
///
/// The unexpected-close path must decide spare/kill/reattach while the
/// session's daemon may be mid-teardown, and `zmx ls` blocks on exactly that
/// daemon for its full kill grace period (500ms) besides paying a subprocess
/// spawn and a round-trip to every other live session. One direct connect
/// answers the only question the close path has — is *this* session's daemon
/// still listening, and how many clients does it hold — in microseconds.
///
/// Wire shape mirrors `ThirdParty/zmx/src/ipc.zig`, whose "WIRE PROTOCOL
/// FREEZE" tests pin it: framing as in `ZmxIPCFrameDecoder`, `Info` with an
/// empty request payload, and a 552-byte `Info` reply carrying the client
/// count (excluding the requester) as a u64 little-endian at offset 0 and the
/// pid of the session's root process as an i32 little-endian at offset 8.
nonisolated enum ZmxSessionProbe {
  enum Outcome: Equatable, Sendable {
    /// Definitive no-listener signal: missing socket file or refused connect.
    case dead
    /// The daemon replied; `otherClients` excludes this probe's connection.
    case alive(otherClients: Int)
    /// Ambiguous (wedged daemon, timeout, oversized path); never destroy on it.
    case unknown
  }

  static let infoPayloadSize = 552
  /// `sockaddr_un.sun_path` capacity including the NUL terminator.
  static let sunPathCapacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path)

  /// Blocking (bounded by `timeout`); call off the main thread.
  static func probe(socketPath: String, timeout: Duration = .milliseconds(100)) -> Outcome {
    switch requestInfo(socketPath: socketPath, timeout: timeout) {
    case .dead: .dead
    case .info(let info): .alive(otherClients: info.otherClients)
    case .unknown: .unknown
    }
  }

  /// The process the daemon started on the session's inner pty, normally its
  /// shell; `nil` without a reply or an attached client. The daemon reaps it only while shutting
  /// down, so the pid stays valid as long as the daemon answers.
  /// Blocking (bounded by `timeout`); call off the main thread.
  static func sessionRootPID(socketPath: String, timeout: Duration = .milliseconds(100)) -> pid_t? {
    guard case .info(let info) = requestInfo(socketPath: socketPath, timeout: timeout), info.rootPID > 0 else {
      return nil
    }
    // `zmx attach other` inside a pane moves its client away and leaves this session running unseen.
    guard info.otherClients > 0 else { return nil }
    return info.rootPID
  }

  private struct Info {
    let otherClients: Int
    let rootPID: pid_t
  }

  private enum Reply {
    case dead
    case info(Info)
    case unknown
  }

  private static func requestInfo(socketPath: String, timeout: Duration) -> Reply {
    let deadline = ContinuousClock.now + timeout
    let pathBytes = Array(socketPath.utf8)
    guard pathBytes.count < sunPathCapacity else { return .unknown }

    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return .unknown }
    defer { close(descriptor) }
    let flags = fcntl(descriptor, F_GETFL, 0)
    guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else { return .unknown }

    switch connect(descriptor, path: pathBytes, deadline: deadline) {
    case .dead: return .dead
    case .unknown: return .unknown
    case .connected: break
    }

    let request = ZmxIPCFrameDecoder.request(tag: ZmxIPCTag.info)
    guard writeAll(descriptor, bytes: request, deadline: deadline) else { return .unknown }

    return readInfoReply(descriptor, deadline: deadline)
  }

  private enum ConnectResult {
    case connected
    case dead
    case unknown
  }

  private static func connect(_ descriptor: Int32, path: [UInt8], deadline: ContinuousClock.Instant) -> ConnectResult {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { sunPath in
      sunPath.copyBytes(from: path)
    }
    let result = withUnsafePointer(to: &addr) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if result == 0 { return .connected }
    switch errno {
    case ENOENT, ECONNREFUSED:
      return .dead
    case EINPROGRESS:
      guard poll(descriptor, events: POLLOUT, deadline: deadline) else { return .unknown }
      var soError: Int32 = 0
      var soErrorLen = socklen_t(MemoryLayout<Int32>.size)
      guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &soError, &soErrorLen) == 0 else { return .unknown }
      switch soError {
      case 0: return .connected
      case ENOENT, ECONNREFUSED: return .dead
      default: return .unknown
      }
    default:
      return .unknown
    }
  }

  private static func writeAll(_ descriptor: Int32, bytes: [UInt8], deadline: ContinuousClock.Instant) -> Bool {
    var sent = 0
    while sent < bytes.count {
      let written = bytes.withUnsafeBytes { buffer in
        write(descriptor, buffer.baseAddress! + sent, bytes.count - sent)
      }
      if written > 0 {
        sent += written
        continue
      }
      guard errno == EAGAIN || errno == EINTR else { return false }
      guard poll(descriptor, events: POLLOUT, deadline: deadline) else { return false }
    }
    return true
  }

  /// Reads until an `Info` message arrives, skipping interleaved broadcasts
  /// (`zmx print` reaches every accepted connection).
  private static func readInfoReply(_ descriptor: Int32, deadline: ContinuousClock.Instant) -> Reply {
    var decoder = ZmxIPCFrameDecoder()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      let received = chunk.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
      if received > 0 {
        guard let frames = try? decoder.decode(Array(chunk[..<received])) else { return .unknown }
        if let info = frames.lazy.compactMap(parseInfo).first { return .info(info) }
        continue
      }
      // EOF or reset mid-handshake is ambiguous, not proof the session died.
      if received == 0 { return .unknown }
      guard errno == EAGAIN || errno == EINTR else { return .unknown }
      guard poll(descriptor, events: POLLIN, deadline: deadline) else { return .unknown }
    }
  }

  private static func parseInfo(_ frame: ZmxIPCFrame) -> Info? {
    guard frame.tag == ZmxIPCTag.info, frame.payload.count == infoPayloadSize else { return nil }
    return Info(
      otherClients: Int(clamping: littleEndianUInt64(frame.payload, at: 0)),
      rootPID: pid_t(bitPattern: littleEndianUInt32(frame.payload, at: 8))
    )
  }

  private static func littleEndianUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
    (0..<4).reduce(UInt32(0)) { value, index in
      value | (UInt32(bytes[offset + index]) << (8 * index))
    }
  }

  private static func littleEndianUInt64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
    (0..<8).reduce(UInt64(0)) { value, index in
      value | (UInt64(bytes[offset + index]) << (8 * index))
    }
  }

  /// Waits for `events` until `deadline`; false on timeout or poll failure.
  private static func poll(_ descriptor: Int32, events: Int32, deadline: ContinuousClock.Instant) -> Bool {
    while true {
      let remaining = ContinuousClock.now.duration(to: deadline)
      guard remaining > .zero else { return false }
      let milliseconds = Int32(
        clamping: remaining.components.seconds * 1000 + remaining.components.attoseconds / 1_000_000_000_000_000
      )
      var pollFD = pollfd(fd: descriptor, events: Int16(events), revents: 0)
      let ready = Darwin.poll(&pollFD, 1, max(1, milliseconds))
      if ready > 0 { return true }
      if ready == 0 { return false }
      guard errno == EINTR else { return false }
    }
  }
}
