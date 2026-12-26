(() => {
  const passed = [...MOCK.terminal.tests.slice(0, 4), ['green', '  pass  marker does not flicker while zooming'], ['', ''], ['green', '  3 passed'], ['dim', '  finished in 2.4 s']];
  const splitTool = K.tool('splitRight', 'Split Right (⌘D)');
  const first = (end) => K.tabs([{ title: 'Tile storage', state: 'working', selected: true }, { title: 'zsh' }], { end });
  const talk = BIG.history;
  const panes = () => `<div class="panes"><div class="column">${K.pane({ focus: true, strip: first(splitTool), text: talk })}${K.pane({ items: [{ title: 'npm test', state: 'unread', selected: true }, { title: 'psql atlas' }], text: passed })}</div><div class="column">${K.pane({ items: [{ title: 'npm run dev', state: 'working', selected: true }], text: MOCK.terminal.server })}${K.pane({ items: [{ title: 'Offline map tiles', state: 'waiting', selected: true }, { title: 'Marker flicker', state: 'working' }], text: MOCK.terminal.agent })}</div></div>`;
  const zoomed = (n, extra = '') => `<button class="chip zoomed" title="Exit Zoom (⇧⌘↩)">${K.icon('zoom')}<span>${n} hidden${extra ? ',' : ''}</span>${extra}</button>`;
  const need = `${K.status('waiting')}<span>1 needs you</span>`;
  const strip = (html, focus, width = 400) => `<section class="pane ${focus ? 'focus' : ''}" style="width:${width}px;height:34px">${html}</section>`;
  const halves = (hover) => `<div class="halves ${hover ? 'grab' : ''}"><i class="pane"></i><b></b><i class="pane"></i></div>`;
  Screens.define(33, {
    changed: 'Only the pane you type in has a filled tab, so you see where your keys go. A zoomed pane says how many panes it hides and whether one of them needs you.',
    cost: 'Other panes are dimmed less than today. Splits and zoom work as before.',
    css: `.s33 .win .pane:not(.focus) .sc { opacity: .85; }
      .s33 .zoomed { background: var(--on); gap: 6px; }
      .s33 .cap { margin: 20px 0 7px; color: color-mix(in oklab, var(--text) 78%, var(--terminal)); }
      .s33 .halves { width: 240px; height: 76px; display: flex; } .s33 .halves b { width: 6px; display: grid; place-items: center; } .s33 .grab b::after { content: ""; width: 2px; height: 100%; background: var(--text-2); }`,
    drawings: [
      { label: 'Four panes: you type in the top left one', width: 1440, height: 900, render: () => K.win({ body: panes() }) },
      { label: 'The same pane zoomed: one of the hidden panes needs you', width: 1440, height: 900, render: () => K.win({ body: `<div class="panes">${K.pane({ focus: true, strip: first(zoomed(3, need) + splitTool), text: talk })}</div>` }) },
      { label: 'Details', width: 986, height: 290, render: () => K.board([
        ['Pane you type in, and another pane', `<div class="stackv">${strip(first(splitTool), true)}${strip(K.tabs([{ title: 'npm run dev', state: 'working', selected: true }, { title: 'zsh' }]), false)}</div>
          <div class="cap">Zoomed, with the pointer on the button</div>${strip(K.tabs([{ title: 'Tile storage', state: 'working', selected: true }], { end: zoomed(3) }), true)}<div style="display:flex;justify-content:flex-end;padding:6px 5px 0 0">${K.popover(`<div class="lineh">Exit Zoom ${K.key('⇧⌘↩')}</div>`, { width: 136 })}</div>`],
        ['Right-click on a tab', K.menu([{ title: 'Rename Tab…', key: '⌃⇧R' }, { title: 'Mark as Read' }, '-', { title: 'Split Right', key: '⌘D' }, { title: 'Split Down', key: '⇧⌘D' }, { title: 'Move to New Window', key: '⇧⌘M' }, '-', { title: 'Close Tab', key: '⌘W' }, { title: 'Close Other Tabs' }, { title: 'Close Tabs to the Right' }], { width: 250 })],
        ['Divider at rest', `${halves(false)}<div class="cap">Divider under the pointer</div>${halves(true)}`],
      ], { columns: 3 }) },
    ],
  });
})();
