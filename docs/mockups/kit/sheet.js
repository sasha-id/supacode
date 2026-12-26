// The parts of the kit on one page.
(() => {
  const w = K.selected; const failed = K.inState('failed')[0]; const busy = K.inState('working')[2];
  const icons = K.board([
    ['States, in every list, tab and menu', `<div style="display:flex;gap:16px">${K.states.map((s) => `<span class="lineh">${K.status(s)}${K.words[s]}</span>`).join('')}</div>`, { surface: true }],
    ['Icons', `<div style="display:grid;grid-template-columns:repeat(24,26px);gap:6px">${K.icons.map((n) => K.tool(n, n)).join('')}</div>`, { surface: true }],
  ], { columns: 1 });
  const lists = K.board([
    ['Rows and headings', K.head('Needs you', 3, { end: K.key('⇧⌘U') }) + K.row(w, { repo: true, selected: true }) + K.row(failed, { repo: true, hover: true }) + K.row(busy, { repo: true, dim: true }) + K.row(w, { sub: 'atlas-web, step 2 of 4' }) + K.head('atlas-web', 24, { repo: 'atlas-web', open: false, end: K.summary(K.repositories[4].worktrees) }) + K.row(busy, { nested: true }) + K.row(K.all[0], { single: true }), { surface: true, width: 352 }],
    ['Tabs', K.tabs(MOCK.manyTabs.slice(0, 4)), { surface: true }],
    ['Buttons and fields', `<div class="stackv"><div class="lineh">${K.button('Cancel', { key: 'Esc' })}${K.button('Create', { kind: 'primary', key: '↩' })}${K.button('Delete Worktree', { kind: 'danger' })}${K.button('Skip', { kind: 'plain' })}${K.button('Retry', { icon: 'refresh' })}${K.button('Off', { disabled: true })}</div><div class="lineh">${K.field({ value: 'feature/map', focus: true, width: 180 })}${K.field({ placeholder: 'Search', icon: 'search', width: 160 })}${K.field({ value: 'two words', wrong: true, width: 130 })}</div><div class="lineh">${K.popup('main')}${K.check('Copy files', true)}${K.check('Fetch first')}${K.check('All', true, { radio: true })}${K.toggle(true, 'On')}${K.toggle(false, 'Off')}${K.segmented(['Light', 'Dark', 'System'], 'System')}</div></div>`, { surface: true }],
    ['Menu', K.menu([{ title: 'Mark as Read', key: '⇧⌘R', over: true }, { title: 'Pin', icon: 'pin' }, '-', { group: 'Colour' }, { title: 'Open With', icon: 'external', sub: true }, { title: 'Archive', icon: 'archive', key: '⌘⌫', off: true }, { title: 'Delete…', icon: 'trash', danger: true }])],
    ['Messages', `<div class="stackv">${K.message({ state: 'failed', text: 'duplicate-refunds stopped', actions: K.button('Show') })}${K.message({ icon: 'info', text: 'Codex needs its integration', actions: K.button('Install'), inline: true, width: 380 })}</div>`, { surface: true }],
    ['Popover', K.popover('<b>Three lines</b><p class="second">Anything fits here.</p>')],
    ['Dialog', K.dialog({ title: 'Archive offline-map-tiles?', text: 'One agent is still working and will stop.', actions: `<span class="spacer"></span>${K.button('Cancel', { key: 'Esc' })}${K.button('Archive', { kind: 'primary', key: '↩' })}` })],
    ['Empty', `<div style="height:180px;display:flex">${K.empty({ icon: 'terminal', title: 'No open tabs', text: 'Open a tab to start.', actions: K.button('New Terminal', { kind: 'primary', key: '⌘T' }) })}</div>`, { surface: 'term', width: 380 }],
  ]);
  const drawings = [['The main window', K.win(), 1440, 900], ['Scrolled, with the handle under the pointer', K.win({ side: K.side({ to: '[data-g="atlas-web"]', wide: true }) }), 1440, 900], ['Icons and states', icons, 1000, 300], ['Parts', lists, 1180, 900],
    ['Settings', K.settings({ body: K.setGroup('Look', K.setting('Appearance', K.segmented(['Light', 'Dark', 'System'], 'System')), K.setting('Animations', K.toggle(true, 'Animations'), 'Follows the system when it reduces motion.')) }), 900, 600]];
  document.body.innerHTML = `<div class="page-bar"><b>Shared kit</b><nav></nav><button class="pb">Light or dark</button></div><main>${drawings.map(([label, html, width, height]) => `<h3>${label}</h3><div class="drawing" style="width:${width}px;height:${height}px">${html}</div>`).join('')}</main>`;
  document.querySelector('.pb').onclick = () => { const root = document.documentElement; root.dataset.theme = root.dataset.theme === 'dark' ? 'light' : 'dark'; };
  K.settle(document.body);
})();
