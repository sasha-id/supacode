(() => {
  const pick = 'npm run migrate:tiles';
  const items = ({ copy = false, zoomed = false, over = '' } = {}) => [
    ...(copy ? [{ title: 'Copy', key: '⌘C' }] : []), { title: 'Paste', key: '⌘V' }, { title: 'Find…', key: '⌘F' }, '-',
    ...(zoomed ? [{ title: 'Exit Zoom', key: '⇧⌘↩' }] : [{ title: 'Split Right', key: '⌘D' }, { title: 'Split Down', key: '⇧⌘D' }, { title: 'Zoom Pane', key: '⇧⌘↩' }]), '-',
    { title: 'Rename Tab…', key: '⌃⇧R' }, { title: 'Reset Terminal' }].map((i) => ({ ...i, over: i.title === over }) ).map((i, n, l) => (i.title ? i : '-'));
  const text = UI.terminal([...BIG.history, ...MOCK.terminal.agent]).replace(pick, `<span class="picked">${pick}</span>`);
  Screens.define(30, {
    changed: 'Every item in the menu works, shows its shortcut and uses the same word as elsewhere in the app.',
    cost: 'Split Left and Split Up leave the menu. You can still drag a tab to the left or top edge.',
    css: '.s30 .picked { background: color-mix(in oklab, var(--text) 24%, transparent); }',
    drawings: [
      { label: 'Right-click on selected text in a terminal', width: 1440, height: 900, render: () => K.win({
        body: `<div class="panes">${K.pane({ html: K.scroller(text, { to: 'end' }), focus: true })}<div class="column">${K.pane({ items: [{ title: 'npm run dev', state: 'working', selected: true }], text: MOCK.terminal.server })}${K.pane({ items: [{ title: 'npm test', state: 'failed', selected: true }], text: MOCK.terminal.tests })}</div></div>`,
        overlay: K.at(556, 602, K.menu(items({ copy: true, over: 'Copy' }), { width: 220 })) }) },
      { label: 'The other cases', width: 780, height: 260, render: () => K.board([
        ['Nothing selected: no Copy', K.menu(items(), { width: 220 })],
        ['Pane is zoomed', K.menu(items({ copy: true, zoomed: true }), { width: 220 })],
        ['Your own shortcuts are shown', K.menu(items().map((i) => (i.title === 'Split Right' ? { ...i, key: '⌃⌘→' } : i.title === 'Split Down' ? { ...i, key: '⌃⌘↓' } : i)), { width: 220 })],
      ], { columns: 3 }) },
    ],
  });
})();
