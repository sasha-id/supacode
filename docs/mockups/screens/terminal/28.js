(() => {
  const strip = [
    { title: 'Offline map tiles', state: 'waiting', selected: true }, { title: 'Tile format tests', state: 'failed' }, { title: 'Marker flicker', state: 'working' },
    { title: 'Review tile loader', state: 'unread' }, { title: 'zsh' }];
  const body = () => `<div class="panes"><div style="flex:0 0 700px;display:flex">${K.pane({ items: strip, text: [...BIG.history, ...MOCK.terminal.agent], focus: true })}</div><div class="column">${K.pane({ items: [{ title: 'npm run dev', state: 'working', selected: true }], text: MOCK.terminal.server })}${K.pane({ items: [{ title: 'npm test', state: 'failed', selected: true }], text: MOCK.terminal.tests })}</div></div>`;
  const other = `<div class="other"><div class="top">${UI.lights()}<span>Release plan.txt</span></div><div class="sheet"><b class="title">Release plan</b><p>The next version keeps the last map region on the device, so the map stays useful in a tunnel or on a plane.</p><p>Still open: how much space the tiles may take, and what the map shows when a region was never opened.</p><p class="second">Edited today</p></div></div>`;
  const meaning = [['waiting', 'An agent waits for your answer.'], ['failed', 'An agent or program stopped with an error.'], ['working', 'An agent or program is running.'], ['unread', 'Done, and you have not looked yet.'], ['idle', 'Nothing is running.']];
  const short = (items, width) => `<div class="short" style="width:${width}px">${K.tabs(items)}</div>`;
  const step = (text, state, second) => `<div class="step"><span class="second">${text}</span>${K.tabs([{ title: 'Offline map tiles', state, selected: !second }, { title: 'zsh', selected: second }])}</div>`;
  Screens.define(28, {
    changed: 'Every tab starts with the same mark as its worktree in the sidebar. The marks keep their shape and colour when you work in another app, and “Needs you” stays until the agent goes on.',
    cost: 'The moving shimmer on busy tabs goes. An agent that never reports again keeps its mark until you mark it as read or close the tab.',
    css: `.s28 .away { height: 100%; position: relative; } .s28 .away .win { --text: color-mix(in oklab, var(--terminal-text) 80%, var(--terminal)); color: var(--text); }
      .s28 .away .side .mac-lights i { background: var(--line-2); }
      .s28 .other { position: absolute; z-index: 5; color: var(--terminal-text); right: 14px; bottom: 28px; width: 560px; height: 280px; display: flex; flex-direction: column; border-radius: 16px; background: var(--raised); box-shadow: 0 0 0 1px var(--line-2), var(--cast); }
      .s28 .other .top { padding-left: 16px; } .s28 .other .sheet { padding: 20px 48px; display: flex; flex-direction: column; gap: 12px; font-size: 13px; line-height: 20px; }
      .s28 .short .tab { min-width: 0; } .s28 .short .tab .truncate { flex: 1; }
      .s28 .meaning { display: grid; grid-template-columns: max-content 76px 1fr; gap: 9px 8px; align-items: center; }
      .s28 .step { display: grid; grid-template-columns: 190px 1fr; align-items: center; }`,
    drawings: [
      { label: 'Main window: five tabs, five states', width: 1440, height: 900, render: () => K.win({ body: body() }) },
      { label: 'You work in another app: words get lighter, marks stay', width: 1440, height: 900, render: () => `<div class="away">${K.win({ body: body(), overlay: other })}</div>` },
      { label: 'What the marks mean, and when they go', width: 948, height: 392, render: () => K.board([
        ['One mark per tab, the most urgent one', `<div class="meaning">${meaning.map(([s, text]) => `${K.status(s)}<span>${K.words[s]}</span><span class="second">${text}</span>`).join('')}</div>`, { surface: true, width: 410 }],
        ['“Needs you” does not go away by looking', step('Claude Code asks something', 'waiting') + step('You look, then switch tabs', 'waiting', true) + step('You answer and it goes on', 'working'), { surface: true, width: 466 }],
        ['Pointer on a tab: full title, agent and state', `<div style="width:max-content">${K.tabs([{ title: 'Offline map tiles', state: 'waiting' }, { title: 'npm run dev', state: 'working', selected: true }])}</div><div style="margin:2px 0 0 16px">${K.popover(`<b>Offline map tiles</b><div class="second">Claude Code, needs you, 2m</div><div class="lineh second" style="margin-top:6px">Go to tab ${K.key('⌘1')}</div>`, { width: 230 })}</div>`, { surface: true, width: 410 }],
        ['Narrow pane: titles give way, marks and numbers do not', short([{ title: 'Offline map tiles', state: 'waiting', selected: true }, { title: 'Tile format tests', state: 'failed' }, { title: 'Marker flicker', state: 'working' }], 442), { surface: true, width: 466 }],
      ]) },
    ],
  });
})();
