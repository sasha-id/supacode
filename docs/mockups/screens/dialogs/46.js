// Colour and title: a submenu and a field in the row, no sheet.
(() => {
  const { esc, icon, stripe, status, byId, at } = K;
  const colours = ['Red', 'Orange', 'Yellow', 'Green', 'Blue', 'Purple', 'Gray'];
  const chip = (c, wide = 10) => `<i class="stripe" style="width:${wide}px;background:var(--m-${c.toLowerCase()})"></i>`;
  // The kit's menu with a colour in front of the word.
  const colourMenu = (now, over = '') => { const item = (title, mark, o = '') => `<div class="item ${o || (title === over ? 'over' : '')}" role="menuitemradio" aria-checked="${title === now}"><span class="st">${title === now ? icon('check') : ''}</span><span class="st">${mark}</span><span>${title}</span></div>`;
    return `<div class="menu" role="menu" style="width:150px;min-width:0">${item('None', '')}${colours.map((c) => item(c, chip(c))).join('')}<hr>${item('Other…', icon('palette'))}</div>`; };
  const repoMenu = () => K.menu([{ title: 'New Worktree…', icon: 'plus', key: '⌘N' }, { title: 'Reveal in Finder', icon: 'folder' }, { title: 'Collapse Others', icon: 'list' }, '-', { title: 'Rename in Sidebar', icon: 'edit' }, { title: 'Colour', icon: 'palette', sub: true, over: true }, { title: 'Copy', icon: 'copy', sub: true }, { title: 'Repository Settings…', icon: 'gear' }, '-', { title: 'Remove Repository…', icon: 'trash', danger: true }], { width: 216 });
  const w = (branch, repo = 'ledger-api') => byId(`${repo}/${branch}`);
  const list = ['feature/monthly-statements', 'feature/audit-trail', 'chore/remove-legacy-export', 'spike/event-sourcing'];
  const head = () => K.head('ledger-api', 8, { repo: 'ledger-api' });
  const edit = (value, placeholder = '') => `<div class="field focus" style="flex:1;height:20px;padding:0 5px" role="textbox"><span class="value ${value ? '' : 'holder'}">${value ? `<span style="background:var(--line-2)">${esc(value)}</span>` : `<i class="caret" style="display:inline-block;margin:0;vertical-align:-3px"></i>${esc(placeholder)}`}</span></div>`;
  const editRow = (item, field) => `<div class="r nested" aria-selected="true">${status(item.state)}${field}<span class="num age">${item.age}</span></div>`;
  const named = (item, title, colour, o = {}) => { const box = document.createElement('div'); box.innerHTML = K.row(item, { nested: true, ...o }); const name = box.querySelector('.name'); if (title) name.outerHTML = `<span class="name" title="${esc(item.branch)}">${esc(title)}</span>`; if (colour) box.querySelector('.r > .st').insertAdjacentHTML('afterend', chip(colour, 3)); return box.innerHTML; };
  const surface = { surface: true, width: 352 };
  Screens.define(46, {
    changed: 'The colour is one right-click away, for one row or for many, and is visible at once. The title is typed in the row itself. The two sheets that did this are gone.',
    cost: 'Medium effort: a field inside the row is new work. The row shows either the title or the branch, so the branch behind a title is seen on hover and in the toolbar.',
    css: '.s46 .board > figure:last-child { grid-column: 2; grid-row: 1 / span 3; }',
    drawings: [
      { label: 'Right-click on a repository, Colour', width: 1440, height: 900, render: () => K.win({ side: K.side({ to: 300 }), overlay: at(150, 377, repoMenu()) + at(362, 486, colourMenu('Orange', 'Purple')) }) },
      { label: 'Renaming in the row, a worktree colour, several at once', width: 854, height: 574, render: () => K.board([
        ['Rename a repository: the old name is selected', `<div class="h repo-head">${icon('down')}${stripe('ledger-api')}${edit('ledger-api')}<span class="num">8</span></div>${list.map((b) => K.row(w(b), { nested: true })).join('')}`, surface],
        ['Rename a worktree: blank gives the branch name back', `${head()}${K.row(w(list[0]), { nested: true })}${editRow(w(list[1]), edit('', 'feature/audit-trail'))}${list.slice(2).map((b) => K.row(w(b), { nested: true })).join('')}`, surface],
        ['A worktree with its own title and colour', `${head()}${K.row(w(list[0]), { nested: true })}${named(w(list[1]), 'Who changed what', 'Green', { hover: true })}${list.slice(2).map((b) => K.row(w(b), { nested: true })).join('')}`, surface],
        ['Several worktrees, one step', `<div style="height:472px">${K.head('atlas-web', 24, { repo: 'atlas-web' })}${K.repositories.find((r) => r.id === 'atlas-web').worktrees.slice(3, 23).map((x, i) => K.row(x, { nested: true, selected: i > 3 && i < 7 })).join('')}${at(24, 188, K.menu([{ title: 'Mark as Read', icon: 'check' }, { title: 'Pin 3 Worktrees', icon: 'pin' }, { title: 'Colour', icon: 'palette', sub: true, over: true }, '-', { title: 'Archive 3 Worktrees', icon: 'archive', key: '⌘⌫' }, { title: 'Delete 3 Worktrees…', icon: 'trash', key: '⇧⌘⌫', danger: true }], { width: 216 }))}${at(236, 234, colourMenu('None', 'Blue'))}</div>`, { surface: true, width: 420 }],
      ]) },
    ],
  });
})();
