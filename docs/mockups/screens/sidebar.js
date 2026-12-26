// Sidebar: the worktree row and the sections above the repositories, beside a piece of the terminal.
(() => {
  const beside = (name, side, extra = '') => D.wrap(name, `<div class="crop">${side}<div class="main"><div style="height:52px"></div>${D.term()}</div>${extra}</div>`);
  Viewer.define('sidebar', {
    a: {
      name: 'Native',
      improves: 'Agents that need you sit on top with their question, longest wait first; everything else keeps its place under its repository.',
      costs: 'Little effort and speed-neutral, since rows move only when they start or stop needing you. About 22 rows fit in 900 points; an urgent row leaves its repository for a while.',
      render: () => beside('a', D.a.sidebar()),
    },
    b: {
      name: 'Paradev style',
      improves: 'All 24 worktrees fit on one line each, grouped as needs you, pinned, working, then by repository; the counts on top filter the list, and working agents are dimmed because nothing is asked of you.',
      costs: 'Medium effort: an own list look and an icon bar on the left. Rows move when an agent starts or stops, more list updates than A. The text is small.',
      closer: 'Fixed near-black greys instead of the terminal’s own background, and a geometric typeface in light weights instead of the system font. Agent logos would take the place of the status mark.',
      render: () => beside('b', D.b.sidebar()),
    },
    c: {
      name: 'Calm',
      improves: 'You see three groups and nothing else: who needs you, who works, who is done. Resting the pointer on a row shows its details.',
      costs: 'Repositories are no longer the order, the largest change of habit. Rows move between groups; the details card is built only when it opens.',
      render: () => beside('c', D.c.sidebar(), `<div style="position:absolute;left:288px;top:210px">${D.c.card(D.byId('w02'))}</div>`),
    },
  });
})();
