(() => {
  const { status, button, key } = K;
  const two = (w, o = {}) => `<div class="go ${o.over ? 'over' : ''}"><span class="lead">${status(w.state)}</span><span class="what"><span class="lineh">${K.name(w)}</span>${o.note ? `<span class="second truncate">${K.esc(o.note)}</span>` : ''}</span><span class="second repo">${K.esc(w.repo)}</span><span class="num second age">${w.age}</span><span class="hint">${o.over ? key('↩') : ''}</span></div>`;
  const part = (label, rows) => `<section><h3>${label}<span class="num">${rows.length}</span></h3>${rows.join('')}</section>`;
  const page = (title, text, parts, actions = `${button('Go to Worktree', { icon: 'search', key: '⌘P' })}${button('New Worktree', { icon: 'plus', key: '⌘N' })}`) => `<div class="home"><header><div><h2>${title}</h2><p class="second">${text}</p></div><span class="spacer"></span>${actions}</header>${parts.join('')}</div>`;
  const waiting = (notes, over = true) => part('Needs you', K.inState('waiting').map((w, i) => two(w, { note: notes ? w.note : '', over: over && !i })));
  const failed = () => part('Failed', K.inState('failed').map((w) => two(w)));
  const finished = () => part('Finished', K.inState('unread').map((w) => two(w)));
  const recent = () => part('Recent', ['atlas-web/main', 'ml-train/main', 'atlas-web/bugfix/keyboard-pan-speed', 'field-notes/feature/search-by-place', 'design-tokens/main'].map((id, i) => two(K.byId(id), { over: !i })));
  const pane = (html) => `<div class="panes"><section class="pane"><div class="mid-page">${html}</div></section></div>`;
  const bar = K.bar(undefined, { start: '<span class="ident second">No worktree open</span>', middle: '', end: '' });

  Screens.define(14, {
    changed: 'Instead of "Open a repository", you see what waits for you: agents that need you, then failed, then finished. Return opens the first.',
    cost: 'It repeats the top of the sidebar, so it is most useful with the sidebar hidden. It reads a list the app already keeps.',
    css: `.s14 .mid-page { flex: 1; display: flex; justify-content: center; padding: 56px 32px 32px; } .s14 .home { width: 100%; max-width: 680px; display: flex; flex-direction: column; gap: 20px; }
      .s14 .home header { display: flex; align-items: center; gap: 8px; } .s14 .home h2 { margin: 0 0 3px; font-size: 17px; line-height: 22px; font-weight: 600; }
      .s14 .home h3 { display: flex; gap: 6px; margin: 0; padding: 0 10px 5px; font-size: 12px; line-height: 16px; font-weight: 400; color: var(--text-2); border-bottom: 1px solid var(--line); }
      .s14 .go { display: flex; align-items: flex-start; gap: 9px; padding: 7px 10px; border-radius: var(--r-row); font-size: 13px; line-height: 17px; } .s14 .go.over { background: var(--on); }
      .s14 .go .lead { height: 17px; display: flex; align-items: center; } .s14 .go .what { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; } .s14 .go .what .second { font-size: 12px; line-height: 15px; }
      .s14 .go .repo { width: 86px; font-size: 12px; } .s14 .go .age { width: 26px; text-align: right; line-height: 17px; } .s14 .go .hint { width: 14px; text-align: right; }`,
    drawings: [
      { label: 'Nothing selected, with work waiting', width: 1440, height: 900, render: () => K.win({ side: K.side({ selected: '', detail: '' }), bar, body: pane(page('3 agents need you', 'Two failed and five finished since you last looked.', [waiting(true), failed(), finished()])) }) },
      { label: 'Other cases', width: 1312, height: 362, render: () => K.board([
        ['Agents without a question: same list, one line each', page('3 agents need you', 'Two failed.', [waiting(false), failed()]), { surface: 'term', width: 620 }],
        ['Nothing waits: the worktrees you used last', page('Nothing needs you', '13 agents are working.', [recent()]), { surface: 'term', width: 620 }],
      ], { gap: 20 }) },
    ],
  });
})();
