(() => {
  const { status, tool, esc } = K;
  const by = K.byId;
  const make = (repo, branch, state, age, o = {}) => { const slash = branch.indexOf('/') + 1; const rest = branch.slice(slash); let from = Math.max(0, rest.length - 14); if (from) from = rest.indexOf('-', from) + 1 || from; return { repo, branch, prefix: branch.slice(0, slash), rest, tail: rest.length - from, state, age, added: 0, removed: 0, pr: null, ...o }; };
  const end = (w) => `${w.added || w.removed || w.pr ? `<button class="chip" title="Open pull request (⌃⌘G)">${K.lines(w)}${K.pr(w)}</button>` : ''}<button class="chip second" title="Next agent that needs you (⇧⌘U)">${status('waiting')}<span class="num">3</span>${status('failed')}<span class="num">2</span></button>${['creating', 'archiving', 'deleting', 'missing'].includes(w.state) ? '' : tool('run', 'Run dev server (⌘R)') + tool('files', 'Files (⌥⌘F)')}`;
  const line = (w, o = {}) => K.bar(w, { end: end(w), ...o });
  const stack = (...bars) => `<div class="bars">${bars.join('')}</div>`;
  const tiles = by('atlas-web/feature/offline-map-tiles');
  const folder = `<button class="ident" title="recipes: copy path, reveal">${K.stripe('photo-import')}<b>recipes</b><span class="second">Folder</span></button>`;
  const long = make('atlas-web', 'feature/keep-the-last-viewed-region-of-the-map-available-when-the-connection-drops-in-a-long-tunnel', 'waiting', '4m', { added: 1284, removed: 340, pr: { number: 334 } });
  const titleMenu = () => K.menu([
    { title: 'Copy Branch Name', icon: 'copy', over: true }, { title: 'Copy Path', icon: 'link' }, { title: 'Reveal in Sidebar', icon: 'sidebar' }, '-',
    { title: 'Open in Zed', icon: 'external', key: '⌘O' }, { title: 'Open With', icon: 'window', sub: true }, { title: 'Reveal in Finder', icon: 'folder', key: '⌥⌘R' }, '-',
    { title: 'Rename Branch…', icon: 'edit' }, { title: 'Colour', icon: 'palette', sub: true }], { width: 250 });
  const agents = () => K.menu([
    { group: 'Agents in this worktree' }, { title: 'Offline map tiles, Claude Code', state: 'waiting', end: '<span class="num">2m</span>', over: true }, { title: 'Review tile loader, Codex', state: 'working', end: '<span class="num">6m</span>' }], { width: 310 });

  Screens.define(12, {
    changed: 'The photo, "Default" and the extra colours are gone. The toolbar shows repository, branch and what the agent here needs, and the name opens a menu.',
    cost: 'A small view of its own for the agent state, so the toolbar does not redraw with every agent. The owner photo is no longer there to recognise.',
    css: '.s12 .bars { width: 1080px; } .s12 .bars > .bar + .bar { border-top: 1px solid var(--line); } .s12 .ident b { min-width: 0; } .s12 .ident > .second { white-space: nowrap; } .s12 .bars .ask { flex-shrink: 9; min-width: 118px; } .s12 .ask.s-missing .word { color: var(--yellow-text); } .s12 .s-deleting { color: var(--m-gray); } .s12 .menu .over .num { color: var(--text); }',
    drawings: [
      { label: 'In the window, with the agent’s question', width: 1440, height: 900, render: () => K.win({ bar: K.bar(tiles, { question: 'Allow running “npm run migrate:tiles”?' }) }) },
      { label: 'Every state', width: 1152, height: 842, render: () => K.board([
        ['Agent states. The question is an extra: the second line is the same state without it', stack(
          line(tiles, { question: 'Allow running “npm run migrate:tiles”?' }),
          line(by('ledger-api/feature/monthly-statements')),
          line(by('atlas-web/bugfix/marker-labels-overlap-after-zooming-out')),
          line(by('atlas-web/feature/route-planner')),
          line(by('atlas-web/chore/upgrade-build-tools-to-version-nine')),
          line(by('atlas-web/feature/legend-panel'))), { surface: true }],
        ['While the worktree itself changes', stack(
          line(make('atlas-web', 'feature/share-map-link', 'creating', '48s')),
          line(make('atlas-web', 'chore/remove-the-old-tile-loader', 'archiving', '6s')),
          line(make('design-tokens', 'spike/one-lightness', 'deleting', '2s')),
          line(make('atlas-web', 'spike/draw-the-map-without-a-library', 'missing', '9d'))), { surface: true }],
        ['Main branch, folder without git, several agents, very long name', stack(
          line(by('atlas-web/main')),
          K.bar(tiles, { start: folder, middle: K.ask({ state: 'working', age: '3m' }), end: end({}) }),
          line(tiles, { middle: `${K.ask(tiles)}<button class="lineh second" title="Agents in this worktree">${status('working')}<span class="num">1</span></button>` }),
          line(long)), { surface: true }],
      ], { columns: 1, gap: 20 }) },
      { label: 'Click on the name, click on the number of agents, full name', width: 1000, height: 280, render: () => K.board([
        ['The name opens this menu', titleMenu()],
        ['Several agents: the number lists them', agents()],
        ['Resting on a cut name shows all of it', K.popover(`<p class="wrap">${esc(long.branch)}</p><p class="second" style="margin-top:var(--space-1)">atlas-web</p>`, { width: 330 })],
      ], { columns: 3 }) },
    ],
  });
})();
