import Foundation
import SupacodeSettingsFeature

/// What the command line and links can do, as one list.
enum CommandReference {
  enum Topic: String, CaseIterable {
    case examples = "Examples"
    case worktrees = "Worktrees"
    case tabs = "Tabs"
    case panes = "Panes"
    case repositories = "Repositories"
    case settings = "Settings"
    case app = "App"
    case options = "Options"
  }

  enum Form: String, CaseIterable {
    case commands = "Commands"
    case links = "Links"
  }

  /// Parts of a command or link in [brackets] can be left out; those in <angle brackets> stand for a value.
  struct Entry: Identifiable {
    let title: String
    let command: String?
    let link: String?
    /// The link opens a question before it does anything. Commands follow the setting for them.
    let linkAsksFirst: Bool
    /// The command to use now, for one that is going away.
    let replacement: String?

    var id: String { title }

    init(
      _ title: String, _ command: String? = nil, link: String? = nil, asks: Bool = false, use replacement: String? = nil
    ) {
      self.title = title
      self.command = command
      self.link = link
      linkAsksFirst = asks
      self.replacement = replacement
    }

    func text(as form: Form) -> String? {
      switch form {
      case .commands: command
      case .links: link
      }
    }
  }

  struct Section: Identifiable {
    let topic: Topic
    let entries: [Entry]

    var id: Topic { topic }
  }

  /// Every word has to be in the plain words or in the command or link that is shown.
  static func sections(matching query: String, as form: Form, withOutdated: Bool) -> [Section] {
    let words = SettingsSearch.words(in: query)
    return Topic.allCases.compactMap { topic in
      let entries = entries(of: topic).filter { entry in
        guard let text = entry.text(as: form), withOutdated || entry.replacement == nil else { return false }
        return words.allSatisfy { word in
          entry.title.localizedStandardContains(word) || text.localizedStandardContains(word)
        }
      }
      return entries.isEmpty ? nil : Section(topic: topic, entries: entries)
    }
  }

  static func entries(of topic: Topic) -> [Entry] {
    switch topic {
    case .examples: examples
    case .worktrees: worktrees
    case .tabs: tabs
    case .panes: panes
    case .repositories: repositories
    case .settings: settings
    case .app: app
    case .options: options
    }
  }

  private static let examples: [Entry] = [
    Entry(
      "Start a branch from main", "supacode repo worktree-new --branch feature/map --base main",
      link: "supacode://repo/<repository>/worktree/new?branch=feature/map&base=main", asks: true),
    Entry(
      "Run the tests in a new tab", #"supacode tab new -w <id> -i "npm test""#,
      link: "supacode://worktree/<id>/tab/new?input=npm%20test", asks: true),
  ]

  private static let worktrees: [Entry] = [
    Entry("Go to a worktree", "supacode worktree focus [-w <id>]", link: "supacode://worktree/<id>"),
    Entry(
      "List worktrees",
      "supacode worktree list [--focused] [--with-status] [--not-archived | --status main|pinned|unpinned|archived]"),
    Entry("Show whether a worktree is pinned, archived or focused", "supacode worktree status [-w <id>]"),
    Entry(
      "Run a script", "supacode worktree run [-w <id>] [-c <script>]", link: "supacode://worktree/<id>/run",
      asks: true),
    Entry("Run a certain script", link: "supacode://worktree/<id>/script/<script>/run", asks: true),
    Entry(
      "Stop a script", "supacode worktree stop [-w <id>] [-c <script>]", link: "supacode://worktree/<id>/stop",
      asks: true),
    Entry("Stop a certain script", link: "supacode://worktree/<id>/script/<script>/stop", asks: true),
    Entry("List the scripts of a worktree", "supacode worktree script list [-w <id>]"),
    Entry("Pin a worktree", "supacode worktree pin [-w <id>]", link: "supacode://worktree/<id>/pin"),
    Entry("Unpin a worktree", "supacode worktree unpin [-w <id>]", link: "supacode://worktree/<id>/unpin"),
    Entry(
      "Give a worktree its own title and color",
      "supacode worktree appearance [-w <id>] [--title <title>] [--color <color>]",
      link: "supacode://worktree/<id>/appearance?title=<title>[&color=<color>]"),
    Entry(
      "Archive a worktree", "supacode worktree archive -w <id>", link: "supacode://worktree/<id>/archive", asks: true),
    Entry(
      "Bring back an archived worktree", "supacode worktree unarchive [-w <id>]",
      link: "supacode://worktree/<id>/unarchive"),
    Entry("Delete a worktree", "supacode worktree delete -w <id>", link: "supacode://worktree/<id>/delete", asks: true),
  ]

