(() => {
  const w = (id, extra = {}) => ({ ...K.byId(id), ...extra });
  const map = (branch, extra) => w(`atlas-web/${branch}`, extra);
  // The strip at the bottom of the sidebar. The full name wraps, the rest stays on one line each.
  const details = (t, says) => `<div class="detail"><div style="align-items:flex-start">${K.status(t.state)}<b class="wrap">${K.esc(t.branch)}</b></div><div class="sub second">${K.esc(says)}</div><div class="num"><span class="second">${K.esc(t.host ? `${t.repo} on ${t.host}` : t.repo)}</span>${K.lines(t)}${K.pr(t)}</div></div>`;
  const box = (caption, html, width) => `<figure><figcaption>${K.esc(caption)}</figcaption><div class="surface" style="width:${width}px">${html}</div></figure>`;
  const side = (html) => `<div class="beside">${html}</div>`;
  const states = [
    [w('ledger-api/feature/monthly-statements'), 'Stays until the agent continues or is marked as read.'],
    [w('ledger-api/bugfix/duplicate-refunds'), 'An agent stopped with an error.'],
    [map('feature/route-planner'), 'An agent, a script or a build is running.'],
    [map('chore/upgrade-build-tools-to-version-nine'), 'The agent is done, you have not looked yet.'],
    [map('feature/share-map-link'), 'The new worktree is being made.'],
    [map('chore/remove-the-old-tile-loader'), 'It moves to the archive.'],
    [map('chore/run-the-checks-on-every-branch', { state: 'deleting', age: 'now' }), 'The folder is being deleted.'],
    [map('spike/draw-the-map-without-a-library'), 'The folder is no longer on the disk.'],
    [map('feature/legend-panel'), 'No agent, or nothing is running.'],
  ];
  const long = ['bugfix/stop-map-tiles-reloading-when-the-window-resizes', 'bugfix/stop-map-tiles-reloading-when-the-language-changes', 'bugfix/route-planner-shows-the-wrong-distance'];
  const short = (t) => (t.tail > 12 ? { ...t, tail: t.rest.length - t.rest.lastIndexOf('-') - 1 } : t);
  const wide = (width) => K.head('Needs you', 1) + (width < 280 ? K.row(short(map(long[1])), { sub: 'atlas-web' }) : K.row(map(long[1]), { repo: true })) + K.head('atlas-web', 24, { repo: 'atlas-web' }) + long.map((b) => K.row(width < 280 ? short(map(b)) : map(b), { nested: true })).join('');
  Screens.define(1, {
    changed: 'Each row has one status mark on the left with its own shape, then the name. Line counts and pull request numbers moved to the strip at the bottom, for the row under the pointer.',
    cost: 'To see line counts or a pull request number you point at the row first. The nine shapes need a day to learn.',
    css: `.s1 .s-deleting { color: var(--m-gray); } .s1 .meaning { display: grid; grid-template-columns: 328px 92px 1fr; gap: 0 14px; align-items: center; } .s1 .meaning > .r { grid-column: 1; } .s1 .beside { display: flex; align-items: flex-start; gap: 24px; } .s1 .beside figure { margin: 0; } .s1 .beside figcaption { margin: 0 0 7px; color: color-mix(in oklab, var(--text) 78%, var(--terminal)); }
      .s1 .surface > .detail { border: 0; padding: 0; } .s1 .r.keys { outline: 2px solid var(--text-2); outline-offset: -2px; }`,
    drawings: [
      { label: 'The pointer is on the second row. The strip at the bottom shows its full name and git details', width: 1440, height: 900,
        render: () => { const hovered = `atlas-web/${long[1]}`; return K.win({ side: K.side({ hovered, detail: details(K.byId(hovered), 'Codex needs you, 6m') }) }); } },
      { label: 'Every state, and the row itself', width: 1232, height: 306, render: () => K.board([
        ['Every state', `<div class="meaning">${states.map(([t, says]) => `${K.row(t)}<span>${K.words[t.state]}</span><span class="second">${says}</span>`).join('')}</div>`, { surface: true, width: 808 }],
        ['The row itself', (() => { const [a, b, c, d] = ['feature/legend-panel', 'feature/route-planner', 'docs/describe-the-tile-cache', 'docs/getting-started'].map((x) => map(x));
          return K.row(a) + K.row(b, { hover: true }) + K.row(c, { selected: true }) + K.row(d, { selected: true }).replace('class="r ', 'class="r keys '); })() + `<p class="second" style="padding:10px 8px 0">From the top: at rest, under the pointer, selected, selected with the keyboard in the list.</p>`, { surface: true, width: 352 }],
      ]) },
      { label: 'Narrow and wide sidebars: in the narrow one the repository goes below the name. Then other details in the strip', width: 1164, height: 366, render: () => K.board([
        ['', side(box('Narrowest: 220 points', wide(220), 228) + box('Usual width', wide(344), 352) + box('Wide', wide(480), 488))],
        ['', side(box('Several agents: the most urgent one gives the mark', details(w('ledger-api/feature/monthly-statements'), '3 agents: 1 needs you 9m, 2 working'), 352) + box('Failed', details(w('ledger-api/bugfix/duplicate-refunds'), 'Claude Code failed, 22m'), 352) + box('No agent, on another computer', details(w('ml-train/bugfix/wrong-seed', { host: 'build-box' }), 'Idle, 3d'), 352))],
      ], { columns: 1, gap: 18 }).replaceAll('<figcaption></figcaption>', '') },
    ],
  });
})();
