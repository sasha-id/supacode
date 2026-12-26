(() => {
  const map = (branch, state, age = 'now') => ({ ...K.byId(`atlas-web/${branch}`), state, age });
  const link = (state = 'creating') => map('feature/share-map-link', state);
  const old = (state, age) => map('chore/remove-the-old-tile-loader', state, age);
  const spike = map('spike/draw-the-map-without-a-library', 'missing', '9d');
  const fixed = 'ledger-api/spike/event-sourcing';
  const cancel = K.button('Cancel', { title: 'Stop creating this worktree' });
  const step = (w, sub, o = {}) => K.row(w, { sub, ...o });
  // The kit's list with the step under the name for worktrees that are being made or removed.
  const list = () => {
    const box = document.createElement('div'); box.innerHTML = K.list();
    const at = (branch) => [...box.querySelectorAll('.r')].find((r) => r.querySelector('.name').title === branch);
    at('feature/share-map-link').outerHTML = step(link(), 'Running setup script', { repo: true, dim: true });
    at('chore/remove-the-old-tile-loader').outerHTML = step(old('archiving'), 'Running archive script', { repo: true, dim: true });
    const rows = box.querySelector('[data-g="Working"]');
    rows.insertAdjacentHTML('beforeend', step({ ...K.byId(fixed), state: 'deleting', age: 'now' }, 'Deleting', { repo: true, dim: true }));
    [...box.querySelectorAll('[data-g="ledger-api"] .r')].find((r) => r.querySelector('.name').title === 'spike/event-sourcing').remove();
    rows.querySelector('.h .num').textContent = 14;
    return box.innerHTML;
  };
  const counts = () => K.counts().replace(/(Show only: Working.*?<span class="num">)13/, '$114');
  Screens.define(8, {
    changed: 'While a worktree is being created, archived or deleted, the row says the current step in words. A creation that fails stays in the list with Retry instead of an alert.',
    cost: 'These rows are two lines high while something happens. A failed creation stays until you retry or dismiss it.',
    css: '.s8 .s-deleting { color: var(--m-gray); }',
    drawings: [
      { label: 'One worktree is being archived, one created and one deleted, all in “Working”', width: 1440, height: 900, render: () => K.win({ side: K.side({ body: list(), counts: counts() }) }) },
      { label: 'Every step', width: 1152, height: 440, render: () => K.board([
        ['Creating', step({ ...link(), branch: 'New worktree', prefix: '', rest: 'New worktree', tail: 0 }, 'Creating') + step(link(), 'Creating') + step(link(), 'Running setup script') + step(link(), 'Running setup script', { hover: true, end: cancel }) + '<p class="second" style="padding:8px 8px 0">From the top: no name yet, named, its setup script runs, under the pointer.</p>', { surface: true, width: 352 }],
        ['Archiving and deleting', step(old('archiving'), 'Running archive script') + step(old('archiving'), 'Archiving') + step(old('deleting'), 'Running delete script') + step(old('deleting'), 'Deleting'), { surface: true, width: 352 }],
        ['Folder missing', step(spike, 'Folder missing') + step(spike, 'Folder missing', { hover: true, end: K.button('Delete…') }) + `<div style="height:10px"></div>${K.message({ state: 'missing', text: '3 folders are missing', actions: K.button('Delete All…'), inline: true, close: false })}<p class="second" style="padding:8px 8px 0">The last line shows when several are missing in one repository.</p>`, { surface: true, width: 352 }],
        ['Creation failed', step(link('failed'), 'Could not create: the branch exists', { end: K.button('Retry') + K.tool('close', 'Dismiss') }) + step(link('failed'), 'Setup script failed', { end: K.button('Retry') + K.tool('close', 'Dismiss') }), { surface: true, width: 352 }],
        ['Archive or delete script failed', step(old('failed'), 'Archive script failed', { end: K.button('Retry') + K.tool('close', 'Dismiss') }) + step(old('failed'), 'Delete script failed', { end: K.button('Retry') + K.tool('close', 'Dismiss') }), { surface: true, width: 352 }],
      ], { columns: 3 }) },
    ],
  });
})();
