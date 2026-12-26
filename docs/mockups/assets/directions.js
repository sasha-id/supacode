// Shared parts of the three directions. The status mark is the same in all of them.
//   A "Native":  what the system would ship; standard lists, controls and grouping.
//   B "Paradev style": principles taken from paradev.com. Panels on a darker frame, hairlines instead of
//      shadows, one line per agent, square buttons, one neutral accent; colour only for status and line counts.
//   C "Calm":    sorted by what they need from you; everything else on demand.
window.D = (() => {
  const { esc, icon, status } = UI;
  const all = MOCK.worktrees;
  const byId = (id) => all.find((w) => w.id === id);
  const repo = (w) => MOCK.repositories.find((r) => r.id === w.repo);
  const minutes = (w) => { const n = parseInt(w.age, 10) || 0; return w.age.endsWith('d') ? n * 1440 : w.age.endsWith('h') ? n * 60 : n; };
  const longest = (a, b) => minutes(b) - minutes(a);
  const inState = (...states) => states.flatMap((s) => all.filter((w) => w.state === s).sort(longest));
  const needs = inState('waiting', 'failed');
  const working = inState('working', 'creating', 'archiving');
  const done = inState('unread');
  const quiet = inState('missing', 'idle');
  const age = (w) => (w.age === 'now' ? 'now' : w.age.replace('m', ' min'));

  // Cuts in the middle: the end of a branch name often tells two of them apart.
  const mid = (text, tail = 10) => {
    const cut = Math.max(0, text.length - tail);
    return `<span class="mid" title="${esc(text)}"><span>${esc(text.slice(0, cut))}</span><span>${esc(text.slice(cut))}</span></span>`;
  };
  const stripe = (w) => { const c = repo(w).color; return `<i class="stripe" style="background:var(--${c || 'gray'})"></i>`; };
  const word = (state) => `<span class="word w-${state}">${MOCK.states[state]}</span>`;
  const lines = (w) => (w.added || w.removed ? `<span class="num"><span class="t-green">+${w.added}</span> <span class="t-red">−${w.removed}</span></span>` : '');
  const pr = (w) => (w.pr ? `<span class="num secondary">#${w.pr.number}</span>` : '');
  const checks = (w) => (w.pr ? { passing: 'checks passed', failing: 'checks failed', pending: 'checks running' }[w.pr.checks] : '');
  const agentName = (w) => MOCK.agents[w.agent] || '';
  // The message without the word the mark already says.
  const said = (w) => { const t = w.note.replace(/^(Finished|Stopped): /, ''); return t[0].toUpperCase() + t.slice(1); };
  const key = (text) => `<kbd>${esc(text)}</kbd>`;
  const tool = (name, label, extra = '') => `<button class="tool" title="${esc(label)}" aria-label="${esc(label)}">${icon(name)}${extra}</button>`;
  const lights = UI.lights;
  // A piece of the terminal, to show a drawing in its place.
  const term = (which = 'agent') => UI.terminal(MOCK.terminal[which]);

  /* ---------- Sidebar ---------- */
  const a = {
    row: (w, { two = false, hover = false, selected = false, showRepo = false } = {}) => `<div class="r ${two ? 'two' : ''} ${hover ? 'hover' : ''}" aria-selected="${selected}" tabindex="0">
      <span class="slot">${w.state === 'idle' ? '' : status(w.state)}</span>
      <span class="body"><span class="line">${showRepo && w.main ? `<b>${esc(w.repo)}</b><span class="secondary">main</span>` : mid(w.branch)}</span>${two ? `<span class="sub">${esc(said(w))}</span>` : ''}</span>
      ${hover ? `<span class="end">${lines(w)}${pr(w)}</span>` : two ? `<span class="end secondary">${age(w)}</span>` : ''}</div>`,
    head: (label, count, { color, open = true, extra = '' } = {}) => `<div class="h">${icon(open ? 'chevronDown' : 'chevronRight')}${color === undefined ? '' : `<i class="stripe" style="background:var(--${color || 'gray'})"></i>`}<span>${esc(label)}</span>${extra}<span class="count">${count}</span></div>`,
    sidebar: () => {
      const pinned = all.filter((w) => w.pinned && !needs.includes(w));
      return `<nav class="side" aria-label="Worktrees"><header>${lights()}<span class="spacer"></span>${tool('list', 'Filter worktrees')}${tool('plus', 'New Worktree (⌘N)')}</header><div class="scroll">
        ${a.head('Needs you', needs.length, { extra: key('⇧⌘U') })}${needs.map((w) => a.row(w, { two: true, showRepo: true, selected: w.id === MOCK.selectedWorktree })).join('')}
        ${a.head('Pinned', pinned.length)}${pinned.map((w) => a.row(w, { showRepo: true })).join('')}
        ${MOCK.repositories.map((r) => {
          const own = all.filter((w) => w.repo === r.id && !pinned.includes(w) && !needs.includes(w));
          const total = all.filter((w) => w.repo === r.id).length;
          const open = r.id !== 'field-notes';
          return a.head(r.name, total, { color: r.color, open, extra: `${r.host ? `<span class="host">${esc(r.host)}</span>` : ''}${open ? '' : status('waiting')}` })
            + (open ? own.map((w) => a.row(w, { hover: w.id === 'w04' })).join('') : '');
        }).join('')}</div></nav>`;
    },
  };

  const b = {
    label: (text) => `<span class="label">${esc(text)}</span>`,
    row: (w, { selected = false, hover = false, mixed = false, dim = false } = {}) => `<div class="r ${hover ? 'hover' : ''} ${dim ? 'dim' : ''}" aria-selected="${selected}" tabindex="0" title="${esc(`${w.branch}\n${w.repo}\n${MOCK.states[w.state]}`)}">
      <span class="slot">${status(w.state)}</span><span class="body">${mid(w.branch, 8)}</span>${mixed ? `<span class="repo">${esc(w.repo)}</span>` : ''}<span class="num age">${w.age}</span></div>`,
    head: (label, n, extra = '') => `<div class="h">${extra}<span>${esc(label)}</span><span class="num">${n}</span></div>`,
    rail: () => `<div class="rail"><button class="tool on" title="Worktrees (⌃⌘S)">${icon('list')}</button><button class="tool" title="Notifications (⌥⌘N)">${icon('bell')}</button><button class="tool" title="Archived worktrees">${icon('archive')}</button><span class="spacer"></span><button class="tool" title="Settings (⌘,)">${icon('gear')}</button></div>`,
    counts: () => `<div class="counts" role="group" aria-label="Show only">${[['All', all.length], ...['waiting', 'failed', 'working', 'unread'].map((s) => [s, inState(s).length])]
      .map(([s, n], i) => `<button aria-pressed="${i === 0}" title="${i ? `Show only: ${esc(MOCK.states[s])}` : 'Show all'}">${i ? status(s) : 'All'}<span class="num">${n}</span></button>`).join('')}</div>`,
    detail: (w) => `<div class="detail"><div class="line">${status(w.state)}<b>${mid(w.branch, 14)}</b></div>
      <div class="sub">${esc(agentName(w))}: ${esc(w.note)}</div><div class="facts num">${lines(w)}${pr(w)}<span>${checks(w)}</span></div></div>`,
    sidebar: () => {
      const pinned = all.filter((w) => w.pinned && !needs.includes(w));
      const busy = working.filter((w) => !pinned.includes(w));
      const placed = [...needs, ...pinned, ...busy];
      const mixed = (list, options) => list.map((w) => b.row(w, { mixed: true, selected: w.id === MOCK.selectedWorktree, hover: w.id === 'w04', ...options })).join('');
      return `<nav class="side" aria-label="Worktrees"><header>${lights()}<span class="spacer"></span>${tool('chevronLeft', 'Back (⌃⌘←)')}${tool('chevronRight', 'Forward (⌃⌘→)')}</header><div class="under">${b.rail()}<div class="list">
        <div class="find"><button title="Go to worktree (⌘P)">${icon('search')}<span>Go to worktree</span><span class="spacer"></span><span class="num">⌘P</span></button>${tool('plus', 'New Worktree (⌘N)')}</div>${b.counts()}
        <div class="scroll">${b.head('Needs you', needs.length)}${mixed(needs)}${b.head('Pinned', pinned.length)}${mixed(pinned)}${b.head('Working', busy.length)}${mixed(busy, { dim: true })}
        ${MOCK.repositories.map((r) => { const own = all.filter((w) => w.repo === r.id && !placed.includes(w)); return b.head(r.name, own.length, `<i class="stripe" style="background:var(--${r.color || 'gray'})"></i>`) + own.map((w) => b.row(w)).join(''); }).join('')}</div>${b.detail(byId('w04'))}</div></div></nav>`;
    },
  };

  const c = {
    row: (w, { selected = false, quietRow = false } = {}) => `<div class="r ${quietRow ? 'quiet' : ''}" aria-selected="${selected}" tabindex="0"><span class="slot">${status(w.state)}</span>
      <span class="body"><span class="line">${w.main ? esc(w.repo) : mid(w.branch.split('/').slice(1).join('/') || w.branch)}</span>${quietRow ? '' : `<span class="sub">${esc(w.main ? 'main' : w.repo)}</span>`}</span>${quietRow ? '' : `<span class="end secondary">${age(w)}</span>`}</div>`,
    head: (label, n, extra = '') => `<div class="h"><span>${label}</span><span class="count">${n}</span><span class="spacer"></span>${extra}</div>`,
    sidebar: () => `<nav class="side" aria-label="Worktrees"><header>${lights()}<span class="spacer"></span>${tool('plus', 'New Worktree (⌘N)')}</header><div class="scroll">
      ${c.head('Needs you', needs.length, key('⇧⌘U'))}${needs.map((w) => c.row(w, { selected: w.id === MOCK.selectedWorktree })).join('')}
      ${c.head('Working', working.length)}${working.map((w) => c.row(w, { quietRow: true })).join('')}
      ${c.head('Done', done.length)}${done.map((w) => c.row(w, { quietRow: true })).join('')}</div>
      <button class="rest" title="Show the worktrees without an agent">${icon('chevronRight')}${quiet.length} without an agent</button></nav>`,
    card: (w) => `<div class="card" role="tooltip"><b class="wrap">${esc(w.branch)}</b><span class="secondary">${esc(w.repo)}</span>
      <p>${status(w.state)} <span>${esc(agentName(w))}: ${esc(w.note)}</span></p>
      <div class="facts">${lines(w)}<span>${w.pr ? `Pull request ${pr(w)}, ${checks(w)}` : 'No pull request'}</span></div></div>`,
  };

  /* ---------- Toolbar ---------- */
  const sel = byId(MOCK.selectedWorktree);
  const bell = `<span class="badge" aria-label="${needs.length} agents need you">${needs.length}</span>`;
  a.toolbar = () => `<header class="bar-a"><div class="cap">${tool('chevronLeft', 'Back (⌃⌘←)')}${tool('chevronRight', 'Forward (⌃⌘→)')}</div>
    ${stripe(sel)}<button class="ident" title="${esc(sel.branch)}: copy, rename, reveal"><span class="line"><b>${mid(sel.branch, 14)}</b>${icon('chevronDown')}</span>
      <span class="sub">${esc(sel.repo)}</span></button>
    <span class="spacer"></span><span class="state">${status(sel.state)}${esc(agentName(sel))} needs you</span><span class="spacer"></span>
    <button class="cap facts" title="Open pull request (⌃⌘G)">${lines(sel)}${pr(sel)}</button>
    <div class="cap">${tool('play', 'Run (⌘R)')}</div>
    <div class="cap">${tool('bell', 'Notifications (⌥⌘N)', bell)}${tool('list', 'Files (⌥⌘F)')}</div></header>`;
  b.toolbar = () => `<header class="bar-b">${stripe(sel)}<button class="ident" title="${esc(sel.branch)}: copy, rename, reveal"><span class="secondary">${esc(sel.repo)} /</span>&nbsp;<b>${mid(sel.branch, 14)}</b></button>
    <span class="chip">${status(sel.state)}${b.label(MOCK.states[sel.state])}<span class="num secondary">${sel.age}</span></span><span class="truncate secondary">${esc(sel.note)}</span><span class="spacer"></span>
    <button class="chip fill" title="Open pull request (⌃⌘G)">${lines(sel)}${pr(sel)}</button>
    <button class="chip fill" title="Next agent that needs you (⇧⌘U)">${status('waiting')}<span class="num">3</span>${status('failed')}<span class="num">2</span></button>
    ${tool('play', 'Run (⌘R)')}${tool('inspector', 'Files (⌥⌘F)')}</header>`;
  c.toolbar = () => `<header class="bar-c"><button class="ident" title="${esc(sel.branch)}, in ${esc(sel.repo)}"><b>${mid(sel.branch.split('/').slice(1).join('/'), 14)}</b>&ensp;<span class="secondary">${esc(sel.repo)}</span></button>
    <span class="spacer"></span><button class="say" title="Go to the question">${status(sel.state)}<span class="truncate">${esc(sel.note)}</span></button><span class="spacer"></span>
    <button class="tool quiet" title="Open pull request (⌃⌘G)"><span class="num">+${sel.added} −${sel.removed}</span>${pr(sel)}</button>${tool('inspector', 'Changes, pull request and files (⌥⌘I)')}${tool('ellipsis', 'More')}</header>`;

  /* ---------- Tabs ---------- */
  const tabTitle = (t, i) => `${t.title}, tab ${i + 1}${t.agent ? `, ${MOCK.agents[t.agent]}` : ''}, ${MOCK.states[t.state].toLowerCase()}`;
  a.tabs = (tabs, { shown = tabs.length, focus = true, menuOpen = false } = {}) => {
    const hidden = tabs.slice(shown);
    const urgent = hidden.filter((t) => t.state === 'waiting' || t.state === 'failed').length;
    return `<div class="tabs ${focus ? 'focus' : ''}" role="tablist">${tabs.slice(0, shown).map((t, i) => `<div class="tab" role="tab" aria-selected="${!!t.selected}" title="${esc(tabTitle(t, i))}" tabindex="0">${t.state === 'idle' ? '' : status(t.state)}<span class="truncate">${esc(t.title)}</span></div>`).join('')}
      ${hidden.length ? `<button class="more" aria-expanded="${menuOpen}" title="Show all tabs">${hidden.length} more${urgent ? `${status('waiting')}${urgent} need you` : ''}${icon('chevronDown')}</button>` : ''}${tool('plus', 'New Tab (⌘T)')}${tool('splitRight', 'Split Right (⌘D)')}</div>`;
  };
  b.tabs = (tabs, { focus = true } = {}) => `<div class="tabs ${focus ? 'focus' : ''} ${tabs.length > 6 ? 'many' : ''}" role="tablist">${tabs.map((t, i) => `<div class="tab" role="tab" aria-selected="${!!t.selected}" title="${esc(tabTitle(t, i))}" tabindex="0">
      ${status(t.state)}<span class="num">${i + 1}</span><span class="truncate">${esc(t.title)}</span></div>`).join('')}${tool('plus', 'New Tab (⌘T)')}</div>`;
  c.tabs = (tabs, { focus = true, open = false } = {}) => {
    const urgent = tabs.filter((t) => !t.selected && (t.state === 'waiting' || t.state === 'failed')).length;
    const at = Math.max(0, tabs.findIndex((t) => t.selected));
    return `<div class="tabs ${focus ? 'focus' : ''}">${tabs[at].state === 'idle' ? '' : status(tabs[at].state)}<b class="truncate">${esc(tabs[at].title)}</b><span class="spacer"></span>
      ${tabs.length > 1 ? `<button class="more" aria-expanded="${open}" title="Show all tabs (⇧⌘O)">${urgent ? `${status('waiting')}${urgent} need you, ` : ''}${tabs.length} tabs${icon('chevronDown')}</button>` : ''}${tool('plus', 'New Tab (⌘T)')}</div>`;
  };

  /* ---------- Whole window ---------- */
  const pane = (d, tabs, which, options) => `<section class="mac-pane">${d.tabs(tabs, options)}${term(which)}</section>`;
  const work = (d) => `<div class="mac-split">${pane(d, MOCK.tabs, 'agent', { focus: true })}<div class="mac-split vertical">${pane(d, [{ title: 'npm run dev', state: 'working', selected: true }], 'server', { focus: false })}${pane(d, [{ title: 'npm test', state: 'failed', selected: true }], 'tests', { focus: false })}</div></div>`;
  const wrap = (name, html, extra = '') => `<div class="mac dir d${name} ${extra}">${html}</div>`;
  const parts = { a, b, c };
  const windowOf = (name) => wrap(name, `<div class="win">${parts[name].sidebar()}<div class="main">${parts[name].toolbar()}<div class="mac-body">${work(parts[name])}</div></div></div>`);

  /* ---------- Sheet, captions ---------- */
  const sheet = ({ title, body, actions, width }) => `<div class="sheet" role="dialog" aria-label="${esc(title.replace(/<[^>]*>/g, ''))}" style="width:${width}px"><h2>${title}</h2>${body}<footer>${actions}</footer></div>`;
  const states = (...items) => `<div class="states">${items.map(([caption, html]) => `<figure><figcaption>${caption}</figcaption>${html}</figure>`).join('')}</div>`;

  return { ...parts, all, byId, repo, needs, working, done, quiet, inState, age, mid, stripe, word, lines, pr, checks, agentName, said, key, tool, term, wrap, windowOf, pane, sheet, states, sel };
})();
