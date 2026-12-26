// Every screen, grouped by area. The page for one is screen.html?id=<id>.
//   verdict  'leave' | 'restyle' | 'redesign' | 'remove'
//   size     [width, height] in points; sizes of screens that are not drawn yet are estimates
//   status   'todo' | 'drawing' | 'ready' | 'decided'
//   drawn    true once screens/<id>.js exists
//   with     id of the screen this one is drawn together with
//   shots    { light: 'file.png', dark: 'file.png' } in shots/
window.SCREENS = (() => {
  const MAIN = [1440, 900];
  const SETTINGS = [1100, 700];
  const s = (number, id, name, verdict, size, rest = {}) => ({ number, id, name, verdict, size, status: 'todo', drawn: false, shots: {}, ...rest });
  return [
    { area: 'Sidebar', screens: [
      s(1, 'sidebar', 'Worktree row', 'redesign', [720, 900], { status: 'ready', drawn: true }),
      s(2, 'active-and-pinned-sections', 'Active and Pinned sections', 'redesign', MAIN, { status: 'ready', with: 'sidebar' }),
      s(3, 'keyboard-and-shortcut-hints', 'Keyboard and shortcut hints', 'redesign', MAIN),
      s(4, 'filter-sort-grouping', 'Filter, sort, grouping', 'redesign', MAIN),
      s(5, 'failed-blocked-and-remote-repositories', 'Failed, blocked and remote repositories', 'redesign', MAIN),
      s(6, 'repository-header-branch-nesting', 'Repository header, branch nesting', 'restyle', MAIN),
      s(7, 'context-menus', 'Context menus', 'restyle', MAIN),
      s(8, 'creating-archiving-deleting-missing-rows', 'Creating, archiving, deleting, missing rows', 'restyle', MAIN),
      s(9, 'loading-and-empty', 'Loading and empty', 'restyle', MAIN),
      s(10, 'bottom-cards', 'Bottom cards', 'restyle', MAIN),
      s(11, 'drag-and-drop-archived-entry-add-menu', 'Drag and drop, archived entry, Add menu', 'leave', MAIN),
    ] },
    { area: 'Main window frame', screens: [
      s(12, 'main-window', 'Toolbar title', 'redesign', MAIN, { status: 'ready', drawn: true }),
      s(13, 'multi-selection', 'Multi-selection', 'redesign', MAIN),
      s(14, 'nothing-selected', 'Nothing selected', 'redesign', MAIN),
      s(15, 'failure-messages', 'Failure messages', 'redesign', MAIN),
      s(16, 'archived-worktrees', 'Archived worktrees', 'redesign', MAIN),
      s(17, 'script-and-open-in-menus', 'Script and open-in menus', 'restyle', MAIN),
      s(18, 'inspector-frame-remote-worktrees-narrow-window', 'Inspector frame, remote worktrees, narrow window', 'restyle', MAIN),
      s(19, 'creating-or-removing-launch-first-run-missing-folder', 'Creating or removing, launch, first run, missing folder', 'restyle', MAIN),
      s(20, 'back-and-forward-status-message-window-title', 'Back and forward, status message, window title', 'leave', MAIN),
    ] },
    { area: 'Notifications and pull requests', screens: [
      s(21, 'notifications', 'Notifications list and bell', 'redesign', [900, 900], { status: 'ready', drawn: true }),
      s(22, 'menu-bar-extra', 'Menu-bar extra', 'redesign', MAIN),
      s(23, 'system-notifications', 'System notifications', 'redesign', MAIN),
      s(24, 'pull-request-pane', 'Pull request pane', 'redesign', MAIN),
      s(25, 'dock-badge', 'Dock badge', 'restyle', MAIN),
      s(26, 'app-menus', 'App menus', 'restyle', MAIN),
      s(27, 'hover-popovers-for-notifications-and-checks', 'Hover popovers for notifications and checks', 'remove', MAIN),
    ] },
    { area: 'Terminal', screens: [
      s(28, 'tabs', 'Tab status marks', 'redesign', [1100, 700], { status: 'ready', drawn: true }),
      s(29, 'too-many-tabs', 'Too many tabs', 'redesign', MAIN, { status: 'ready', with: 'tabs' }),
      s(30, 'right-click-menu', 'Right-click menu', 'redesign', MAIN),
      s(31, 'empty-worktree', 'Empty worktree', 'redesign', MAIN),
      s(32, 'exited-program', 'Exited program', 'redesign', MAIN),
      s(33, 'rest-of-the-tab-strip-splits-and-focus-zoom', 'Rest of the tab strip, splits and focus, zoom', 'restyle', MAIN),
      s(34, 'script-tabs-restoring-unavailable', 'Script tabs, restoring, unavailable', 'restyle', MAIN),
      s(35, 'find-bar-detached-window-close-confirmation', 'Find bar, detached window, close confirmation', 'restyle', MAIN),
      s(36, 'tab-dragging', 'Tab dragging', 'leave', MAIN),
    ] },
    { area: 'Files and palette', screens: [
      s(37, 'switcher', 'Worktree switcher (Cmd-P)', 'redesign', [960, 700], { status: 'ready', drawn: true }),
      s(38, 'command-palette', 'Command palette (Shift-Cmd-P)', 'redesign', MAIN),
      s(39, 'file-tree-and-footer', 'File tree and footer', 'redesign', MAIN),
      s(40, 'file-row-menu-loading-empty-error', 'File row menu, loading, empty, error', 'restyle', MAIN),
      s(41, 'file-dialogs-quick-look', 'File dialogs, Quick Look', 'leave', MAIN),
    ] },
    { area: 'Dialogs', screens: [
      s(42, 'delete-worktree', 'Delete worktree', 'redesign', [1160, 440], { status: 'ready', drawn: true }),
      s(43, 'archive-worktree', 'Archive worktree', 'redesign', [520, 420]),
      s(44, 'new-worktree', 'New worktree', 'redesign', [1160, 380], { status: 'ready', drawn: true }),
      s(45, 'deeplink-confirmation', 'Deeplink confirmation', 'redesign', [520, 420]),
      s(46, 'customise-worktree-and-repository', 'Customise worktree and repository', 'redesign', [520, 420]),
      s(47, 'remote-connection', 'Remote connection', 'redesign', [520, 420]),
      s(48, 'quit-close-tab-remove-repository-clone', 'Quit, close tab, remove repository, clone', 'restyle', [520, 420]),
      s(49, 'rename-branch-start-up-alerts-folder-pickers', 'Rename branch, start-up alerts, folder pickers', 'leave', [520, 420]),
    ] },
    { area: 'Settings', screens: [
      s(50, 'settings-window', 'Window and sidebar', 'redesign', SETTINGS, { status: 'ready', drawn: true }),
      s(51, 'developer', 'Developer', 'redesign', SETTINGS),
      s(52, 'general-worktrees', 'General, Worktrees', 'redesign', SETTINGS),
      s(53, 'repository-pages', 'Repository pages', 'redesign', SETTINGS),
      s(54, 'scripts', 'Scripts (global and repository)', 'redesign', SETTINGS),
      s(55, 'terminal-notifications-git-forges-shortcuts', 'Terminal, Notifications, Git Forges, Shortcuts', 'restyle', SETTINGS),
      s(56, 'dialogs-shortcut-recorder', 'Dialogs, shortcut recorder', 'leave', SETTINGS),
    ] },
    { area: 'Other windows', screens: [
      s(57, 'cli-and-deeplink-reference', 'CLI and Deeplink reference', 'redesign', [720, 640]),
      s(58, 'about-and-help', 'About and Help', 'restyle', [720, 640]),
    ] },
  ];
})();
