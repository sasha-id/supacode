(() => {
  const T = [
    ['Offline map tiles', 'waiting', 'Claude Code'], ['npm run dev', 'working', ''], ['Marker flicker', 'working', 'Codex'], ['npm test', 'failed', ''], ['zsh', 'idle', ''], ['Review tile loader', 'unread', 'Claude Code'],
    ['Write migration notes', 'working', 'OpenCode'], ['Compare tile formats', 'unread', 'Codex'], ['psql atlas', 'idle', ''], ['Upgrade map library', 'waiting', 'Claude Code'], ['Benchmark zoom', 'working', 'Kimi Code'], ['Terminal 12', 'idle', ''],
  ].map(([title, state, agent], i) => ({ title, state, agent, number: i + 1, selected: i === 0 }));
  const more = (n, extra = '', on = false) => `<button class="chip second ${on ? 'on' : ''}" title="Show all tabs"><span>${n} more${extra ? ',' : ''}</span>${extra}${K.icon('down')}</button>`;
  const say = (state, n) => `${K.status(state)}<span class="tone">${n} ${state === 'failed' ? 'failed' : n > 1 ? 'need you' : 'needs you'}</span>`;
  const line = (t, over) => `<div class="item ${over ? 'over' : ''}" role="menuitem">${K.status(t.state)}<span class="num second n">${t.number}</span><span class="truncate">${t.title}</span><span class="end"><span>${t.agent}</span><span class="key k9">${t.number < 10 ? `⌘${t.number}` : ''}</span></span></div>`;
  const all = `<div class="menu" role="menu" style="width:380px"><div class="group">Not in view</div>${T.slice(6).map((t) => line(t, t.number === 10)).join('')}<hr><div class="group">In view</div>${T.slice(0, 6).map((t) => line(t)).join('')}</div>`;
  const strip = (items, end, width) => `<div style="width:${width}px">${K.tabs(items, { end })}</div>`;
  Screens.define(29, {
    changed: 'When tabs do not fit, a button at the end says how many are out of view and whether one needs you. It opens a list of all tabs.',
    cost: 'The button takes the place of about one tab. It appears only when tabs are out of view.',
    css: `.s29 .n { width: 16px; text-align: right; } .s29 .k9 { width: 20px; text-align: right; } .s29 .chip { gap: 6px; } .s29 .chip.on { background: var(--on); } .s29 .chip .icon.down { width: 11px; height: 11px; } .s29 .menu .over .second, .s29 .menu .over .end { color: var(--text); } .s29 .tone { color: var(--text); } .s29 .tone + .st { margin-left: 6px; } .s29 .tabs .chip { padding: 0 6px; }`,
    drawings: [
      { label: 'Main window: twelve tabs, six out of view, the list is open', width: 1440, height: 900, render: () => K.win({ body: `<div class="panes">${K.pane({ focus: true, strip: K.tabs(T.slice(0, 6), { end: more(6, say('waiting', 1), true) }), text: [...BIG.history, ...MOCK.terminal.agent] })}</div>`, overlay: `<div class="at" style="right:12px;top:80px">${all}</div>` }) },
      { label: 'The button in its other states', width: 812, height: 336, render: () => K.board([
        ['Nothing urgent out of view', strip(T.slice(0, 4), more(8), 740), { surface: true }],
        ['After scrolling: the button counts both sides', strip(T.slice(4, 7).map((t) => ({ ...t, selected: t.number === 7 })), more(9, say('waiting', 2) + say('failed', 1)), 740), { surface: true }],
        ['Narrow pane: the mark stands without the word', strip([{ ...T[0], selected: true }, T[1]], more(10, `${K.status('waiting')}${K.status('failed')}`), 470), { surface: true, width: 494 }],
      ], { columns: 1 }) },
    ],
  });
})();
