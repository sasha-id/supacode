// Five variants of the main window. Same content and layout; the marks, the selection, the active tab, the
// question in the toolbar and the way many repositories are grouped differ. Needs nothing in the address.
(() => {
  const { esc } = UI;
  const { all, repositories, byId } = BIG;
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
    { name: 'Outlines', icons: 'line', mark: (state) => slot(state, svg(outline[state])),
      idea: 'Thin outlined icons. Agents that need you, pinned and working ones come first, then your repositories in your order.',
      cost: 'The longest list of the five. A worktree changes place when its agent starts or stops.',
      group: 'By state first, then by repository. “Needs you” stays as one line at the top while you scroll; click it to go back.' },
    { name: 'Small marks', icons: 'solid', needs: 'fixed', fold: true, mark: (state) => slot(state, svg(solid[state])),
      idea: 'Tiny solid shapes. Agents that need you never scroll away; in each repository the idle worktrees fold into one line.',
      cost: 'You have to learn the shapes, and an idle worktree is one click further away.',
      group: 'By repository, active worktrees first. The large one shows its 10 active worktrees and “10 idle”; the other four are pinned, waiting or failed.' },
    { name: 'Words', icons: 'plain', needs: 'fixed', bundle: true, words: true, mark: edge,
      idea: 'No status icons: a thin bar at the edge and the state in words. Repositories with one worktree share one group at the end.',
      cost: 'No longer your own repository order. The state takes the place of the age, which moves to the tooltip.',
      group: 'Large repositories first, then “One worktree” with all the small ones.' },
    { name: 'Agents', icons: 'tiles', needs: 'fixed', accordion: true,
      mark: (state, agent) => slot(state, `<span class="ag s-${state}">${other[state] || letters[agent] || '$'}</span>`),
      idea: 'Two letters name the agent. Boxed: needs you. Dashed box: failed. Underlined: finished. One repository is open at a time.',
      cost: 'You cannot see two repositories side by side in the list, and the letters take longest to learn.',
      group: 'Every repository is one line; opening one closes the other. The shortest list.' },
    { name: 'Terminal characters', icons: 'square', needs: 'place', tree: true, mark: (state) => slot(state, `<span class="ch">${esc(characters[state])}</span>`),
      idea: 'Characters a terminal could print. Inside a repository, worktrees are grouped by the start of their name, so the rows show only what differs.',
      cost: 'Agents that need you stay in their place, so you jump to them with the top line, a mark on the scroll line or the keyboard.',
      group: 'By repository, then bugfix, chore, docs, feature. Nothing ever changes place.' },
  ];
  const pick = 1;

  // One meaning everywhere: “needs you” is an agent that waits; failed ones are counted on their own.
  const isNeed = (w) => w.state === 'waiting' || w.state === 'failed';
  const isBusy = (w) => ['working', 'creating', 'archiving'].includes(w.state);
  const minutes = (w) => { const n = parseInt(w.age, 10) || 0; return n * ({ h: 60, d: 1440 }[w.age.slice(-1)] || 1); };
  const isIn = (w, state) => (state === 'working' ? isBusy(w) : w.state === state);
  const inState = (state) => all.filter((w) => isIn(w, state)).sort((a, b) => minutes(b) - minutes(a));
  const needs = [...inState('waiting'), ...inState('failed')];
  const agentName = (w) => MOCK.agents[w.agent] || '';
  const newState = (v) => ({ open: new Set(repositories.filter((r) => (v.accordion ? r.id === 'atlas-web' : !r.closed)).map((r) => r.id)), idle: new Set(), only: null, query: '', selected: BIG.selected, hovered: BIG.hovered });

  const button = (html, label, cls = 'tool', attrs = '') => `<button class="${cls}" title="${esc(label)}" aria-label="${esc(label)}" ${attrs}>${html}</button>`;
  const lines = (w) => (w.added || w.removed ? `<span class="num"><span class="plus">+${w.added}</span> <span class="minus">−${w.removed}</span></span>` : '');
  const pr = (w) => (w.pr ? `<span class="num second">#${w.pr.number}</span>` : '');
  const stripe = (id) => `<i class="stripe" style="background:var(--m-${repositories.find((r) => r.id === id).color})"></i>`;
  const chevron = (open) => svg(open ? 'M4.5 6.5L8 10l3.5-3.5' : 'M6.5 4.5L10 8l-3.5 3.5');
  // Where space is short the prefix becomes one letter, then the middle is cut; what differs from its neighbours stays.
  const name = (w, { bare = false } = {}) => `<span class="name">${bare || !w.prefix ? '' : `<span class="pre">${esc(w.prefix)}</span>`}<span class="mid"><span>${esc(w.rest.slice(0, w.rest.length - w.tail))}</span><span>${esc(w.rest.slice(w.rest.length - w.tail))}</span></span></span>`;
  const pen = document.createElement('canvas').getContext('2d');
  const shorten = (root) => {
    const tight = [...root.querySelectorAll('.name > .mid')].filter((el) => el.firstElementChild.scrollWidth > el.firstElementChild.clientWidth);
    const jobs = tight.map((el) => {
      const [head, tail] = el.children; const pre = el.previousElementSibling;
      pen.font = getComputedStyle(el).font;
      const width = (text) => pen.measureText(text).width;
      const short = pre ? `${pre.textContent[0]}/` : '';
      const room = el.parentElement.clientWidth - tail.offsetWidth - width(short) - 2;
      let text = head.textContent;
      if (width(text) > room) {
        let end = text.length;
        while (end > 1 && width(`${text.slice(0, end)}…`) > room) end -= 1;
        const word = text.lastIndexOf('-', end);
        text = `${text.slice(0, word > end / 2 ? word : end)}…`;
      }
      return () => { if (pre) pre.textContent = short; head.textContent = text; head.style.overflow = 'visible'; };
    });
    jobs.forEach((write) => write());
  };
  // Without one agent to name, the drawing of the state stands alone.
  const tile = (state) => slot(state, `<span class="ag s-${state}">Ag</span>`);
  const some = (v, state) => (v.icons === 'tiles' ? tile(state) : v.mark(state));

  /* ---------- The list ---------- */
  const listing = (v, st) => {
    const filtered = Boolean(st.query || st.only);
    const words = st.query.toLowerCase().split(/\s+/).filter(Boolean);
    const match = (w) => (!st.only || isIn(w, st.only)) && words.every((q) => w.id.toLowerCase().includes(q));
    const row = (w, { mixed = false, single = false, nested = false, bare = false, dim = false } = {}) => `<div class="r ${dim ? 'dim' : ''} ${w.id === st.hovered ? 'hover' : ''} ${isNeed(w) ? 'need' : ''} ${single ? 'single' : ''} ${nested ? 'nested' : ''}" role="option" aria-selected="${w.id === st.selected}" data-w="${esc(w.id)}" title="${esc(`${w.branch}\n${w.repo}\n${MOCK.states[w.state]}, ${w.age}`)}">${v.mark(w.state, w.agent)}${single ? `<span class="name">${stripe(w.repo)}<span class="own">${esc(w.repo)}</span><span class="at">${esc(w.branch)}</span></span>` : name(w, { bare })}${mixed ? `<span class="repo">${esc(w.repo)}</span>` : ''}${v.words ? word(w.state) : `<span class="num age">${w.age}</span>`}</div>`;
    const head = (label, n, { extra = '', attrs = '', end = '', cls = '' } = {}) => `<div class="h ${cls}" ${attrs}>${extra}<span class="label">${esc(label)}</span><span class="num">${n}</span>${end}</div>`;
    const section = (id, html) => `<section data-g="${esc(id)}">${html}</section>`;
    const summary = (list) => `<span class="sum">${['waiting', 'failed', 'working', 'unread'].map((s) => [s, list.filter((w) => isIn(w, s)).length]).filter(([, n]) => n).map(([s, n]) => (v.words ? `<span>${n} ${MOCK.states[s].toLowerCase()}</span>` : `${some(v, s)}<span class="num">${n}</span>`)).join('')}</span>`;

    const waiting = inState('waiting').filter(match); const failed = inState('failed').filter(match);
    const jump = `<span class="sum second"><span class="num">⇧⌘U</span></span>`;
    let fixed = ''; let body = '';
    const placed = new Set();
    const place = (list) => { list.forEach((w) => placed.add(w)); return list; };
    if (v.needs === 'fixed') {
      const block = (label, list, end) => (list.length ? head(label, list.length, { end }) + place(list).map((w) => row(w, { mixed: true })).join('') : '');
      const html = block('Needs you', waiting, jump) + block('Failed', failed);
      if (html) fixed = `<div class="fixed">${html}</div>`;
    } else if (v.needs === 'place') {
      if (waiting.length || failed.length) fixed = `<div class="fixed">${head('Needs you', waiting.length, { extra: v.mark('waiting'), end: `<span class="also">${v.mark('failed')}<span>Failed</span><span class="num">${failed.length}</span></span><span class="sum second">next <span class="num">⇧⌘U</span></span>`, attrs: 'data-next role="button" title="Next agent that needs you (⇧⌘U)"' })}</div>`;
    } else if (waiting.length) {
      body += head('Needs you', waiting.length, { cls: 'stay', end: jump, attrs: 'data-top role="button" title="Go to the agents that need you"' }) + place(waiting).map((w) => row(w, { mixed: true })).join('');
    }
    const mixed = (label, list, options) => (list.length ? section(label, head(label, list.length) + place(list).map((w) => row(w, { mixed: true, ...options })).join('')) : '');
    // A group by state holds every worktree in that state, pinned or not, so its number equals the filter's.
    if (!v.needs) body += mixed('Failed', failed);
    const busy = all.filter((w) => isBusy(w) && match(w));
    body += mixed('Pinned', all.filter((w) => w.pinned && match(w) && !placed.has(w) && (v.needs || !isBusy(w))));
    if (!v.needs) body += mixed('Working', busy, { dim: true });

    if (body && !filtered) body += '<hr class="cut">';
    const single = [];
    repositories.forEach((r) => {
      const own = r.worktrees.filter((w) => match(w) && !placed.has(w));
      if (!own.length) return;
      if (r.worktrees.length === 1) { const html = row(own[0], { single: true }); if (v.bundle) single.push(html); else body += html; return; }
      const open = filtered || st.open.has(r.id);
      let html = head(r.id, r.worktrees.length, { extra: `${chevron(open)}${stripe(r.id)}`, cls: 'repo-head', end: open ? '' : summary(own), attrs: `data-repo="${esc(r.id)}" role="button" aria-expanded="${open}" title="${open ? 'Close' : 'Open'} ${esc(r.id)}"` });
      if (open && v.tree) {
        const groups = new Map();
        own.forEach((w) => groups.set(w.prefix, [...(groups.get(w.prefix) || []), w]));
        html += [...groups].map(([prefix, list]) => (prefix ? `<div class="twig"><span>${esc(prefix)}</span><span class="num">${list.length}</span></div>` : '') + list.map((w) => row(w, { bare: true, nested: true })).join('')).join('');
      } else if (open && v.fold && !filtered) {
        const rank = (w) => (isBusy(w) ? 0 : w.state === 'idle' ? 2 : 1);
        const active = own.filter((w) => w.state !== 'idle').sort((a, b) => rank(a) - rank(b));
        const idle = own.filter((w) => w.state === 'idle');
        const all_ = st.idle.has(r.id);
        html += active.map((w) => row(w, { nested: true })).join('') + (idle.length ? `<div class="r nested folded" data-idle="${esc(r.id)}" role="button" aria-expanded="${all_}" title="${all_ ? 'Hide' : 'Show'} the idle worktrees"><span class="st">${chevron(all_)}</span><span class="name">${idle.length} idle</span></div>${all_ ? idle.map((w) => row(w, { nested: true })).join('') : ''}` : '');
      } else if (open) html += own.map((w) => row(w, { nested: true })).join('');
      body += section(r.id, html);
    });
    if (single.length) body += section('single', head('One worktree', single.length) + single.join(''));
    return `${fixed}${scroller(body || '<p class="none">No worktree matches.</p>', 'role="listbox" aria-label="Worktrees"')}`;
  };

  /* ---------- The scroll line: a real scroll area below, the system's scroller hidden, our own line on top ---------- */
  const scroller = (html, attrs = '') => `<div class="sc"><div class="scroll" tabindex="0" ${attrs}>${html}</div><div class="track" aria-hidden="true"><i class="thumb"></i></div></div>`;
  const bind = (root) => root.querySelectorAll('.sc').forEach((sc) => {
    const area = sc.querySelector('.scroll'); const track = sc.querySelector('.track'); const thumb = sc.querySelector('.thumb');
    const ratio = () => track.clientHeight / area.scrollHeight;
    const update = () => {
      track.hidden = area.scrollHeight <= area.clientHeight + 1;
      if (track.hidden) return;
      const height = Math.max(28, area.clientHeight * ratio());
      const travel = (track.clientHeight - height) / (area.scrollHeight - area.clientHeight);
      thumb.style.height = `${height}px`; thumb.style.top = `${area.scrollTop * travel}px`;
      track.querySelectorAll('.tick').forEach((tick) => {
        const y = Number(tick.dataset.y);
        tick.hidden = y > area.scrollTop - 22 && y < area.scrollTop + area.clientHeight;
      });
    };
    track.querySelectorAll('.tick').forEach((tick) => tick.remove());
    area.querySelectorAll('.need').forEach((el) => { const tick = document.createElement('i'); tick.className = 'tick'; tick.dataset.y = el.offsetTop; tick.style.top = `${(el.offsetTop + 9) * ratio()}px`; track.append(tick); });
    area.onscroll = update;
    let grip = null;
    track.onpointerdown = (e) => {
      const box = thumb.getBoundingClientRect();
      if (e.clientY < box.top || e.clientY > box.bottom) area.scrollTop = (e.clientY - track.getBoundingClientRect().top) / ratio() - area.clientHeight / 2;
      grip = { y: e.clientY, top: area.scrollTop };
      track.setPointerCapture(e.pointerId); track.classList.add('wide'); e.preventDefault();
    };
    track.onpointermove = (e) => { if (grip) area.scrollTop = grip.top + ((e.clientY - grip.y) * (area.scrollHeight - area.clientHeight)) / (track.clientHeight - thumb.offsetHeight); };
    track.onpointerup = track.onpointercancel = () => { grip = null; track.classList.remove('wide'); };
    update();
  });

  /* ---------- The window ---------- */
  const detail = (v, w) => `<div>${v.mark(w.state, w.agent)}<b>${name(w)}</b>${v.words ? word(w.state) : ''}</div><div class="sub second">${esc([agentName(w), agentName(w) ? MOCK.states[w.state].toLowerCase() : MOCK.states[w.state], w.age === 'now' ? '' : w.age].filter(Boolean).join(', '))}</div><div class="num"><span class="second">${esc(w.repo)}</span>${lines(w)}${pr(w)}</div>`;
  const counts = (v, st) => `<button aria-pressed="${!st.only}" data-only="" title="Show all">All<span class="num">${all.length}</span></button>${['waiting', 'failed', 'working', 'unread'].map((s) => `<button aria-pressed="${st.only === s}" data-only="${s}" title="Show only: ${MOCK.states[s]}">${v.words ? esc(MOCK.states[s]) : some(v, s)}<span class="num">${inState(s).length}</span></button>`).join('')}`;
  const sidebar = (v, st) => {
    const [list, bell, archive, settings] = windowIcons[v.icons];
    return `<nav class="side" aria-label="Worktrees"><div class="top">${UI.lights()}${button(list, 'Worktrees (⌃⌘S)', 'tool on')}${button(bell, 'Notifications (⌥⌘N)')}${button(archive, 'Archived worktrees')}${button(settings, 'Settings (⌘,)')}<span class="spacer"></span>${button(svg('M10 3.5L5.5 8l4.5 4.5'), 'Back (⌃⌘←)')}${button(svg('M6 3.5L10.5 8 6 12.5'), 'Forward (⌃⌘→)')}</div>
      <div class="find"><label title="Narrow the list (⌘P)">${svg('M7 2.8a4.2 4.2 0 100 8.4 4.2 4.2 0 000-8.4zM10.2 10.2l3.3 3.3')}<input type="text" placeholder="Go to worktree" aria-label="Go to worktree" value="${esc(st.query)}"><span class="num">⌘P</span></label>${button(svg('M8 3v10M3 8h10'), 'New Worktree (⌘N)')}</div>
      <div class="counts" role="group" aria-label="Show only">${counts(v, st)}</div><div class="list">${listing(v, st)}</div><div class="detail">${detail(v, byId(st.hovered || st.selected))}</div></nav>`;
  };
  const ask = (v, w, text) => {
    const said = v.icons === 'tiles' && w.agent && isNeed(w) ? `${agentName(w)} ${w.state === 'waiting' ? 'needs you' : 'failed'}` : MOCK.states[w.state];
    return `<button class="ask s-${w.state}" title="Go to the agent">${v.mark(w.state, w.agent)}<span class="word">${esc(said)}</span><span class="num second">${w.age}</span>${text ? `<span class="say">${esc(text)}</span>` : ''}</button>`;
  };
  const toolbar = (v, st) => {
    const w = byId(st.selected);
    return `<button class="ident" title="${esc(w.branch)}: copy, rename, reveal">${stripe(w.repo)}<span class="second">${esc(w.repo)} /</span><b>${name(w)}</b></button>
      ${ask(v, w, w.state === 'waiting' ? w.note : '')}<span class="spacer"></span>
      <button class="chip" title="Open pull request (⌃⌘G)">${lines(w)}${pr(w)}</button>
      <button class="chip second" data-next title="Next agent that needs you (⇧⌘U)">${v.words ? `<span>${inState('waiting').length} need you, ${inState('failed').length} failed</span>` : `${some(v, 'waiting')}<span class="num">${inState('waiting').length}</span>${some(v, 'failed')}<span class="num">${inState('failed').length}</span>`}</button>
      ${button(svg('M5 3l8 5-8 5z'), 'Run (⌘R)')}${button(svg('M2 3.5h12v9H2zM10 3.5v9'), 'Files (⌥⌘F)')}`;
  };
  const pane = (v, tabs, text, focus) => `<section class="pane ${focus ? 'focus' : ''}"><div class="tabs" role="tablist">${tabs.map((t, i) => `<div class="tab" role="tab" aria-selected="${!!t.selected}" tabindex="0" title="${esc(`${t.title}, tab ${i + 1}, ${MOCK.states[t.state].toLowerCase()}`)}">${v.mark(t.state, t.agent)}<span class="num">${i + 1}</span><span>${esc(t.title)}</span>${v.words && t.state !== 'idle' ? word(t.state) : ''}</div>`).join('')}${button(svg('M8 3v10M3 8h10'), 'New Tab (⌘T)')}</div>${scroller(UI.terminal(text), 'aria-label="Terminal"')}</section>`;
  const render = (v, i, st) => `<div class="mac mw v${i + 1}"><div class="win">${sidebar(v, st)}<div class="main"><header class="bar">${toolbar(v, st)}</header><div class="panes">${pane(v, MOCK.tabs, [...BIG.history, ...MOCK.terminal.agent], true)}<div class="column">${pane(v, [{ title: 'npm run dev', state: 'working', selected: true }], MOCK.terminal.server)}${pane(v, [{ title: 'npm test', state: 'failed', selected: true }], MOCK.terminal.tests)}</div></div></div></div></div>`;

  // Terminals start at their end; the list starts at the top or inside the repository with 24 worktrees.
  const settle = (root, deep) => {
    shorten(root);
    bind(root);
    root.querySelectorAll('.pane .scroll').forEach((el) => { el.scrollTop = el.scrollHeight; });
    if (deep) {
      const area = root.querySelector('.list .scroll');
      const first = area.querySelector('[data-g="atlas-web"] .r');
      area.scrollTop = first.offsetTop + 22 * (root.querySelector('.v2') ? 1 : 4);
      root.querySelector('.list .track').classList.add('wide');
    }
  };

  const strip = (v, i) => {
    const order = ['waiting', 'failed', 'working', 'unread', 'idle', 'creating', 'archiving', 'missing'];
    return `<div class="mac mw strip v${i + 1}">${order.map((s) => `<div><span class="big">${v.words && s === 'idle' ? '<span class="second">none</span>' : v.mark(s, 'claude')}</span><span>${MOCK.states[s]}</span></div>`).join('')}<div class="gap"></div>${windowIcons[v.icons].map((icon, k) => `<div><span class="big">${icon}</span><span>${['Worktrees', 'Notifications', 'Archive', 'Settings'][k]}</span></div>`).join('')}</div>`;
  };

  /* ---------- The page ---------- */
  const [w, h] = [1440, 900];
  const host = document.getElementById('main-window');
  const tag = (i) => (i === pick ? '<span class="pick">Chosen</span>' : '');
  const stage = (v, i, st, attributes = '') => `<div class="stage"><div class="frame" ${attributes} style="width:${w}px;height:${h}px"><div data-drawing="v${i + 1}" style="height:100%">${render(v, i, st)}</div></div></div>`;
  const drawing = (v, i, pos, caption) => `<figure><figcaption>${caption}</figcaption><div class="backdrop">${stage(v, i, newState(v), 'inert')}<button class="enlarge" data-open="${i}" data-pos="${pos}" aria-label="Variant ${i + 1}, ${caption}: open at full size" title="Open at full size"></button></div></figure>`;
  host.innerHTML = `<nav class="bar jump" aria-label="Variants">${variants.map((v, i) => `<a href="#v${i + 1}">${i + 1} ${esc(v.name)}</a>`).join('')}<span class="grow"></span><button class="mac mac-button" data-theme-switch></button></nav>
    <main class="review"><section><h2>Main window, five variants</h2>
      <div class="intro"><p>Open one at full size to try it: scroll, drag the scroll line, open and close repositories, type in the search field, use the up and down keys.</p>
      <p><b>Scroll line, the same in all five</b> Three points wide, on top of the content, eight when the pointer is near. Small orange marks show agents that need you above or below.</p>
      <p><b>Cost</b> macOS cannot draw its own scroller this thin while your setting is “always”. The list keeps the system’s scrolling, keyboard and VoiceOver; only the system’s scroller is hidden and our own line drawn over it. That line is one new part, used by sidebar, terminals and long lists.</p></div>
      <div class="choices">${variants.map((v, i) => `<article id="v${i + 1}"><header><h3>${i + 1}</h3><span class="muted">${esc(v.name)}</span>${tag(i)}</header>
      <div class="pair">${drawing(v, i, 'top', 'At the top')}${drawing(v, i, 'deep', 'Scrolled into the repository with 24 worktrees')}</div>
      <p><b>Idea</b> ${esc(v.idea)}</p><p><b>Groups</b> ${esc(v.group)}</p><p><b>Cost</b> ${esc(v.cost)}</p><div class="mac mw line v${i + 1}" inert>${ask(v, byId(BIG.selected), '')}<span class="second">The toolbar line without the question, for agents that do not report it</span></div>${strip(v, i)}</article>`).join('')}</div></section></main>
    <dialog class="full"><div class="bar"><h1></h1><span class="tag"></span><span class="grow"></span><span class="muted">1 to 5 or ←→: variant &nbsp; ↑↓: worktree &nbsp; Esc: close</span>
      <div class="mac mac-segmented">${variants.map((v, i) => `<button data-open="${i}">${i + 1}</button>`).join('')}</div>
      <button class="mac mac-button" data-theme-switch></button><button class="mac mac-button" data-close>Close</button></div><div class="hold" tabindex="-1" autofocus></div></dialog>`;

  const dialog = host.querySelector('dialog');
  const hold = dialog.querySelector('.hold');
  const nav = host.querySelector('.jump');
  const grid = host.querySelector('.choices');
  const scaleTo = (el, scale, width = w) => { el.style.width = `${width * scale}px`; el.style.height = `${h * scale}px`; el.firstElementChild.style.transform = `scale(${scale})`; };
  // The second drawing shows the whole window where there is room, otherwise only the sidebar, which is all that changes.
  const layout = () => {
    document.documentElement.style.setProperty('--nav', `${nav.offsetHeight}px`);
    const room = grid.clientWidth - 44;
    const second = room / (2 * w) >= 0.95 ? w : 352;
    const scale = Math.min(1, room / (w + second));
    grid.querySelectorAll('.pair').forEach((pair) => { const [a, b] = pair.querySelectorAll('.stage'); scaleTo(a, scale); scaleTo(b, scale, second); });
  };

  /* ---------- Trying one at full size ---------- */
  let shown = 0; let pos = 'top'; let st = newState(variants[0]);
  const part = (selector) => hold.querySelector(selector);
  const refresh = () => {
    const top = part('.list .scroll').scrollTop;
    const v = variants[shown];
    part('.list').innerHTML = listing(v, st);
    part('.list .scroll').scrollTop = top;
    part('.counts').innerHTML = counts(v, st);
    part('.mw .bar').innerHTML = toolbar(v, st);
    part('.detail').innerHTML = detail(v, byId(st.hovered || st.selected));
    shorten(hold);
    bind(part('.list'));
  };
  const reveal = () => part('.r[aria-selected=true]')?.scrollIntoView({ block: 'nearest' });
  const select = (id) => { st.selected = id; st.hovered = null; refresh(); reveal(); };
  const next = () => {
    const at = needs.findIndex((x) => x.id === st.selected);
    const to = needs[(at + 1) % needs.length];
    st.open.add(to.repo); st.query = ''; st.only = null; part('.find input').value = ''; select(to.id);
  };
  const show = (i) => {
    shown = i; st = newState(variants[i]);
    dialog.querySelector('h1').textContent = `${i + 1} ${variants[i].name}`;
    dialog.querySelector('.tag').innerHTML = tag(i);
    hold.innerHTML = stage(variants[i], i, st);
    scaleTo(hold.querySelector('.stage'), 1);
    dialog.querySelectorAll('.mac-segmented [data-open]').forEach((b) => b.setAttribute('aria-pressed', Number(b.dataset.open) === i));
    if (!dialog.open) dialog.showModal();
    dialog.scrollTo(0, 0);
    settle(hold, pos === 'deep');
    part('.list .track').classList.remove('wide');
  };
  host.addEventListener('click', (e) => {
    const b = e.target.closest('button');
    if (b?.dataset.open) { if (b.dataset.pos) pos = b.dataset.pos; show(Number(b.dataset.open)); return; }
    if (b && 'close' in b.dataset) { dialog.close(); return; }
    if (!hold.contains(e.target)) return;
    const hit = (key) => e.target.closest(`[data-${key}]`);
    const toggle = (set, id) => { if (set.has(id)) set.delete(id); else set.add(id); };
    if (hit('w')) select(hit('w').dataset.w);
    else if (hit('repo')) {
      const id = hit('repo').dataset.repo; const open = st.open.has(id);
      if (variants[shown].accordion && !open) repositories.forEach((r) => { if (r.worktrees.length > 1) st.open.delete(r.id); });
      toggle(st.open, id); refresh();
      if (!open) part(`[data-repo="${id}"]`).scrollIntoView({ block: 'nearest' });
    } else if (hit('idle')) { toggle(st.idle, hit('idle').dataset.idle); refresh(); }
    else if (hit('only')) { st.only = hit('only').dataset.only || null; refresh(); }
    else if (hit('next')) next();
    else if (hit('top')) part('.list .scroll').scrollTop = 0;
  });
  hold.addEventListener('mouseover', (e) => {
    const row = e.target.closest('.r[data-w]');
    if (!row || row.dataset.w === st.hovered) return;
    st.hovered = row.dataset.w;
    hold.querySelectorAll('.r.hover').forEach((el) => el.classList.remove('hover'));
    part('.detail').innerHTML = detail(variants[shown], byId(st.hovered));
    shorten(part('.detail'));
  });
  hold.addEventListener('input', (e) => { st.query = e.target.value; refresh(); part('.list .scroll').scrollTop = 0; });
  document.addEventListener('keydown', (e) => {
    if (!dialog.open || e.ctrlKey || e.altKey) return;
    if (e.metaKey) { if (e.shiftKey && e.key.toLowerCase() === 'u') { next(); e.preventDefault(); } return; }
    const typing = e.target.matches('input');
    const step = { ArrowLeft: variants.length - 1, ArrowRight: 1 }[e.key];
    const move = { ArrowUp: -1, ArrowDown: 1 }[e.key];
    const rows = [...hold.querySelectorAll('.r[data-w]')];
    // Esc first clears the search, then closes.
    if (e.key === 'Escape' && st.query) { st.query = ''; part('.find input').value = ''; refresh(); }
    else if (move && rows.length) {
      const at = rows.findIndex((r) => r.dataset.w === st.selected);
      select(rows[at < 0 ? 0 : Math.min(rows.length - 1, Math.max(0, at + move))].dataset.w);
    } else if (typing && e.key === 'Enter' && rows.length) select(rows[0].dataset.w);
    else if (typing) return;
    else if (step) show((shown + step) % variants.length);
    else if (variants[Number(e.key) - 1]) show(Number(e.key) - 1);
    else if (e.key === '/') part('.find input').focus();
    else return;
    e.preventDefault();
  });
  addEventListener('resize', layout);
  layout();
  grid.querySelectorAll('[data-pos]').forEach((b) => settle(b.previousElementSibling, b.dataset.pos === 'deep'));
})();
