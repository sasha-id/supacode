// The one made-up data set behind every mockup. All names are invented.
window.MOCK = (() => {
  const repositories = [
    { id: 'atlas-web', name: 'atlas-web', color: 'blue', path: '~/Code/atlas-web' },
    { id: 'ledger-api', name: 'ledger-api', color: 'orange', path: '~/Code/ledger-api' },
    { id: 'field-notes', name: 'field-notes', color: null, path: '~/Code/field-notes' },
    { id: 'ml-train', name: 'ml-train', color: null, path: '~/ml-train', host: 'dev@build-box' },
  ];

  // state: failed | waiting | unread | working | creating | archiving | missing | idle
  // pr.state: open | draft | merged; pr.checks: passing | failing | pending
  const wt = (id, repo, branch, state, rest = {}) => ({
    id, repo, branch, state,
    agent: null, note: '', added: 0, removed: 0, pr: null,
    pinned: false, main: branch === 'main', age: '1d', ...rest,
  });

  const worktrees = [
    wt('w01', 'atlas-web', 'main', 'idle', { pinned: true, age: '3h' }),
    wt('w02', 'atlas-web', 'feature/offline-map-tiles', 'waiting', {
      agent: 'claude', note: 'Allow running “npm run migrate:tiles”?', added: 412, removed: 96, age: '2m', pinned: true,
      pr: { number: 318, title: 'Keep map tiles available offline', state: 'open', checks: 'passing' } }),
    wt('w03', 'atlas-web', 'fix/marker-flicker-on-zoom', 'failed', {
      agent: 'codex', note: 'Stopped: the test run exited with code 1', added: 58, removed: 21, age: '6m',
      pr: { number: 321, title: 'Stop markers flickering while zooming', state: 'open', checks: 'failing' } }),
    wt('w04', 'atlas-web', 'feature/route-planner', 'working', {
      agent: 'claude', note: 'Editing RoutePlanner.tsx', added: 1284, removed: 340, age: 'now',
      pr: { number: 309, title: 'Plan a route with several stops', state: 'draft', checks: 'pending' } }),
    wt('w05', 'atlas-web', 'feature/map-cache/rebuild-the-vector-tiles-when-the-projection-changes', 'working', {
      agent: 'codex', note: 'Running 214 tests', added: 167, removed: 12, age: '1m' }),
    wt('w06', 'atlas-web', 'chore/upgrade-build-tools', 'unread', {
      agent: 'claude', note: 'Finished: build tools upgraded', added: 903, removed: 877, age: '14m',
      pr: { number: 315, title: 'Upgrade the build tools', state: 'open', checks: 'passing' } }),
    wt('w07', 'atlas-web', 'feature/legend-panel', 'idle', {
      added: 76, removed: 8, age: '2d',
      pr: { number: 297, title: 'Add a collapsible map legend', state: 'merged', checks: 'passing' } }),
    wt('w08', 'atlas-web', 'feature/share-map-link', 'creating', { note: 'Copying files, 2 of 4 steps', age: 'now' }),
    wt('w09', 'atlas-web', 'fix/keyboard-pan-speed', 'working', {
      agent: 'opencode', note: 'Reading useKeyboardPan.ts', added: 9, removed: 4, age: 'now' }),

    wt('w10', 'ledger-api', 'main', 'working', {
      agent: 'claude', note: 'Summarising last week’s changes', age: '1m' }),
    wt('w11', 'ledger-api', 'feature/monthly-statements', 'waiting', {
      agent: 'codex', note: 'Which rounding rule should statements use?', added: 640, removed: 52, age: '9m',
      pr: { number: 142, title: 'Generate monthly statements', state: 'open', checks: 'pending' } }),
    wt('w12', 'ledger-api', 'fix/duplicate-refunds', 'failed', {
      agent: 'claude', note: 'Stopped: lost the connection to the model', added: 33, removed: 18, age: '22m',
      pr: { number: 147, title: 'Refuse a second refund for one payment', state: 'open', checks: 'failing' } }),
    wt('w13', 'ledger-api', 'feature/currency-rates', 'working', {
      agent: 'kimi', note: 'Writing rates_test.go', added: 218, removed: 0, age: 'now', pinned: true }),
    wt('w14', 'ledger-api', 'refactor/split-journal-service', 'working', {
      agent: 'claude', note: 'Moving 14 files', added: 2106, removed: 1988, age: '3m',
      pr: { number: 139, title: 'Split the journal service in two', state: 'draft', checks: 'passing' } }),
    wt('w15', 'ledger-api', 'chore/remove-legacy-export', 'archiving', {
      note: 'Running the archive script', removed: 1460, age: 'now',
      pr: { number: 133, title: 'Remove the legacy export', state: 'merged', checks: 'passing' } }),
    wt('w16', 'ledger-api', 'feature/audit-trail', 'unread', {
      agent: 'codex', note: 'Finished: 3 files changed, ready to review', added: 151, removed: 27, age: '31m' }),
    wt('w18', 'ledger-api', 'spike/event-sourcing', 'missing', {
      note: 'The folder is no longer at ~/Code/ledger-api.worktrees/event-sourcing', age: '6d' }),

    wt('w19', 'field-notes', 'main', 'unread', {
      agent: 'claude', note: 'Finished: release notes drafted', age: '48m' }),
    wt('w20', 'field-notes', 'feature/voice-memos', 'working', {
      agent: 'claude', note: 'Editing Recorder.swift', added: 377, removed: 64, age: 'now',
      pr: { number: 61, title: 'Record a voice memo in a note', state: 'open', checks: 'pending' } }),
    wt('w21', 'field-notes', 'fix/photo-rotation', 'waiting', {
      agent: 'copilot', note: 'Allow deleting 12 cached thumbnails?', added: 14, removed: 14, age: '4m' }),
    wt('w22', 'field-notes', 'feature/search-by-place', 'working', {
      agent: 'codex', note: 'Planning the index', age: 'now' }),
    wt('w23', 'field-notes', 'docs/getting-started', 'unread', {
      agent: 'opencode', note: 'Finished: guide rewritten', added: 122, removed: 80, age: '1h',
      pr: { number: 58, title: 'Rewrite the getting started guide', state: 'open', checks: 'passing' } }),
    wt('w24', 'field-notes', 'feature/tag-colours', 'idle', { added: 45, removed: 3, age: '3d' }),

    wt('w17', 'ml-train', 'main', 'idle', { age: '5h' }),
  ];

  const states = {
    failed: 'Failed', waiting: 'Needs you', unread: 'Finished', working: 'Working',
    creating: 'Creating', archiving: 'Archiving', missing: 'Folder missing', idle: 'Idle',
  };

  const agents = { claude: 'Claude Code', codex: 'Codex', opencode: 'OpenCode', kimi: 'Kimi Code', copilot: 'Copilot CLI' };

  // Terminal lines are [style, text]; styles: '', dim, green, red, yellow, blue, bold.
  const terminal = {
    agent: [
      ['dim', '~/Code/atlas-web.worktrees/offline-map-tiles'],
      ['', ''],
      ['bold', '> Keep the last viewed region available without a connection'],
      ['', ''],
      ['', 'I read the tile loader and the service worker. Tiles are fetched'],
      ['', 'on demand and never stored, so a reload without a connection'],
      ['', 'shows an empty map.'],
      ['', ''],
      ['green', '  Updated src/tiles/TileStore.ts'],
      ['dim', '    + 86 lines, - 12 lines'],
      ['green', '  Updated src/worker/cache.ts'],
      ['dim', '    + 41 lines, - 9 lines'],
      ['green', '  Ran npm test'],
      ['dim', '    214 passed in 8.2 s'],
      ['', ''],
      ['', 'The new store needs one migration before the app can start.'],
      ['', ''],
      ['yellow', '  Allow running this command?'],
      ['bold', '    npm run migrate:tiles'],
      ['', ''],
      ['blue', '  1. Yes'],
      ['', '  2. Yes, and do not ask again for npm run'],
      ['', '  3. No, and say what to do instead'],
    ],
    server: [
      ['dim', '$ npm run dev'],
      ['', ''],
      ['green', '  ready in 412 ms'],
      ['', '  Local:   http://localhost:5173/'],
      ['', ''],
      ['dim', '10:41:07  page reload src/tiles/TileStore.ts'],
      ['dim', '10:41:52  hot update src/map/Legend.tsx'],
      ['yellow', '10:42:10  warning: tile 7/66/42 took 1.8 s'],
      ['dim', '10:42:31  hot update src/map/Map.tsx'],
    ],
    tests: [
      ['dim', '$ npm test -- markers'],
      ['', ''],
      ['green', '  pass  marker is placed at its coordinates'],
      ['green', '  pass  marker keeps its label while panning'],
      ['red', '  fail  marker does not flicker while zooming'],
      ['', ''],
      ['', '    expected 1 render, received 14'],
      ['dim', '    at markers.test.ts:88'],
      ['', ''],
      ['red', '  1 failed, 2 passed'],
    ],
  };

  return {
    repositories, worktrees, states, agents, terminal,
    selectedWorktree: 'w02',
    tabs: [
      { title: 'Offline map tiles', agent: 'claude', state: 'waiting', selected: true },
      { title: 'npm run dev', state: 'working' },
      { title: 'zsh', state: 'idle' },
    ],
    // A pane with more tabs than fit.
    manyTabs: [
      { title: 'Offline map tiles', agent: 'claude', state: 'waiting', selected: true, seen: true },
      { title: 'npm run dev', state: 'working' },
      { title: 'Marker flicker', agent: 'codex', state: 'working' },
      { title: 'zsh', state: 'idle' },
      { title: 'Review tile loader', agent: 'claude', state: 'unread' },
      { title: 'Write migration notes', agent: 'opencode', state: 'working' },
      { title: 'Compare tile formats', agent: 'codex', state: 'unread' },
      { title: 'psql atlas', state: 'idle' },
      { title: 'Upgrade map library', agent: 'claude', state: 'waiting' },
      { title: 'Benchmark zoom', agent: 'kimi', state: 'working' },
      { title: 'npm test', state: 'failed' },
      { title: 'Terminal 12', state: 'idle' },
    ],
    // What would be lost, for the delete question.
    deletion: [
      { id: 'w02', files: ['src/tiles/TileStore.ts', 'src/worker/cache.ts', 'package.json'], commits: 2 },
      { id: 'w13', files: ['rates_test.go'], commits: 0 },
      { id: 'w07', files: [], commits: 0 },
    ],
    // Settings in their new grouping. Rows are [label, kind, value, note]; kinds: switch, choice, button, text.
    settings: [
      { name: 'General', icon: 'gear', summary: 'Looks, Dock and menu bar, editor', groups: [
        ['Look', [['Appearance', 'choice', 'System'], ['Text size', 'choice', 'Regular'], ['Animations', 'switch', true]]],
        ['App', [['Show Supacode in', 'choice', 'Dock and menu bar'], ['Open worktrees with', 'choice', 'Automatic']]]] },
      { name: 'Agents', icon: 'terminal', summary: 'Integrations, command line, permissions', groups: [
        ['Integrations', [['Claude Code', 'text', 'Installed'], ['Codex', 'text', 'Installed'], ['Copilot CLI', 'text', 'Installed'],
          ['OpenCode', 'button', 'Update'], ['Kimi Code', 'button', 'Install']]],
        ['Command line', [['supacode command', 'text', 'Installed', 'Lets scripts and agents open worktrees and tabs.']]],
        ['Permissions', [['Ask before links change something', 'switch', true], ['Ask before the command line changes something', 'switch', false]]]] },
      { name: 'Notifications', icon: 'bell', summary: 'How to alert, unread list', groups: [
        ['Alert me with', [['When an agent needs you', 'choice', 'Banner and sound'], ['Sound', 'choice', 'Hero'],
          ['Stay quiet for the terminal I am looking at', 'switch', true], ['Show the agent’s last message', 'switch', true]]],
        ['Unread list', [['Keep a list of unread notifications', 'switch', true]]]] },
      { name: 'Terminal', icon: 'splitRight', summary: 'Look, sessions, closing and quitting', groups: [
        ['Look', [['Use Supacode’s colours', 'switch', true], ['Translucent background', 'switch', false]]],
        ['Closing and quitting', [['Ask before closing a tab', 'choice', 'When busy'], ['When quitting', 'choice', 'Keep agents running']]]] },
      { name: 'Worktrees', icon: 'branch', summary: 'Creating, after a merge, cleaning up', groups: [
        ['Creating', [['Ask for a branch name', 'switch', true], ['Fetch first', 'switch', true]]],
        ['After a merge', [['When a pull request is merged', 'choice', 'Do nothing']]],
        ['Cleaning up', [['Delete archived worktrees', 'choice', 'Never'], ['Delete the local branch too', 'switch', true]]]] },
      { name: 'Git Hosting', icon: 'remote', summary: 'GitHub, GitLab', groups: [
        ['Accounts', [['GitHub', 'text', 'Signed in'], ['GitLab', 'button', 'Sign In…']]], ['Pull requests', [['Merge method', 'choice', 'Merge']]]] },
      { name: 'Scripts', icon: 'play', summary: 'For every repository', groups: [
        ['Global scripts', [['Run', 'button', 'Edit…'], ['Test', 'button', 'Edit…'], ['Deploy preview', 'button', 'Edit…']]]] },
      { name: 'Shortcuts', icon: 'keyboard', summary: 'Keys for every action', groups: [
        ['Agents', [['Next agent that needs you', 'button', '⇧⌘U'], ['Go to worktree', 'button', '⌘P']]]] },
    ],
    checks: [
      { name: 'Build', state: 'passing', time: '1m 12s' },
      { name: 'Unit tests', state: 'passing', time: '2m 40s' },
      { name: 'Browser tests', state: 'failing', time: '4m 03s' },
      { name: 'Lint', state: 'passing', time: '21s' },
      { name: 'Preview', state: 'pending', time: '' },
      { name: 'Nightly benchmark', state: 'skipped', time: '' },
    ],
    notifications: ['w02', 'w03', 'w11', 'w06', 'w12', 'w16', 'w19', 'w23'],
    files: [
      { path: 'src', folder: true, depth: 0, open: true },
      { path: 'map', folder: true, depth: 1, open: false },
      { path: 'tiles', folder: true, depth: 1, open: true },
      { path: 'TileStore.ts', depth: 2, change: 'M' },
      { path: 'TileStore.test.ts', depth: 2, change: 'A' },
      { path: 'loader.ts', depth: 2 },
      { path: 'worker', folder: true, depth: 1, open: true },
      { path: 'cache.ts', depth: 2, change: 'M' },
      { path: 'legacy-cache.ts', depth: 2, change: 'D' },
      { path: 'package.json', depth: 0, change: 'M' },
      { path: 'README.md', depth: 0 },
    ],
    archived: [
      { repo: 'atlas-web', branch: 'feature/dark-basemap', age: '4d' },
      { repo: 'atlas-web', branch: 'fix/print-margins', age: '1w' },
      { repo: 'ledger-api', branch: 'chore/rename-accounts-table', age: '2w' },
      { repo: 'field-notes', branch: 'feature/map-pins', age: '3w' },
    ],
    scripts: [
      { name: 'Run', kind: 'run', command: 'npm run dev', color: 'green' },
      { name: 'Test', kind: 'test', command: 'npm test', color: 'yellow' },
      { name: 'Deploy preview', kind: 'custom', command: './scripts/preview.sh', color: 'purple' },
    ],
    commands: [
      { title: 'New Worktree…', icon: 'plus', keys: '⌘N' },
      { title: 'Go to Worktree…', icon: 'branch', keys: '⌘P' },
      { title: 'Split Right', icon: 'splitRight', keys: '⌘D' },
      { title: 'Split Down', icon: 'splitDown', keys: '⇧⌘D' },
      { title: 'Open Pull Request', icon: 'pullRequest', keys: '⌃⌘G' },
      { title: 'Archive Worktree…', icon: 'archive', keys: '⌘⌫' },
    ],
    // Whole-window situations: the same shape, so a screen can swap one in for the data above.
    empty: {
      worktrees: { title: 'Open a repository or folder', message: 'Add one to start working in it.', action: 'Open…' },
      terminal: { title: 'No open tabs', message: 'Open a tab to use the terminal in this worktree.', action: 'New Tab' },
      notifications: { title: 'No notifications', message: 'Agent and terminal notifications appear here.' },
      pullRequest: { title: 'No pull request', message: 'This worktree has no open pull request.' },
      search: { title: 'No results for “tiels”', message: 'Check the spelling or try another word.' },
      archived: { title: 'No archived worktrees', message: 'Worktrees you archive are kept here.' },
    },
    loading: {
      worktrees: { title: 'Loading repositories…' },
      creating: {
        title: 'Creating feature/share-map-link', repo: 'atlas-web', step: 2, of: 4,
        steps: ['Create the branch', 'Copy untracked files', 'Run the setup script', 'Open the terminal'],
        log: ['Preparing worktree', 'Copying .env.local', 'Copying node_modules (18,204 files)'],
      },
      pullRequest: { title: 'Checking for a pull request…' },
    },
    errors: {
      repository: { title: 'field-notes could not be loaded', message: 'The folder ~/Code/field-notes was moved or deleted.', action: 'Locate…' },
      git: { title: 'Git is not available', message: 'Install the command line tools, then try again.', action: 'Copy Install Command' },
      create: { title: 'The worktree was not created', message: 'A branch named feature/share-map-link already exists.', action: 'Choose Another Name' },
      remote: { title: 'dev@build-box did not answer', message: 'The connection timed out after 10 seconds.', action: 'Try Again' },
      checks: { title: 'Checks could not be loaded', message: 'You are signed out of the code host.', action: 'Sign In…' },
    },
  };
})();
