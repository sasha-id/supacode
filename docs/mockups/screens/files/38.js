(() => {
  // [icon, title, key, options: sub (a second line), note (text at the right), off, selected]
  const item = ([icon, title, key = '', o = {}], find = '') => {
    const at = find ? title.toLowerCase().indexOf(find.toLowerCase()) : -1;
    const text = at < 0 ? K.esc(title) : `${K.esc(title.slice(0, at))}<b class="strong">${K.esc(title.slice(at, at + find.length))}</b>${K.esc(title.slice(at + find.length))}`;
    return `<div class="item ${o.selected ? 'over' : ''} ${o.sub ? 'two' : ''}" role="option" aria-selected="${Boolean(o.selected)}">${K.icon(icon)}<span class="what"><span class="truncate">${text}</span>${o.sub ? `<span class="sub">${K.esc(o.sub)}</span>` : ''}</span><span class="end">${o.note ? `<span>${K.esc(o.note)}</span>` : ''}${key ? K.key(key) : ''}</span></div>`;
  };
  const group = (title, items, find, end = '') => `<div class="group"><span>${title}</span><span>${end}</span></div>${items.map((i) => item(i, find)).join('')}`;
  const panel = (query, rows, foot = '') => `<div class="menu pal">${K.field({ value: query, placeholder: 'Search commands', icon: 'search', focus: true, end: K.key('Esc') })}<div class="rows">${rows}</div>${foot ? `<div class="foot">${foot}</div>` : ''}</div>`;
  const app = [['plus', 'New Worktree…', '⌘N'], ['branch', 'Go to Worktree…', '⌘P'], ['folder', 'Open Repository or Folder…', '⇧⌘O'], ['bell', 'Show Notifications', '⌥⌘N'], ['gear', 'Settings…', '⌘,']];
  const opening = () => group('Recent', [['agent', 'Next Agent That Needs You', '⇧⌘U', { selected: true }], ['files', 'Show Files', '⌥⌘F'], ['splitRight', 'Split Right', '⌘D']])
    + group('This worktree', [['external', 'Open in Zed', '⌘O'], ['run', 'Run Script', '⌘R'], ['hammer', 'Run Script: Test'], ['pull', 'Open Pull Request', '⌃⌘G'], ['edit', 'Rename Branch…'], ['folder', 'Reveal in Finder', '⌥⌘R'], ['archive', 'Archive Worktree…', '⌘⌫']], '', 'atlas-web / feature/offline-map-tiles')
    + group('App', app);
  const choose = `Nothing is chosen yet. Press ${K.key('↓')} first.`;

  Screens.define(38, {
    changed: 'It opens on harmless commands you use, with their real shortcuts at the right. Merge and Close appear only when typed, are never chosen for you, and always ask first.',
    cost: 'Merging takes a few more keys than today, and ⌘1 to ⌘5 no longer pick a row here (they stay in the worktree switcher).',
    css: `.s38 .win > .shade { z-index: 4; } .s38 .win > .at { z-index: 5; } .s38 .pal [aria-selected=true] { --text-2: color-mix(in oklab, var(--text) 82%, var(--terminal)); } .s38 .pal { width: 600px; padding: 8px; } .s38 .pal .field { height: 32px; font-size: 13px; padding: 0 10px; } .s38 .pal .rows { margin-top: 2px; } .s38 .pal .rows > .item { height: 26px; display: flex; align-items: center; gap: 9px; padding: 0 8px; border-radius: var(--r-row); } .s38 .pal .rows > .item.two { height: 40px; } .s38 .pal .item.over { background: var(--on); }
      .s38 .pal .what { flex: 1; min-width: 0; display: flex; flex-direction: column; } .s38 .pal .end { display: flex; align-items: center; gap: 9px; color: var(--text-2); } .s38 .pal .group { display: flex; justify-content: space-between; padding: 9px 8px 4px; font-size: 11px; color: var(--text-2); }
      .s38 .pal .foot { margin: 6px -8px -8px; padding: 8px 16px; border-top: 1px solid var(--line); color: var(--text-2); }`,
    drawings: [
      { label: 'Just opened: Return is always harmless', width: 1440, height: 900, render: () => K.win({ overlay: `<div class="shade"></div>${K.at(420, 112, panel('', opening()))}` }) },
      { label: 'Typing “merge”, the question before it runs, and the other states', width: 1272, height: 830, render: () => K.board([
        ['Typing “merge”: found, but not chosen, so Return does nothing yet', panel('merge', group('This worktree', [['merge', 'Merge Pull Request #315…', '', { sub: 'Upgrade the build tools', note: 'Checks passed' }]], 'merge', 'atlas-web / chore/upgrade-build-tools-to-version-nine'), choose)],
        ['The question before it runs', K.dialog({ title: 'Merge pull request #315 into main?', text: 'This cannot be undone from Supacode.', body: `<div class="form" style="align-items:start">${[['Title', 'Upgrade the build tools'], ['Repository', 'atlas-web'], ['Branch', 'chore/upgrade-build-tools-to-version-nine'], ['Method', 'Merge commit'], ['Checks', '41 passed']].map(([a, b]) => `<span class="second">${a}</span><span class="wrap">${b}</span>`).join('')}</div>`, actions: `<span class="spacer"></span>${K.button('Cancel', { key: 'Esc' })}${K.button('Merge #315', { kind: 'primary', key: '↩' })}` })],
        ['Checks are still running: said in words, not offered as ready', panel('merge', group('This worktree', [['merge', 'Merge Pull Request #332…', '', { sub: 'Keep tiles when the language changes', note: 'Checks still running' }]], 'merge', 'atlas-web / bugfix/stop-map-tiles-reloading-when-the-language-changes'), choose)],
        ['Nothing found', panel('deploy', '<div class="none">No command matches “deploy”.</div>')],
        ['No worktree selected: the app commands are still there', panel('', group('App', app.map((i, n) => (n ? i : [...i, { selected: true }]))))],
        ['Typing “open”: the terminal’s own commands come last', panel('open', group('This worktree', [['external', 'Open in Zed', '⌘O', { selected: true }], ['pull', 'Open Pull Request', '⌃⌘G']], 'open') + group('App', [['folder', 'Open Repository or Folder…', '⇧⌘O']], 'open') + group('Terminal', [['terminal', 'Open Configuration']], 'open'))],
      ]) },
    ],
  });
})();
