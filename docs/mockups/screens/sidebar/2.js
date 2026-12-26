(() => {
  // Draws with other states for a moment, so rows, headings and counts always agree.
  const given = (changes, draw) => { const before = Object.entries(changes).map(([id, change]) => { const w = K.byId(id); const old = { ...w }; Object.assign(w, change); return [w, old]; }); try { return draw(); } finally { before.forEach(([w, old]) => Object.assign(w, old)); } };
  const w = (id, extra = {}) => ({ ...K.byId(id), ...extra });
  const rates = 'ledger-api/feature/currency-rates';
  const group = (label, rows, extra = {}, h = {}) => K.head(label, rows.length, h) + rows.map(([id, age, state]) => K.row(w(id, { age, ...(state ? { state } : {}) }), { repo: true, selected: id === rates, ...extra })).join('');
  const key = { end: K.key('⇧⌘U') };
  const [statements, language, main, planner, notes] = ['ledger-api/feature/monthly-statements', 'atlas-web/bugfix/stop-map-tiles-reloading-when-the-language-changes', 'atlas-web/main', 'atlas-web/feature/route-planner', 'field-notes/feature/voice-memos'];
  const refunds = 'ledger-api/bugfix/duplicate-refunds';
  const quiet = { [statements]: { state: 'working', age: '1m' }, [language]: { state: 'working', age: '2m' }, 'atlas-web/feature/offline-map-tiles': { state: 'working', age: 'now' }, [refunds]: { state: 'working', age: '3m' }, 'atlas-web/bugfix/marker-labels-overlap-after-zooming-out': { state: 'unread', age: '8m' } };
  const panel = (html) => `<div class="surface" style="width:344px;height:430px;padding:0;display:flex">${html}</div>`;
  const closePinned = (html) => { const box = document.createElement('div'); box.innerHTML = html; const pinned = box.querySelector('[data-g="Pinned"]'); pinned.querySelectorAll('.r').forEach((r) => r.remove()); pinned.querySelector('.h').insertAdjacentHTML('beforeend', K.icon('right')); return box.innerHTML; };
  Screens.define(2, {
    changed: 'The first group holds only agents that wait for you, the longest wait first. Failed, Pinned and Working follow, each with its number. An idle agent no longer counts as active.',
    cost: 'A worktree changes place when its agent asks, starts or stops. New ones join “Needs you” at the end, so nothing jumps under the pointer there. Both groups on top can be switched off in Settings, Agents.',
    drawings: [
      { label: 'The groups at the top of the sidebar', width: 1440, height: 900, render: () => K.win() },
      { label: 'One pinned worktree, followed through its day', width: 1152, height: 350, render: () => K.board([
        ['1. Its agent works', group('Needs you', [[statements, '9m'], [language, '6m']], {}, key) + group('Failed', [[refunds, '22m']]) + group('Pinned', [[main, '3h']]) + group('Working', [[rates, '4m'], [planner, '1m'], [notes, 'now']], { dim: true }), { surface: true, width: 352 }],
        ['2. It asks something: last in “Needs you”', group('Needs you', [[statements, '12m'], [language, '9m'], [rates, 'now', 'waiting']], {}, key) + group('Failed', [[refunds, '25m']]) + group('Pinned', [[main, '3h']]) + group('Working', [[planner, '4m'], [notes, '3m']], { dim: true }), { surface: true, width: 352 }],
        ['3. It is done: back in “Pinned”', group('Needs you', [[statements, '20m'], [language, '17m']], {}, key) + group('Failed', [[refunds, '33m']]) + group('Pinned', [[main, '3h'], [rates, 'now', 'unread']]) + group('Working', [[planner, '12m'], [notes, '11m']], { dim: true }), { surface: true, width: 352 }],
      ], { columns: 3 }) },
      { label: 'Quiet, scrolled, and with Pinned closed', width: 1128, height: 500, render: () => K.board([
        ['Nobody waits, nothing failed: both groups are gone', panel(given(quiet, () => K.side({ detail: '' })))],
        ['Scrolled: “Needs you” stays as one line', panel(K.side({ detail: '', to: '[data-g="atlas-web"]' }))],
        ['Pinned can be closed', panel(K.side({ detail: '', body: closePinned(K.list()) }))],
      ], { columns: 3 }) },
      { label: 'Switched off in Settings, Agents, “Show agents that need you at the top of the sidebar”: no “Needs you” and “Failed” groups, those worktrees stay in their normal place with their mark', width: 1440, height: 900, render: () => K.win({ side: K.side({ needs: false }) }) },
    ],
  });
})();
