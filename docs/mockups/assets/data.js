// Made-up tabs and terminal text, and the words for states and agents. All names are invented.
window.MOCK = (() => {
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
    states, agents, terminal,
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
  };
})();
