(() => {
  const mark = (html, word, now) => { let n = 0; const out = html.replace(new RegExp(word, 'gi'), (m) => { n += 1; return `<span class="hit" data-hit="${n}">${m}</span>`; }); const at = n + now; return { html: out.replace(`class="hit" data-hit="${at}"`, 'class="hit now"'), at, n }; };
  const found = () => mark(UI.terminal([...BIG.history, ...MOCK.terminal.agent]), 'tile', -3);
  const find = ({ value = '', end = '', off = false, width = 330 }) => `<div class="find-box ${off ? 'none-left' : ''}" style="width:${width}px">${K.field({ value, placeholder: 'Find', icon: 'search', focus: true, end: end ? `<span class="second">${end}</span>` : '' })}${K.tool('up', 'Previous match (⇧⌘G)')}${K.tool('down', 'Next match (⌘G)')}${K.tool('close', 'Close (Esc)')}</div>`;
  const ask = (title, text, body = '', label = 'Close Tab') => K.dialog({ title, text, body, width: 400, actions: `<span class="spacer"></span>${K.button('Cancel', { key: 'Esc' })}${K.button(label, { kind: 'danger', key: '⌘↩' })}` });
  const who = (list) => `<div class="stackv">${list.map(([title, agent, state]) => `<div class="lineh">${K.status(state)}<span>${title}</span><span class="second">${agent}</span></div>`).join('')}</div>`;
  const library = [['dim', '~/Code/atlas-web.worktrees/offline-map-tiles'], ['', ''], ['bold', '> Move the map library to the next major version'], ['', ''], ['', 'Three calls changed their name. The rest of the code can stay.'], ['', ''], ['green', '  Updated src/map/Map.tsx'], ['dim', '    + 9 lines, - 9 lines'], ['green', '  Ran npm test -- map'], ['dim', '    87 passed in 3.1 s'], ['', ''], ['', 'The new version also has its own legend. We could drop ours.'], ['', ''], ['yellow', '  Which legend should the map use?'], ['', ''], ['blue', '  1. Keep ours'], ['', '  2. Use the new one']];
  const detached = `<div class="apart"><div class="win"><div class="main" style="padding-left:6px"><header class="top" style="padding-left:12px">${UI.lights()}${K.tabs([{ title: 'Upgrade map library', state: 'waiting', selected: true }, { title: 'zsh' }])}<span class="spacer"></span><span class="lineh second" style="margin-right:6px">${K.stripe('atlas-web')}offline-map-tiles</span>${K.button('Move Back', { title: 'Move back to the main window (⇧⌘M)' })}</header><section class="pane focus">${K.scroller(UI.terminal(library), { to: 'end' })}</section></div></div></div>`;
  const holder = `<section class="pane holder">${K.status('waiting')}<span class="truncate">Upgrade map library</span><span class="second truncate">in its own window</span><span class="spacer"></span>${K.button('Show')}${K.button('Move Back', { kind: 'plain' })}</section>`;
  const left = (o = {}) => K.pane({ focus: true, ...o });
  Screens.define(35, {
    changed: 'Find floats in the corner and says “No results”. A detached window opens where you left it and leaves one line behind. The close question names the tab and its agent.',
    cost: 'Find covers a little text in the corner. The app has to remember the place and size of each detached window.',
    css: `.s35 .hit { background: color-mix(in oklab, var(--m-yellow) 34%, transparent); color: var(--text); border-radius: 1px; } .s35 .hit.now { background: var(--text); color: var(--terminal); }
      .s35 .find-box { display: flex; align-items: center; gap: 2px; padding: 5px; border-radius: var(--r-pop); background: var(--raised); box-shadow: 0 0 0 1px var(--line-2), var(--cast); } .s35 .find-box .field { flex: 1; margin-right: 3px; }
      .s35 .none-left .tool:not(:last-child) { opacity: .4; }
      .s35 .in-pane { position: absolute; z-index: 4; right: 12px; top: 40px; }
      .s35 .behind { height: 100%; } .s35 .behind .mac-lights i { background: var(--line-2); }
      .s35 .apart { position: absolute; z-index: 5; left: 630px; top: 344px; width: 760px; height: 520px; border-radius: 16px; box-shadow: var(--cast); } .s35 .apart .tabs { padding: 0; }
      .s35 .pane.holder { flex: none; height: 34px; flex-direction: row; align-items: center; gap: 7px; padding: 0 5px 0 12px; }`,
    drawings: [
      { label: 'Find in a terminal', width: 1440, height: 900, render: () => { const f = found(); return K.win({ body: `<div class="panes">${left({ html: K.scroller(f.html, { to: 'end' }), overlay: `<div class="in-pane">${find({ value: 'tile', end: `${f.at} of ${f.n}` })}</div>` })}<div class="column">${K.pane({ items: [{ title: 'npm run dev', state: 'working', selected: true }], text: MOCK.terminal.server })}${K.pane({ items: [{ title: 'npm test', state: 'failed', selected: true }], text: MOCK.terminal.tests })}</div></div>` }); } },
      { label: 'A pane in its own window; one line stays in the main window', width: 1440, height: 900, render: () => `<div class="mac k" style="position:relative"><div class="behind">${K.win({ body: `<div class="panes">${left({ text: [...BIG.history, ...MOCK.terminal.agent] })}<div class="column">${holder}${K.pane({ items: [{ title: 'npm run dev', state: 'working', selected: true }], text: MOCK.terminal.server })}</div></div>` })}</div>${detached}</div>` },
      { label: 'Find states and the close question', width: 874, height: 438, render: () => K.board([
        ['Find: nothing typed, no results, last match', `<div class="stackv">${find({ off: true, width: 400 })}${find({ value: 'tile sevrer', end: 'No results', off: true, width: 400 })}${find({ value: 'tile', end: 'Last match, 16 of 16', width: 400 })}</div>`],
        ['Closing a tab whose agent works', ask('Close the tab “Marker flicker”?', 'Codex is working in it and will be stopped.')],
        ['Closing several tabs', ask('Close 5 tabs?', 'Two of them are busy and will be stopped.', who([['Upgrade map library', 'Claude Code needs you', 'waiting'], ['Benchmark zoom', 'Kimi Code is working', 'working']]), 'Close All 5')],
        ['Closing a tab that is asleep', ask('Close the tab “psql atlas”?', 'It is asleep, so Supacode cannot tell whether something is still running in it.')],
      ]) },
    ],
  });
})();