  private static let tabs: [Entry] = [
    Entry("Go to a tab", "supacode tab focus [-w <id>] [-t <id>]", link: "supacode://worktree/<id>/tab/<tab>"),
    Entry("List tabs", "supacode tab list [-w <id>] [--focused]"),
    Entry(
      "Open a tab", "supacode tab new [-w <id>] [--title <title>] [-p <id>] [-n <uuid>]",
      link: "supacode://worktree/<id>/tab/new[?title=<title>&pane=<pane>&id=<uuid>]"),
    Entry(
      "Run a command in a new tab",
      "supacode tab new [-w <id>] -i <command> [--title <title>] [-p <id>] [-n <uuid>]",
      link: "supacode://worktree/<id>/tab/new?input=<command>[&title=<title>][&pane=<pane>][&id=<uuid>]", asks: true),
    Entry(
      "Type into a tab and press Return", "supacode tab send [-w <id>] -t <id> -i <text>",
      link: "supacode://worktree/<id>/tab/<tab>/send?input=<text>", asks: true),
    Entry(
      "Rename a tab", "supacode tab rename [-w <id>] [-t <id>] --title <title>",
      link: "supacode://worktree/<id>/tab/<tab>/rename?title=<title>"),
    Entry(
      "Move a tab into a new split", "supacode tab move [-w <id>] [-t <id>] -d left|right|up|down",
      link: "supacode://worktree/<id>/tab/<tab>/move?direction=left|right|up|down"),
    Entry(
      "Close a tab", "supacode tab close [-w <id>] [-t <id>]", link: "supacode://worktree/<id>/tab/<tab>/destroy",
      asks: true),
  ]

  private static let panes: [Entry] = [
    Entry("Go to a pane", "supacode pane focus [-w <id>] -p <id>", link: "supacode://worktree/<id>/pane/<pane>"),
    Entry(
      "Go to the pane beside this one", "supacode pane focus [-w <id>] -d left|right|up|down",
      link: "supacode://worktree/<id>/pane/focus?direction=left|right|up|down"),
    Entry("List panes", "supacode pane list [-w <id>] [--focused]"),
    Entry(
      "Split a pane", "supacode pane split [-w <id>] [-p <id>] [-d horizontal|vertical] [-n <uuid>]",
      link: "supacode://worktree/<id>/pane/<pane>/split[?direction=horizontal|vertical&id=<uuid>]"),
    Entry(
      "Split a pane and run a command in it",
      "supacode pane split [-w <id>] [-p <id>] -i <command> [-d horizontal|vertical] [-n <uuid>]",
      link: """
        supacode://worktree/<id>/pane/<pane>/split?input=<command>[&direction=horizontal|vertical][&id=<uuid>]
        """, asks: true),
    Entry(
      "Make all splits equal", "supacode pane equalize [-w <id>]", link: "supacode://worktree/<id>/pane/equalize"),
    Entry(
      "Zoom a pane, or undo it", "supacode pane zoom [-w <id>] [-p <id>]",
      link: "supacode://worktree/<id>/pane/<pane>/zoom"),
    Entry(
      "Switch window mode of a pane on or off", "supacode pane window [-w <id>] [-p <id>]",
      link: "supacode://worktree/<id>/pane/<pane>/window"),
    Entry(
      "Close a pane and all its tabs", "supacode pane close [-w <id>] [-p <id>]",
      link: "supacode://worktree/<id>/pane/<pane>/destroy", asks: true),
    Entry(
      "Go to a surface", "supacode surface focus [-w <id>] [-t <id>] [-s <id>] [-i <command>]",
      link: "supacode://worktree/<id>/tab/<tab>/surface/<surface>", use: "supacode tab focus"),
    Entry("List surfaces", "supacode surface list [-w <id>] [-t <id>] [--focused]", use: "supacode tab list"),
    Entry(
      "Split a surface",
      "supacode surface split [-w <id>] [-t <id>] [-s <id>] [-d horizontal|vertical] [-i <command>] [-n <uuid>]",
      link: """
        supacode://worktree/<id>/tab/<tab>/surface/<surface>/split?input=<command>\
        [&direction=horizontal|vertical][&id=<uuid>]
        """, asks: true, use: "supacode pane split"),
    Entry(
      "Close a surface", "supacode surface close [-w <id>] [-t <id>] [-s <id>]",
      link: "supacode://worktree/<id>/tab/<tab>/surface/<surface>/destroy", asks: true, use: "supacode tab close"),
  ]

