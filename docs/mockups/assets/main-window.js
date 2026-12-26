// Five variants of the main window. Same content and layout; the marks, the selection, the active tab,
// the question in the toolbar and the way groups are separated differ. Needs nothing in the address.
(() => {
  const { esc } = UI;
  const { all, needs, working, inState, mid, byId, sel, checks, agentName } = D;
  const svg = (d, fill = false) => `<svg class="icon" viewBox="0 0 16 16" fill="${fill ? 'currentColor' : 'none'}" stroke="${fill ? 'none' : 'currentColor'}" stroke-width="1.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d.startsWith('<') ? d : `<path d="${d}"/>`}</svg>`;

  const box = 'M2 3h12v3H2zM3 6v7h10V6M6.3 8.6h3.4';
  // Window icons in the order list, notifications, archive, settings.
  const windowIcons = {
    line: [svg('M2.5 4h.01M2.5 8h.01M2.5 12h.01M5.5 4H14M5.5 8H14M5.5 12H14'), svg('M3.5 11.5h9c-1-1-1.3-2-1.3-4.3C11.2 4.8 10 3.3 8 3.3S4.8 4.8 4.8 7.2c0 2.3-.3 3.3-1.3 4.3zM6.8 13.5h2.4'), svg(box),
      svg('<circle cx="8" cy="8" r="2.2"/><path d="M8 1.8v2M8 12.2v2M1.8 8h2M12.2 8h2M3.6 3.6L5 5M11 11l1.4 1.4M12.4 3.6L11 5M5 11l-1.4 1.4"/>')],
    solid: [svg('M2 3h12v2.2H2zM2 6.9h12v2.2H2zM2 10.8h12V13H2z', true), svg('M3 11.6c1.2-1 1.6-2.2 1.6-4.4C4.6 4.7 6 3 8 3s3.4 1.7 3.4 4.2c0 2.200.4 3.4 1.6 4.4zM6.4 12.7h3.2a1.6 1.6 0 01-3.2 0z', true), svg('M2 3h12v3H2zM3 7h10v6.2H3z', true),
      svg('<path fill-rule="evenodd" d="M6 2h4l.5 1.8 1.8-.5 2 3.4L13 8l1.3 1.3-2 3.4-1.8-.5L10 14H6l-.5-1.8-1.800.5-2-3.4L3 8 1.7 6.7l2-3.4 1.800.5zM8 6a2 2 0 100 4 2 2 0 000-4z"/>', true)],
    plain: [svg('M2 3.5h12v9H2zM6 3.5v9'), svg('M2 9l2-5.5h8L14 9v3.5H2zM2 9h3.5l1 1.5h3l1-1.5H14'), svg('M2.5 5.5h11v7.5h-11zM4 3h8M8 7.5v3.5M6.3 9.5L8 11l1.7-1.5'), svg('M2 5h6M11.5 5H14M2 11h2.5M8 11h6M9.8 3.2v3.6M6.2 9.2v3.6')],
    tiles: [svg('M2.5 3h11v4h-11zM2.5 9h11v4h-11z'), svg('M2.5 3h11v8H8l-3 2.5V11H2.5z'), svg('M2 9v4h12V9M8 2.5V10M5.3 7.3L8 10l2.7-2.7'), svg('<path d="M5 2.8h6L14 8l-3 5.2H5L2 8z"/><circle cx="8" cy="8" r="2"/>')],
    square: [svg('M2 4h12M2 8h12M2 12h8'), svg('M4 11.5v-7h8v7M2.5 11.5h11M7 14h2'), svg('M2.5 3h11v10h-11zM2.5 6.5h11'), svg('M3.5 2v5M3.5 11v3M1.8 9h3.4M8 2v2M8 8v6M6.3 6h3.4M12.5 2v6M12.5 12v2M10.8 10h3.4')],
  };

  const outline = {
    waiting: 'M3.5 2.5h9A1.5 1.5 0 0114 4v5a1.5 1.5 0 01-1.5 1.5H8.3L5.5 13v-2.5h-2A1.5 1.5 0 012 9V4a1.5 1.5 0 011.5-1.5zM8 4.7v2.1M8 8.5v.01',
    failed: 'M5.4 2h5.2L14 5.4v5.2L10.6 14H5.4L2 10.6V5.4zM6.2 6.2l3.6 3.6M9.8 6.2L6.2 9.8',
    working: 'M13.5 8A5.5 5.5 0 118 2.5', unread: 'M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM5.6 8.2l1.7 1.7 3.2-3.6',
    creating: 'M2.5 5V2.5H5M11 2.5h2.5V5M13.5 11v2.5H11M5 13.5H2.5V11M8 5.5v5M5.5 8h5', archiving: 'M2.5 5.5h11v7.5h-11zM4 3h8M8 7.5v3.5M6.3 9.5L8 11l1.7-1.5',
    missing: 'M2 12.5v-9h4.2l1.6 1.8H14v7.2zM6.3 7.3l3.4 3.4M9.7 7.3l-3.4 3.4', idle: 'M8 6a2 2 0 100 4 2 2 0 000-4z',
  };
  const solid = {
    waiting: '<path fill="currentColor" d="M8 2l6.5 11.5h-13z"/>', failed: '<path fill="currentColor" d="M3 3h10v10H3z"/>',
    working: '<circle cx="8" cy="8" r="4.8" stroke-width="2"/>', unread: '<circle cx="8" cy="8" r="5.6" fill="currentColor"/>',
    creating: '<circle cx="8" cy="8" r="4.8" stroke-width="2"/><path fill="currentColor" d="M8 3a5 5 0 010 10z"/>', archiving: '<circle cx="8" cy="8" r="4.8" stroke-width="2"/><path fill="currentColor" d="M3 8a5 5 0 0010 0z"/>',
    missing: '<path stroke-width="2" d="M3.5 3.5h9v9h-9z"/>', idle: '<path stroke-width="2" d="M4 8h8"/>',
  };
  const letters = { claude: 'Cl', codex: 'Cx', opencode: 'Oc', kimi: 'Ki', copilot: 'Cp' };
  const other = { creating: '+', archiving: '↓', missing: '?', idle: '–' };
  const characters = { waiting: '!', failed: 'x', working: '*', unread: '+', creating: '~', archiving: '<', missing: '?', idle: '-' };

  const slot = (state, html) => `<span class="st s-${state}" role="img" aria-label="${MOCK.states[state]}" title="${MOCK.states[state]}">${html}</span>`;
  const edge = (state) => `<i class="edge s-${state}"></i>`;
  const words = { ...MOCK.states, missing: 'Missing' };
  const word = (state) => `<span class="state s-${state}">${words[state]}</span>`;
  const variants = [
    { name: 'Outlines', idea: 'Thin outlined icons, a different shape for each state, in muted colour.', cost: 'The most drawing per icon, so it is the busiest of the quiet ones.',
      icons: 'line', mark: (state) => slot(state, svg(outline[state])) },
    { name: 'Small marks', idea: 'Tiny solid shapes, half the size of an icon; hairlines separate the groups.', cost: 'You have to learn what triangle, square, ring and dot mean.',
      icons: 'solid', mark: (state) => slot(state, svg(solid[state])) },
    { name: 'Words', idea: 'No status icons: a thin bar at the row’s edge, and the state written out.', cost: 'The word takes the place of the age, which moves to the tooltip.',
      icons: 'plain', words: true, mark: edge },
    { name: 'Agents', idea: 'Two letters say which agent it is. Boxed: needs you. Dashed box: failed. Underlined: finished.', cost: 'Two things in one mark, so it takes longest to learn. New agents need letters.',
      icons: 'tiles', mark: (state, agent) => slot(state, `<span class="ag s-${state}">${other[state] || letters[agent] || '$'}</span>`) },
    { name: 'Terminal characters', idea: 'Characters a terminal could print, with small capitals for labels. Closest to Paradev.', cost: 'Least like a Mac app, and + and * say little until you know them.',
      icons: 'square', mark: (state) => slot(state, `<span class="ch">${esc(characters[state])}</span>`) },
  ];
  const pick = 1;

  const button = (html, label, cls = 'tool') => `<button class="${cls}" title="${esc(label)}" aria-label="${esc(label)}">${html}</button>`;
  const lines = (w) => (w.added || w.removed ? `<span class="num"><span class="plus">+${w.added}</span> <span class="minus">−${w.removed}</span></span>` : '');
  const pr = (w) => (w.pr ? `<span class="num second">#${w.pr.number}</span>` : '');
  const stripe = (r) => `<i class="stripe" style="background:var(--m-${r.color || 'gray'})"></i>`;
  const repoOf = (w) => MOCK.repositories.find((r) => r.id === w.repo);
  const chevron = (d) => svg(d);

  const sidebar = (v) => {
    const row = (w, { mixed = false, dim = false } = {}) => `<div class="r ${dim ? 'dim' : ''} ${w.id === 'w04' ? 'hover' : ''}" aria-selected="${w === sel}" tabindex="0" title="${esc(`${w.branch}\n${w.repo}\n${MOCK.states[w.state]}, ${w.age}`)}">${v.mark(w.state, w.agent)}<span class="name">${mid(w.branch, 8)}</span>${mixed ? `<span class="repo">${esc(w.repo)}</span>` : ''}${v.words ? word(w.state) : `<span class="num age">${w.age}</span>`}</div>`;
    const head = (label, n, extra = '') => `<div class="h">${extra}<span>${esc(label)}</span><span class="num">${n}</span></div>`;
    const pinned = all.filter((w) => w.pinned && !needs.includes(w));
    const busy = working.filter((w) => !pinned.includes(w));
    const placed = [...needs, ...pinned, ...busy];
    const group = (label, list, options) => head(label, list.length) + list.map((w) => row(w, { mixed: true, ...options })).join('');
    const [list, bell, archive, settings] = windowIcons[v.icons];
    const count = (state) => `<button aria-pressed="false" title="Show only: ${MOCK.states[state]}">${v.words ? esc(MOCK.states[state]) : v.icons === 'tiles' ? tile(state) : v.mark(state)}<span class="num">${inState(state).length}</span></button>`;
    const detail = byId('w04');
    return `<nav class="side" aria-label="Worktrees"><div class="top">${UI.lights()}${button(list, 'Worktrees (⌃⌘S)', 'tool on')}${button(bell, 'Notifications (⌥⌘N)')}${button(archive, 'Archived worktrees')}${button(settings, 'Settings (⌘,)')}<span class="spacer"></span>${button(chevron('M10 3.5L5.5 8l4.5 4.5'), 'Back (⌃⌘←)')}${button(chevron('M6 3.5L10.5 8 6 12.5'), 'Forward (⌃⌘→)')}</div>
      <div class="find"><button title="Go to worktree (⌘P)">${svg('M7 2.8a4.2 4.2 0 100 8.4 4.2 4.2 0 000-8.4zM10.2 10.2l3.3 3.3')}<span>Go to worktree</span><span class="spacer"></span><span class="num">⌘P</span></button>${button(svg('M8 3v10M3 8h10'), 'New Worktree (⌘N)')}</div>
      <div class="counts" role="group" aria-label="Show only"><button aria-pressed="true" title="Show all">All<span class="num">${all.length}</span></button>${['waiting', 'failed', 'working', 'unread'].map(count).join('')}</div>
      <div class="list">${group('Needs you', needs)}${group('Pinned', pinned)}${group('Working', busy, { dim: true })}${MOCK.repositories.map((r) => { const own = all.filter((w) => w.repo === r.id && !placed.includes(w)); return head(r.name, own.length, stripe(r)) + own.map((w) => row(w)).join(''); }).join('')}</div>
      <div class="detail"><div>${v.mark(detail.state, detail.agent)}<b>${mid(detail.branch, 14)}</b>${v.words ? word(detail.state) : ''}</div><div class="sub second">${esc(agentName(detail))}: ${esc(detail.note)}</div><div class="num">${lines(detail)}${pr(detail)}<span class="second">${checks(detail)}</span></div></div></nav>`;
  };
  // Without one agent to name, the drawing of the state stands alone.
  const tile = (state) => slot(state, `<span class="ag s-${state}">Ag</span>`);

  const toolbar = (v) => {
    const said = v.icons === 'tiles' ? `${agentName(sel)} needs you` : MOCK.states[sel.state];
    const some = (state) => (v.words ? '' : v.icons === 'tiles' ? tile(state) : v.mark(state));
    return `<header class="bar"><button class="ident" title="${esc(sel.branch)}: copy, rename, reveal">${stripe(repoOf(sel))}<span class="second">${esc(sel.repo)} /</span><b>${mid(sel.branch, 14)}</b></button>
      <button class="ask" title="Go to the question">${v.mark(sel.state, sel.agent)}<span class="word">${esc(said)}</span><span class="num second">${sel.age}</span><span class="say">${esc(sel.note)}</span></button><span class="spacer"></span>
      <button class="chip" title="Open pull request (⌃⌘G)">${lines(sel)}${pr(sel)}</button>
      <button class="chip second" title="Next agent that needs you (⇧⌘U)">${v.words ? `<span>${needs.length} need you</span>` : `${some('waiting')}<span class="num">${inState('waiting').length}</span>${some('failed')}<span class="num">${inState('failed').length}</span>`}</button>
      ${button(svg('M5 3l8 5-8 5z'), 'Run (⌘R)')}${button(svg('M2 3.5h12v9H2zM10 3.5v9'), 'Files (⌥⌘F)')}</header>`;
  };

  const pane = (v, tabs, which, focus) => `<section class="pane ${focus ? 'focus' : ''}"><div class="tabs" role="tablist">${tabs.map((t, i) => `<div class="tab" role="tab" aria-selected="${!!t.selected}" tabindex="0" title="${esc(`${t.title}, tab ${i + 1}, ${MOCK.states[t.state].toLowerCase()}`)}">${v.mark(t.state, t.agent)}<span class="num">${i + 1}</span><span>${esc(t.title)}</span>${v.words && t.state !== 'idle' ? word(t.state) : ''}</div>`).join('')}${button(svg('M8 3v10M3 8h10'), 'New Tab (⌘T)')}</div>${UI.terminal(MOCK.terminal[which])}</section>`;
  const render = (v, i) => `<div class="mac mw v${i + 1}"><div class="win">${sidebar(v)}<div class="main">${toolbar(v)}<div class="panes">${pane(v, MOCK.tabs, 'agent', true)}<div class="column">${pane(v, [{ title: 'npm run dev', state: 'working', selected: true }], 'server')}${pane(v, [{ title: 'npm test', state: 'failed', selected: true }], 'tests')}</div></div></div></div></div>`;

  const strip = (v, i) => {
    const order = ['waiting', 'failed', 'working', 'unread', 'idle', 'creating', 'archiving', 'missing'];
    return `<div class="mac mw strip v${i + 1}">${order.map((s) => `<div><span class="big">${v.words && s === 'idle' ? '<span class="second">none</span>' : v.mark(s, 'claude')}</span><span>${MOCK.states[s]}</span></div>`).join('')}<div class="gap"></div>${windowIcons[v.icons].map((icon, k) => `<div><span class="big">${icon}</span><span>${['Worktrees', 'Notifications', 'Archive', 'Settings'][k]}</span></div>`).join('')}</div>`;
  };

  /* ---------- The page ---------- */
  const [w, h] = [1440, 900];
  const host = document.getElementById('main-window');
  const tag = (i) => (i === pick ? '<span class="pick">Recommended</span>' : '');
  const stage = (v, i, attributes = '') => `<div class="stage"><div class="frame" ${attributes} style="width:${w}px;height:${h}px"><div data-drawing="v${i + 1}" style="height:100%">${render(v, i)}</div></div></div>`;
  host.innerHTML = `<nav class="bar jump" aria-label="Variants">${variants.map((v, i) => `<a href="#v${i + 1}">${i + 1} ${esc(v.name)}</a>`).join('')}<span class="grow"></span><button class="mac mac-button" data-theme-switch></button></nav>
    <main class="review"><section><h2>Main window, five variants</h2><div class="choices">${variants.map((v, i) => `<article id="v${i + 1}"><header><h3>${i + 1}</h3><span class="muted">${esc(v.name)}</span>${tag(i)}</header>
      <div class="backdrop">${stage(v, i, 'inert')}<button class="enlarge" data-open="${i}" aria-label="Variant ${i + 1}: open at full size" title="Open at full size"></button></div>
      <p><b>Idea</b> ${esc(v.idea)}</p><p><b>Cost</b> ${esc(v.cost)}</p>${strip(v, i)}</article>`).join('')}</div></section></main>
    <dialog class="full"><div class="bar"><h1></h1><span class="tag"></span><span class="grow"></span><span class="muted">1 to 5 or ←→: variant &nbsp; Esc: close</span>
      <div class="mac mac-segmented">${variants.map((v, i) => `<button data-open="${i}">${i + 1}</button>`).join('')}</div>
      <button class="mac mac-button" data-theme-switch></button><button class="mac mac-button" data-close>Close</button></div><div class="hold" tabindex="-1" autofocus></div></dialog>`;

  const dialog = host.querySelector('dialog');
  const nav = host.querySelector('.jump');
  const grid = host.querySelector('.choices');
  const scaleTo = (el, scale) => { el.style.width = `${w * scale}px`; el.style.height = `${h * scale}px`; el.firstElementChild.style.transform = `scale(${scale})`; };
  const layout = () => {
    document.documentElement.style.setProperty('--nav', `${nav.offsetHeight}px`);
    const fit = (n) => ((grid.parentElement.clientWidth - 32 - (n - 1) * 12) / n - 16) / w;
    const columns = fit(2) >= 0.65 ? 2 : 1;
    const scale = Math.min(1, fit(columns), Math.max(0.8, (innerHeight - nav.offsetHeight - 140) / h));
    grid.style.gridTemplateColumns = `repeat(${columns}, ${w * scale + 16}px)`;
    grid.querySelectorAll('.stage').forEach((el) => scaleTo(el, scale));
  };
  let shown = 0;
  const show = (i) => {
    shown = i;
    dialog.querySelector('h1').textContent = `${i + 1} ${variants[i].name}`;
    dialog.querySelector('.tag').innerHTML = tag(i);
    dialog.querySelector('.hold').innerHTML = stage(variants[i], i);
    scaleTo(dialog.querySelector('.stage'), 1);
    dialog.querySelectorAll('[data-open]').forEach((b) => b.setAttribute('aria-pressed', Number(b.dataset.open) === i));
    if (!dialog.open) dialog.showModal();
    dialog.scrollTo(0, 0);
  };
  host.addEventListener('click', (e) => {
    const b = e.target.closest('button');
    if (b?.dataset.open) show(Number(b.dataset.open));
    if (b && 'close' in b.dataset) dialog.close();
  });
  document.addEventListener('keydown', (e) => {
    if (!dialog.open || e.metaKey || e.ctrlKey || e.altKey) return;
    const step = { ArrowLeft: variants.length - 1, ArrowRight: 1 }[e.key];
    if (step) show((shown + step) % variants.length);
    else if (variants[Number(e.key) - 1]) show(Number(e.key) - 1);
    else return;
    e.preventDefault();
  });
  addEventListener('resize', layout);
  layout();
})();
