(() => {
  const w = (id) => K.byId(id);
  const bold = (text, find) => { const at = find ? text.toLowerCase().indexOf(find.toLowerCase()) : -1; return at < 0 ? K.esc(text) : `${K.esc(text.slice(0, at))}<b class="strong">${K.esc(text.slice(at, at + find.length))}</b>${K.esc(text.slice(at + find.length))}`; };
  // o.title: a name the person gave; the branch then follows it. o.place: the repository's host.
  const line = (x, i, o = {}) => {
    const cut = x.branch.indexOf('/') + 1;
    const own = `<span class="${o.title ? 'second' : ''} truncate">${cut && !o.title ? `<span class="second">${bold(x.branch.slice(0, cut), o.find)}</span>${bold(x.branch.slice(cut), o.find)}` : bold(x.branch, o.find)}</span>`;
    return `<div class="r" role="option" aria-selected="${Boolean(o.selected)}">${K.status(x.state)}<span class="name">${o.title ? `<span class="own">${K.esc(o.title)}</span>${own}` : o.find ? own : K.name(x)}</span><span class="at-repo">${K.stripe(x.repo)}<span class="truncate">${bold(x.repo, o.find)}</span>${o.place ? `<span class="truncate">${bold(o.place, o.find)}</span>` : ''}</span><span class="word ${x.state === 'waiting' ? 's-waiting' : ''}">${K.words[x.state]}</span><span class="num age">${x.age}</span><span class="key">${i < 5 ? `⌘${i + 1}` : ''}</span></div>`;
  };
  const panel = ({ query = '', rows, height = 0, more = '' }) => `<div class="menu pal">${K.field({ value: query, placeholder: 'Go to worktree', icon: 'search', focus: true, end: K.key('Esc') })}<div class="rows" ${height ? `style="height:${height}px"` : ''}>${height ? K.scroller(rows) : rows}${more}</div></div>`;

  const opening = () => {
    const previous = w('atlas-web/feature/route-planner');
    const urgent = [...K.inState('waiting'), ...K.inState('failed'), ...K.inState('unread')].filter((x) => x.id !== K.selected.id);
    const minutes = (x) => (parseInt(x.age, 10) || 0) * ({ h: 60, d: 1440 }[x.age.slice(-1)] || 1);
    const rest = K.all.filter((x) => x !== previous && x !== K.selected && !urgent.includes(x) && x.state !== 'archiving').sort((a, b) => minutes(a) - minutes(b));
    let i = 0;
    const part = (items, selected) => items.map((x) => line(x, i++, { selected })).join('');
    return `${part([previous], true)}<hr>${part(urgent)}<hr>${part(rest)}`;
  };
  const search = (ids, find, extra = {}) => ids.map((id, i) => line(w(id), i, { find, selected: i === 0, ...extra })).join('');

  Screens.define(37, {
    changed: 'Every row says how its agent is doing, and after the previous worktree come those that need you, failed or finished. Many more rows are visible, also worktrees still being created.',
    cost: 'A wider and taller panel, and the pull request mark is gone from the rows. The order stays fixed while the panel is open; only the states change.',
    css: `.s37 .win > .shade { z-index: 4; } .s37 .win > .at { z-index: 5; } .s37 .pal [aria-selected=true] { --text-2: color-mix(in oklab, var(--text) 82%, var(--terminal)); } .s37 .pal { width: 700px; padding: 8px; } .s37 .pal .field { height: 32px; font-size: 13px; padding: 0 10px; } .s37 .pal .rows { margin-top: 6px; display: flex; flex-direction: column; } .s37 .pal .r { height: 26px; gap: 9px; }
      .s37 .pal hr { height: 1px; margin: 4px 8px; border: 0; background: var(--line); } .s37 .pal .name { gap: 8px; } .s37 .pal .name:has(.mid) { gap: 0; } .s37 .pal .own { flex: none; }
      .s37 .pal .at-repo { width: 164px; flex: none; display: flex; align-items: center; gap: 6px; color: var(--text-2); } .s37 .pal .word { width: 86px; flex: none; color: var(--text-2); } .s37 .pal .word.s-waiting { color: var(--m-orange); } .s37 .pal .r .key { width: 22px; flex: none; text-align: right; }
`,
    drawings: [
      { label: 'Just opened: Return goes back to the previous worktree', width: 1440, height: 900, render: () => K.win({ overlay: `<div class="shade"></div>${K.at(370, 112, panel({ rows: opening(), height: 486 }))}` }) },
      { label: 'While typing', width: 1472, height: 420, render: () => K.board([
        ['Typing “rou”: the one used last comes first, not the shortest name', panel({ query: 'rou', rows: search(['atlas-web/feature/route-planner', 'atlas-web/bugfix/route-planner-forgets-the-second-stop', 'route-engine/main', 'atlas-web/bugfix/route-planner-shows-the-wrong-distance'], 'rou') })],
        ['Nothing found: it says so and offers the next step', panel({ query: 'print-margins', rows: `<div class="none">No worktree matches “print-margins”.</div><div class="r" role="option" aria-selected="true"><span class="st">${K.icon('branch')}</span><span>New Worktree “print-margins”…</span><span class="end">${K.key('⌘N')}</span></div>` })],
        ['A renamed worktree is also found by its branch', panel({ query: 'legend', rows: line(w('atlas-web/feature/legend-panel'), 0, { title: 'Map key', find: 'legend', selected: true }) + line(w('atlas-web/bugfix/legend-loses-its-place-after-a-reload'), 1, { find: 'legend' }) + line(w('atlas-web/bugfix/legend-scrolls-behind-the-toolbar'), 2, { find: 'legend' }) })],
        ['Also found by its host, or by a pull request number', panel({ query: 'build-box', rows: search(['ml-train/feature/smaller-batches', 'ml-train/main', 'ml-train/feature/resume-after-a-crash'], 'build-box', { place: 'build-box' }) })],
      ]) },
    ],
  });
})();
