(() => {
  // The row of counts is the filter. Its last button holds sort and grouping.
  const control = (only, open = false) => `<div class="control">${K.counts(only)}${K.tool('sort', 'Sort and group', { on: open })}</div>`;
  const menu = (byName, folded) => K.menu([{ group: 'Repositories' }, { title: 'My Order', checked: !byName }, { title: 'By Name', checked: byName }, '-', { group: 'Worktrees' }, { title: 'Group by Prefix', checked: folded }], { width: 200 });
  const panel = (o) => `<div class="surface" style="width:344px;height:450px;padding:0;display:flex">${K.side({ detail: '', ...o })}</div>`;
  const sorted = (draw) => { const mine = [...K.repositories]; K.repositories.sort((a, b) => a.id.localeCompare(b.id)); try { return draw(); } finally { K.repositories.splice(0, mine.length, ...mine); } };
  const only = (state) => { const rows = K.inState(state); return K.head(K.words[state], rows.length, { end: `${K.key('Esc')}<span>shows all</span>` }) + rows.map((w) => K.row(w, { repo: true })).join(''); };
  Screens.define(4, {
    changed: 'One line below the search field does it all: click a state to see only those worktrees, click the last button for sort and grouping. Five settings in the View menu become two.',
    cost: 'Pinned worktrees always stand together and a repeated name is always hidden; those two settings go. The filter is forgotten when you quit, so no worktree stays hidden by accident.',
    css: `.s4 .win > .at { z-index: 5; } .s4 .control { flex: none; display: flex; gap: 4px; } .s4 .control > .counts { flex: 1; } .s4 .control > .tool { height: 22px; margin-top: 4px; }`,
    drawings: [
      { label: 'The filter line, with sort and grouping open', width: 1440, height: 900, render: () => K.win({ side: K.side({ counts: control(null, true) }), overlay: K.at(310, 100, menu(false, false)) }) },
      { label: 'Filtered, sorted, and nothing found', width: 1128, height: 520, render: () => K.board([
        ['Only finished, to review and archive them', panel({ counts: control('unread'), body: only('unread') })],
        ['Repositories by name', panel({ counts: control(null), body: sorted(() => K.list()), to: '.cut' })],
        ['Nobody waits', panel({ bell: 2, counts: control('waiting').replace(/(Show only: Needs you.*?<span class="num">)3/, '$10'), body: '<div style="padding-top:28px">' + K.empty({ title: 'No agent needs you', actions: K.button('Show All', { key: 'Esc' }) }) + '</div>' })],
      ], { columns: 3 }) },
    ],
  });
})();
