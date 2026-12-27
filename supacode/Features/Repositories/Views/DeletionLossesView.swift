import SupacodeSettingsShared
import SwiftUI

/// What a worktree loses and which agents stop, one below the other.
struct DeletionLossesView: View {
  /// `nil` leaves the files out: unknown, or not at stake.
  let details: DeletionDetails?
  let agents: [AgentStatus]
  let otherTerminals: Int

  var body: some View {
    let facts = Self.facts(details: details, agents: agents, otherTerminals: otherTerminals)
    if !facts.isEmpty { KitFactList(facts) }
  }

  static func facts(details: DeletionDetails?, agents: [AgentStatus], otherTerminals: Int) -> [KitFact] {
    var facts: [KitFact] = []
    if let changed = details?.changedFiles, changed.count > 0 {
      facts.append(
        KitFact(
          "\(changed.count) changed file\(changed.count == 1 ? "" : "s")", mark: .icon(.diff),
          detail: changed.joined(by: ", "), isMonospaced: true))
    }
    if let commits = details?.unpushedCommits, commits.count > 0 {
      facts.append(
        KitFact(
          "\(commits.count) commit\(commits.count == 1 ? " that is" : "s that are") not pushed", mark: .icon(.branch),
          detail: commits.joined(by: "; ")))
    }
    if let ignored = details?.ignored, ignored.count > 0 {
      facts.append(
        KitFact(
          ignored.count == 1 ? "1 ignored file or folder" : "\(ignored.count) ignored files and folders",
          mark: .icon(.file), detail: ignored.joined(by: ", "), isMonospaced: true))
    }
    if details?.hasUncheckedSubmodules == true {
      facts.append(
        KitFact("Submodules", mark: .icon(.branch), detail: "Their contents were not checked and may be lost"))
    }
    let lines = agentLines(agents)
    for (index, line) in lines.enumerated() {
      let terminals =
        index == lines.count - 1 && otherTerminals > 0
        ? ", with \(otherTerminals) other terminal\(otherTerminals == 1 ? "" : "s")" : ""
      facts.append(
        KitFact(
          line.title, mark: .status(line.status),
          detail: "\(line.tabs == 1 ? "It" : "They") will be stopped\(terminals)"))
    }
    return facts
  }

  struct AgentLine {
    let status: ActivityStatus
    let text: String
    var tabs = 1

    var title: String { tabs == 1 ? text : "\(text) in \(tabs) tabs" }
  }

  /// "Claude Code needs you", and once only when several tabs say the same.
  static func agentLines(_ agents: [AgentStatus]) -> [AgentLine] {
    var lines: [AgentLine] = []
    for agent in agents {
      let says =
        switch agent.state.status {
        case .waiting: "needs you"
        case .failed: "failed"
        default: "is working"
        }
      let text = "\(agent.agent.displayName) \(says)"
      if let index = lines.firstIndex(where: { $0.text == text }) {
        lines[index].tabs += 1
      } else {
        lines.append(AgentLine(status: agent.state.status, text: text))
      }
    }
    return lines
  }
}

extension DeletionDetails.Names {
  fileprivate func joined(by separator: String) -> String {
    names.joined(separator: separator) + (count > names.count ? " and \(count - names.count) more" : "")
  }
}
