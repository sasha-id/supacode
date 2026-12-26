// The made-up repositories and worktrees behind every screen: 15 repositories, 60 worktrees, one repository with 24.
// Only waiting agents carry a text, their question; Supacode does not get it from every agent.
window.BIG = (() => {
  const agents = { c: 'claude', x: 'codex', o: 'opencode', k: 'kimi', p: 'copilot' };
  const states = { w: 'waiting', f: 'failed', r: 'working', d: 'unread', n: 'creating', a: 'archiving', m: 'missing', '-': 'idle' };
  // branch | state | agent | age | note | +added −removed | pull request
  const read = (text) => text.trim().split('\n').map((line) => {
    const [branch, state, agent = '', age = '', note = '', lines = '', pr = ''] = line.split('|').map((s) => s.trim());
    const [added = 0, removed = 0] = lines.split(' ').filter(Boolean).map(Number);
    return { branch, state: states[state], agent: agents[agent] || null, age, note, added, removed, pr: pr ? { number: Number(pr) } : null };
  });
  const repositories = [
    ['status-page', 'yellow', 'main|-||4d'],
    ['ledger-api', 'orange', `main|r|c|1m
      feature/monthly-statements|w|x|9m|Which rounding rule should statements use?|640 52|142
      feature/currency-rates|r|k|now||218 0
      feature/audit-trail|d|x|31m||151 27
      bugfix/duplicate-refunds|f|c|22m||33 18|147
      refactor/split-journal-service|r|c|3m||2106 1988|139
      chore/remove-legacy-export|-||2d||0 1460|133
      spike/event-sourcing|-||6d`],
    ['invoice-mailer', 'blue', 'main|-||8d'],
    ['route-engine', 'purple', 'main|r|x|2m'],
    ['atlas-web', 'blue', `main|-||3h
      bugfix/stop-map-tiles-reloading-when-the-window-resizes|r|c|now||48 12|331
      bugfix/stop-map-tiles-reloading-when-the-language-changes|w|x|6m|Allow changing the saved settings?|31 9|332
      bugfix/marker-labels-overlap-on-small-screens|d|c|40m||77 20|325
      bugfix/marker-labels-overlap-after-zooming-out|f|o|12m||58 21|327
      bugfix/keyboard-pan-speed|-||1d||9 4
      bugfix/legend-loses-its-place-after-a-reload|-||2d||22 6
      bugfix/legend-scrolls-behind-the-toolbar|-||2d||14 3|311
      bugfix/route-planner-forgets-the-second-stop|r|x|1m||102 31|330
      bugfix/route-planner-shows-the-wrong-distance|-||3d||18 18
      chore/upgrade-build-tools-to-version-nine|d|c|14m||903 877|315
      chore/upgrade-test-runner-to-version-four|-||4d||310 295
      chore/remove-the-old-tile-loader|a||now||0 1460|306
      chore/run-the-checks-on-every-branch|-||5d||40 2
      chore/split-the-map-settings-file|-||5d||210 208
      docs/describe-the-tile-cache|-||6d||88 0
      docs/getting-started|-||6d||122 80|298
      feature/legend-panel|-||7d||76 8|297
      feature/offline-map-tiles|w|c|2m|Allow running “npm run migrate:tiles”?|412 96|318
      feature/offline-search-index|r|k|now||64 0
      feature/rebuild-the-vector-tiles-when-the-projection-changes|r|x|1m||167 12
      feature/route-planner|r|c|now||1284 340|309
      feature/share-map-link|n||now
      spike/draw-the-map-without-a-library|m||9d`],
    ['docs-site', 'green', 'main|d|o|1h'],
    ['photo-import', 'gray', 'feature/keep-photo-dates|-||2d'],
    ['field-notes', 'gray', `main|d|c|48m
      feature/voice-memos|r|c|now||377 64|61
      feature/search-by-place|-||1d
      feature/tag-colours|-||3d||45 3
      bugfix/photo-rotation|-||3d||14 14
      docs/getting-started|-||4d||122 80|58
      chore/tidy-the-icons|-||9d`, true],
    ['shared-config', 'yellow', 'main|-||12d'],
    ['ml-train', 'green', `main|-||5h
      feature/smaller-batches|r|x|7m||51 8
      feature/resume-after-a-crash|-||2d
      bugfix/wrong-seed|-||3d
      chore/clean-old-runs|-||8d`, true],
    ['load-tests', 'red', 'main|-||15d'],
    ['design-tokens', 'purple', `main|-||2d
      feature/dark-greys|-||2d||60 60
      feature/smaller-corners|-||4d
      chore/rename-the-blues|-||6d
      docs/how-to-pick-a-grey|-||6d
      spike/one-lightness|-||9d`, true],
    ['tile-server', 'orange', 'main|-||21d'],
    ['weather-widget', 'blue', 'main|-||30d'],
    ['release-notes', 'gray', 'main|-||34d'],
  ].map(([id, color, text, closed = false]) => ({ id, color, closed, worktrees: read(text).map((w) => ({ ...w, id: `${id}/${w.branch}`, repo: id })) }));
  const all = repositories.flatMap((r) => r.worktrees);

  // What tells a long name from its nearest neighbour is kept; the cut goes before it.
  repositories.forEach((r) => r.worktrees.forEach((w) => {
    const slash = w.branch.indexOf('/') + 1;
    w.prefix = w.branch.slice(0, slash); w.rest = w.branch.slice(slash);
    const shared = Math.max(0, ...r.worktrees.filter((o) => o !== w).map((o) => { let i = 0; while (i < w.branch.length && w.branch[i] === o.branch[i]) i += 1; return i - slash; }));
    let from = Math.max(0, shared > 10 ? w.rest.lastIndexOf('-', shared - 1) + 1 : 0, w.rest.length - (shared > 10 ? 20 : 10));
    if (from && w.rest[from - 1] !== '-') from = w.rest.indexOf('-', from) + 1 || from;
    w.tail = w.rest.length - from;
  }));
  const pinned = ['atlas-web/main', 'ledger-api/feature/currency-rates'];
  all.forEach((w) => { w.pinned = pinned.includes(w.id); });

  const history = [
    ['bold', '> Where does the map get its tiles from?'], ['', ''],
    ['green', '  Read src/map/config.ts'], ['dim', '    41 lines'], ['green', '  Read docs/tiles.md'], ['dim', '    128 lines'], ['', ''],
    ['', 'From one tile server, by zoom level and position. The address is'], ['', 'set in src/map/config.ts, and every request goes through one'], ['', 'function, fetchTile.'], ['', ''],
    ['', 'There are two sets: streets and satellite. Only streets is used'], ['', 'when the page opens. Satellite loads when somebody picks it.'], ['', ''],
    ['bold', '> And are they kept anywhere?'], ['', ''], ['', 'Only in memory, for as long as the page is open.'], ['', ''],
    ['bold', '> The map is empty when the train goes into a tunnel. Can we keep it?'], ['', ''],
    ['', 'Yes. The page already has a service worker, but it only stores the'], ['', 'icons. I will look at how tiles are requested first.'], ['', ''],
    ['green', '  Read src/tiles/TileLayer.tsx'], ['dim', '    212 lines'], ['green', '  Read src/worker/index.ts'], ['dim', '    96 lines'], ['green', '  Searched for "fetchTile"'], ['dim', '    7 places in 4 files'], ['', ''],
    ['', 'Each tile is about 18 kB. The region on screen needs 40 to 60 of'], ['', 'them, so keeping the last region takes about 1 MB.'], ['', ''],
    ['bold', '> Fine. Do not keep more than 50 MB in total'], ['', ''],
    ['', 'I will drop the oldest region when the store passes 50 MB.'], ['', ''],
    ['green', '  Updated src/tiles/limits.ts'], ['dim', '    + 12 lines'], ['green', '  Ran npm run typecheck'], ['dim', '    no errors'], ['', ''],
  ];
  return { repositories, all, history, byId: (id) => all.find((w) => w.id === id), selected: 'atlas-web/feature/offline-map-tiles', hovered: 'atlas-web/feature/route-planner' };
})();
