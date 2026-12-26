(() => {
  const lint = [['dim', '$ npm run lint'], ['', ''], ['', 'src/map/Legend.tsx'], ['yellow', '  41:7   warning  "zoom" is never used'], ['', ''], ['', 'src/tiles/TileStore.ts'], ['red', '  88:3   error    A promise is not awaited'], ['red', '  112:9  error    "region" may be undefined'], ['', ''], ['', 'src/worker/cache.ts'], ['yellow', '  17:12  warning  Unexpected console statement'], ['red', '  64:5   error    A promise is not awaited'], ['', ''], ['red', '  5 problems (3 errors, 2 warnings)']];
  const test = [['dim', '$ npm test'], ['green', '  pass  tiles (86)'], ['green', '  pass  worker (41)'], ['green', '  pass  map (87)'], ['green', '  214 passed']];
  const foot = (state, word, rest) => `<div style="flex:none;padding:0 8px 8px">${K.message({ state, inline: true, close: false, text: `<b>${word}</b> <span class="second" style="margin-left:4px">${rest}</span>`, actions: K.button('Run Again', { icon: 'run' }) + K.button('Close Tab', { kind: 'plain', key: '⌘W' }) })}</div>`;
  const scripts = [{ title: 'Offline map tiles', state: 'waiting' }, { title: 'Run', state: 'working' }, { title: 'Test', state: 'unread' }, { title: 'Lint', state: 'failed', selected: true, end: '<span class="second">exit 1</span>' }];
  const small = (o) => `<div class="small">${K.pane(o)}</div>`;
  const old = [['dim', '~/Code/atlas-web.worktrees/offline-map-tiles'], ['', ''], ['green', '  Updated src/tiles/TileStore.ts'], ['dim', '    + 86 lines, - 12 lines'], ['green', '  Ran npm test'], ['dim', '    214 passed in 8.2 s']];
  const items = [{ title: 'Offline map tiles', selected: true }];
  Screens.define(34, {
    changed: 'A script tab shows how it ended: Working, Finished or Failed with its exit code. A terminal that cannot reconnect has a Retry button.',
    cost: 'A failed Run script no longer opens a window in front of your work; it shows a short message. Archive and Delete scripts still do.',
    css: '.s34 .small { width: 440px; height: 196px; display: flex; } .s34 .thin { position: absolute; left: 1px; right: 1px; top: 34px; height: 2px; background: var(--line); } .s34 .thin i { display: block; width: 38%; height: 2px; background: var(--text-2); } .s34 .old .sc { opacity: .6; }',
    drawings: [
      { label: 'Main window: three scripts, one failed', width: 1440, height: 900, render: () => K.win({ body: `<div class="panes">${K.pane({ focus: true, items: scripts, text: lint, overlay: foot('failed', 'Failed', 'exit 1, 2m 14s') })}<div class="column">${K.pane({ items: [{ title: 'Tile storage', state: 'working', selected: true }], text: BIG.history })}${K.pane({ items: [{ title: 'zsh', selected: true }], text: [['dim', '$ git status --short'], ['', ' M src/tiles/TileStore.ts'], ['', ' M src/worker/cache.ts'], ['', '?? src/tiles/limits.ts'], ['', ''], ['dim', '$ ']] })}</div></div>` }) },
      { label: 'Script results, restoring and unavailable', width: 952, height: 752, render: () => K.board([
        ['Script finished', small({ items: [{ title: 'Test', state: 'unread', selected: true }], text: test, overlay: foot('unread', 'Finished', '48s') })],
        ['Script running', small({ items: [{ title: 'Run', state: 'working', selected: true }], text: MOCK.terminal.server.slice(0, 7) })],
        ['Restoring: at first only the last picture', `<div class="old">${small({ items, text: old })}</div>`],
        ['Restoring takes longer than 0.3 s: a thin line on top', `<div class="old">${small({ items, text: old, overlay: '<div class="thin" role="img" aria-label="Restoring"><i></i></div>' })}</div>`],
        ['Unavailable', small({ items: [{ title: 'Review tile loader', selected: true }], html: K.empty({ icon: 'offline', title: 'Could not reconnect', text: 'The session may still be running.', actions: K.button('Retry', { kind: 'primary', icon: 'refresh', key: '↩' }) + K.button('Close Tab', { key: '⌘W' }) }) })],
        ['A script failed while you work elsewhere', small({ items: [{ title: 'zsh', selected: true }], text: [['dim', '$ git log --oneline -3'], ['', '4be1c07 Store the last region'], ['', '91d2f3a Read the tile size'], ['', 'c07a5e8 Add the first tile store']], overlay: K.at(10, 146, K.message({ state: 'failed', text: 'Lint failed in <b>offline-map-tiles</b>', actions: K.button('Show'), width: 420 })) })],
      ]) },
    ],
  });
})();
