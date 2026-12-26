// Worktree switcher, over the main window.
(() => {
  const { esc, status, icon } = UI;
  const over = (name, html) => D.wrap(name, `<div class="crop"><div class="main">${D[name].tabs(MOCK.tabs)}${D.term()}</div>${html}</div>`);
  const field = (placeholder) => `<div class="f">${icon('search')}<input aria-label="Go to worktree" placeholder="${placeholder}"></div>`;
  const base = '.f { display: flex; align-items: center; gap: 10px; border-bottom: 1px solid var(--separator); } .f input { flex: 1; border: 0; outline: 0; background: none; } .o { display: flex; align-items: center; min-width: 0; } .o .mid { flex: 1; } .o[aria-selected=true] { background: var(--accent); color: #fff; } .o[aria-selected=true] :is(.secondary, .num, .word, .repo) { color: inherit; } .o[aria-selected=true] .mark { background: var(--raised); border-radius: 4px; box-shadow: 0 0 0 2px var(--raised); }';
  const previous = D.byId('w20');
  const rest = [D.byId('w05'), D.byId('w06'), D.byId('w08'), D.byId('w17')];
  Viewer.define('switcher', {
    a: {
      name: 'Native',
      improves: 'The worktree you came from is still first, so ⌘P and Return go back; below it come the agents that need you, each with its status in words.',
      costs: 'Medium effort. Rows are built only while the panel is open, which removes work done today. The order stays frozen while it is open.',
      css: `${base} .f { height: 46px; padding: 0 16px; font-size: 16px; } .g { padding: 10px 16px 4px; font-size: 11px; font-weight: 600; color: var(--text-2); } .o { height: 30px; gap: 9px; margin: 0 8px; padding: 0 8px; border-radius: 8px; } .key { width: 28px; text-align: right; }`,
      render: () => {
        let n = 0;
        const item = (w, selected) => `<div class="o" role="option" aria-selected="${!!selected}">${status(w.state)}${D.stripe(w)}<span class="secondary">${esc(w.repo)}</span>${D.mid(w.branch)}<span class="secondary">${w.state === 'idle' ? '' : MOCK.states[w.state]}</span><span class="secondary num key">${++n < 10 ? `⌘${n}` : ''}</span></div>`;
        return over('a', `<div class="pop" role="dialog" style="left:140px;top:70px;width:680px;padding-bottom:8px">${field('Go to worktree…')}<div class="g">Previous</div>${item(previous, true)}<div class="g">Needs you</div>${D.needs.map((w) => item(w)).join('')}<div class="g">Recent</div>${rest.map((w) => item(w)).join('')}</div>`);
      },
    },
    b: {
      name: 'Paradev style',
      improves: 'Every worktree is in view at once with status, repository, name, last message and age, so the switcher doubles as an overview.',
      costs: 'Medium effort. More rows to build when it opens (24), still only while open. The panel covers much of the terminal, and the grey selection is quieter than the system’s blue.',
      closer: 'Fixed near-black greys instead of the terminal’s own background, and a geometric typeface in light weights instead of the system font.',
      css: `${base} .f { height: 44px; padding: 0 14px; font-size: 16px; font-weight: 300; } .o, .cols { height: 22px; gap: 8px; margin: 0 6px; padding: 0 8px; border-radius: 6px; } .o[aria-selected=true] { background: var(--on); color: inherit; } .o[aria-selected=true] .mark { background: none; box-shadow: none; } .o[aria-selected=true] :is(.repo, .num, .secondary) { color: var(--text); } .o .mid, .cols .n { flex: none; width: 300px; } .o .note, .cols .m { flex: 1; min-width: 0; } .cols { display: flex; align-items: center; height: 28px; padding-left: 29px; color: var(--text-2); } .cols .repo { overflow: visible; }`,
      render: () => over('b', `<div class="pop" role="dialog" style="left:60px;top:40px;width:840px;padding-bottom:6px">${field('Name, branch, #pull request or host')}<div class="cols"><span class="repo">${D.b.label('Repository')}</span><span class="n">${D.b.label('Worktree')}</span><span class="m">${D.b.label('Last message')}</span><span class="age">${D.b.label('Age')}</span></div>${[previous, ...D.needs, ...D.inState('working', 'creating', 'archiving', 'unread', 'missing', 'idle').filter((w) => w !== previous)].map((w, i) => `<div class="o" role="option" aria-selected="${i === 0}">${status(w.state)}<span class="repo">${esc(w.repo)}</span>${D.mid(w.branch, 14)}<span class="note truncate secondary">${w.note ? esc(D.said(w)) : ''}</span><span class="num age">${w.age}</span></div>`).join('')}</div>`),
    },
    c: {
      name: 'Calm',
      improves: 'It opens with only the way back and the agents that need you; all other worktrees appear once you type.',
      costs: 'Little effort and the fewest rows to build. Browsing without typing is no longer possible here, only in the sidebar.',
      css: `${base} .f { height: 64px; padding: 0 22px; font-size: 20px; } .f .icon { width: 18px; height: 18px; } .o { height: 44px; gap: 12px; margin: 0 10px; padding: 0 12px; border-radius: 12px; } .g { padding: 14px 22px 6px; color: var(--text-2); }`,
      render: () => {
        const item = (w, selected) => `<div class="o" role="option" aria-selected="${!!selected}">${status(w.state)}${D.mid(w.branch.split('/').slice(1).join('/'))}<span class="secondary">${esc(w.repo)}</span></div>`;
        return over('c', `<div class="pop" role="dialog" style="left:170px;top:90px;width:620px;padding-bottom:12px">${field('Go to…')}<div class="g">Back to</div>${item(previous, true)}<div class="g">Needs you</div>${D.needs.map((w) => item(w)).join('')}</div>`);
      },
    },
  });
})();
