(() => {
  const { status, button, message } = K;
  const marker = K.byId('atlas-web/bugfix/marker-labels-overlap-after-zooming-out');
  const text = (title, where = '', more = '') => `<span class="truncate" style="display:block"><b class="strong">${title}</b></span>${where ? `<span class="second truncate" style="display:block">${where}</span>` : ''}${more ? `<span class="second" style="display:block">${more}</span>` : ''}`;
  const failed = () => message({ state: 'failed', width: 328, inline: true, text: `<b class="strong">Tests failed</b><span class="second lineh" style="gap:4px">${K.name(marker)}</span>`, actions: button('Show', { title: 'Show the output (⌃⌘↩)' }) });
  // The failure just happened: only its age differs from the usual list.
  const side = () => { const { age } = marker; marker.age = 'now'; const html = K.side({ hovered: marker.id, below: `<div style="padding:6px 0 8px">${failed()}</div>` }); marker.age = age; return html; };
  const row = (w, o) => K.row(w, o);

  Screens.define(15, {
    changed: 'A failure in another worktree no longer opens a dialog over your typing. It marks the row and shows a small message at the bottom of the sidebar, never over a terminal.',
    cost: 'A failure is easier to overlook than a dialog. That is why it stays, on the row and in the Failed number, until you open or dismiss it.',
    css: '.s15 .list-of { display: flex; flex-direction: column; gap: 8px; } .s15 .cap { padding: 10px 8px 2px; color: var(--text-2); font-size: 11px; line-height: 14px; }',
    drawings: [
      { label: 'Tests fail in another worktree while you type here', width: 1440, height: 900, render: () => K.win({ side: side() }) },
      { label: 'The messages', width: 790, height: 340, render: () => K.board([
        ['Failures stay until you open or close them', `<div class="list-of">${failed()}${message({ state: 'failed', inline: true, width: 328, text: text('Worktree not created', 'feature/share-map-link', 'A branch with this name already exists.'), actions: button('Edit…') })}${message({ state: 'failed', inline: true, width: 328, text: text('#318 was not merged', 'feature/offline-map-tiles', 'A review is still missing.'), actions: button('Show') })}${message({ state: 'failed', inline: true, width: 328, text: text('Image not uploaded', 'feature/offline-map-tiles', 'The connection was lost.'), actions: button('Try Again') })}</div>`, { surface: true, width: 352 }],
        ['Several at once become one', `<div class="list-of">${message({ state: 'failed', inline: true, width: 328, text: text('3 worktrees failed', 'In 3 repositories'), actions: button('Show in List') })}<div class="cap" style="padding:14px 0 0;font-size:12px">Progress and success leave by themselves</div>${message({ state: 'working', inline: true, width: 328, text: text('Merging pull request #142', 'ledger-api / feature/monthly-statements'), close: false })}${message({ icon: 'check', inline: true, width: 328, text: text('Pull request #142 merged', 'ledger-api / feature/monthly-statements') })}</div>`, { surface: true, width: 352 }],
      ], { gap: 28 }) },
      { label: 'What stays on the row, and what still asks', width: 876, height: 236, render: () => K.board([
        ['On the row, until you open it', `${K.head('Failed', 3)}${row(marker, { repo: true, sub: 'Tests failed', end: '<span class="num" style="width:55px;text-align:right">now</span>' })}${row(K.byId('ledger-api/bugfix/duplicate-refunds'), { repo: true, sub: 'Agent stopped', end: '<span class="num" style="width:55px;text-align:right">22m</span>' })}${row(K.byId('atlas-web/feature/share-map-link'), { repo: true, state: 'failed', sub: 'Not created: the branch exists', end: button('Edit…') })}`, { surface: true, width: 400 }],
        ['A dialog only when you have to decide', K.dialog({ title: 'Close the tab “Marker flicker”?', width: 400, text: 'Codex is working in it and will be stopped.', actions: `<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button('Close Tab', { kind: 'danger', key: '⌘↩' })}` })],
      ], { gap: 28 }) },
    ],
  });
})();
