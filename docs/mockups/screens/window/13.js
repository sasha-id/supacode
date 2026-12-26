(() => {
  const { status, button } = K;
  const chosen = ['ledger-api/main', 'atlas-web/feature/offline-search-index', 'ledger-api/feature/audit-trail', 'ledger-api/chore/remove-legacy-export', 'ledger-api/spike/event-sourcing', 'atlas-web/bugfix/marker-labels-overlap-on-small-screens'];
  // The list with several rows marked; the open worktree keeps a stronger name.
  const list = () => {
    const box = document.createElement('template'); box.innerHTML = K.list({ selected: '' });
    const rows = [...box.content.querySelectorAll('.r')];
    const find = (id) => { const w = K.byId(id); return rows.find((r) => { const group = r.closest('section')?.dataset.g; return r.querySelector('.name')?.title === w.branch && (group === w.repo || r.querySelector('.repo')?.textContent === w.repo); }); };
    chosen.forEach((id) => find(id).setAttribute('aria-selected', 'true'));
    find('ledger-api/feature/audit-trail').classList.add('hover');
    rows.find((r) => r.querySelector('.name')?.title === 'feature/offline-map-tiles').classList.add('open');
    return box.innerHTML;
  };
  const marks = (...items) => items.map(([s, n]) => `<span class="lineh" style="gap:5px">${status(s)}<span class="num">${n}</span></span>`).join('');
  const panel = ({ n, kinds, note = '', actions }) => `<div class="many"><div class="lineh"><b class="strong">${n} selected</b><span class="lineh second" style="margin-left:4px">${kinds}</span><span class="spacer"></span>${button('Clear', { kind: 'plain', key: 'Esc' })}</div>${note ? `<div class="second">${note}</div>` : ''}<div class="lineh">${actions}</div></div>`;
  const acts = (archive, remove, o = {}) => `${button(o.pin || 'Pin', { icon: 'pin', disabled: o.noPin })}<span class="spacer"></span>${button(archive ? `Archive ${archive}` : 'Archive', { icon: 'archive', key: '⌘⌫', disabled: !archive })}${button(o.label || `Delete ${remove}…`, { icon: 'trash', title: 'Delete (⇧⌘⌫)' })}`;
  const inWindow = () => panel({ n: 6, kinds: marks(['working', 2], ['unread', 2], ['idle', 2]), note: 'ledger-api / main stays, it is the main worktree.', actions: acts('5…', 5) });

  Screens.define(13, {
    changed: 'The terminal stays while you select. A small bar under the list has real buttons, each with the number of worktrees it applies to.',
    cost: 'The page with the list of selected names goes. Delete has to accept a mixed selection, which it refuses today.',
    css: `.s13 .many { flex: none; display: flex; flex-direction: column; gap: 8px; padding: 9px 4px 10px 8px; border-top: 1px solid var(--line-2); }
      .s13 .r.open .name { font-weight: 600; } .s13 .surface .many { padding: 0; border: 0; }`,
    drawings: [
      { label: 'Six selected; the open worktree is still there', width: 1440, height: 900, render: () => K.win({ side: K.side({ body: list(), detail: '', below: inWindow() }) }) },
      { label: 'The bar in other cases', width: 1140, height: 306, render: () => K.board([
        ['Two quiet worktrees', panel({ n: 2, kinds: marks(['idle', 2]), actions: acts(2, 2) }), { surface: true, width: 344 }],
        ['Both are pinned', panel({ n: 2, kinds: marks(['working', 1], ['idle', 1]), actions: acts(2, 2, { pin: 'Unpin' }) }), { surface: true, width: 344 }],
        ['One of them needs you', panel({ n: 3, kinds: marks(['waiting', 1], ['idle', 2]), actions: acts('3…', 3) }), { surface: true, width: 344 }],
        ['Only main worktrees', panel({ n: 2, kinds: marks(['idle', 2]), note: 'Main worktrees can only be pinned.', actions: `${button('Pin', { icon: 'pin' })}` }), { surface: true, width: 344 }],
        ['Worktrees and a folder', panel({ n: 4, kinds: marks(['unread', 1], ['idle', 3]), note: 'The folder recipes can only be removed from the list.', actions: acts(3, 3) }), { surface: true, width: 344 }],
        ['Only folders', panel({ n: 2, kinds: marks(['idle', 2]), note: 'Their files stay on disk.', actions: `${button('Pin', { icon: 'pin' })}<span class="spacer"></span>${button('Remove 2 from List…', { icon: 'minus' })}` }), { surface: true, width: 344 }],
      ], { columns: 3, gap: 20 }) },
    ],
  });
})();
