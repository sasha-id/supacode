(() => {
  const w = (id) => K.byId(id);
  const given = (changes, draw) => { const before = Object.entries(changes).map(([id, change]) => { const t = w(id); const old = { ...t }; Object.assign(t, change); return [t, old]; }); try { return draw(); } finally { before.forEach(([t, old]) => Object.assign(t, old)); } };
  // The person's own order of pinned worktrees. The number belongs to the worktree, wherever its row is now.
  const pins = ['ledger-api/spike/event-sourcing', 'atlas-web/main', 'field-notes/feature/search-by-place', 'atlas-web/feature/offline-map-tiles', 'ledger-api/feature/currency-rates', 'atlas-web/feature/route-planner', 'ledger-api/bugfix/duplicate-refunds'];
  const pinned = Object.fromEntries(pins.map((id) => [id, { pinned: true }]));
  const numbered = (html) => {
    const box = document.createElement('div'); box.innerHTML = html;
    const rows = [...box.querySelectorAll('.r')].filter((r) => r.querySelector('.repo'));
    pins.forEach((id, i) => { const t = w(id); rows.find((r) => r.querySelector('.name').title === t.branch && r.querySelector('.repo').textContent === t.repo)?.insertAdjacentHTML('afterbegin', `<span class="hint num" title="⌃${i + 1}">${i + 1}</span>`); });
    return box.innerHTML;
  };
  const wait = K.inState('waiting'); const failed = K.inState('failed'); const done = K.inState('unread');
  const step = (selected, groups) => groups.map(([label, list, end]) => K.head(label, list.length, end ? { end: K.key('⇧⌘U') } : {}) + list.map((t) => K.row(t, { repo: true, selected: t === selected })).join('')).join('');
  const both = [['Needs you', wait, true], ['Failed', failed]];
  const keys = [['⇧⌘U', 'Next agent that needs you, then failed, then finished'], ['⌃1 … ⌃9', 'Your first nine pinned worktrees'], ['⌃⌘↑  ⌃⌘↓', 'The worktree above or below'], ['⌘P', 'Go to a worktree by name'], ['→', 'From the list into the terminal'], ['↩  Esc  ⌫', 'Stay in the list and no longer reach the agent']];
  Screens.define(3, {
    changed: 'One key, ⇧⌘U, goes to the next agent that needs you. Holding ⌃ for a moment shows a small number beside the status mark, and the mark stays visible.',
    cost: '⌃1 to ⌃9 now mean your first nine pinned worktrees, no longer the first nine rows. In return a number always leads to the same worktree.',
    css: `.s3 .list .scroll { margin-left: -8px; padding-left: 8px; } .s3 .hint { position: absolute; left: -4px; width: 7px; text-align: center; color: var(--text); }
      .s3 .keys { display: grid; grid-template-columns: max-content 1fr; gap: 9px 18px; } .s3 .keys .key { color: var(--text); white-space: pre; }`,
    drawings: [
      { label: '⌃ is held: pinned worktrees show their number, wherever they are in the list', width: 1440, height: 900, render: () => K.win({ side: K.side({ body: given(pinned, () => numbered(K.list())) }) }) },
      { label: '⇧⌘U, pressed again and again', width: 1152, height: 494, render: () => K.board([
        ['⇧⌘U: the longest wait first', step(wait[0], both), { surface: true, width: 352 }],
        ['Again: the next one, and so on', step(wait[1], both), { surface: true, width: 352 }],
        ['Nobody waits, nothing failed: finished agents', step(done[0], [['Finished', done]]), { surface: true, width: 352 }],
        ['Nothing left to look at', K.message({ icon: 'check', text: 'No agent needs you', inline: true, close: false }), { surface: true, width: 352 }],
        ['Pasting with ⌘V or stopping with ⌃C', K.row(wait[2], { repo: true, selected: true }) + K.row(w('atlas-web/main'), { repo: true }) + '<p class="second" style="padding:8px 8px 0">Nothing blinks. The numbers wait 0.3 seconds.</p>', { surface: true, width: 352 }],
        ['Keys for the list', `<div class="keys">${keys.map(([k, says]) => `${K.key(k)}<span class="second">${says}</span>`).join('')}</div>`, { surface: true, width: 352 }],
      ], { columns: 3 }) },
    ],
  });
})();
