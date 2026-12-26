(() => {
  const { status, button, icon, tool, menu } = K;
  const w = K.selected;
  const pull = `<button class="chip" title="Open pull request (⌃⌘G)">${K.lines(w)}${K.pr(w)}</button><button class="chip second" title="Next agent that needs you (⇧⌘U)">${status('waiting')}<span class="num">3</span>${status('failed')}<span class="num">2</span></button>`;
  // The script button: a play mark at rest, the name of what runs otherwise.
  const script = (running = '', o = {}) => `<span class="script ${o.open ? 'open' : ''}"><button class="chip" title="${running ? 'Stop' : 'Run dev server (⌘R)'}">${icon(running ? (o.many ? 'terminal' : 'stop') : 'run')}${running ? `<span>${running}</span>` : ''}</button><button class="tool arrow" title="Scripts" aria-label="Scripts">${icon('down')}</button></span>`;
  const stop = (age) => `<span class="num">${age}</span>${tool('stop', 'Stop')}`;
  const scripts = (over = true) => menu([
    { group: 'Running' }, { title: 'Dev server', state: 'working', end: stop('12m'), over }, { title: 'Tests', state: 'working', end: stop('40s') }, { title: 'Stop All', icon: 'stop', key: '⌘.' }, '-',
    { group: 'atlas-web' }, { title: 'Check types', icon: 'run' }, { title: 'Rebuild tiles', icon: 'run' }, '-',
    { group: 'Every repository' }, { title: 'Deploy preview', icon: 'run' }, { title: 'Clean up (no command yet)', icon: 'run', off: true }, '-',
    { title: 'Edit Scripts…', icon: 'edit' }], { width: 264 });
  const title = (o = {}) => menu([
    { title: 'Copy Branch Name', icon: 'copy' }, { title: 'Copy Path', icon: 'link' }, { title: 'Reveal in Sidebar', icon: 'sidebar' }, '-',
    { title: o.first || 'Open in Zed', icon: 'external', key: '⌘O' }, { title: 'Open With', icon: 'window', sub: true, over: true }, { title: 'Reveal in Finder', icon: 'folder', key: '⌥⌘R', off: o.remote }], { width: 240 });
  const always = (name) => ({ title: `Always Use for ${name}`, sub: true });
  const usual = menu([{ title: 'Zed', checked: true, over: true }, { title: 'Visual Studio Code', checked: false }, { title: 'Xcode', checked: false }, { title: 'Terminal', checked: false }], { width: 190 });
  const pair = (left, right, last = '') => `<div style="display:flex;gap:2px;align-items:flex-start">${left}<div style="padding-top:104px">${right}</div>${last ? `<div style="padding-top:205px">${last}</div>` : ''}</div>`;
  const cell = (html, note) => `<div class="lineh cell" style="height:30px"><span style="width:190px;display:flex">${html}</span><span class="second">${note}</span></div>`;

  Screens.define(17, {
    changed: 'The Run button names every script that is running, of any kind. Opening once in another editor no longer changes your usual one.',
    cost: 'Changing the usual editor is one step longer. Open-in moves from the toolbar into the menu of the name; ⌘O stays.',
    css: `.s17 .script { display: flex; border-radius: var(--r-control); } .s17 .script.open { background: var(--on); } .s17 .script .arrow { width: 18px; } .s17 .script .arrow .icon { width: 11px; height: 11px; } .s17 .script .chip { color: var(--text); gap: 6px; padding: 0 5px 0 7px; }
      .s17 .menu .over .num { color: var(--text); } .s17 .cell .btn.plain { padding: 0 7px; color: var(--text); } .s17 .menu .item .tool { width: 20px; height: 19px; margin-right: -4px; } .s17 .menu .item .tool .icon { width: 12px; height: 12px; }`,
    drawings: [
      { label: 'Two scripts are running, menu open', width: 1440, height: 900, render: () => K.win({ bar: K.bar(w, { end: `${pull}${script('2 running', { open: true, many: true })}${tool('files', 'Files (⌥⌘F)')}` }), overlay: K.at(1138, 40, scripts()) }) },
      { label: 'The Run button', width: 588, height: 260, render: () => K.board([
        ['At rest and while something runs', `<div class="stackv" style="gap:4px">${cell(script(), 'Click or ⌘R runs “Dev server”, as the tooltip says')}${cell(script('Dev server'), 'One is running: click stops it')}${cell(script('Tests'), 'Tests and deploys show too, not only servers')}${cell(script('2 running', { many: true }), 'Several: click opens the list, stops nothing')}${cell(button('Set Up Scripts…', { kind: 'plain', icon: 'run' }), 'None yet: the button says so')}</div>`, { surface: true, width: 540 }],
      ], { columns: 1 }) },
      { label: 'Open once, or always', width: 1268, height: 384, render: () => K.board([
        ['Open With opens once and changes nothing. Always Use sets the usual editor', pair(title(), menu([{ title: 'Zed', checked: true, key: '⌘O' }, { title: 'Visual Studio Code', checked: false }, { title: 'Xcode', checked: false }, { title: 'Terminal', checked: false }, '-', { ...always('atlas-web'), checked: false, over: true }], { width: 250 }), usual)],
        ['On another computer: editors that cannot open it say so', pair(title({ remote: true, first: 'Open in Zed over SSH' }), menu([{ title: 'Zed', checked: true, key: '⌘O' }, { title: 'Visual Studio Code', checked: false }, { title: 'Xcode (not over SSH)', checked: false, off: true }, { title: 'Terminal (not over SSH)', checked: false, off: true }, '-', { ...always('ml-train'), checked: false }], { width: 250 }))],
      ], { gap: 40 }) },
    ],
  });
})();
