(() => {
  const { status, button, icon } = K;
  const w = K.byId('atlas-web/feature/share-map-link');
  const steps = [['done', 'Create the branch', '1s'], ['now', 'Copy untracked files', '47s'], ['', 'Run the setup script', ''], ['', 'Open the terminal', '']];
  const step = ([state, label, time]) => `<div class="step ${state}"><span class="st">${state === 'done' ? icon('check') : state === 'now' ? status('working') : state === 'failed' ? status('failed') : status('idle')}</span><span>${label}</span><span class="num second">${time}</span></div>`;
  const log = (...rows) => `<div class="log">${rows.map((r) => `<div>${K.esc(r)}</div>`).join('')}</div>`;
  const job = ({ title, text, time, list = '', output = '', actions }) => `<div class="job"><header><div><h2>${title}</h2><p class="second">${text}</p></div><span class="spacer"></span><span class="num second">${time}</span></header>${list}${output}<footer>${actions}</footer></div>`;
  const creating = () => job({ title: 'Creating feature/share-map-link', text: 'Step 2 of 4, copying files into atlas-web', time: '0:48', list: `<div>${steps.map(step).join('')}</div>`,
    output: log('Preparing worktree (new branch feature/share-map-link)', 'Branch created from main at 4f1c2ab', 'Copying .env.local', 'Copying certificates/dev.pem', 'Copying node_modules (18,204 files)'),
    actions: `${button('Cancel', { key: 'Esc', title: 'Stop and remove what was created (Esc)' })}<span class="second">Removes the folder and the branch again.</span>` });
  const inPane = (html, cls = '') => `<div class="panes"><section class="pane"><div class="center ${cls}">${html}</div></section></div>`;
  const state = (html, height) => `<div style="height:${height}px;display:flex">${html}</div>`;

  Screens.define(19, {
    changed: 'Every wait says what is happening and for how long, and can be cancelled. The rotating jokes and shimmer are gone, and each dead end has the button that solves it.',
    cost: 'The clock redraws one line each second, only while you look at it.',
    css: `.s19 .empty > .text { max-width: 60ch; } .s19 .center { flex: 1; display: grid; place-items: center; padding: 24px; } .s19 h2 { margin: 0; font-size: 15px; line-height: 20px; font-weight: 600; }
      .s19 .job { width: 100%; max-width: 600px; display: flex; flex-direction: column; gap: 16px; } .s19 .job header { display: flex; align-items: flex-start; gap: 12px; } .s19 .job header p { margin-top: 3px; } .s19 .job header .num { line-height: 20px; } .s19 .job footer { display: flex; align-items: center; gap: 10px; }
      .s19 .step { height: 24px; display: flex; align-items: center; gap: 9px; color: var(--text-2); } .s19 .step.now, .s19 .step.failed { color: var(--text); }
      .s19 .log { padding: 10px 12px; border-radius: var(--r-panel); background: var(--frame); box-shadow: inset 0 0 0 1px var(--line); font: 11px/17px ui-monospace, "SF Mono", Menlo, monospace; overflow-wrap: anywhere; }`,
    drawings: [
      { label: 'Creating a worktree', width: 1440, height: 900, render: () => K.win({ side: K.side({ selected: w.id, detailOf: w.id }), bar: K.bar({ ...w, age: '48s' }, { end: `<button class="chip second" title="Next agent that needs you (⇧⌘U)">${status('waiting')}<span class="num">3</span>${status('failed')}<span class="num">2</span></button>` }), body: inPane(creating()) }) },
      { label: 'First run', width: 1000, height: 600, render: K.firstRun },
      { label: 'Creating fails, deleting, starting, folder missing', width: 1150, height: 536, render: () => K.board([
        ['Creating failed: everything stays here', job({ title: 'feature/share-map-link was not created', text: 'Step 3 of 4, the setup script stopped with code 1', time: '1:12', output: log('$ ./scripts/setup.sh', 'Installing packages', 'error: no space left on this disk'), actions: `${button('Try Again', { kind: 'primary', key: '↩' })}${button('Copy Output')}<span class="spacer"></span>${button('Discard', { kind: 'plain' })}` }), { surface: 'term', width: 540 }],
        ['Deleting', state(job({ title: 'Deleting spike/one-lightness', text: 'Removing the folder in design-tokens', time: '0:09', output: log('Removing 18,204 files'), actions: '<span class="second">You can go on working in other worktrees.</span>' }), 166), { surface: 'term', width: 540 }],
        ['Folder missing', state(K.empty({ icon: 'folder', title: 'The folder of spike/draw-the-map-without-a-library is gone', text: 'It was moved or deleted outside Supacode. It used to be at<br>~/Code/atlas-web.worktrees/draw-the-map-without-a-library', actions: `${button('Check Again', { kind: 'primary', icon: 'refresh' })}${button('Delete Worktree…')}` }), 196), { surface: 'term', width: 540 }],
        ['Starting, shown only after half a second; then what takes long', `<div class="stackv" style="height:196px">${K.empty({ title: 'Loading 15 repositories', text: '11 are ready.' })}<hr style="width:100%;border:0;border-top:1px solid var(--line);margin:0">${K.empty({ title: 'Loading 15 repositories', text: 'Still reading /Volumes/work, 6 seconds.' })}</div>`, { surface: 'term', width: 540 }],
      ], { gap: 22 }) },
    ],
  });
})();
