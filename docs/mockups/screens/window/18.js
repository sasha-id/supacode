(() => {
  const { status, icon, tool, button } = K;
  const w = K.selected;
  const need = `<button class="chip second" title="Next agent that needs you (⇧⌘U)">${status('waiting')}<span class="num">3</span>${status('failed')}<span class="num">2</span></button>`;
  const more = tool('more', 'Run, Files and pull request');
  const lines = `<button class="chip" title="Open pull request (⌃⌘G)">${K.lines(w)}${K.pr(w)}</button>`;
  const short = `<button class="chip" title="Open pull request (⌃⌘G)">${K.pr(w)}</button>`;
  const run = tool('run', 'Run (⌘R)');
  const files = (on) => tool('files', 'Files (⌥⌘F)', { on });
  const off = (name, why) => `<button class="tool" disabled title="${why}" aria-label="${why}" style="opacity:.45">${icon(name)}</button>`;
  // Same list as in the Files pane itself.
  const file = ([name, dir, letter], on) => `<div class="r" aria-selected="${on}"><span>${name}</span><span class="second truncate" style="font-size:11px">${dir}</span><span class="end num ${{ A: 'green', D: 'red' }[letter] || ''}">${letter}</span></div>`;
  const changed = [['limits.ts', 'src/tiles', 'M'], ['TileLayer.tsx', 'src/tiles', 'M'], ['TileStore.test.ts', 'src/tiles', 'A'], ['TileStore.ts', 'src/tiles', 'M'], ['cache.ts', 'src/worker', 'M'], ['index.ts', 'src/worker', 'M'], ['legacy-cache.ts', 'src/worker', 'D'], ['004-tile-store.sql', 'migrations', 'A'], ['migrate-tiles.ts', 'scripts', 'A'], ['tiles.md', 'docs', 'M'], ['package-lock.json', '', 'M'], ['package.json', '', 'M']];
  const frame = () => `<div class="top-line">${K.segmented(['Changed 12', 'All Files'], 'Changed 12')}<span class="spacer"></span>${tool('close', 'Close (⌥⌘F)')}</div>${K.scroller(changed.map((f, i) => file(f, !i)).join(''))}`;
  const inspector = () => `<aside class="inspector">${frame()}</aside>`;
  const at = (width, note, html) => `<div class="step"><div class="second">${note}</div><div class="edge" style="width:${width}px">${html}</div></div>`;
  const remote = K.byId('ml-train/feature/smaller-batches');
  const host = (r) => `<button class="ident" title="${K.esc(r.branch)} on dev@build-box">${K.stripe(r.repo)}<span class="second">${r.repo} /</span><b>${K.name(r)}</b><span class="second" style="white-space:nowrap">on build-box</span></button>`;
  const remoteEnd = `${need}${run}${off('files', 'Files are not available over SSH')}`;

  Screens.define(18, {
    changed: 'Things leave a narrow toolbar in one fixed order; the agent state and the number that needs you never do. Files lies over the terminal instead of squeezing it.',
    cost: 'In a narrow window the open Files list covers part of the terminal until you close it.',
    css: `.s18 .top-line { flex: none; height: 38px; display: flex; align-items: center; padding: 0 6px 0 8px; } .s18 .inspector .scroll { padding: 0 6px 8px; } .s18 .inspector .r { height: 24px; } .s18 .ident b { min-width: 0; } .s18 .narrow .repo { width: 64px; } .s18 .win > .main:has(+ .inspector-wrap) > .bar { margin-right: -306px; }
      .s18 .over-term { position: absolute; right: 0; top: 44px; bottom: 0; z-index: 4; display: flex; } .s18 .over-term .inspector { box-shadow: 0 0 0 1px var(--line-2), var(--cast); }
      .s18 .step { display: flex; flex-direction: column; gap: 4px; } .s18 .step + .step { margin-top: 12px; } .s18 .edge { padding: 0 6px; border-radius: var(--r-panel); box-shadow: inset 0 0 0 1px var(--line); } .s18 .bar .tool:disabled:hover { background: none; }`,
    drawings: [
      { label: 'Half a screen: 860 wide, Files over the terminal', width: 860, height: 760, render: () => K.win({ side: `<div class="narrow" style="display:flex">${K.side({ width: 300 })}</div>`, bar: K.bar(w, { end: `${need}${more}` }), body: `<div class="panes">${K.pane({ text: [...BIG.history, ...MOCK.terminal.agent], focus: true })}</div>`, overlay: `<div class="over-term" style="--inspector:260px">${inspector()}</div>` }) },
      { label: 'What leaves first, and worktrees on another computer', width: 1132, height: 598, render: () => K.board([
        ['The order never changes', [
          at(1060, 'Wide: everything', K.bar(w, { question: 'Allow running “npm run migrate:tiles”?', end: `${lines}${need}${run}${files()}` })),
          at(700, '1. The question goes, then the line counts', K.bar(w, { end: `${short}${need}${run}${files()}` })),
          at(560, '2. Pull request, Run and Files move into one menu', K.bar(w, { end: `${need}${more}` })),
          at(400, '3. The repository goes and the name gets shorter. The state and the numbers stay', K.bar(w, { start: `<button class="ident" title="${w.branch}">${K.stripe(w.repo)}<b>${K.name(w)}</b></button>`, end: `${need}${more}` })),
  K.at(790, 104, `<div class="second" style="margin-bottom:6px">In the menu</div>${K.menu([{ title: 'Pull Request #318', icon: 'pull', key: '⌥⌘G' }, { title: 'Run Dev Server', icon: 'run', key: '⌘R' }, { title: 'Files', icon: 'files', key: '⌥⌘F' }], { width: 230 })}`),
        ].join(''), { surface: true, width: 1084 }],
        ['On another computer: the name says where. Files is off, and its tooltip says why', [
          at(1060, 'Connected', K.bar(remote, { start: host(remote), end: remoteEnd })),
          at(1060, 'Connection lost', K.bar(remote, { start: host(remote), middle: `<span class="lineh">${icon('offline')}<span>Connection lost</span><span class="num second">2m</span></span>${button('Reconnect')}`, end: remoteEnd })),
        ].join(''), { surface: true, width: 1084 }],
      ], { columns: 1, gap: 20 }) },
      { label: 'Wide window: Files beside the terminal', width: 1440, height: 900, render: () => K.win({ bar: K.bar(w, { end: `${lines}${need}${run}${files(true)}` }), inspector: frame() }) },
    ],
  });
})();
