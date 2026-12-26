import Clocks
import ComposableArchitecture
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct RemoteConnectionFormFeatureTests {
  struct Failure: Sendable {
    var exitCode: Int32 = 255
    let stderr: String
    let expected: RemoteConnectionProblem
  }

  /// What OpenSSH prints, with its exit code.
  nonisolated static let failures: [Failure] = [
    Failure(
      stderr: "ssh: Could not resolve hostname biuld-box: nodename nor servname provided, or not known",
      expected: .unknownHost),
    Failure(
      stderr: """
        ** Authorized use only. Connection problems? Call 1234. **
        Load key "/Users/dev/.ssh/id_ed25519": Permission denied
        dev@build-box: Permission denied (publickey,password).
        Connection to build-box closed.
        """,
      expected: .refusedKey),
    Failure(
      stderr: """
        ** Authorized use only **
        dev@build-box: Permission denied (password,keyboard-interactive).
        """,
      expected: .onlyPassword),
    Failure(
      stderr: """
        @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
        @    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
        @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
        IT IS POSSIBLE THAT SOMEONE IS DOING SOMETHING NASTY!
        Someone could be eavesdropping on you right now (man-in-the-middle attack)!
        It is also possible that a host key has just been changed.
        The fingerprint for the ED25519 key sent by the remote host is
        SHA256:0000000000000000000000000000000000000000000.
        Please contact your system administrator.
        Add correct host key in /Users/dev/.ssh/known_hosts to get rid of this message.
        Offending ED25519 key in /Users/dev/.ssh/known_hosts:7
        Host key for build-box has changed and you have requested strict checking.
        Host key verification failed.
        """,
      expected: .changedHostKey),
    Failure(
      stderr: """
        No ED25519 host key is known for build-box and you have requested strict checking.
        Host key verification failed.
        """,
      expected: .unknownHostKey),
    Failure(
      stderr: "Received disconnect from 10.0.0.1 port 22:2: Too many authentication failures", expected: .refusedKey),
    Failure(stderr: "ssh: connect to host build-box port 22: Operation timed out", expected: .noAnswer),
    Failure(stderr: "Connection timed out during banner exchange", expected: .noAnswer),
    Failure(stderr: "Timeout, server build-box not responding.", expected: .noAnswer),
    Failure(
      stderr: "ssh: connect to host build-box port 22: Connection refused",
      expected: .other("ssh: connect to host build-box port 22: Connection refused")),
    // All that ssh says when it may not ask.
    Failure(stderr: "Host key verification failed.\r\n", expected: .unknownHostKey),
    Failure(
      stderr: """
        @       WARNING: REVOKED HOST KEY DETECTED!               @
        Host key verification failed.
        """,
      expected: .other("Host key verification failed.")),
    // The host answered: a folder that may not be entered is no refused key.
    Failure(
      exitCode: 1, stderr: "sh: line 6: cd: /root: Permission denied",
      expected: .other("sh: line 6: cd: /root: Permission denied")),
    Failure(exitCode: 127, stderr: "", expected: .other("ssh ended with code 127.")),
  ]

  @Test(arguments: failures)
  func causeFromSSHOutput(failure: Failure) {
    let error = ShellClientError(command: "ssh", stdout: "", stderr: failure.stderr, exitCode: failure.exitCode)
    #expect(RemoteConnectionProblem(error) == failure.expected)
  }

  @Test func timeoutIsNoAnswer() async {
    let clock = TestClock()
    let store = makeStore(server: "build-box") {
      $0.continuousClock = clock
      $0[ShellClient.self] = Self.shell {
        try await Task.never()
      }
    }
    await store.send(.submitButtonTapped) { $0.isValidating = true }
    #expect(store.state.canSubmit == false)
    await clock.advance(by: .seconds(9))
    #expect(store.state.isValidating)
    await clock.advance(by: .seconds(1))
    await store.receive(\.resolutionFinished) {
      $0.isValidating = false
      $0.problem = .noAnswer
    }
    #expect(store.state.hostNote?.error == "build-box did not answer within 10 seconds.")
    #expect(store.state.submitTitle == "Try Again")
  }

  @Test func theFoundFolderIsSaved() async {
    let arguments = LockIsolated<[String]>([])
    let store = makeStore(server: " build-box ") {
      $0.continuousClock = TestClock()
      $0[ShellClient.self] = ShellClient(
        run: { _, passed, _ in
          arguments.setValue(passed)
          return ShellOutput(stdout: "/home/dev/ml-train", stderr: "", exitCode: 0)
        },
        runLoginImpl: { _, _, _, _ in ShellOutput(stdout: "", stderr: "", exitCode: 0) }
      )
    }
    #expect(store.state.remotePath == "~")
    await store.send(.submitButtonTapped) { $0.isValidating = true }
    await store.receive(\.resolutionFinished) { $0.isValidating = false }
    await store.receive(\.delegate.save)
    // It never waits for a password nobody can type.
    #expect(arguments.value.contains("BatchMode=yes"))
  }

  @Test func aMissingFolderIsSaidAtTheFolder() async {
    let store = makeStore(server: "build-box") {
      $0.continuousClock = TestClock()
      $0[ShellClient.self] = Self.shell { "supacode-nodir" }
    }
    await store.send(.submitButtonTapped) { $0.isValidating = true }
    await store.receive(\.resolutionFinished) {
      $0.isValidating = false
      $0.problem = .noFolder
    }
    #expect(store.state.hostNote == nil)
    #expect(store.state.folderNote?.error == "build-box has no such folder.")
    // Looking under Advanced keeps the message, an edit takes it away.
    await store.send(.set(\.showsAdvanced, true)) { $0.showsAdvanced = true }
    // So does the field, which writes its text back when it gets the focus.
    await store.send(.set(\.remotePath, "~"))
    await store.send(.set(\.server, "build-box"))
    await store.send(.set(\.remotePath, "~/ml-train")) {
      $0.remotePath = "~/ml-train"
      $0.problem = nil
    }
  }

  /// No ssh runs: that would set `isValidating` first.
  @Test(arguments: ["-oProxyCommand=touch /tmp/x", "-v", "build box", "build/box"])
  func aNameThatCannotBeAHostNeverReachesSSH(server: String) async {
    let store = makeStore(server: server) { _ in }
    await store.send(.submitButtonTapped) { $0.problem = .unknownHost }
    #expect(store.state.hostNote?.fix == "Check the spelling.")
  }

  @Test(arguments: [
    ("22a", false), ("0", false), ("65536", false), ("+22", false), ("65535", true), (" 22 ", true), ("", true),
  ])
  func portRange(port: String, isValid: Bool) {
    let state = RemoteConnectionFormFeature.State(server: "build-box", port: port)
    #expect(state.canSubmit == isValid)
    #expect((state.portNote == nil) == isValid)
    if let note = state.portNote {
      #expect(note.error == "A port is a number from 1 to 65535.")
      #expect(note.fix == "Leave it blank to use the SSH config.")
    }
  }

  @Test func advancedStaysOpenWhileThePortIsWrong() async {
    let store = TestStore(initialState: RemoteConnectionFormFeature.State(server: "build-box", port: "22a")) {
      RemoteConnectionFormFeature()
    }
    await store.send(.set(\.showsAdvanced, false))
    #expect(store.state.showsAdvanced)
    await store.send(.set(\.port, "22")) { $0.port = "22" }
    await store.send(.set(\.showsAdvanced, false)) { $0.showsAdvanced = false }
  }

  @Test func hostsFromTheConfigAreOffered() async {
    let hosts = [SSHConfigHost(alias: "build-box", user: "dev"), SSHConfigHost(alias: "gpu-lab", user: "trainer")]
    let store = makeStore(server: "") { $0[SSHConfigHosts.self] = SSHConfigHosts { hosts } }
    await store.send(.task)
    await store.receive(\.hostsLoaded) { $0.hosts = hosts }
    #expect(store.state.suggestions == hosts)
    await store.send(.set(\.server, "GPU")) { $0.server = "GPU" }
    #expect(store.state.suggestions.map(\.alias) == ["gpu-lab"])
    await store.send(.set(\.server, "gpu-lab")) { $0.server = "gpu-lab" }
    #expect(store.state.suggestions.isEmpty)
    #expect(store.state.configHost?.user == "trainer")
  }

  @Test func editIsFilledIn() {
    let state = RemoteConnectionFormFeature.State.editing(
      host: RemoteHost(alias: "gpu-lab", username: "trainer"), remotePath: "/home/trainer/tile-server",
      repositoryID: "trainer@gpu-lab/home/trainer/tile-server")
    #expect(state.showsAdvanced)
    #expect(state.submitTitle == "Save")
    #expect(state.canSubmit)
  }

  @Test func cancelDelegatesCancel() async {
    let store = makeStore(server: "") { _ in }
    await store.send(.cancelButtonTapped)
    await store.receive(\.delegate.cancel)
  }

  private func makeStore(
    server: String, _ dependencies: (inout DependencyValues) -> Void
  ) -> TestStoreOf<RemoteConnectionFormFeature> {
    TestStore(initialState: RemoteConnectionFormFeature.State(server: server)) {
      RemoteConnectionFormFeature()
    } withDependencies: {
      dependencies(&$0)
    }
  }

  private static func shell(_ answer: @escaping @Sendable () async throws -> String) -> ShellClient {
    ShellClient(
      run: { _, _, _ in ShellOutput(stdout: try await answer(), stderr: "", exitCode: 0) },
      runLoginImpl: { _, _, _, _ in ShellOutput(stdout: "", stderr: "", exitCode: 0) }
    )
  }
}
