(() => {
  const w = K.byId('ledger-api/spike/event-sourcing');
  const start = { kind: 'primary', key: '⌘T' }; const run = { icon: 'run', key: '⌘R' };
  const box = (html, height = 180) => `<div style="height:${height}px;display:flex">${html}</div>`;
  const blank = (o) => K.empty({ icon: 'terminal', title: 'No open tabs', ...o });
  const scripts = `<span class="btn" title="Run Script (⌘R)" style="padding:0">${K.button('Run Script', run)}<button class="pick" title="Choose a script">${K.icon('down')}</button></span>`;
  Screens.define(31, {
    changed: 'A worktree without tabs offers two buttons, New Terminal and Run Script, instead of one sentence.',
    cost: 'Nothing. No terminal starts until you press one of them.',
    css: '.s31 .btn .btn { background: none; } .s31 .pick { height: 24px; width: 24px; display: grid; place-items: center; border-left: 1px solid var(--line-2); } .s31 .pick .icon { width: 11px; height: 11px; }',
    drawings: [
      { label: 'Main window: the selected worktree has no tabs', width: 1440, height: 900, render: () => K.win({
        side: K.side({ selected: w.id, detailOf: w.id }), bar: K.bar(w),
        body: `<div class="panes"><section class="pane focus">${blank({ text: 'Start with a terminal in this worktree, or run its script.', actions: K.button('New Terminal', start) + K.button('Run Script', run) })}</section></div>` }) },
      { label: 'The other cases', width: 924, height: 560, render: () => K.board([
        ['No script set up', box(blank({ text: 'Start with a terminal in this worktree.', actions: K.button('New Terminal', start) })), { surface: 'term', width: 426 }],
        ['Your own shortcuts, or none', box(blank({ text: 'Start with a terminal in this worktree, or run its script.', actions: K.button('New Terminal', { kind: 'primary', key: '⌃⌘N' }) + K.button('Run Script', { icon: 'run' }) })), { surface: 'term', width: 426 }],
        ['Several scripts: the arrow opens the others', `<div style="height:216px;display:flex;align-items:flex-start;position:relative"><div class="empty" style="padding-top:16px">${K.icon('terminal')}<b>No open tabs</b><span class="acts">${K.button('New Terminal', start)}${scripts}</span></div><div class="at" style="left:206px;top:104px">${K.menu([{ title: 'Run', key: '⌘R', over: true }, { title: 'Test' }, { title: 'Deploy preview' }], { width: 170 })}</div></div>`, { surface: 'term', width: 426 }],
        ['A pane that could not be opened', box(K.empty({ icon: 'warning', title: 'This pane could not be opened', actions: K.button('Retry', { icon: 'refresh', kind: 'primary' }) }), 216), { surface: 'term', width: 426 }],
      ]) },
    ],
  });
})();
