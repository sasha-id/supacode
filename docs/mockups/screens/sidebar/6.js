(() => {
  const atlas = K.repositories.find((r) => r.id === 'atlas-web'); const lifted = (w) => ['waiting', 'failed', 'working', 'creating', 'archiving'].includes(w.state) || w.pinned;
  const names = ['bugfix/', 'chore/', 'docs/', 'feature/'];
  const deep = (w, o = {}) => K.row({ ...w, prefix: '' }, { nested: true, ...o }).replace('class="r ', 'class="r deep ');
  const fold = (prefix, list, { open = true, hover = false } = {}) => `<div class="twig fold ${hover ? 'hover' : ''}" role="button">${K.icon(open ? 'down' : 'right')}<span>${prefix.slice(0, -1)}</span><span class="num">${list.length}</span>${open ? '' : `<span class="sum">${K.summary(list)}</span>`}</div>`;
  const folded = (closed = [], o = {}) => names.map((p) => { const all = atlas.worktrees.filter((w) => w.prefix === p); const open = !closed.includes(p); return fold(p, all, { open }) + (open ? all.filter((w) => !lifted(w)).map((w) => deep(w, { selected: w.id === o.selected })).join('') : ''); }).join('') + K.row(K.byId('atlas-web/spike/draw-the-map-without-a-library'), { nested: true });
  const whole = () => { const box = document.createElement('div'); box.innerHTML = K.list(); const s = box.querySelector('[data-g="atlas-web"]'); s.innerHTML = K.head('atlas-web', 24, { repo: 'atlas-web' }) + folded(['chore/', 'feature/']); return box.innerHTML; };
  const over = (html) => html.replace('class="h ', 'class="h over ');
  const acts = `${K.tool('more', 'More')}${K.tool('plus', 'New Worktree (⌘N)')}`;
  const by = (id) => K.repositories.find((r) => r.id === id).worktrees;
  Screens.define(6, {
    changed: 'The number behind a repository counts all its worktrees. A closed repository or name group shows what is inside, the worst state first, so a failed agent cannot hide.',
    cost: 'The three dots and the plus appear only under the pointer. All of it is also in the right-click menu.',
    css: `.s6 .fold { height: 22px; align-items: center; padding: 0 8px 0 21px; gap: 6px; border-radius: 3px; } .s6 .fold > .icon { width: 12px; height: 12px; } .s6 .fold.hover, .s6 .h.over { background: var(--hover); } .s6 .r.deep { padding-left: 35px; } .s6 .h.over { align-items: center; padding-bottom: 0; border-radius: 3px; } .s6 .h.over > .icon, .s6 .h.over > .stripe { margin: 0; } .s6 .h.over .sum { gap: 0; margin-right: -6px; }`,
    drawings: [
      { label: 'atlas-web, with two name groups closed', width: 1440, height: 900, render: () => K.win({ side: K.side({ body: whole(), to: '[data-g="ledger-api"]' }) }) },
      { label: 'Headings and name groups', width: 1152, height: 260, render: () => K.board([
        ['Repository headings', K.head('ledger-api', 8, { repo: 'ledger-api', open: false, end: K.summary(by('ledger-api')) }) + K.head('ml-train', 5, { repo: 'ml-train', open: false, end: K.summary(by('ml-train')) }) + K.head('design-tokens', 6, { repo: 'design-tokens', open: false }) + '<div style="height:3px"></div>' + K.row(by('release-notes')[0], { single: true }) + '<p class="second" style="padding:10px 8px 0">From the top: closed with a failed agent, closed with a working one, closed and quiet, a repository with one worktree.</p>', { surface: true, width: 352 }],
        ['Open, and with the pointer on the heading', K.head('design-tokens', 6, { repo: 'design-tokens' }) + by('design-tokens').slice(0, 2).map((w) => K.row(w, { nested: true })).join('') + '<div style="height:8px"></div>' + over(K.head('design-tokens', 6, { repo: 'design-tokens', end: acts })) + by('design-tokens').slice(0, 2).map((w) => K.row(w, { nested: true })).join(''), { surface: true, width: 352 }],
        ['Name groups: open, closed, under the pointer', K.head('atlas-web', 24, { repo: 'atlas-web' }) + fold('docs/', atlas.worktrees.filter((w) => w.prefix === 'docs/')) + atlas.worktrees.filter((w) => w.prefix === 'docs/').map((w) => deep(w)).join('') + ['bugfix/', 'chore/', 'feature/'].map((p, i) => fold(p, atlas.worktrees.filter((w) => w.prefix === p), { open: false, hover: i === 1 })).join(''), { surface: true, width: 352 }],
      ], { columns: 3 }) },
    ],
  });
})();
