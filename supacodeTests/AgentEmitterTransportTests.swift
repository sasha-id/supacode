import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Runs the generated in-process emitters (Pi, OMP, Hermes) for real against a
/// live signals socket. Their bodies are string literals with no compiler or
/// interpreter behind them at build time, so this is the only check that they
/// parse at all and that the envelope they put on the wire is the one the app
/// parses back.
@MainActor
struct AgentEmitterTransportTests {
  private struct Captured: Sendable {
    let id: String
    let metadata: String
    let surfaceID: UUID
  }

  private struct RunResult: Sendable {
    let status: Int32
    let standardError: String
  }

  // MARK: - Harness

  private static func makeTempDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: "AgentEmitterTransportTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  /// Runs off the main actor: the server hops signal dispatch to the main actor,
  /// so blocking it on `waitUntilExit` would deadlock against the emitter's ack.
  private nonisolated static func run(
    _ executable: String,
    _ arguments: [String],
    environment: [String: String]
  ) async -> RunResult {
    await Task.detached {
      let process = Process()
      process.executableURL = URL(filePath: executable)
      process.arguments = arguments
      process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
      process.standardOutput = FileHandle.nullDevice
      let errors = Pipe()
      process.standardError = errors
      do {
        try process.run()
      } catch {
        return RunResult(status: -1, standardError: "\(error)")
      }
      let errorData = errors.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      return RunResult(
        status: process.terminationStatus,
        standardError: String(bytes: errorData, encoding: .utf8) ?? "")
    }.value
  }

