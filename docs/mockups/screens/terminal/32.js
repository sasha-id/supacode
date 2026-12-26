(() => {
  const w = K.byId('ledger-api/bugfix/duplicate-refunds');
  const agent = [
    ['dim', '~/Code/ledger-api.worktrees/duplicate-refunds'], ['', ''], ['bold', '> A customer was refunded twice for one payment. Find out how'], ['', ''],
    ['', 'I will start with where refunds are created.'], ['', ''], ['green', '  Read refunds/create.go'], ['dim', '    184 lines'], ['green', '  Read refunds/store.go'], ['dim', '    97 lines'], ['green', '  Searched for "CreateRefund"'], ['dim', '    5 places in 3 files'], ['', ''],
    ['', 'Two requests can both pass the check before either one is saved.'], ['', 'The check reads the refunds, then the insert runs on its own.'], ['', ''],
    ['bold', '> Fix it, and add a test with two requests at once'], ['', ''],
    ['', 'I will put the check and the insert in one transaction and refuse'], ['', 'a second refund for the same payment.'], ['', ''],
    ['green', '  Updated refunds/create.go'], ['dim', '    + 21 lines, - 14 lines'], ['green', '  Updated refunds/create_test.go'], ['dim', '    + 12 lines, - 4 lines'], ['', ''],
    ['', 'The test sends both requests together and expects one refund.'], ['', ''], ['green', '  Running go test ./refunds'],
  ];
  const serve = [['dim', '$ make watch'], ['', ''], ['green', '  build finished in 3.1 s'], ['', '  Listening on localhost:8080'], ['', ''], ['dim', '09:12:44  POST /refunds  201'], ['dim', '09:12:44  POST /refunds  201'], ['dim', '09:14:02  GET  /payments/4417  200']];
  const log = [['dim', '$ git status --short'], ['', ' M refunds/create.go'], ['', ' M refunds/create_test.go'], ['', ''], ['dim', '$ ']];
  const ended = (text, actions = K.button('Restart', { icon: 'refresh', title: 'Start a new shell in this tab' }) + K.button('Close Tab', { kind: 'plain', key: '⌘W' })) => `<div style="flex:none;padding:0 8px 8px">${K.message({ state: 'failed', inline: true, close: false, text, actions })}</div>`;
  const small = (title, state, lines, foot) => `<div style="height:204px;display:flex">${K.pane({ items: [{ title, state, selected: true }], text: lines, overlay: foot })}</div>`;
  Screens.define(32, {
    changed: 'When a terminal ends by accident, its tab and its output stay. One line at the bottom says what happened and offers Restart.',
    cost: 'You close such a tab yourself. Restart opens a new shell in the same folder; it does not start the agent again.',
    css: '.s32 .board .pane { width: 452px; } .s32 .board .check { color: var(--text-2); }',
    drawings: [
      { label: 'Main window: the session was ended while the agent worked', width: 1440, height: 900, render: () => K.win({ side: K.side({ selected: w.id, detailOf: w.id }), bar: K.bar(w),
        body: `<div class="panes">${K.pane({ focus: true, items: [{ title: 'Duplicate refunds', state: 'failed', selected: true }, { title: 'psql ledger' }], text: agent, overlay: ended('<b>Ended unexpectedly</b> <span class="second" style="margin-left:4px">22m ago, killed</span>') })}<div class="column">${K.pane({ items: [{ title: 'make watch', state: 'working', selected: true }], text: serve })}${K.pane({ items: [{ title: 'zsh', selected: true }], text: log })}</div></div>` }) },
      { label: 'The other cases', width: 976, height: 532, render: () => K.board([
        ['The connection was lost', small('build-box', 'failed', [['dim', 'dev@build-box:~/ml-train$ tail -f train.log'], ['', 'step 4100  loss 0.312'], ['', 'step 4200  loss 0.309'], ['', ''], ['', 'Connection to build-box closed by remote host.']], ended('<b>Connection lost</b> <span class="second" style="margin-left:4px">8h ago</span>'))],
        ['The program stopped right after it started', small('tile-lint', 'failed', [['', 'tile-lint: command not found']], ended('<b>Ended right away</b> <span class="second" style="margin-left:4px">exit 127</span>'))],
        ['Supacode cannot tell whether it still runs', `<div style="height:204px;display:flex">${K.pane({ items: [{ title: 'psql ledger', selected: true }], html: K.empty({ icon: 'offline', title: 'Could not reconnect', text: 'The session may still be running.', actions: K.button('Retry', { kind: 'primary', icon: 'refresh', key: '↩' }) + K.button('Close Tab', { key: '⌘W' }) }) })}</div>`],
        ['The tab closes at once, as today, when', `<div class="stackv">${['You type exit or press ⌃D', 'You leave a shell after a command that failed', 'You close the tab yourself'].map((t) => `<div class="lineh">${K.icon('check')}<span>${t}</span></div>`).join('')}</div>`, { surface: true, width: 452 }],
      ]) },
    ],
  });
})();
