// Every screen, grouped by area. One line per screen; the page for it is screen.html?id=<id>.
//   size     [width, height] in points
//   verdict  null until decided, then 'leave' | 'restyle' | 'redesign'
//   status   'todo' | 'drawing' | 'ready' | 'decided'
//   drawn    true once screens/<id>.js exists
//   shots    { light: 'file.png', dark: 'file.png' } in shots/
window.SCREENS = (() => {
  const MAIN = [1440, 900];
  const SETTINGS = [1100, 700];
  const s = (id, name, size, rest = {}) => ({ id, name, size, verdict: null, status: 'todo', drawn: false, shots: {}, ...rest });
  return [
    { area: 'Main window', screens: [
      s('main-window', 'Main window, busy', MAIN),
      s('sidebar', 'Sidebar', [320, 900]),
      s('toolbar', 'Toolbar and window title', [1120, 160]),
      s('tabs-and-splits', 'Tab strip and split panes', MAIN),
      s('find-bar', 'Find in terminal', [700, 400]),
      s('pane-window', 'Pane in its own window', [800, 560]),
      s('archived-worktrees', 'Archived worktrees', MAIN),
    ] },
    { area: 'Inspectors', screens: [
      s('inspector-pull-request', 'Pull request and checks', MAIN),
      s('inspector-notifications', 'Notifications', MAIN),
      s('inspector-files', 'Files', MAIN),
    ] },
    { area: 'Empty, loading and error', screens: [
      s('empty-window', 'No repositories yet', MAIN),
      s('empty-terminal', 'Worktree without tabs', MAIN),
      s('worktree-loading', 'Worktree being created', MAIN),
      s('load-errors', 'Repository or Git failure', MAIN),
      s('sidebar-cards', 'Cards at the bottom of the sidebar', [320, 420]),
    ] },
    { area: 'Overlays', screens: [
      s('command-palette', 'Command palette', MAIN),
      s('worktree-switcher', 'Go to worktree', MAIN),
      s('menu-bar', 'Menu bar panel', [380, 560]),
      s('popover-checks', 'Checks popover', [420, 420]),
      s('popover-notifications', 'Notifications popover', [420, 420]),
      s('alerts', 'Confirmation alerts', [700, 420]),
    ] },
    { area: 'Sheets', screens: [
      s('sheet-new-worktree', 'New worktree', [520, 460]),
      s('sheet-clone', 'Clone repository', [460, 360]),
      s('sheet-remote', 'Remote connection', [420, 380]),
      s('sheet-customize-repository', 'Customize repository', [420, 300]),
      s('sheet-customize-worktree', 'Customize worktree', [420, 300]),
      s('sheet-rename-branch', 'Rename branch', [420, 220]),
      s('sheet-deeplink', 'Confirm a deeplink', [420, 300]),
      s('sheet-agents', 'Install agent integrations', [460, 380]),
    ] },
    { area: 'Settings', screens: [
      s('settings-general', 'General', SETTINGS),
      s('settings-terminal', 'Terminal', SETTINGS),
      s('settings-notifications', 'Notifications', SETTINGS),
      s('settings-worktrees', 'Worktrees', SETTINGS),
      s('settings-developer', 'Developer', SETTINGS),
      s('settings-forges', 'Git forges', SETTINGS),
      s('settings-shortcuts', 'Shortcuts', SETTINGS),
      s('settings-global-scripts', 'Global scripts', SETTINGS),
      s('settings-repository', 'Repository, general', SETTINGS),
      s('settings-repository-scripts', 'Repository, scripts', SETTINGS),
    ] },
    { area: 'Other windows', screens: [
      s('deeplink-reference', 'Deeplink reference', [720, 640]),
      s('cli-reference', 'CLI reference', [720, 640]),
    ] },
  ];
})();
