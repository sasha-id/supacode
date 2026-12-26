(() => {
  // Still grey bars in the exact places of the real rows, so nothing moves when they arrive.
  const bar = (width) => `<i class="ghost" style="width:${width}px"></i>`;
  const line = (width, nested = false) => `<div class="r ${nested ? 'nested' : ''}"><span class="st"><i class="ghost dot"></i></span>${bar(width)}<span class="end">${bar(16)}</span></div>`;
  // At launch no agent has reported yet, so every worktree is idle and in its repository.
  const heading = (repo, n) => K.head(repo, n, { repo });
  const rows = (id) => K.repositories.find((r) => r.id === id).worktrees.map((w) => ({ ...w, state: 'idle' }));
  const loading = () => `${heading('field-notes', '')}${[34, 128, 146, 116, 134, 118, 142].map((n) => line(n, true)).join('')}<div style="height:3px"></div>${line(110)}${line(92)}${heading('design-tokens', '')}${[34, 112, 140, 136, 158, 120].map((n) => line(n, true)).join('')}`;
  const loaded = () => `${heading('field-notes', 7)}${rows('field-notes').map((w) => K.row(w, { nested: true })).join('')}<div style="height:3px"></div>${['shared-config', 'load-tests'].map((id) => K.row(rows(id)[0], { single: true })).join('')}${heading('design-tokens', 6)}${rows('design-tokens').map((w) => K.row(w, { nested: true })).join('')}`;
  const panel = (o) => `<div class="surface" style="width:344px;height:470px;padding:0;display:flex">${K.side({ detail: '', counts: '', ...o })}</div>`;
  Screens.define(9, {
    changed: 'A sidebar without repositories says what to do and has a button. While the list loads, still grey bars stand exactly where the rows will be, so nothing moves.',
    cost: 'Nothing new to learn. The moving shimmer goes.',
    css: `.s9 .ghost { display: block; height: 7px; border-radius: 3px; background: var(--on); } .s9 .ghost.dot { width: 8px; height: 8px; } .s9 .sides .find { padding-bottom: 6px; }`,
    drawings: [
      { label: 'No repositories yet: the same window as the first run (19)', width: 1000, height: 600, render: K.firstRun },
      { label: 'Loading, and the same rows when they arrive', width: 760, height: 540, render: () => K.board([['Loading', panel({ body: loading() })], ['Loaded: every row lands on its bar', panel({ body: loaded() })]]) },
    ],
  });
})();
