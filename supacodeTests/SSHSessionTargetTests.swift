import Foundation
import Testing

@testable import SupacodeSettingsShared

nonisolated struct SSHSessionTargetTests {
  struct Accepted: CustomTestStringConvertible {
    let arguments: [String]
    let connectionArguments: [String]
    let destination: String

    init(_ arguments: [String], _ connectionArguments: [String], _ destination: String) {
      self.arguments = arguments
      self.connectionArguments = connectionArguments
      self.destination = destination
    }

    var testDescription: String { arguments.joined(separator: " ") }
  }

  @Test(arguments: [
    // Destinations stay as typed.
    Accepted(["ssh", "devbox"], [], "devbox"),
    Accepted(["/usr/bin/ssh", "devbox"], [], "devbox"),
    Accepted(["ssh", "me@example.com"], [], "me@example.com"),
    Accepted(["ssh", "ssh://me@example.com:2222"], [], "ssh://me@example.com:2222"),
    // Values, glued and separate.
    Accepted(["ssh", "-p", "2222", "devbox"], ["-p", "2222"], "devbox"),
    Accepted(["ssh", "-p2222", "devbox"], ["-p", "2222"], "devbox"),
    Accepted(["ssh", "-oUser=me", "-o", "Port 22", "devbox"], ["-o", "User=me", "-o", "Port 22"], "devbox"),
    Accepted(["ssh", "-J", "a@jump:22,b", "devbox"], ["-J", "a@jump:22,b"], "devbox"),
    Accepted(
      ["ssh", "-F", "cfg", "-l", "me", "-i", "key one", "-ikey2", "devbox"],
      ["-F", "cfg", "-l", "me", "-i", "key one", "-i", "key2"], "devbox"),
    // A value may look like an option.
    Accepted(["ssh", "-i", "-N", "devbox"], ["-i", "-N"], "devbox"),
    // Clusters.
    Accepted(["ssh", "-tp2222", "devbox"], ["-p", "2222"], "devbox"),
    Accepted(["ssh", "-Atp", "2222", "devbox"], ["-p", "2222"], "devbox"),
    // Dropped options take their value along.
    Accepted(
      [
        "ssh", "-46AaCgKkMnqTtvXxYy", "-1", "-2", "-B", "en0", "-b", "::1", "-c", "aes",
        "-D", "1080", "-E", "log", "-e", "none", "-I", "lib", "-L", "1:a:2", "-m", "mac",
        "-R", "3:b:4", "-w", "0", "-L5:c:6", "devbox",
      ], [], "devbox"),
    // Options after the destination, then the remote command.
    Accepted(["ssh", "devbox", "-p", "22", "-t"], ["-p", "22"], "devbox"),
    Accepted(["ssh", "-t", "devbox", "-p22", "tmux", "-p", "33", "-N"], ["-p", "22"], "devbox"),
    Accepted(["ssh", "devbox", "tmux", "attach"], [], "devbox"),
    Accepted(["ssh", "devbox", "-", "-p", "33"], [], "devbox"),
    // `--` ends the options, before and after the destination.
    Accepted(["ssh", "-p", "22", "--", "devbox"], ["-p", "22"], "devbox"),
    Accepted(["ssh", "--", "devbox", "-N"], [], "devbox"),
    Accepted(["ssh", "devbox", "--", "-N"], [], "devbox"),
  ])
  func readsTheDestinationAndItsConnectionOptions(_ accepted: Accepted) {
    #expect(
      SSHSessionTarget(arguments: accepted.arguments)
        == SSHSessionTarget(
          connectionArguments: accepted.connectionArguments, destination: accepted.destination)
    )
  }

  /// ssh keeps the first user and port it reads, so a destination that names one
  /// beats a later option. The upload lists its options first, which would turn
  /// that around and reach another account or server.
  @Test(arguments: [
    Accepted(["ssh", "me@devbox", "-l", "other", "-p", "22"], ["-p", "22"], "me@devbox"),
    Accepted(["ssh", "me@devbox", "-o", "User=other", "-ouser other"], [], "me@devbox"),
    Accepted(["ssh", "ssh://devbox:22", "-p", "33", "-l", "me"], ["-l", "me"], "ssh://devbox:22"),
    Accepted(["ssh", "ssh://devbox:22", "-o", " port = 33", "-oIPQoS=none"], ["-o", "IPQoS=none"], "ssh://devbox:22"),
    Accepted(["ssh", "ssh://[::1]", "-p", "33"], ["-p", "33"], "ssh://[::1]"),
    Accepted(["ssh", "ssh://[::1]:22/", "-p", "33"], [], "ssh://[::1]:22/"),
    Accepted(["ssh", "-l", "first", "-p", "33", "me@devbox"], ["-l", "first", "-p", "33"], "me@devbox"),
  ])
  func dropsAnOptionTheEarlierDestinationOverrules(_ accepted: Accepted) {
    #expect(
      SSHSessionTarget(arguments: accepted.arguments)
        == SSHSessionTarget(
          connectionArguments: accepted.connectionArguments, destination: accepted.destination)
    )
  }

  @Test(arguments: [
    // Not ssh.
    [], ["sshd", "devbox"], ["/usr/bin/scp", "devbox"], ["ssh-add", "devbox"],
    // No destination.
    ["ssh"], ["ssh", "-t"], ["ssh", "-p", "22"], ["ssh", "--"], ["ssh", ""], ["ssh", "-"], ["ssh", "--", "-devbox"],
    // Unknown option or missing value.
    ["ssh", "-Z", "devbox"], ["ssh", "-tZ", "devbox"], ["ssh", "--port", "devbox"], ["ssh", "devbox", "-Z"],
    ["ssh", "devbox", "-p"], ["ssh", "devbox", "-tL"],
    // Not an interactive session.
    ["ssh", "-N", "devbox"], ["ssh", "-f", "devbox"], ["ssh", "-s", "devbox", "sftp"], ["ssh", "-G", "devbox"],
    ["ssh", "-V"], ["ssh", "-V", "devbox"], ["ssh", "-Q", "cipher"], ["ssh", "-Q", "cipher", "devbox"],
    ["ssh", "-O", "check", "devbox"], ["ssh", "-W", "host:22", "devbox"], ["ssh", "-Whost:22", "devbox"],
    ["ssh", "-tN", "devbox"], ["ssh", "devbox", "-N"],
    ["ssh", "-o", "SessionType=none", "devbox"], ["ssh", "devbox", "-osessiontype subsystem", "sftp"],
    // The upload could reach another host than the session did.
    ["ssh", "-P", "tag", "devbox"], ["ssh", "devbox", "-Ptag"], ["ssh", "-S", "ctl", "devbox"],
    ["ssh", "-tSctl", "devbox"],
    ["ssh", "ssh://devbox:22", "-o", "\"Port\" 33"],
  ])
  func refusesAnythingElse(_ arguments: [String]) {
    #expect(SSHSessionTarget(arguments: arguments) == nil)
  }
}
