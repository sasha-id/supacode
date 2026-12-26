(() => {
  const host = (name) => `<span class="at-host">${K.icon('remote')}${name}</span>`;
  // One row for a repository Supacode cannot use now: name, reason, one button.
  const mark = (name) => (K.states.includes(name) ? K.status(name) : `<span class="st s-missing">${K.icon(name)}</span>`);
  const out = (repo, o) => `<div class="r two single ${o.hover ? 'hover' : ''}" role="option" aria-selected="${Boolean(o.selected)}">${mark(o.mark)}<span class="stack"><span class="name">${K.stripe(repo)}<span class="own">${repo}</span>${o.host ? host(o.host) : ''}</span><span class="sub">${o.reason}</span></span><span class="end">${o.end === undefined ? (o.hover ? K.tool('more', 'More') : '') + K.button('Retry') : o.end}</span></div>`;
  const remoteHead = (repo, n, name, o = {}) => K.head(repo, n, { repo, ...o }).replace('</span>', `</span>${host(name)}`);
  const away = (o = {}) => out('tile-server', { mark: 'offline', host: 'gpu-lab', reason: 'Can’t reach gpu-lab', ...o });
  const gone = (o = {}) => out('weather-widget', { mark: 'missing', reason: 'Folder not found', ...o });
  const list = () => {
    const box = document.createElement('div'); box.innerHTML = K.list({ selected: null });
    const single = (id) => [...box.querySelectorAll('.r.single')].find((r) => r.querySelector('.own').textContent === id);
    single('tile-server').outerHTML = away({ selected: true }); single('weather-widget').outerHTML = gone();
    box.querySelector('[data-g="ml-train"] .label').insertAdjacentHTML('afterend', host('build-box'));
    return box.innerHTML;
  };
  const actions = (first) => `${K.button('Retry', { kind: 'primary', icon: 'refresh' })}${K.button(first)}${K.button('Remove Repository…', { kind: 'danger' })}`;
  const bar = K.bar(K.selected, { start: `<span class="ident">${K.stripe('tile-server')}<b>tile-server</b>${host('gpu-lab')}</span>`, middle: `<span class="ask">${mark('offline')}<span class="word">Can’t reach gpu-lab</span></span>`,
    end: `<button class="chip second" title="Next agent that needs you (⇧⌘U)">${K.status('waiting')}<span class="num">3</span>${K.status('failed')}<span class="num">2</span></button>` });
  const page = `<div class="panes">${K.pane({ strip: '', html: K.empty({ icon: 'offline', title: 'Can’t reach gpu-lab', text: 'The computer did not answer within 10 seconds. Check that it is on and that this Mac is on the right network.<span class="num second" style="display:block;margin-top:8px">ssh trainer@gpu-lab: Operation timed out</span>', actions: actions('Edit Connection…') }) })}</div>`;
  const blocked = ['status-page', 'invoice-mailer', 'route-engine'].map((r) => out(r, { mark: 'warning', reason: 'Waiting for git', end: '' })).join('');
  Screens.define(5, {
    changed: 'A repository that cannot be used is one row like the others: name, the reason in words and Retry. Remove now also works for a remote repository that does not answer.',
    cost: 'These rows are two lines high, so the reason fits.',
    css: `.s5 .at-host { display: flex; align-items: center; gap: 4px; min-width: 0; color: var(--text-2); font-size: 11px; font-weight: 400; } .s5 .at-host .icon { width: 12px; height: 12px; } .s5 .h .at-host { line-height: 15px; } .s5 .ask { color: var(--text-2); }`,
    drawings: [
      { label: 'One computer is off, one folder was moved', width: 1440, height: 900, render: () => K.win({ side: K.side({ body: list(), to: 'end', counts: K.counts().replace('>60<', '>58<'), detail: '' }), bar, body: page }) },
      { label: 'The rows, step by step', width: 1152, height: 602, render: () => K.board([
        ['Retry, step by step', [away(), out('tile-server', { mark: 'working', host: 'gpu-lab', reason: 'Connecting to gpu-lab', end: '' }), away({ reason: 'Can’t reach gpu-lab, tried just now' }), K.row(K.byId('tile-server/main'), { single: true }).replace('<span class="at-branch">main</span>', `<span class="at-branch">main</span>${host('gpu-lab')}`)].join('') + '<p class="second" style="padding:8px 8px 0">From the top: no answer, trying again, still no answer, connected.</p>', { surface: true, width: 352 }],
        ['Folder moved, and the row under the pointer', gone() + gone({ hover: true }), { surface: true, width: 352 }],
        ['The three dots, for a remote repository', K.menu([{ title: 'Retry', icon: 'refresh' }, { title: 'Edit Connection…', icon: 'remote' }, { title: 'Copy Path', icon: 'copy', key: '⇧⌘C' }, '-', { title: 'Remove Repository…', icon: 'trash', danger: true }], { width: 230 })],
        ['The same repository on two computers', K.head('ml-train', 5, { repo: 'ml-train', open: false }) + remoteHead('ml-train', 3, 'build-box') + K.row({ ...K.byId('ml-train/main'), state: 'idle' }, { nested: true }) + K.row(K.byId('ml-train/feature/smaller-batches'), { nested: true }) + K.row(K.byId('ml-train/chore/clean-old-runs'), { nested: true }), { surface: true, width: 352 }],
        ['Git is blocked: one card explains it', `${blocked}<div style="margin-top:10px;border-top:1px solid var(--line);padding:10px 8px 0" class="stackv"><span class="lineh">${mark('warning')}<b class="strong">Git needs the Xcode license</b></span><span class="second">macOS blocks git until you accept it. Run this in Terminal, then retry.</span><div class="field" style="padding-right:2px"><span class="value num">sudo xcodebuild -license accept</span>${K.tool('copy', 'Copy command')}</div><span class="lineh">${K.button('Retry', { kind: 'primary' })}</span></div>`, { surface: true, width: 352 }],
        ['Remove always asks', K.dialog({ title: 'Remove tile-server from Supacode?', text: 'It leaves the sidebar, with its colour, name and pins. Nothing on gpu-lab is deleted.', width: 352, actions: `<span class="spacer"></span>${K.button('Cancel', { key: 'Esc' })}${K.button('Remove Repository', { kind: 'danger' })}` })],
      ], { columns: 3 }) },
    ],
  });
})();
