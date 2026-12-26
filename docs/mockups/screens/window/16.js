(() => {
  const { status, button, icon, tool, key } = K;
  // repo | branch | archived | hours since | merged | deleted in
  const data = `atlas-web|feature/dark-basemap|2 hours ago|today|Merged|14 days
    ledger-api|chore/rename-accounts-table|5 hours ago|today|Merged|14 days
    field-notes|feature/map-pins|Yesterday|week||13 days
    atlas-web|bugfix/print-margins|Yesterday|week|Merged|13 days
    atlas-web|bugfix/scale-bar-shows-miles|Yesterday|week|Merged|13 days
    docs-site|docs/first-steps|2 days ago|week|Merged|12 days
    route-engine|spike/avoid-ferries|3 days ago|week||11 days
    ledger-api|feature/split-payments|3 days ago|week|Merged|11 days
    ledger-api|bugfix/rounding-in-totals|4 days ago|week|Merged|10 days
    ml-train|chore/update-the-data-loader|4 days ago|week||10 days
    atlas-web|docs/how-layers-work|5 days ago|week|Merged|9 days
    tile-server|bugfix/slow-first-tile|6 days ago|week|Merged|8 days
    design-tokens|feature/softer-lines|8 days ago|older|Merged|6 days
    atlas-web|spike/globe-view|9 days ago|older||5 days
    field-notes|bugfix/lost-draft|9 days ago|older|Merged|5 days
    invoice-mailer|feature/second-reminder|10 days ago|older|Merged|4 days
    photo-import|feature/skip-duplicates|11 days ago|older|Merged|3 days
    release-notes|chore/shorter-template|13 days ago|older||Tomorrow
    weather-widget|bugfix/wrong-wind-arrow|13 days ago|older|Merged|Tomorrow`.split('\n').map((l) => { const [repo, branch, when, group, merged, left] = l.trim().split('|'); return { repo, branch, when, group, merged, left }; });
  const line = (w, o = {}) => `<div class="a" aria-selected="${Boolean(o.on)}">${o.by ? '<i></i>' : K.stripe(w.repo)}<span class="nm">${K.branch(w.branch)}</span>${o.by ? '' : `<span class="second">${w.repo}</span>`}<span class="second">${w.merged}</span>${o.acts ? `<span class="acts">${button('Unarchive', { key: '↩' })}${tool('more', 'More')}</span>` : `<span class="second">${w.when}</span><span class="${w.left === 'Tomorrow' ? '' : 'second'}">${w.left}</span>`}</div>`;
  const cols = '<div class="a cols"><i></i><span>Name</span><span>Repository</span><span>Pull request</span><span>Archived</span><span>Deleted in</span></div>';
  const chosen = ['bugfix/print-margins', 'bugfix/scale-bar-shows-miles', 'docs/how-layers-work'];
  const group = (label, items, on = []) => `${K.head(label, items.length)}${items.map((w) => line(w, { on: on.includes(w.branch) })).join('')}`;
  const tools = (o = {}) => `<div class="tools">${K.field({ value: o.query || '', placeholder: 'Search archived worktrees', icon: 'search', width: 280, focus: Boolean(o.query), end: o.query ? tool('close', 'Clear') : key('⌘F') })}${K.segmented(['Date', 'Repository'], o.by || 'Date')}<span class="spacer"></span><span class="second">Deleted 14 days after archiving</span>${button('Change…', { kind: 'plain' })}</div>`;
  const selection = `<div class="picked"><b class="strong">3 selected</b>${button('Clear', { kind: 'plain', key: 'Esc' })}<span class="spacer"></span>${button('Delete 3…', { icon: 'trash' })}${button('Unarchive 3', { kind: 'primary', key: '↩' })}</div>`;
  const body = () => `<div class="panes"><section class="pane">${tools()}${cols}${K.scroller(group('Today', data.filter((w) => w.group === 'today'), chosen) + group('Last 7 days', data.filter((w) => w.group === 'week'), chosen) + group('Older', data.filter((w) => w.group === 'older'), chosen))}${selection}</section></div>`;
  const bar = () => K.bar(undefined, { start: `<span class="ident">${icon('archive')}<b>Archived worktrees</b><span class="num second">${data.length}</span></span>`, middle: '', end: '' });

  Screens.define(16, {
    changed: 'The archive has a title, a count and a search. It is sorted by the day you archived, shows when each one will be deleted, and brings back several at once.',
    cost: 'Dates come from the stored archive date, so nothing new is saved. The archive button in the sidebar takes one place at the top.',
    css: `.s16 .tools, .s16 .picked { flex: none; display: flex; align-items: center; gap: 8px; padding: 10px 12px; } .s16 .picked { border-top: 1px solid var(--line-2); }
      .s16 .a { position: relative; display: grid; grid-template-columns: 3px minmax(0, 1fr) 116px 96px 100px 84px; gap: 12px; align-items: center; height: 26px; padding: 0 12px; margin: 0 8px; border-radius: var(--r-row); white-space: nowrap; } .s16 .a[aria-selected=true] { background: var(--on); }
      .s16 .a.cols { color: var(--text-2); font-size: 11px; border-bottom: 1px solid var(--line); border-radius: 0; } .s16 .a .nm { min-width: 0; } .s16 .pane .h { background: var(--terminal); height: 30px; margin: 0 8px; padding: 0 12px 5px; } .s16 .surface .by .a { grid-template-columns: 3px minmax(0, 1fr) 60px 84px 64px; }
      .s16 .a .acts { grid-column: 5 / -1; display: flex; justify-content: flex-end; gap: 2px; margin-right: -9px; } .s16 .surface .a { margin: 0; grid-template-columns: 3px minmax(0, 1fr) 84px 60px 84px 64px; } .s16 .surface .tools { padding: 0 0 10px; } .s16 .surface .h { background: none; }`,
    drawings: [
      { label: 'Three selected to bring back', width: 1440, height: 900, render: () => K.win({ side: K.side({ section: 'archive', selected: '', detail: '' }), bar: bar(), body: body() }) },
      { label: 'Row, search, by repository, and after Unarchive', width: 1190, height: 580, render: () => K.board([
        ['Pointer on a row: bring it back in one click', `${line(data[0])}${line(data[1], { acts: true, on: true })}${line(data[2])}`, { surface: 'term', width: 580 }],
        ['Right-click', K.menu([{ title: 'Unarchive', icon: 'undo', key: '↩', over: true }, { title: 'Unarchive and Open', icon: 'terminal', key: '⌘↩' }, '-', { title: 'Copy Branch Name', icon: 'copy' }, { title: 'Reveal in Finder', icon: 'folder' }, '-', { title: 'Delete…', icon: 'trash', danger: true }], { width: 230 })],
        ['By repository', `<div class="by">${K.head('atlas-web', 5, { repo: 'atlas-web' })}${data.filter((w) => w.repo === 'atlas-web').map((w) => line(w, { by: true })).join('')}${K.head('design-tokens', 1, { repo: 'design-tokens', open: false })}${K.head('docs-site', 1, { repo: 'docs-site', open: false })}</div>`, { surface: 'term', width: 580 }],
        ['Nothing found, and nothing archived', `<div class="stackv"><div style="display:flex">${K.empty({ icon: 'search', title: 'No results for “tunel”', text: 'Check the spelling or try another word.' })}${K.empty({ icon: 'archive', title: 'No archived worktrees', text: 'Worktrees you archive are kept here.' })}</div></div>`, { surface: 'term', width: 540 }],
        ['Afterwards, at the bottom of the sidebar', K.message({ icon: 'check', inline: true, width: 328, text: '<div>Unarchived</div><div class="second">3 worktrees</div>', actions: button('Undo', { icon: 'undo' }) }), { surface: true, width: 352 }],
      ], { gap: 22 }) },
    ],
  });
})();
