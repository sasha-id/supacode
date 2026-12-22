import Foundation

/// The host an interactive `ssh` process is connected to, reduced to what a second
/// connection to the same place needs.
public nonisolated struct SSHSessionTarget: Equatable, Sendable {
  /// The `-p`, `-l`, `-i`, `-F`, `-J` and `-o` options, in their original order.
  public let connectionArguments: [String]
  /// The destination exactly as typed: an alias, `user@host` or an `ssh://` URL.
  public let destination: String

  public init(connectionArguments: [String], destination: String) {
    self.connectionArguments = connectionArguments
    self.destination = destination
  }

  /// Parses the argv of a running `ssh`, `arguments[0]` included. `nil` unless it
  /// is an interactive session to one certain destination.
  public init?(arguments: [String]) {
    guard arguments.first?.split(separator: "/").last == "ssh" else { return nil }
    var scanner = OptionScanner(arguments: arguments)
    guard var options = scanner.scan(), scanner.index < arguments.count else { return nil }
    let destination = arguments[scanner.index]
    guard !destination.isEmpty, !destination.hasPrefix("-") else { return nil }
    // Without a `--`, ssh reads a second run of options behind the destination.
    if arguments[scanner.index - 1] != "--" {
      scanner.index += 1
      guard let trailing = scanner.scan() else { return nil }
      // ssh keeps the first user and port it reads. The new command line lists the
      // options first, so one the destination already overruled has to go.
      let settled = Self.settings(in: destination)
      options += trailing.filter { !settled.contains($0.setting) }
    }
    // `none` and `subsystem` are -N and -s. A quoted keyword would slip past the filter above.
    guard !options.contains(where: { $0.setting == "sessiontype" || $0.setting.contains("\"") }) else { return nil }
    self.init(
      connectionArguments: options.filter { "pliFJo".contains($0.letter) }.flatMap { ["-\($0.letter)", $0.value] },
      destination: destination
    )
  }

  private static func settings(in destination: String) -> Set<String> {
    var settings: Set<String> = []
    if destination.contains("@") {
      settings.insert("user")
    }
    if destination.hasPrefix("ssh://"), destination.contains(/:[^:\/@\]]+\/?$/) {
      settings.insert("port")
    }
    return settings
  }

  /// The `getopt` loop of OpenSSH's `ssh.c`.
  private struct OptionScanner {
    struct Option {
      let letter: Character
      let value: String

      /// The lowercased `ssh_config` keyword a user or port option stands for.
      var setting: String {
        switch letter {
        case "l": "user"
        case "p": "port"
        case "o": value.trimmingPrefix(while: \.isWhitespace).prefix { !$0.isWhitespace && $0 != "=" }.lowercased()
        default: ""
        }
      }
    }

    // -N, -f, -s, -G, -V, -Q, -O and -W are absent on purpose: they do not open an
    // interactive session, so they end the scan like an unknown option. So do -P and
    // -S: the tag or the shared master they name can lead to another host.
    private static let flags = Set("1246AaCgKkMnqTtvXxYy")
    private static let optionsWithValue = Set("BbcDEeFIiJLlmopRw")

    let arguments: [String]
    var index = 1

    /// Reads options up to the first other argument or past a `--`, and returns the
    /// ones with a value. `nil` on an option that rules the session out.
    mutating func scan() -> [Option]? {
      var options: [Option] = []
      while index < arguments.count, arguments[index].hasPrefix("-"), arguments[index] != "-" {
        var rest = arguments[index].dropFirst()
        index += 1
        if rest == "-" { break }
        while let letter = rest.popFirst() {
          if Self.flags.contains(letter) { continue }
          guard Self.optionsWithValue.contains(letter) else { return nil }
          if rest.isEmpty {
            guard index < arguments.count else { return nil }
            rest = arguments[index][...]
            index += 1
          }
          options.append(Option(letter: letter, value: String(rest)))
          break
        }
      }
      return options
    }
  }
}
