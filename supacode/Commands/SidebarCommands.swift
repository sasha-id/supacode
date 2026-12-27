import Sharing
import SupacodeSettingsShared
import SwiftUI

struct SidebarCommands: Commands {
  @FocusedValue(\.toggleLeftSidebarAction) private var toggleLeftSidebarAction
  @FocusedValue(\.revealInSidebarAction) private var revealInSidebarAction
  @FocusedValue(\.expandAllSidebarGroupsAction) private var expandAllSidebarGroupsAction
  @FocusedValue(\.collapseAllSidebarGroupsAction) private var collapseAllSidebarGroupsAction
  @FocusedValue(\.toggleInspectorPaneAction) private var toggleInspectorPaneAction
  @FocusedValue(\.toggleNotificationsPaneAction) private var toggleNotificationsPaneAction
  @Shared(.settingsFile) private var settingsFile
  @Shared(.sidebarNestWorktreesByBranch) private var nestWorktreesByBranch: Bool
  @Shared(.sidebarGroupActiveRows) private var groupActiveRows: Bool
  @Shared(.sidebarSectionSort) private var sectionSort: SidebarSectionSort

  var body: some Commands {
    let overrides = settingsFile.global.shortcutOverrides
    let toggleLeftSidebar = AppShortcuts.toggleLeftSidebar.effective(from: overrides)
    let revealInSidebar = AppShortcuts.revealInSidebar.effective(from: overrides)
    let expandAll = AppShortcuts.expandAllSidebarGroups.effective(from: overrides)
    let collapseAll = AppShortcuts.collapseAllSidebarGroups.effective(from: overrides)
    let togglePullRequestInspector = AppShortcuts.togglePullRequestInspector.effective(from: overrides)
    let toggleFilesInspector = AppShortcuts.toggleFilesInspector.effective(from: overrides)
    let toggleNotificationsInspector = AppShortcuts.toggleNotificationsInspector.effective(from: overrides)
    let isHidden = toggleLeftSidebarAction?.token == AnyHashable(true)
    CommandGroup(replacing: .sidebar) {
      Button(isHidden ? "Show Sidebar" : "Hide Sidebar") {
        toggleLeftSidebarAction?()
      }
      .appKeyboardShortcut(toggleLeftSidebar)
      .help("Show or hide the sidebar (\(toggleLeftSidebar?.display ?? "none"))")
      .disabled(toggleLeftSidebarAction?.isEnabled != true)
      Button("Reveal in Sidebar") {
        revealInSidebarAction?()
      }
      .appKeyboardShortcut(revealInSidebar)
      .help("Reveal in Sidebar (\(revealInSidebar?.display ?? "none"))")
      .disabled(revealInSidebarAction?.isEnabled != true)
      Section {
        Button("Expand All") {
          expandAllSidebarGroupsAction?()
        }
        .appKeyboardShortcut(expandAll)
        .help("Expand all sidebar groups (\(expandAll?.display ?? "none"))")
        .disabled(expandAllSidebarGroupsAction?.isEnabled != true)
        Button("Collapse All") {
          collapseAllSidebarGroupsAction?()
        }
        .appKeyboardShortcut(collapseAll)
        .help("Collapse all sidebar groups (\(collapseAll?.display ?? "none"))")
        .disabled(collapseAllSidebarGroupsAction?.isEnabled != true)
      }
      Section {
        Button("Show Pull Request") {
          toggleInspectorPaneAction?(.git)
        }
        .appKeyboardShortcut(togglePullRequestInspector)
        .help("Show or hide the pull request (\(togglePullRequestInspector?.display ?? "none"))")
        .disabled(toggleInspectorPaneAction?.isEnabled != true)
        Button("Show Files") {
          toggleInspectorPaneAction?(.files)
        }
        .appKeyboardShortcut(toggleFilesInspector)
        .help("Show or hide the files (\(toggleFilesInspector?.display ?? "none"))")
        .disabled(toggleInspectorPaneAction?.isEnabled != true)
        Button("Show Notifications") {
          toggleNotificationsPaneAction?()
        }
        .appKeyboardShortcut(toggleNotificationsInspector)
        .help("Show or hide the notifications in the sidebar (\(toggleNotificationsInspector?.display ?? "none"))")
        .disabled(toggleNotificationsPaneAction?.isEnabled != true)
      }
      Section {
        Picker("Sort Repositories", selection: Binding($sectionSort)) {
          ForEach(SidebarSectionSort.allCases) { mode in
            Text(mode.menuTitle).tag(mode)
          }
        }
        .help("Order repositories and folders in the sidebar")
        Toggle("Group Worktrees by Prefix", isOn: Binding($nestWorktreesByBranch))
          .help("Put worktrees whose names start the same, such as feature/, below one heading")
        Toggle("Group Working at the Top", isOn: Binding($groupActiveRows))
          .help("Put worktrees with a working agent in one group at the top of the sidebar")
      }
    }
  }
}

private struct ToggleLeftSidebarActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

private struct RevealInSidebarActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

private struct ExpandAllSidebarGroupsActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

private struct CollapseAllSidebarGroupsActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

private struct ToggleInspectorPaneActionKey: FocusedValueKey {
  typealias Value = FocusedAction<WorktreeInspectorPane>
}

private struct ToggleNotificationsPaneActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var toggleNotificationsPaneAction: FocusedAction<Void>? {
    get { self[ToggleNotificationsPaneActionKey.self] }
    set { self[ToggleNotificationsPaneActionKey.self] = newValue }
  }

  var toggleLeftSidebarAction: FocusedAction<Void>? {
    get { self[ToggleLeftSidebarActionKey.self] }
    set { self[ToggleLeftSidebarActionKey.self] = newValue }
  }

  var revealInSidebarAction: FocusedAction<Void>? {
    get { self[RevealInSidebarActionKey.self] }
    set { self[RevealInSidebarActionKey.self] = newValue }
  }

  var expandAllSidebarGroupsAction: FocusedAction<Void>? {
    get { self[ExpandAllSidebarGroupsActionKey.self] }
    set { self[ExpandAllSidebarGroupsActionKey.self] = newValue }
  }

  var collapseAllSidebarGroupsAction: FocusedAction<Void>? {
    get { self[CollapseAllSidebarGroupsActionKey.self] }
    set { self[CollapseAllSidebarGroupsActionKey.self] = newValue }
  }

  var toggleInspectorPaneAction: FocusedAction<WorktreeInspectorPane>? {
    get { self[ToggleInspectorPaneActionKey.self] }
    set { self[ToggleInspectorPaneActionKey.self] = newValue }
  }
}
