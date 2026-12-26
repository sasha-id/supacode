// The notifications list in the sidebar, opened with the bell.
(() => {
  const { esc, row, head, tool, icon, byId, inState, agentName } = K;
  const place = (w, tab) => esc(`${w.repo}, ${agentName(w)}${tab ? `, tab ${tab}` : ''}`);
  // One entry per agent. ask: its question, when the agent sends one. long: allow a second line for it.
  const entry = (w, o = {}) => `<div class="entry ${o.ask ? 'asks' : ''} ${o.long ? 'long' : ''}">${row(w, { ...o, sub: `${place(w, o.tab)}${o.ask ? `<span class="q">${esc(o.ask)}</span>` : ''}` })}</div>`;
  const fold = (label, n, open) => `<div class="h">${icon(open ? 'down' : 'right')}<span class="label">${label}</span><span class="num">${n}</span></div>`;
  const allRead = '<button title="Mark all finished agents as read">Mark All as Read</button>';
  const title = `<div class="find title-row"><b>Notifications</b><span class="spacer"></span>${tool('more', 'Clear Earlier, Notification Settings')}</div>`;
  const next = { end: K.key('⇧⌘U') };
  const past = [['ledger-api/chore/remove-legacy-export', '2h'], ['atlas-web/feature/legend-panel', '3h'], ['design-tokens/chore/rename-the-blues', '3h'], ['atlas-web/bugfix/keyboard-pan-speed', '5h'], ['photo-import/feature/keep-photo-dates', '6h'], ['field-notes/feature/tag-colours', '8h'], ['ml-train/bugfix/wrong-seed', '9h'], ['atlas-web/docs/getting-started', '11h'], ['atlas-web/chore/split-the-map-settings-file', '1d'], ['load-tests/main', '1d']].map(([id, age]) => ({ ...byId(id), age }));
  const waiting = inState('waiting'); const failed = inState('failed'); const done = inState('unread');
  const bell = (o) => tool('bell', 'Notifications (⌥⌘N)', o);
  const list = () => head('Needs you', waiting.length, { stay: true, ...next }) + waiting.map((w) => entry(w, { ask: w.note, selected: w.id === BIG.selected })).join('')
    + head('Failed', failed.length) + failed.map((w) => entry(w)).join('') + head('Finished', done.length, { end: allRead }) + done.map((w) => entry(w)).join('')
    + `<hr class="cut">${fold('Earlier', past.length, true)}<div class="past">${past.map((w) => row(w, { repo: true, dim: true, state: 'unread' })).join('')}</div>`;
  const side = () => K.side({ section: 'bell', find: title, counts: '', bell: waiting.length + failed.length, body: list() });
  const [statements, language, tiles] = waiting;

  Screens.define(21, {
    changed: 'One entry per agent instead of one per message, with those that need you on top and the longest wait first. The bell shows how many need you or failed, the same number as in the Dock.',
    cost: 'Each agent’s state needs a start time and its tab. The list no longer follows the order of your repositories, and only two lines of a question fit.',
    css: `.s21 .title-row { height: 26px; align-items: center; padding-left: 8px; } .s21 .title-row b { font-size: 13px; font-weight: 600; }
      .s21 .r.two { height: 40px; align-items: flex-start; padding-top: 5px; } .s21 .asks .r.two { height: 54px; } .s21 .long .r.two { height: 68px; } .s21 .r.two .st { height: 15px; }
      .s21 .q { display: block; color: var(--text); overflow: hidden; text-overflow: ellipsis; } .s21 .long .q { white-space: normal; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; }
      .s21 .past .st { color: var(--text-2); } .s21 .sum button:hover { color: var(--text); } .s21 .r .end .tool { height: 20px; margin-top: -2px; }`,
    drawings: [
      { label: 'The list, opened with the bell. A click on an entry goes to that agent’s tab.', width: 1440, height: 900, render: () => K.win({ side: side() }) },
      { label: 'Other states', width: 1130, height: 490, render: () => K.board([
        ['The bell: nothing, 5 to look at, list open', `<div class="lineh" style="gap:24px">${bell({})}${bell({ count: 5 })}${bell({ on: true, count: 5 })}</div>`, { surface: true, width: 344 }],
        ['Two agents in one worktree', entry(tiles, { tab: 1, ask: tiles.note }) + entry({ ...tiles, agent: 'codex', state: 'unread', age: '7m' }, { tab: 3 }), { surface: true, width: 344 }],
        ['Agents without a question', head('Needs you', 2, next) + entry(statements) + entry(language), { surface: true, width: 344 }],
        ['Under the pointer, with a long question', head('Needs you', 1, next) + entry(statements, { hover: true, long: true, ask: 'Which rounding rule should statements use? The old export rounds every line, the new one only the total, so sums differ by a cent.', end: tool('check', 'Mark as Read (Delete)') }), { surface: true, width: 344 }],
        ['Nothing needs you', `<div style="display:flex">${K.empty({ icon: 'bell', title: 'Nothing needs you', text: '13 still working.' })}</div>${head('Finished', 1, { end: allRead })}${entry(done[4])}<hr class="cut">${fold('Earlier', 10, false)}`, { surface: true, width: 344 }],
        ['Notifications switched off', `<div style="display:flex">${K.empty({ icon: 'bell', title: 'The list is off', text: 'Supacode does not keep notifications, and the bell shows no number.', actions: K.button('Turn On') })}</div>`, { surface: true, width: 344 }],
      ], { columns: 3 }) },
    ],
  });
})();
