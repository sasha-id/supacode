// Archive worktree: at once with Undo when nothing runs, a question when an agent does.
(() => {
  const { button, dialog, status, byId, message } = K;
  const w = (branch, repo = 'atlas-web') => byId(`${repo}/${branch}`);
  const gone = 'chore/remove-legacy-export';
  const archived = (text, sub, actions = button('Undo', { icon: 'undo', title: 'Undo: bring it back to the list' }), width = 328) => message({ icon: 'archive', inline: true, width, text: `<div>${text}</div><div class="second truncate" title="${sub}">${sub}</div>`, actions });
  // The main window's list without the archived row, and the numbers that go with it.
  const side = () => {
    const box = document.createElement('div'); box.innerHTML = K.side({ below: `<div style="padding:6px 0 8px">${archived('Archived', gone)}</div>` });
    box.querySelector(`.r:has([title="${gone}"])`).remove();
    box.querySelector('[data-g="ledger-api"] .h .num').textContent = '7'; box.querySelector('.counts .num').textContent = K.all.length - 1;
    return box.innerHTML;
  };
  const ask = (title, text, label, body = '') => dialog({ title, text, body, actions: `<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button(label, { kind: 'primary', key: '⌘↩' })}` });
  const stays = 'Files and the branch stay.';
  const row = (item, sub) => K.row(item, { sub, end: '' });
  Screens.define(43, {
    changed: 'A worktree where nothing runs is archived at once, with an Undo in the sidebar. The question comes only when an agent or a script would be stopped, also for merged pull requests.',
    cost: 'Medium effort: messages need a button. Undo brings back the row, the files and the branch, not the closed terminals.',
    css: '.s43 .board > figure:nth-child(3) { grid-row: span 2; }',
    drawings: [
      { label: 'Nothing was running: archived at once, with Undo above the details', width: 1440, height: 900, render: () => K.win({ side: side() }) },
      { label: 'Something is running, and the messages', width: 1396, height: 440, render: () => K.board([
        ['An agent is working', ask('Archive feature/route-planner?', `Claude Code is working in it and will be stopped. All its terminals close. ${stays}`, 'Stop and Archive')],
        ['An agent needs you', ask('Archive feature/monthly-statements?', `Codex needs you and will be stopped. All its terminals close. ${stays}`, 'Stop and Archive')],
        ['Several, some idle', dialog({ title: 'Archive 5 worktrees?', width: 460, text: `Two agents would be stopped. ${stays}`,
          body: `<div style="margin:0 -8px">${K.head('Would be stopped', 2)}${row(w('feature/offline-map-tiles'), 'Claude Code needs you')}${row(w('feature/offline-search-index'), 'Kimi Code is working')}${K.head('Nothing running', 3)}${['bugfix/keyboard-pan-speed', 'feature/legend-panel', 'docs/getting-started'].map((b) => K.row(w(b), { end: '' })).join('')}</div>`,
          actions: `${button('Stop and Archive All')}<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button('Archive the 3 Idle', { kind: 'primary', key: '⌘↩' })}` })],
        ['A script is running', ask('Archive bugfix/keyboard-pan-speed?', `The script “npm run dev” is running in it and will be stopped. ${stays}`, 'Stop and Archive')],
        ['Messages in the sidebar', `<div class="stackv">${archived('Archived 3 worktrees', 'keyboard-pan-speed, legend-panel, getting-started', undefined, 396)}${message({ icon: 'undo', inline: true, width: 396, text: '<div>chore/remove-legacy-export is back</div><div class="second">Its terminals were closed</div>' })}</div>`, { surface: true }],
      ], { columns: 3 }) },
    ],
  });
})();
