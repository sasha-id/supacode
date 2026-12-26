// Notifications in the inspector on the right, beside a piece of the terminal.
(() => {
  const { esc, status, button, icon } = UI;
  const beside = (name, width, html) => D.wrap(name, `<div class="crop"><div class="main">${D[name].tabs(MOCK.tabs)}${D.term()}</div><aside class="insp" aria-label="Notifications" style="width:${width}px">${html}</aside></div>`);
  const who = (w) => (w.main ? `${w.repo}, main` : w.branch);
  const base = '.insp { flex: none; display: flex; flex-direction: column; background: var(--side); border-left: 1px solid var(--separator); min-height: 0; }';
  const [first, ...others] = D.needs;
  Viewer.define('notifications', {
    a: {
      name: 'Native',
      improves: 'One entry per agent instead of one per message: needs you, then finished, then a closed history. “Mark All as Read” covers only the finished ones.',
      costs: 'Medium effort, since each agent’s state needs a start time. Speeds up: rows have a fixed height of two message lines. The order no longer follows the sidebar.',
      css: `${base} .insp { padding: 0 12px; } .t { display: flex; align-items: center; height: 52px; font-size: 15px; font-weight: 600; } .n { display: flex; gap: 10px; padding: 9px 8px; border-radius: 8px; } .n:hover { background: var(--hover); }
        .n .body { flex: 1; min-width: 0; } .n .msg { color: var(--text-2); display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; } .clear { font-weight: 400; color: var(--blue-text); } .n + .n { border-top: 1px solid var(--separator); border-radius: 0; }`,
      render: () => {
        const item = (w) => `<div class="n" tabindex="0" title="Open the terminal (Return)">${status(w.state)}<div class="body"><div class="line"><b>${D.mid(who(w))}</b><span class="spacer"></span><span class="secondary caption num">${D.age(w)}</span></div><div class="msg">${esc(D.agentName(w))}: ${esc(D.said(w))}</div></div></div>`;
        return beside('a', 340, `<div class="t">Notifications</div>${D.a.head('Needs you', D.needs.length, { extra: D.key('⇧⌘U') })}${D.needs.map(item).join('')}${D.a.head('Finished', D.done.length, { extra: `<button class="tool clear">Mark All as Read</button>` })}${D.done.map(item).join('')}${D.a.head('Earlier', 12, { open: false })}`);
      },
    },
    b: {
      name: 'Paradev style',
      improves: 'One line per agent in a panel of its own, about 33 in 900 points; the selected one opens in place with its full message and two actions.',
      costs: 'Medium effort: rows of two heights, but only one is open. Speed as in A. You read only the start of a message until you select it.',
      closer: 'Fixed near-black greys instead of the terminal’s own background, and a geometric typeface in light weights instead of the system font. A small orange label above the heading.',
      css: `.insp { flex: none; display: flex; flex-direction: column; margin: 6px 6px 6px 0; border: 1px solid var(--separator); border-radius: 10px; background: var(--terminal); overflow: hidden; } .q { display: flex; align-items: center; gap: 8px; height: 24px; padding: 0 12px; } .q:hover { background: var(--hover); } .q .name { width: 150px; flex: none; } .q .msg { flex: 1; color: var(--text-2); }
        .open { background: var(--on); padding: 2px 12px 12px 33px; } .q.on { background: var(--on); } .open p { margin: 0 0 10px; font-size: 13px; line-height: 18px; } .top { display: flex; align-items: center; padding: 14px 8px 10px 12px; } .cap { display: flex; justify-content: space-between; padding: 12px 12px 5px; color: var(--text-2); border-bottom: 1px solid var(--separator); }`,
      render: () => {
        const item = (w) => `<div class="q ${w === D.sel ? 'on' : ''}" tabindex="0">${status(w.state)}<span class="name">${D.mid(who(w), 8)}</span><span class="msg truncate">${esc(w === D.sel ? D.agentName(w) : D.said(w))}</span><span class="num age">${w.age}</span></div>${w === D.sel ? `<div class="open"><p>${esc(w.note)}</p>${button('Open Terminal', 'primary', 'title="Open Terminal (Return)"')} ${button('Mark as Read', '', 'title="Mark as Read (Delete)"')}</div>` : ''}`;
        const cap = (label, n) => `<div class="cap">${D.b.label(label)}<span class="num">${n}</span></div>`;
        return beside('b', 400, `<div class="top"><span class="big">Notifications</span><span class="spacer"></span><button class="tool" title="Mark all finished as read">${icon('check')}</button><button class="tool" title="Show earlier notifications">${icon('ellipsis')}</button></div>${cap('Needs you', D.needs.length)}${D.needs.map(item).join('')}${cap('Finished', D.done.length)}${D.done.map(item).join('')}`);
      },
    },
    c: {
      name: 'Calm',
      improves: 'One agent at a time: the one waiting longest, with its whole question. You answer, and the next one moves up.',
      costs: 'Little effort and the fewest rows. You cannot scan all messages at a glance; the history sits behind one more click.',
      css: `${base} .insp { padding: 0 20px 20px; } .t { height: 56px; display: flex; align-items: center; font-size: 15px; font-weight: 600; } .now { display: flex; flex-direction: column; gap: 10px; padding: 4px 0 22px; } .now p { margin: 0; font-size: 17px; line-height: 24px; }
        .next { display: flex; align-items: center; gap: 10px; height: 34px; } .next .mid { flex: 1; } .end { display: flex; margin-top: auto; }`,
      render: () => beside('c', 364, `<div class="t">1 of ${D.needs.length} that need you</div>
        <div class="now"><div class="line">${status(first.state)}<b>${D.mid(first.branch.split('/')[1])}</b><span class="secondary">${esc(first.repo)}</span></div><p>${esc(first.note)}</p><span class="secondary">${esc(D.agentName(first))}, ${D.age(first)} ago</span>
          <div>${button('Open Terminal', 'primary', 'title="Open Terminal (Return)"')} ${button('Mark as Read', '', 'title="Mark as Read (Delete)"')} ${button('Next', '', 'title="Next agent that needs you (⇧⌘U)"')}</div></div>
        <b>Then</b>${others.map((w) => `<div class="next" tabindex="0">${status(w.state)}${D.mid(w.branch.split('/')[1])}<span class="secondary num">${D.age(w)}</span></div>`).join('')}
        <div class="end">${button(`${D.done.length} finished`, '', 'title="Show finished agents"')}<span class="spacer"></span>${button('Earlier', '', 'title="Show earlier notifications"')}</div>`),
    },
  });
})();
