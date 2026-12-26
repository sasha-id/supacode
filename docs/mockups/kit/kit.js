// The shared kit. Each part returns HTML; pass text through K.esc. After putting HTML on a page call K.settle(root).
window.K = (() => {
  const { esc } = UI;
  const { all, repositories, byId } = BIG;
  const svg = (d) => `<svg class="icon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d.startsWith('<') ? d : `<path d="${d}"/>`}</svg>`;

  // One 16 x 16 grid, 1.2 line. States first, then everything else.
  const states = {
    waiting: 'M3.5 2.5h9A1.5 1.5 0 0114 4v5a1.5 1.5 0 01-1.5 1.5H8.3L5.5 13v-2.5h-2A1.5 1.5 0 012 9V4a1.5 1.5 0 011.5-1.5zM8 4.7v2.1M8 8.5v.01',
    failed: 'M5.4 2h5.2L14 5.4v5.2L10.6 14H5.4L2 10.6V5.4zM6.2 6.2l3.6 3.6M9.8 6.2L6.2 9.8',
    working: 'M13.5 8A5.5 5.5 0 118 2.5', unread: 'M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM5.6 8.2l1.7 1.7 3.2-3.6',
    creating: 'M2.5 5V2.5H5M11 2.5h2.5V5M13.5 11v2.5H11M5 13.5H2.5V11M8 5.5v5M5.5 8h5', archiving: 'M2.5 5.5h11v7.5h-11zM4 3h8M8 7.5v3.5M6.3 9.5L8 11l1.7-1.5',
    deleting: 'M3 4.5h10M6 4.5V3h4v1.5M4.2 4.5l.6 9h6.4l.6-9', missing: 'M2 12.5v-9h4.2l1.6 1.8H14v7.2zM6.3 7.3l3.4 3.4M9.7 7.3l-3.4 3.4', idle: 'M8 6a2 2 0 100 4 2 2 0 000-4z',
  };
  const icons = {
    list: 'M2.5 4h.01M2.5 8h.01M2.5 12h.01M5.5 4H14M5.5 8H14M5.5 12H14', bell: 'M3.5 11.5h9c-1-1-1.3-2-1.3-4.3C11.2 4.8 10 3.3 8 3.3S4.8 4.8 4.8 7.2c0 2.3-.3 3.3-1.3 4.3zM6.8 13.5h2.4', archive: 'M2 3h12v3H2zM3 6v7h10V6M6.3 8.6h3.4',
    gear: '<circle cx="8" cy="8" r="2.2"/><path d="M8 1.8v2M8 12.2v2M1.8 8h2M12.2 8h2M3.6 3.6L5 5M11 11l1.4 1.4M12.4 3.6L11 5M5 11l-1.4 1.4"/>',
    back: 'M10 3.5L5.5 8l4.5 4.5', forward: 'M6 3.5L10.5 8 6 12.5', down: 'M4.5 6.5L8 10l3.5-3.5', right: 'M6.5 4.5L10 8l-3.5 3.5', up: 'M4.5 9.5L8 6l3.5 3.5', updown: 'M5 6.2L8 3.2l3 3M5 9.8l3 3 3-3',
    search: 'M7 2.8a4.2 4.2 0 100 8.4 4.2 4.2 0 000-8.4zM10.2 10.2l3.3 3.3', plus: 'M8 3v10M3 8h10', close: 'M4.5 4.5l7 7M11.5 4.5l-7 7', check: 'M3.5 8.5l3 3 6-6.5', more: '<path stroke-width="2" d="M3.5 8h.01M8 8h.01M12.5 8h.01"/>', minus: 'M3 8h10',
    run: 'M5 3l8 5-8 5z', stop: 'M4 4h8v8H4z', refresh: 'M13 8a5 5 0 11-1.6-3.7M13 2.5v2.8h-2.8', undo: 'M5.5 3L2.5 6l3 3M2.5 6H10a3.5 3.5 0 010 7H6', filter: 'M2.5 4h11M4.5 8h7M6.5 12h3', sort: 'M5 3v10M2.8 10.8L5 13l2.2-2.2M11 13V3M8.8 5.2L11 3l2.2 2.2',
    files: 'M2 3.5h12v9H2zM10 3.5v9', sidebar: 'M2 3.5h12v9H2zM6 3.5v9', folder: 'M2 12.5v-9h4.2l1.6 1.8H14v7.2z', file: 'M4 2h5l3 3v9H4zM9 2v3h3', diff: 'M4 2h5l3 3v9H4zM8 5.5v4M6 7.5h4M6 11.5h4',
    branch: '<path d="M4.5 5.8v4.4M11.5 5.8c0 3-7 1.6-7 4.4"/><circle cx="4.5" cy="4" r="1.6"/><circle cx="11.5" cy="4" r="1.6"/><circle cx="4.5" cy="12" r="1.6"/>', pull: '<path d="M4.5 5.8v4.4M11.5 10.2V6.5c0-1.6-1-2.5-3-2.5M10 2.4L8.3 4 10 5.7"/><circle cx="4.5" cy="4" r="1.6"/><circle cx="4.5" cy="12" r="1.6"/><circle cx="11.5" cy="12" r="1.6"/>', merge: '<path d="M4.5 5.8v4.4M4.5 6c0 2.5 2 3.5 5.3 3.5"/><circle cx="4.5" cy="4" r="1.6"/><circle cx="4.5" cy="12" r="1.6"/><circle cx="11.5" cy="9.5" r="1.6"/>',
    terminal: 'M2 3h12v10H2zM4.5 6l2 2-2 2M8.5 10h3', splitRight: 'M2 3h12v10H2zM8 3v10', splitDown: 'M2 3h12v10H2zM2 8h12', zoom: 'M9.5 2.5h4v4M6.5 13.5h-4v-4M13.5 2.5L9 7M2.5 13.5L7 9', window: 'M2 3h12v10H2zM2 6h12', detach: 'M6.5 4.5H2.5v9h9V9.5M9 2.5h4.5V7M13.5 2.5L7.5 8.5',
    trash: 'M3 4.5h10M6 4.5V3h4v1.5M4.2 4.5l.6 9h6.4l.6-9', copy: 'M6 6h7.5v7.5H6zM10 6V2.5H2.5V10H6', link: 'M7 9.5a2.5 2.5 0 003.5 0l2-2A2.5 2.5 0 009 4l-.8.8M9 6.5a2.5 2.5 0 00-3.5 0l-2 2A2.5 2.5 0 007 12l.8-.8', edit: 'M3 13l.6-2.6L11 3l2 2-7.4 7.4zM9.5 4.5l2 2', pin: 'M5.5 2.5h5L10 7l2 2.5H4L6 7zM8 9.5v4', eye: '<path d="M1.8 8C3.2 5.5 5.4 4 8 4s4.8 1.5 6.2 4c-1.4 2.5-3.6 4-6.2 4s-4.8-1.5-6.2-4z"/><circle cx="8" cy="8" r="1.8"/>',
    warning: 'M8 2.5l6 10.5H2zM8 6.5v3M8 11.2v.01', info: 'M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM8 7.5V11M8 5.2v.01', question: 'M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM6.3 6.5c0-2.2 3.4-2.2 3.4 0C9.7 8 8 7.9 8 9.3M8 11.3v.01', lock: 'M4 7.5h8v6H4zM5.7 7.5V5.3a2.3 2.3 0 014.6 0v2.2', remote: 'M2.5 3h11v4h-11zM2.5 9h11v4h-11zM5 5h.01M5 11h.01', cloud: 'M4.8 12.5a2.8 2.8 0 01-.3-5.6 3.7 3.7 0 017.1-.4 3 3 0 01-.4 6z', offline: 'M2.5 3h11v4h-11zM2.5 9h11v4h-11zM2 14L14 2',
    agent: '<path d="M3 5.5h10v7H3zM8 5.5V3M6 9v.01M10 9v.01"/><circle cx="8" cy="2.3" r=".7"/>', keyboard: 'M1.5 4h13v8h-13zM5 10h6M4 6.5h.01M6.7 6.5h.01M9.3 6.5h.01M12 6.5h.01', bolt: 'M9 2L4 9h3.5L7 14l5-7H8.5z', tag: 'M2.5 2.5h5L14 9l-5 5-6.5-6.5zM5.2 5.2v.01', clock: 'M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM8 5v3.2l2 1.3', sound: 'M3 6.2v3.6h2.2L8.5 12.5v-9L5.2 6.2zM10.8 6a3 3 0 010 4', mute: 'M3 6.2v3.6h2.2L8.5 12.5v-9L5.2 6.2zM10.8 6.5l3 3M13.8 6.5l-3 3', palette: '<path d="M8 2.5a5.5 5.5 0 100 11c1.2 0 1.2-1 .8-1.7-.5-1 .1-1.8 1.1-1.8h1.6c1.2 0 2-.9 2-2.2C13.5 4.7 11 2.5 8 2.5z"/><path d="M5.2 7.5v.01M7 5.2v.01M10 5.4v.01"/>', external: 'M7 3.5H3v9.5h9.5V9M9.5 2.5h4V6.5M13.5 2.5L8 8', inbox: 'M2 9l2-5.5h8L14 9v3.5H2zM2 9h3.5l1 1.5h3l1-1.5H14', hammer: 'M3 5.5l3-3 4 1.5 1.5 1.5-2 2L8 6M7.5 6.5L2.8 12l1.3 1.3L9 8.3', download: 'M8 2.5V10M5 7.3L8 10.3l3-3M2.5 13.2h11', book: 'M8 4C6.5 3 4.5 2.7 2.5 3v9.5c2-.3 4 0 5.5 1 1.5-1 3.5-1.3 5.5-1V3c-2-.3-4 0-5.5 1zM8 4v9.5',
  };
  const icon = (name) => { if (!icons[name]) throw new Error(`Unknown icon: ${name}`); return svg(icons[name]); };
  const words = { ...MOCK.states, deleting: 'Deleting' };
  const status = (state) => { if (!states[state]) throw new Error(`Unknown state: ${state}`); return `<span class="st s-${state}" role="img" aria-label="${words[state]}" title="${words[state]}">${svg(states[state])}</span>`; };

  /* ---------- Worktrees ---------- */
  const isBusy = (w) => ['working', 'creating', 'archiving', 'deleting'].includes(w.state);
  const isIn = (w, state) => (state === 'working' ? isBusy(w) : w.state === state);
  const minutes = (w) => { const n = parseInt(w.age, 10) || 0; return n * ({ h: 60, d: 1440 }[w.age.slice(-1)] || 1); };
  const inState = (state) => all.filter((w) => isIn(w, state)).sort((a, b) => minutes(b) - minutes(a));
  const agentName = (w) => MOCK.agents[w.agent] || '';
  const stripe = (repo) => `<i class="stripe" style="background:var(--m-${repositories.find((r) => r.id === repo)?.color || 'gray'})"></i>`;
  const lines = (w) => (w.added || w.removed ? `<span class="num"><span class="plus">+${w.added}</span> <span class="minus">−${w.removed}</span></span>` : '');
  const pr = (w) => (w.pr ? `<span class="num second">#${w.pr.number}</span>` : '');
  // Where space is short the prefix becomes one letter, then the middle is cut; what differs from its neighbours stays.
  const name = (w) => `<span class="name" title="${esc(w.branch)}">${w.prefix ? `<span class="pre">${esc(w.prefix)}</span>` : ''}<span class="mid"><span>${esc(w.rest.slice(0, w.rest.length - w.tail))}</span><span>${esc(w.rest.slice(w.rest.length - w.tail))}</span></span></span>`;
  // Any branch name, not only those in the data.
  const branch = (text) => { const slash = text.indexOf('/') + 1; const rest = text.slice(slash); let from = Math.max(0, rest.length - 10); if (from) from = rest.indexOf('-', from) + 1 || from; return name({ branch: text, prefix: text.slice(0, slash), rest, tail: rest.length - from }); };

  // Options: repo (show it), single (a repository with one worktree), nested, dim, selected, hover, sub (second line), end (HTML at the right instead of the time), state.
  const row = (w, o = {}) => {
    const main = o.single ? `<span class="name">${stripe(w.repo)}<span class="own">${esc(w.repo)}</span><span class="at-branch">${esc(w.branch)}</span></span>` : name(w);
    return `<div class="r ${o.dim ? 'dim' : ''} ${o.hover ? 'hover' : ''} ${o.single ? 'single' : ''} ${o.nested ? 'nested' : ''} ${o.sub ? 'two' : ''} ${['waiting', 'failed'].includes(o.state || w.state) ? 'need' : ''}" role="option" aria-selected="${Boolean(o.selected)}">${status(o.state || w.state)}${o.sub ? `<span class="stack">${main}<span class="sub">${o.sub}</span></span>` : main}${o.repo ? `<span class="repo">${esc(w.repo)}</span>` : ''}${o.end !== undefined ? `<span class="end">${o.end}</span>` : `<span class="num age">${w.age}</span>`}</div>`;
  };
  // Options: repo (id, draws arrow and stripe), open, end (HTML at the right), stay (keeps its place while scrolling).
  const head = (label, n, o = {}) => `<div class="h ${o.repo ? 'repo-head' : ''} ${o.stay ? 'stay' : ''}">${o.repo ? `${icon(o.open === false ? 'right' : 'down')}${stripe(o.repo)}` : ''}<span class="label">${esc(label)}</span>${n === undefined || n === '' ? '' : `<span class="num">${n}</span>`}${o.end ? `<span class="sum">${o.end}</span>` : ''}</div>`;
  // What a closed repository holds: what needs the person first.
  const summary = (list) => ['waiting', 'failed', 'working', 'unread'].map((s) => [s, list.filter((w) => isIn(w, s)).length]).filter(([, n]) => n).map(([s, n]) => `${status(s)}<span class="num">${n}</span>`).join('');

  // The whole list as chosen: needs you, failed, pinned, working, then repositories in the person's order.
  // needs: false leaves out Needs you and Failed; those worktrees then sit in their normal place with their state.
  const list = (o = {}) => {
    const needs = o.needs !== false;
    const selected = o.selected === undefined ? BIG.selected : o.selected;
    const placed = new Set(); const place = (items) => { items.forEach((w) => placed.add(w)); return items; };
    const draw = (w, extra) => row(w, { selected: w.id === selected, hover: w.id === o.hovered, ...extra });
    const group = (label, items, extra = {}, h = {}) => (items.length ? `<section data-g="${label}">${head(label, items.length, h)}${place(items).map((w) => draw(w, { repo: true, ...extra })).join('')}</section>` : '');
    const waiting = needs ? inState('waiting') : [];
    let html = waiting.length ? head('Needs you', waiting.length, { stay: true, end: '<span class="key">⇧⌘U</span>' }) + place(waiting).map((w) => draw(w, { repo: true })).join('') : '';
    html += group('Failed', needs ? inState('failed') : []) + group('Pinned', all.filter((w) => w.pinned && !placed.has(w) && !isBusy(w))) + group('Working', all.filter(isBusy), { dim: true }) + '<hr class="cut">';
    repositories.forEach((r) => {
      const own = r.worktrees.filter((w) => !placed.has(w));
      if (r.worktrees.length === 1) { if (own.length) html += draw(own[0], { single: true }); return; }
      const open = o.open ? o.open.includes(r.id) : !r.closed;
      html += `<section data-g="${r.id}">${head(r.id, r.worktrees.length, { repo: r.id, open, end: open ? '' : summary(r.worktrees) })}${open ? own.map((w) => draw(w, { nested: true })).join('') : ''}</section>`;
    });
    return html;
  };

  /* ---------- Scroll line ---------- */
  // to: where it starts: a number, 'end', or a selector inside. wide: the handle as it looks under the pointer.
  const scroller = (html, { to = 0, wide = false } = {}) => `<div class="sc" data-to="${esc(to)}"><div class="scroll" tabindex="0">${html}</div><div class="track ${wide ? 'wide' : ''}" aria-hidden="true"><i class="thumb"></i></div></div>`;
  const pen = document.createElement('canvas').getContext('2d');
  const shorten = (root) => {
    const jobs = [...root.querySelectorAll('.k .name > .mid')].filter((el) => el.firstElementChild.scrollWidth > el.firstElementChild.clientWidth).map((el) => {
      const [first, tail] = el.children; const pre = el.previousElementSibling;
      pen.font = getComputedStyle(el).font;
      const width = (text) => pen.measureText(text).width;
      const short = pre ? `${pre.textContent[0]}/` : '';
      const room = el.parentElement.clientWidth - tail.offsetWidth - width(short) - 2;
      let text = first.textContent;
      if (width(text) > room) {
        let end = text.length;
        while (end > 1 && width(`${text.slice(0, end)}…`) > room) end -= 1;
        const cut = text.lastIndexOf('-', end);
        text = `${text.slice(0, cut > end / 2 ? cut : end)}…`;
      }
      return () => { if (pre) pre.textContent = short; first.textContent = text; first.style.overflow = 'visible'; };
    });
    jobs.forEach((write) => write());
  };
  const bind = (sc) => {
    const [area, track] = sc.children; const thumb = track.querySelector('.thumb');
    const ratio = () => track.clientHeight / area.scrollHeight;
    const update = () => {
      track.hidden = area.scrollHeight <= area.clientHeight + 1;
      if (track.hidden) return;
      const height = Math.max(28, area.clientHeight * ratio());
      thumb.style.height = `${height}px`; thumb.style.top = `${(area.scrollTop * (track.clientHeight - height)) / (area.scrollHeight - area.clientHeight)}px`;
      track.querySelectorAll('.tick').forEach((tick) => { const y = Number(tick.dataset.y); tick.hidden = y > area.scrollTop - 22 && y < area.scrollTop + area.clientHeight; });
    };
    area.querySelectorAll('.need').forEach((el) => { const tick = document.createElement('i'); tick.className = 'tick'; tick.dataset.y = el.offsetTop; tick.style.top = `${(el.offsetTop + 9) * ratio()}px`; track.append(tick); });
    const { to } = sc.dataset;
    if (to === 'end') area.scrollTop = area.scrollHeight;
    else if (Number.isNaN(Number(to))) area.scrollTop = area.querySelector(to).offsetTop + 60;
    else area.scrollTop = Number(to);
    area.onscroll = update;
    let grip = null;
    track.onpointerdown = (e) => {
      const box = thumb.getBoundingClientRect();
      if (e.clientY < box.top || e.clientY > box.bottom) area.scrollTop = (e.clientY - track.getBoundingClientRect().top) / ratio() - area.clientHeight / 2;
      grip = { y: e.clientY, top: area.scrollTop }; track.setPointerCapture(e.pointerId); track.classList.add('wide'); e.preventDefault();
    };
    track.onpointermove = (e) => { if (grip) area.scrollTop = grip.top + ((e.clientY - grip.y) * (area.scrollHeight - area.clientHeight)) / (track.clientHeight - thumb.offsetHeight); };
    track.onpointerup = track.onpointercancel = () => { grip = null; track.classList.toggle('wide', wideAtStart); };
    const wideAtStart = track.classList.contains('wide');
    update();
  };
  const settle = (root) => { shorten(root); root.querySelectorAll('.k .sc').forEach(bind); };

  /* ---------- Controls ---------- */
  // kind: '', 'primary', 'danger', 'plain'
  const button = (label, { kind = '', icon: name_ = '', key = '', disabled = false, title = '' } = {}) => `<button class="btn ${kind}" ${disabled ? 'disabled' : ''} title="${esc(title || label + (key ? ` (${key})` : ''))}">${name_ ? icon(name_) : ''}${esc(label)}${key ? `<span class="key">${esc(key)}</span>` : ''}</button>`;
  const tool = (name_, label, { on = false, count = '', state = '' } = {}) => `<button class="tool ${on ? 'on' : ''}" title="${esc(label)}" aria-label="${esc(label)}">${state ? status(state) : icon(name_)}${count === '' ? '' : `<span class="count">${count}</span>`}</button>`;
  const field = ({ value = '', placeholder = '', icon: name_ = '', focus = false, wrong = false, end = '', width = '' } = {}) => `<div class="field ${focus ? 'focus' : ''} ${wrong ? 'wrong' : ''}" role="textbox" ${width ? `style="width:${width}px"` : ''}>${name_ ? icon(name_) : ''}${focus && !value ? '<i class="caret"></i>' : ''}<span class="value ${value ? '' : 'holder'}">${esc(value || placeholder)}</span>${end}</div>`;
  const popup = (value) => `<button class="popup">${esc(value)}${icon('updown')}</button>`;
  const check = (label, on = false, { radio = false } = {}) => `<label class="check ${on ? 'on' : ''} ${radio ? 'radio' : ''}"><i>${on && !radio ? icon('check') : ''}</i><span>${esc(label)}</span></label>`;
  const toggle = (on = false, label = '') => `<span class="switch ${on ? 'on' : ''}" role="switch" aria-checked="${on}" aria-label="${esc(label)}"></span>`;
  const segmented = (items, selected) => `<span class="segmented">${items.map((i) => `<button aria-pressed="${i === selected}">${esc(i)}</button>`).join('')}</span>`;
  const key = (text) => `<span class="key">${esc(text)}</span>`;

  /* ---------- On top ---------- */
  // Items: { title, icon, state, key, over, off, danger, checked, sub, end } or '-' or { group: 'Label' }
  const menu = (items, { width = '' } = {}) => {
    const slot = items.some((i) => i.checked !== undefined || i.icon || i.state);
    return `<div class="menu" role="menu" ${width ? `style="width:${width}px"` : ''}>${items.map((i) => (i === '-' ? '<hr>' : i.group ? `<div class="group">${esc(i.group)}</div>`
      : `<div class="item ${i.over ? 'over' : ''} ${i.off ? 'off' : ''} ${i.danger ? 'danger' : ''}" role="menuitem">${i.state ? status(i.state) : i.icon ? icon(i.icon) : i.checked ? icon('check') : slot ? '<span class="st"></span>' : ''}<span class="truncate">${esc(i.title)}</span>${i.key || i.sub || i.end ? `<span class="end">${i.end || ''}${i.key ? key(i.key) : ''}${i.sub ? icon('right') : ''}</span>` : ''}</div>`)).join('')}</div>`;
  };
  const popover = (html, { width = 280 } = {}) => `<div class="popover" style="width:${width}px">${html}</div>`;
  // text and body are HTML; actions is HTML, a <span class="spacer"></span> in it pushes the rest to the right.
  const dialog = ({ title, text = '', body = '', actions = '', width = 420 }) => `<div class="dialog" role="dialog" aria-label="${esc(title)}" style="width:${width}px"><h2>${esc(title)}</h2>${text ? `<div class="text">${text}</div>` : ''}${body}<footer>${actions}</footer></div>`;
  // A message that does not take the keyboard. inline: inside a pane or list instead of floating.
  const message = ({ state = '', icon: name_ = '', text, actions = '', inline = false, close = true, width = '' }) => `<div class="message ${inline ? 'inline' : ''}" role="status" ${width ? `style="width:${width}px"` : ''}>${state ? status(state) : name_ ? icon(name_) : ''}<span class="text">${text}</span>${actions}${close ? tool('close', 'Dismiss') : ''}</div>`;
  const empty = ({ icon: name_ = '', title, text = '', actions = '' }) => `<div class="empty">${name_ ? icon(name_) : ''}<b>${esc(title)}</b>${text ? `<span class="text">${text}</span>` : ''}${actions ? `<span class="acts">${actions}</span>` : ''}</div>`;
  const at = (x, y, html) => `<div class="at" style="left:${x}px;top:${y}px">${html}</div>`;
  const centered = (html) => `<div class="shade"></div><div class="at" style="inset:0;display:grid;place-items:center">${html}</div>`;

  /* ---------- Main window ---------- */
  const count = (state) => all.filter((w) => isIn(w, state)).length;
  const counts = (only = null) => `<div class="counts"><button aria-pressed="${!only}">All<span class="num">${all.length}</span></button>${['waiting', 'failed', 'working', 'unread'].map((s) => `<button aria-pressed="${only === s}" title="Show only: ${words[s]}">${status(s)}<span class="num">${count(s)}</span></button>`).join('')}</div>`;
  const says = (w) => (agentName(w) ? `${agentName(w)} ${{ waiting: 'needs you', failed: 'failed', unread: 'finished', idle: 'is idle' }[w.state] || 'is working'}` : words[w.state]);
  const detail = (w) => `<div class="detail"><div>${status(w.state)}<b>${name(w)}</b></div><div class="sub second">${esc([says(w), w.age === 'now' ? '' : w.age].filter(Boolean).join(', '))}</div><div class="num"><span class="second">${esc(w.repo)}</span>${lines(w)}${pr(w)}</div></div>`;
  // bell: the number at the bell, by default waiting and failed agents; none where the counts are left out.
  // Every part can be replaced; '' leaves it out. body: the rows; default is the whole list.
  const side = (o = {}) => `<nav class="side" aria-label="Worktrees" ${o.width ? `style="--side:${o.width}px"` : ''}><div class="top">${UI.lights()}${tool('list', 'Worktrees (⌃⌘S)', { on: (o.section || 'list') === 'list' })}${tool('bell', 'Notifications (⌥⌘N)', { on: o.section === 'bell', count: o.bell === undefined && o.counts !== '' ? count('waiting') + count('failed') || '' : o.bell || '' })}${tool('archive', 'Archived worktrees', { on: o.section === 'archive' })}${tool('gear', 'Settings (⌘,)')}<span class="spacer"></span>${tool('back', 'Back (⌃⌘←)')}${tool('forward', 'Forward (⌃⌘→)')}</div>
    ${o.find === undefined ? `<div class="find">${field({ placeholder: 'Go to worktree', icon: 'search', end: key('⌘P') })}${tool('plus', 'New Worktree (⌘N)')}</div>` : o.find}${o.counts === undefined ? counts(o.only) : o.counts}
    <div class="list">${o.above || ''}${scroller(o.body === undefined ? list(o) : o.body, { to: o.to, wide: o.wide })}</div>${o.below || ''}${o.detail === undefined ? detail(byId(o.detailOf || BIG.selected)) : o.detail}</nav>`;
  const ask = (w, question = '') => `<button class="ask s-${w.state}" title="Go to the agent">${status(w.state)}<span class="word">${words[w.state]}</span><span class="num second">${w.age}</span>${question ? `<span class="say">${esc(question)}</span>` : ''}</button>`;
  // o.start / o.middle / o.end replace the three parts.
  const bar = (w = byId(BIG.selected), o = {}) => `<header class="bar">${o.start === undefined ? `<button class="ident" title="${esc(w.branch)}: copy, rename, reveal">${stripe(w.repo)}<span class="second">${esc(w.repo)} /</span><b>${name(w)}</b></button>` : o.start}${o.middle === undefined ? ask(w, o.question) : o.middle}<span class="spacer"></span>${o.end === undefined ? `<button class="chip" title="Open pull request (⌃⌘G)">${lines(w)}${pr(w)}</button><button class="chip second" title="Next agent that needs you (⇧⌘U)">${status('waiting')}<span class="num">${count('waiting')}</span>${status('failed')}<span class="num">${count('failed')}</span></button>${tool('run', 'Run (⌘R)')}${tool('files', 'Files (⌥⌘F)')}` : o.end}</header>`;
  // Tabs: { title, state, selected, close, end }. more: HTML after the last tab.
  const tabs = (items, { more = '', end = '' } = {}) => `<div class="tabs" role="tablist">${items.map((t, i) => `<div class="tab" role="tab" aria-selected="${Boolean(t.selected)}" title="${esc(`${t.title}, tab ${i + 1}, ${words[t.state || 'idle'].toLowerCase()}`)}">${status(t.state || 'idle')}<span class="num">${t.number || i + 1}</span><span class="truncate">${esc(t.title)}</span>${t.end || ''}</div>`).join('')}${more}${tool('plus', 'New Tab (⌘T)')}${end ? `<span class="spacer"></span>${end}` : ''}</div>`;
  // lines: terminal lines as in MOCK.terminal, or html for something else. above: a message over the terminal.
  const pane = ({ items = MOCK.tabs, text = MOCK.terminal.agent, html, focus = false, above = '', overlay = '', strip, to = 'end', cursor = false } = {}) => `<section class="pane ${focus ? 'focus' : ''}" style="position:relative">${strip === undefined ? tabs(items) : strip}${above}${html === undefined ? scroller(UI.terminal(text, cursor), { to }) : html}${overlay}</section>`;
  const work = () => `<div class="panes">${pane({ text: [...BIG.history, ...MOCK.terminal.agent], focus: true })}<div class="column">${pane({ items: [{ title: 'npm run dev', state: 'working', selected: true }], text: MOCK.terminal.server })}${pane({ items: [{ title: 'npm test', state: 'failed', selected: true }], text: MOCK.terminal.tests })}</div></div>`;
  // The whole main window. side, bar, body, inspector: HTML; overlay: anything on top.
  const win = (o = {}) => `<div class="mac k"><div class="win">${o.side === undefined ? side() : o.side}<div class="main">${o.bar === undefined ? bar() : o.bar}${o.body === undefined ? work() : o.body}</div>${o.inspector ? `<div class="inspector-wrap" style="padding-top:44px;display:flex"><aside class="inspector">${o.inspector}</aside></div>` : ''}${o.overlay || ''}</div></div>`;

  // The window without any repository.
  const firstRun = () => {
    const way = (name_, title, text, k, over) => `<button class="way ${over ? 'over' : ''}">${icon(name_)}<span class="what"><b>${title}</b><span class="second">${text}</span></span>${k ? key(k) : ''}</button>`;
    return win({ side: side({ find: '', counts: '', detail: '', body: `<div style="padding-top:20px">${empty({ title: 'No repositories yet', text: 'Drop a folder here, or add one.', actions: button('Add Repository…', { key: '⇧⌘O' }) })}</div>` }), bar: bar(undefined, { start: '', middle: '', end: '' }),
      body: `<div class="panes"><section class="pane" style="align-items:center;justify-content:center"><div class="first"><h2>Add a repository to start</h2><div class="ways">${way('folder', 'Open Folder…', 'A repository or folder on this Mac', '⇧⌘O', true)}${way('download', 'Clone…', 'Download a repository from its address')}${way('remote', 'Connect over SSH…', 'A repository on another computer', '⇧⌘K')}</div><p class="second">You can also drop a folder here.</p></div></section></div>` });
  };

  /* ---------- Settings ---------- */
  const panes = [['gear', 'General'], ['agent', 'Agents'], ['bell', 'Notifications'], ['terminal', 'Terminal'], ['branch', 'Worktrees'], ['cloud', 'Git Hosting'], ['run', 'Scripts'], ['keyboard', 'Shortcuts']];
  const setting = (label, control = '', note = '') => `<div class="set"><span class="lab">${esc(label)}${note ? `<small>${esc(note)}</small>` : ''}</span>${control}</div>`;
  const setGroup = (title, ...rows) => `<div class="setgroup">${title ? `<h3>${esc(title)}</h3>` : ''}${rows.join('')}</div>`;
  const settings = ({ selected = 'General', title = selected, body = '', query = '', side: own, overlay = '', to = 0, header = '' } = {}) => `<div class="mac k"><div class="win"><nav class="settings-side"><div class="top" style="padding-left:8px">${UI.lights()}</div>${field({ value: query, placeholder: 'Search settings', icon: 'search', focus: Boolean(query) })}${own === undefined ? `${panes.map(([i, label]) => `<div class="r" aria-selected="${label === selected}">${icon(i)}<span>${label}</span></div>`).join('')}${head('Repositories', '')}${scroller(repositories.map((r) => `<div class="r" aria-selected="${r.id === selected}">${stripe(r.id)}<span class="truncate">${r.id}</span></div>`).join(''))}` : own}</nav><div class="page"><header>${header || esc(title)}</header>${scroller(body, { to })}</div>${overlay}</div></div>`;

  /* ---------- Several small states ---------- */
  // Items: [caption, html, { surface: true | 'term', width }]
  const board = (items, { columns = 2, gap = 24 } = {}) => `<div class="mac k board" style="grid-template-columns:repeat(${columns}, max-content);gap:${gap}px">${items.map(([caption, html, o = {}]) => `<figure><figcaption>${esc(caption)}</figcaption>${o.surface ? `<div class="surface ${o.surface === 'term' ? 'term' : ''}" ${o.width ? `style="width:${o.width}px"` : ''}>${html}</div>` : html}</figure>`).join('')}</div>`;

  return { esc, svg, icon, icons: Object.keys(icons), states: Object.keys(states), words, status, stripe, lines, pr, name, branch, row, head, summary, list, scroller, settle,
    button, tool, field, popup, check, toggle, segmented, key, menu, popover, dialog, message, empty, at, centered, counts, count, detail, side, ask, bar, tabs, pane, work, win, firstRun,
    setting, setGroup, settings, panes, board, agentName, inState, byId, all, repositories, selected: byId(BIG.selected) };
})();
