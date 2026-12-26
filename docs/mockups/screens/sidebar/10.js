(() => {
  const card = (title, text, actions, { command = '', close = false, icon = '' } = {}) => `<div class="card"><div class="lineh">${icon ? `<span class="st s-missing">${K.icon(icon)}</span>` : ''}<b class="strong">${title}</b><span class="spacer"></span>${close ? K.tool('close', 'Do not show again') : ''}</div><p class="second">${text}</p>${command ? `<div class="field"><span class="value num">${command}</span>${K.tool('copy', 'Copy command')}</div>` : ''}<div class="lineh">${actions}</div></div>`;
  const setup = (actions = K.button('Set Up Agents…', { kind: 'primary' })) => card('See which agents need you', 'Supacode adds a small hook to your agents. Then each row shows whether its agent waits, works or is done.', actions, { close: true });
  const license = (o = {}) => card('Git needs the Xcode license', o.text || 'macOS blocks git until you accept it. Run this in Terminal, then retry.', o.actions || K.button('Retry', { kind: 'primary' }), { command: 'sudo xcodebuild -license accept', icon: 'warning' });
  const tools = () => card('Git is not installed', 'It comes with Apple’s command line tools. Run this in Terminal, then retry.', K.button('Retry', { kind: 'primary' }), { command: 'xcode-select --install', icon: 'warning' });
  // Without the hooks no agent reports, so every row is idle.
  const before = (draw) => { const old = K.all.map((w) => w.state); K.all.forEach((w) => { w.state = 'idle'; }); try { return draw(); } finally { K.all.forEach((w, i) => { w.state = old[i]; }); } };
  const first = () => before(() => K.win({ side: K.side({ below: setup() }), bar: K.bar(K.selected, { end: `<button class="chip" title="Open pull request (⌃⌘G)">${K.lines(K.selected)}${K.pr(K.selected)}</button>${K.tool('run', 'Run (⌘R)')}${K.tool('files', 'Files (⌥⌘F)')}` }), body: `<div class="panes">${K.pane({ items: MOCK.tabs.map((t) => ({ ...t, state: 'idle' })), text: [...BIG.history, ...MOCK.terminal.agent], focus: true })}</div>` }));
  Screens.define(10, {
    changed: 'Only two cards are left: agent setup and git problems. Both say what you gain or what to do, and the git card has Retry, so no restart is needed. The two feature announcements are gone.',
    cost: 'News about new features no longer appears in the sidebar.',
    css: `.s10 .card { flex: none; display: flex; flex-direction: column; gap: 8px; padding: 10px 8px 12px; border-top: 1px solid var(--line); } .s10 .surface > .card { border: 0; padding: 0; } .s10 .card .tool { margin: -4px -4px -4px 0; } .s10 .card .field { padding-right: 6px; } .s10 .card .field .num { color: var(--text); }`,
    drawings: [
      { label: 'No agent is set up yet: the card sits above the details', width: 1440, height: 900, render: first },
      { label: 'Git problems, and Retry', width: 1152, height: 226, render: () => K.board([
        ['The Xcode license is not accepted', license(), { surface: true, width: 352 }],
        ['The command line tools are missing', tools(), { surface: true, width: 352 }],
        ['Retry did not help', license({ text: 'Still blocked, checked just now. Run this in Terminal, then retry.' }), { surface: true, width: 352 }],
      ], { columns: 3 }) },
    ],
  });
})();