  /// Node runs the `.ts` bodies directly via type stripping (22.18+). Absent a
  /// usable Node the extension tests are skipped rather than passed;
  /// the Hermes test still covers the shared envelope.
  private nonisolated static var nodeExecutable: String? {
    let searchPaths = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":") ?? []
    let candidates =
      ["/opt/homebrew/bin/node", "/usr/local/bin/node"] + searchPaths.map { "\($0)/node" }
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
  }

  /// What a shell that outlived an app restart still exports: the control socket
  /// is named after the dead app's pid. Every emitter must dial the stable
  /// signals path instead when both are present.
  private nonisolated static let staleControlSocket = "/tmp/supacode-tests/gone/pid-1"

  private func makeServer() -> AgentHookSocketServer {
    AgentHookSocketServer(socketPathOverride: "/tmp/supacode-tests/\(UUID().uuidString)")
  }

  /// Bridges the server's signal callback into a stream with a watchdog, so a
  /// silent emitter fails the test instead of hanging the suite.
  private func captureSignals(
    _ server: AgentHookSocketServer
  ) -> (AsyncStream<Captured>, Task<Void, Never>) {
    let (signals, continuation) = AsyncStream.makeStream(of: Captured.self)
    server.onContextSignal = { id, metadata, surfaceID in
      continuation.yield(Captured(id: id, metadata: metadata, surfaceID: surfaceID))
    }
    let watchdog = Task {
      try? await Task.sleep(for: HangGuard.duration)
      continuation.finish()
    }
    return (signals, watchdog)
  }

  /// Loads a generated extension under Node and calls its default export with a
  /// stub host, which is what fires `session_start` on load.
  private func expectExtensionSignalsOverTheSocket(agent: String, indexTs: String) async throws {
    let node = try #require(Self.nodeExecutable)
    let server = makeServer()
    defer { server.shutdown() }
    let signalPath = try #require(server.signalSocketPath)
    let (signals, watchdog) = captureSignals(server)
    defer { watchdog.cancel() }

    let directory = try Self.makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let indexURL = directory.appending(path: "index.ts", directoryHint: .notDirectory)
    try indexTs.write(to: indexURL, atomically: true, encoding: .utf8)

    let surfaceID = UUID()
    let result = await Self.run(
      node,
      [
        "--input-type=module", "-e",
        "const m = await import('file://\(indexURL.path(percentEncoded: false))');"
          + " m.default({ on() {} });",
      ],
      environment: [
        "SUPACODE_SURFACE_ID": surfaceID.uuidString,
        AgentPresenceOSC.signalSocketEnvVar: signalPath,
        AgentPresenceOSC.socketEnvVar: Self.staleControlSocket,
      ])
    guard result.status == 0 else {
      Issue.record("node rejected the generated \(agent) extension: \(result.standardError)")
      return
    }

    var iterator = signals.makeAsyncIterator()
    let signal = try #require(await iterator.next())
    #expect(signal.id == agent)
    #expect(signal.surfaceID == surfaceID)
    // The pid rides along so the app's liveness sweep can reap a crashed agent.
    #expect(signal.metadata.hasPrefix("event=session_start;pid="))
  }

  // MARK: - Extensions

  @Test(.enabled(if: nodeExecutable != nil)) func thePiExtensionSignalsOverTheSocket() async throws {
    try await expectExtensionSignalsOverTheSocket(agent: "pi", indexTs: PiExtensionContent.indexTs)
  }

  @Test(.enabled(if: nodeExecutable != nil)) func thePiExtensionNotifiesOnlyForTheRunsOwnAnswer() async throws {
    let node = try #require(Self.nodeExecutable)
    let server = makeServer()
    defer { server.shutdown() }
    let signalPath = try #require(server.signalSocketPath)
    let (signals, watchdog) = captureSignals(server)
    defer { watchdog.cancel() }

    let directory = try Self.makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let indexURL = directory.appending(path: "index.ts", directoryHint: .notDirectory)
    try PiExtensionContent.indexTs.write(to: indexURL, atomically: true, encoding: .utf8)

    // Two runs in one session: an answer followed by an empty reply, then an empty reply alone.
    let result = await Self.run(
      node,
      [
        "--input-type=module", "-e",
        """
        const m = await import('file://\(indexURL.path(percentEncoded: false))');
        const handlers = {};
        m.default({ on(event, handler) { handlers[event] = handler; } });
        const reply = (...content) => ({ role: 'assistant', content });
        const answer = reply({ type: 'text', text: 'the answer' });
        const ctx = { sessionManager: { getEntries: () => [{ type: 'message', message: answer }] } };
        handlers.agent_end({ type: 'agent_end', messages: [answer, reply()] }, ctx);
        handlers.agent_end({ type: 'agent_end', messages: [reply()] }, ctx);
        await handlers.session_shutdown({}, ctx);
        """,
      ],
      environment: [
        "SUPACODE_SURFACE_ID": UUID().uuidString,
        AgentPresenceOSC.signalSocketEnvVar: signalPath,
        AgentPresenceOSC.socketEnvVar: Self.staleControlSocket,
      ])
    guard result.status == 0 else {
      Issue.record("node rejected the generated pi extension: \(result.standardError)")
      return
    }

    var notifications: [String] = []
    var idleCount = 0
    // The two runs and the shutdown each end in `idle`, and the emit queue keeps the order.
    for await signal in signals {
      if signal.metadata.hasPrefix("kind=notify") { notifications.append(signal.metadata) }
      if signal.metadata.hasPrefix("event=idle") { idleCount += 1 }
      if idleCount == 3 { break }
    }
    #expect(idleCount == 3)
    let body = Data("the answer".utf8).base64EncodedString()
    #expect(notifications == ["kind=notify;title=;body=\(body)"])
  }

  @Test(.enabled(if: nodeExecutable != nil)) func theOmpExtensionSignalsOverTheSocket() async throws {
    try await expectExtensionSignalsOverTheSocket(agent: "omp", indexTs: OmpExtensionContent.indexTs)
  }

  // MARK: - Hermes

  @Test func theHermesPluginSignalsOverTheSocket() async throws {
    let server = makeServer()
    defer { server.shutdown() }
    let signalPath = try #require(server.signalSocketPath)
    let (signals, watchdog) = captureSignals(server)
    defer { watchdog.cancel() }

    let directory = try Self.makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try HermesPluginContent.module().write(
      to: directory.appending(path: "supacode_presence.py", directoryHint: .notDirectory),
      atomically: true,
      encoding: .utf8)

    let surfaceID = UUID()
    let result = await Self.run(
      "/usr/bin/python3",
      ["-c", "import supacode_presence as m; m._emit_presence('busy')"],
      environment: [
        "PYTHONPATH": directory.path(percentEncoded: false),
        "PYTHONDONTWRITEBYTECODE": "1",
        "SUPACODE_SURFACE_ID": surfaceID.uuidString,
        AgentPresenceOSC.signalSocketEnvVar: signalPath,
        AgentPresenceOSC.socketEnvVar: Self.staleControlSocket,
      ])
    guard result.status == 0 else {
      Issue.record("python rejected the generated Hermes module: \(result.standardError)")
      return
    }

    var iterator = signals.makeAsyncIterator()
    let signal = try #require(await iterator.next())
    #expect(signal.id == "hermes")
    #expect(signal.surfaceID == surfaceID)
    #expect(signal.metadata.hasPrefix("event=busy;pid="))
  }

  @Test func theHermesPluginSurvivesAnUnreachableSocket() async throws {
    // The plugin runs inside the agent turn, so a dead socket must drop the
    // signal quietly — neither raising out of the hook nor falling through to
    // the terminal, which would paint an OSC into the agent's own render.
    let directory = try Self.makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try HermesPluginContent.module().write(
      to: directory.appending(path: "supacode_presence.py", directoryHint: .notDirectory),
      atomically: true,
      encoding: .utf8)

    let result = await Self.run(
      "/usr/bin/python3",
      ["-c", "import supacode_presence as m; m._emit_presence('busy'); m._emit_notification('t', 'b')"],
      environment: [
        "PYTHONPATH": directory.path(percentEncoded: false),
        "PYTHONDONTWRITEBYTECODE": "1",
        "SUPACODE_SURFACE_ID": UUID().uuidString,
        AgentPresenceOSC.socketEnvVar: directory.appending(path: "absent.sock").path(percentEncoded: false),
      ])
    #expect(result.status == 0)
    #expect(result.standardError.isEmpty)
  }
}
