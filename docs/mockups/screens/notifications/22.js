// The panel under Supacode's place in the menu bar.
(() => {
  const { esc, row, head, inState, agentName, count } = K;
  const waiting = inState('waiting'); const failed = inState('failed');
  const entry = (w, o = {}) => `<div class="${o.ask ? 'asks' : ''}">${row(w, { ...o, sub: `${esc(`${w.repo}, ${agentName(w)}`)}${o.ask ? `<span class="q">${esc(o.ask)}</span>` : ''}` })}</div>`;
  const item = (title, key = '', off = false) => `<div class="item ${off ? 'off' : ''}" role="menuitem"><span>${title}</span>${key ? `<span class="end">${K.key(key)}</span>` : ''}</div>`;
  const rest = (text) => `<div class="rest">${text}</div>`;
  const panel = (body, { finished = true, height } = {}) => `<div class="menu panel">${height ? `<div style="height:${height}px;display:flex">${K.scroller(body)}</div>` : body}<hr>${item('Mark Finished as Read', '', !finished)}${item('Show Main Window')}${item('Settings…', '⌘,')}<hr>${item('Quit Supacode', '⌘Q')}</div>`;
  const glyph = (n = '', open = false) => `<span class="glyph ${open ? 'on' : ''}" title="Supacode">SC${n === '' ? '' : `<span>${n}</span>`}</span>`;
  const groups = (question) => head('Needs you', waiting.length) + waiting.map((w, i) => entry(w, { ask: question && w.note, hover: question && !i })).join('') + head('Failed', failed.length) + failed.map((w) => entry(w)).join('');
  const working = `${count('working')} working, ${count('unread')} finished`;
  const many = [...waiting, ...['atlas-web/feature/route-planner', 'field-notes/feature/voice-memos', 'route-engine/main', 'ledger-api/refactor/split-journal-service', 'ml-train/feature/smaller-batches', 'atlas-web/feature/offline-search-index', 'ledger-api/feature/currency-rates', 'atlas-web/chore/run-the-checks-on-every-branch', 'design-tokens/feature/dark-greys'].map((id, i) => ({ ...K.byId(id), agent: ['claude', 'codex', 'opencode'][i % 3], state: 'waiting', age: `${31 - i * 3}m` }))].sort((a, b) => parseInt(b.age, 10) - parseInt(a.age, 10));

  Screens.define(22, {
    changed: 'Shows only the agents that need you or failed, longest wait first, and one line for the rest. A click opens that agent’s own tab, not just its worktree.',
    cost: 'Pinned, idle and working worktrees are no longer listed here; for those you open the main window.',
    css: `.s22 .marks { display: flex; gap: 14px; } .s22 .marks > .glyph { background: var(--frame); box-shadow: 0 0 0 1px var(--line); } .s22 .panel { width: 344px; } .s22 .panel .sc { min-width: 0; } .s22 .panel .h { background: none; } .s22 .panel .scroll .h { background: var(--raised); }
      .s22 .r.two { height: 40px; align-items: flex-start; padding-top: 5px; } .s22 .asks .r.two { height: 54px; } .s22 .r.two .st { height: 15px; } .s22 .q { display: block; color: var(--text); overflow: hidden; text-overflow: ellipsis; }
      .s22 .rest { padding: 9px 8px 6px; color: var(--text-2); } .s22 .panel > .calm { padding: 8px 8px 0; font-weight: 600; } .s22 .panel > .calm + .rest { padding-top: 2px; }
      .s22 .desk { position: relative; background: var(--desktop); overflow: hidden; } .s22 .menubar { height: 26px; display: flex; align-items: center; justify-content: flex-end; gap: 14px; padding: 0 12px; background: var(--frame); border-bottom: 1px solid var(--line); font-size: 13px; }
      .s22 .glyph { height: 20px; display: inline-flex; align-items: center; gap: 5px; padding: 0 7px; border-radius: var(--r-control); font-size: 13px; font-weight: 600; } .s22 .glyph span { font-weight: 400; } .s22 .glyph.on { background: var(--on); }`,
    drawings: [
      { label: 'The panel, open under the menu bar', width: 520, height: 490, render: () => `<div class="mac k desk"><div class="menubar">${glyph(5, true)}<span>Sat 26 Dec</span><span>10:42</span></div>${K.at(90, 32, panel(groups(true) + rest(working)))}</div>` },
      { label: 'Other states', width: 1130, height: 524, render: () => K.board([
        ['Agents that send no question', panel(groups(false) + rest(working))],
        ['Many: the list scrolls, the commands stay', panel(head('Needs you', many.length, { stay: true }) + many.map((w) => entry(w)).join(''), { height: 280 })],
        ['In the menu bar: no number, 5, 24', `<div class="marks">${glyph()}${glyph(5)}${glyph(24)}</div><p style="margin:24px 0 7px">Nothing needs you</p>${panel('<div class="calm">Nothing needs you</div>' + rest('13 working'), { finished: false })}<p style="margin:24px 0 7px">No agent running</p>${panel('<div class="calm">No agent is running</div>' + rest('Start one in a worktree.'), { finished: false })}`],
      ], { columns: 3 }) },
    ],
  });
})();