  private static let repositories: [Entry] = [
    Entry("List repositories", "supacode repo list"),
    Entry("Open a repository", "supacode repo open <path>", link: "supacode://repo/open?path=<path>", asks: true),
    Entry(
      "Create a worktree",
      """
      supacode repo worktree-new [-r <id>] [--branch <name>] [--base <branch>] [--upstream <branch> | --no-upstream] \
      [--fetch] [--name <folder>] [--location <folder>] [--pin]
      """,
      link: """
        supacode://repo/<repository>/worktree/new?branch=<name>[&base=<branch>][&upstream=<branch>][&fetch=true]\
        [&name=<folder>][&location=<folder>][&pin=true]
        """, asks: true),
    Entry(
      "Create a worktree from an existing branch",
      """
      supacode repo worktree-new [-r <id>] --branch <name> --reuse-existing-branch [--name <folder>] \
      [--location <folder>] [--pin]
      """,
      link: """
        supacode://repo/<repository>/worktree/new?branch=<name>&reuse-existing-branch=true[&name=<folder>]\
        [&location=<folder>][&pin=true]
        """, asks: true),
  ]

  private static let settings: [Entry] = [
    Entry("Open Settings", "supacode settings", link: "supacode://settings"),
    Entry(
      "Open a page of Settings",
      "supacode settings general|notifications|worktrees|developer|shortcuts|scripts|forges",
      link: "supacode://settings/general|notifications|worktrees|developer|shortcuts|scripts|forges"),
    Entry(
      "Open the settings of a repository", "supacode settings repo [-r <id>]",
      link: "supacode://settings/repo/<repository>"),
    Entry(
      "Open the scripts of a repository", "supacode settings repo scripts [-r <id>]",
      link: "supacode://settings/repo/<repository>/scripts"),
  ]

  private static let app: [Entry] = [
    Entry("Bring Supacode to the front", "supacode open", link: "supacode://"),
    Entry("Show the help of a command", "supacode <command> --help"),
    Entry("Open this window", link: "supacode://help"),
    Entry("List the sockets of running Supacode apps", "supacode socket"),
  ]

  private static let options: [Entry] = [
    Entry("Choose the worktree", "-w <id>, --worktree <id>"),
    Entry("Choose the tab", "-t <id>, --tab <id>"),
    Entry("Choose the pane, also by a tab in it", "-p <id>, --pane <id>"),
    Entry("Choose the repository", "-r <id>, --repo <id>"),
    Entry("Choose the script", "-c <id>, --script <id>"),
    Entry("Choose the direction", "-d <direction>, --direction <direction>"),
    Entry("Choose a color, or take it away", "--color red|orange|yellow|green|teal|blue|purple|#RRGGBB|none"),
    Entry("Run a command, or type text", "-i <text>, --input <text>"),
    Entry("Decide the ID of the new tab", "-n <uuid>, --id <uuid>"),
    Entry("List only what is focused", "-f, --focused"),
    Entry(
      "Leave the selection and the keyboard where they are", "--background",
      link: "supacode://worktree/<id>/tab/new?background=true"),
    Entry("Wait longer or shorter for Supacode; 0 waits without a limit", "--timeout <seconds>"),
    Entry("Choose the surface", "-s <id>, --surface <id>", use: "-p"),
    Entry(
      "Read the IDs of this terminal",
      "$SUPACODE_WORKTREE_ID, $SUPACODE_REPO_ID, $SUPACODE_TAB_ID, $SUPACODE_SURFACE_ID", use: "supacode tab list"),
  ]
}
