// Neutral macOS building blocks. Each function returns an HTML string; pass text through UI.esc.
window.UI = (() => {
  const esc = (v) => String(v).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);

  // Own drawings on a 16 x 16 grid, 1.3 stroke. `*x y [radius]` adds a filled dot.
  const paths = {
    sidebar: 'M2 3.5h12v9H2zM6 3.5v9', inspector: 'M2 3.5h12v9H2zM10 3.5v9',
    plus: 'M8 3v10M3 8h10', close: 'M4 4l8 8M12 4l-8 8', check: 'M3 8.5l3.2 3.2L13 4.8',
    chevronRight: 'M6 3.5L10.5 8 6 12.5', chevronLeft: 'M10 3.5L5.5 8l4.5 4.5', chevronDown: 'M3.5 6L8 10.5 12.5 6',
    chevrons: 'M5 6.2L8 3.2l3 3M5 9.8l3 3 3-3',
    folder: 'M2 12.5v-9h4.2l1.6 1.8H14v7.2z', file: 'M4 2h5l3 3v9H4zM9 2v3h3',
    branch: 'M4.5 5.8v4.4M11.5 5.8c0 3-7 1.6-7 4.4*4.5 4*11.5 4*4.5 12',
    pullRequest: 'M4.5 5.8v4.4M11.5 10.2V6.5c0-1.6-1-2.5-3-2.5M10 2.4L8.3 4 10 5.7*4.5 4*4.5 12*11.5 12',
    bell: 'M3.5 11.5h9c-1-1-1.3-2-1.3-4.3C11.2 4.8 10 3.3 8 3.3S4.8 4.8 4.8 7.2c0 2.3-.3 3.3-1.3 4.3zM6.8 13.5h2.4',
    terminal: 'M2 3h12v10H2zM4.5 6l2 2-2 2M8.5 10.2h3', gear: 'M8 5.5a2.5 2.5 0 100 5 2.5 2.5 0 000-5zM8 1.8v2M8 12.2v2M1.8 8h2M12.2 8h2M3.6 3.6L5 5M11 11l1.4 1.4M12.4 3.6L11 5M5 11l-1.4 1.4',
    search: 'M7 2.8a4.2 4.2 0 100 8.4 4.2 4.2 0 000-8.4zM10.2 10.2l3.3 3.3',
    warning: 'M8 2.5l6 10.8H2zM8 6.5v2.6*8 11.3 .8', error: 'M8 2a6 6 0 100 12A6 6 0 008 2zM8 4.8v3.6*8 10.9 .8',
    archive: 'M2 3h12v3H2zM3 6v7h10V6M6.3 8.6h3.4', trash: 'M3 4.5h10M6 4.5V3h4v1.5M4.2 4.5l.6 9h6.4l.6-9',
    ellipsis: '*3.5 8*8 8*12.5 8', play: 'M5 3l8 5-8 5z', stop: 'M4 4h8v8H4z', lock: 'M4 7.5h8v6H4zM5.7 7.5V5.3a2.3 2.3 0 014.6 0v2.2',
    splitRight: 'M2 3h12v10H2zM8 3v10', splitDown: 'M2 3h12v10H2zM2 8h12', zoom: 'M9.5 2.5h4v4M6.5 13.5h-4v-4M13.5 2.5L9 7M2.5 13.5L7 9',
    remote: 'M2 6.5a8.5 8.5 0 0112 0M4.3 9a5.2 5.2 0 017.4 0*8 11.8',
    keyboard: 'M1.5 4h13v8h-13zM5 10h6*4 6.5*6.7 6.5*9.3 6.5*12 6.5', hammer: 'M3 5.5l3-3 4 1.5 1.5 1.5-2 2L8 6M7.5 6.5L2.8 12l1.3 1.3L9 8.3',
    link: 'M7 9.5a2.5 2.5 0 003.5 0l2-2A2.5 2.5 0 009 4l-.8.8M9 6.5a2.5 2.5 0 00-3.5 0l-2 2A2.5 2.5 0 007 12l.8-.8',
    refresh: 'M13 8a5 5 0 11-1.6-3.7M13 2.5v2.8h-2.8', list: 'M6 4h8M6 8h8M6 12h8*3 4*3 8*3 12', copy: 'M6 6h7.5v7.5H6zM10 6V2.5H2.5V10H6',
  };
  const icon = (name, attrs = '') => {
    if (!paths[name]) throw new Error(`Unknown icon: ${name}`);
    const [d, ...dots] = paths[name].split('*');
    const circles = dots.map((p) => { const [x, y, r = 1.1] = p.split(' '); return `<circle cx="${x}" cy="${y}" r="${r}" fill="currentColor"/>`; }).join('');
    return `<svg class="icon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" ${attrs}>${d ? `<path d="${d}"/>` : ''}${circles}</svg>`;
  };

  const lights = () => '<div class="mac-lights" aria-hidden="true"><i></i><i></i><i></i></div>';
  const iconButton = (name, label, attrs = '') => `<button title="${esc(label)}" aria-label="${esc(label)}" ${attrs}>${icon(name)}</button>`;
  const toolgroup = (...buttons) => `<div class="mac-toolgroup">${buttons.join('')}</div>`;
  const toolbar = ({ title = '', subtitle = '', leading = '', trailing = '' }) =>
    `<div class="mac-toolbar">${leading}<div class="truncate"><div class="title truncate">${esc(title)}</div>${subtitle ? `<div class="caption secondary truncate">${esc(subtitle)}</div>` : ''}</div><div class="spacer"></div>${trailing}</div>`;
  const sidebar = ({ body, header = '', footer = '', width = 260 }) =>
    `<nav class="mac-sidebar" style="width:${width}px"><header>${lights()}<div class="spacer"></div>${header}</header><div class="mac-list">${body}</div>${footer}</nav>`;
  const windowFrame = ({ sidebar: side = '', toolbar: bar = '', body = '' }) =>
    `<div class="mac mac-window" style="width:100%;height:100%">${side}<div class="mac-main">${bar}<div class="mac-body">${body}</div></div></div>`;

  const section = (label, color, host) => `<div class="mac-section">${color === undefined ? '' : `<span class="mac-swatch"${color ? ` style="background:var(--${color})"` : ''}></span>`}${esc(label)}${host ? `<span class="spacer"></span><span role="img" title="${esc(host)}" aria-label="Remote host ${esc(host)}">${icon('remote')}</span>` : ''}</div>`;
  const row = ({ label, icon: name, leading = '', trailing = '', selected = false, title = '' }) =>
    `<div class="mac-row" aria-selected="${selected}" title="${esc(title || label)}">${leading || (name ? icon(name) : '')}<span class="label truncate">${esc(label)}</span>${trailing}</div>`;

  const spinner = () => '<span class="mac-spinner" role="img" aria-label="Working"></span>';
  // One still mark per state. The silhouette differs, so it reads without colour.
  const marks = {
    waiting: '<path fill="var(--orange)" d="M3 1.5h10a2 2 0 012 2v6a2 2 0 01-2 2H8.5L5 14.8v-3.3H3a2 2 0 01-2-2v-6a2 2 0 012-2z"/><path stroke="#000" stroke-width="1.7" d="M8 3.8v3.2"/><circle cx="8" cy="9.2" r="1" fill="#000"/>',
    failed: '<path fill="var(--red)" d="M5.1 1h5.8L15 5.1v5.8L10.9 15H5.1L1 10.9V5.1z"/><path stroke="#fff" stroke-width="1.7" d="M5.5 5.5l5 5M10.5 5.5l-5 5"/>',
    working: '<circle cx="8" cy="8" r="6" stroke="var(--text-2)" stroke-width="1.4"/><circle cx="8" cy="8" r="2.5" fill="var(--text-2)"/>',
    unread: '<circle cx="8" cy="8" r="7" fill="var(--accent)"/><path stroke="#fff" stroke-width="1.7" d="M4.8 8.3l2.3 2.3 4.2-4.7"/>',
    creating: '<circle cx="8" cy="8" r="6" stroke="var(--text-2)" stroke-width="1.4" stroke-dasharray="2.4 2.31"/><path stroke="var(--text-2)" stroke-width="1.4" d="M8 5.5v5M5.5 8h5"/>',
    archiving: '<circle cx="8" cy="8" r="6" stroke="var(--text-2)" stroke-width="1.4" stroke-dasharray="2.4 2.31"/><path stroke="var(--text-2)" stroke-width="1.4" d="M8 5v5.5M5.8 8.5L8 10.7l2.2-2.2"/>',
    missing: '<path stroke="var(--yellow-text)" stroke-width="1.4" d="M8 1.8l6.5 12h-13z"/><path stroke="var(--yellow-text)" stroke-width="1.4" d="M8 6v3.5"/><circle cx="8" cy="11.7" r=".9" fill="var(--yellow-text)"/>',
    idle: '<circle cx="8" cy="8" r="3" stroke="var(--text-3)" stroke-width="1.4"/>',
  };
  const status = (state) => `<svg class="icon mark" viewBox="0 0 16 16" fill="none" stroke-linecap="round" stroke-linejoin="round" role="img" aria-label="${MOCK.states[state]}"><title>${MOCK.states[state]}</title>${marks[state]}</svg>`;
  const stats = (w) => (w.added || w.removed ? `<span class="mac-stats"><span class="t-green">+${w.added}</span> <span class="t-red">−${w.removed}</span></span>` : '');
  const pullRequest = (pr) => {
    if (!pr) return '';
    const tone = pr.state === 'merged' ? 't-purple' : pr.state === 'draft' ? 't-dim' : pr.checks === 'failing' ? 't-red' : pr.checks === 'passing' ? 't-green' : 't-yellow';
    const label = pr.state === 'open' ? `open, checks ${pr.checks}` : pr.state;
    return `<span class="mac-stats ${tone}" title="Pull request ${pr.number}: ${label}">#${pr.number}</span>`;
  };
  const worktreeRow = (w) => row({
    label: w.branch, icon: w.main ? 'folder' : 'branch', selected: w.id === MOCK.selectedWorktree,
    title: [w.branch, w.note].filter(Boolean).join('\n'), trailing: `${pullRequest(w.pr)}${w.state === 'idle' ? '' : status(w.state)}`,
  });

  const tabStrip = (tabs, trailing = '') => `<div class="mac-tabs" role="tablist">${tabs.map((t) =>
    `<div class="mac-tab" role="tab" aria-selected="${!!t.selected}" title="${esc(t.title)}">${t.state === 'idle' ? icon('terminal') : status(t.state)}<span class="truncate">${esc(t.title)}</span></div>`).join('')}<div class="spacer"></div>${trailing}</div>`;
  const terminal = (lines, cursor = false) => `<pre class="mac-terminal">${lines.map(([style, text]) =>
    (style ? `<span class="t-${style}">${esc(text)}</span>` : esc(text))).join('\n')}${cursor ? '\n<span class="cursor"> </span>' : ''}</pre>`;
  const pane = ({ tabs, lines, cursor, trailing }) => `<section class="mac-pane">${tabs ? tabStrip(tabs, trailing) : ''}${terminal(lines, cursor)}</section>`;
  const split = (direction, ...panes) => `<div class="mac-split ${direction}">${panes.join('')}</div>`;

  const button = (label, kind = '', attrs = '') => `<button class="mac-button ${kind}" ${attrs}>${esc(label)}</button>`;
  const field = (label, value = '', placeholder = '') => `<input class="mac-field" aria-label="${esc(label)}" value="${esc(value)}" placeholder="${esc(placeholder)}">`;
  const popup = (value) => `<button class="mac-popup">${esc(value)}${icon('chevrons')}</button>`;
  const toggle = (label, on = false) => `<input type="checkbox" role="switch" class="mac-switch" aria-label="${esc(label)}" ${on ? 'checked' : ''}>`;
  const segmented = (items, selected) => `<div class="mac-segmented">${items.map((i) => `<button aria-pressed="${i === selected}">${esc(i)}</button>`).join('')}</div>`;
  const group = (title, rows) => `<div>${title ? `<h3>${esc(title)}</h3>` : ''}<div class="mac-group">${rows.map(([label, control, note]) =>
    `<div><span class="label">${esc(label)}${note ? `<small>${esc(note)}</small>` : ''}</span>${control}</div>`).join('')}</div></div>`;

  const sheet = ({ title, body, actions }) => `<div class="mac mac-sheet" role="dialog" aria-label="${esc(title)}" style="width:100%;height:100%"><h2>${esc(title)}</h2>${body}<footer>${actions}</footer></div>`;
  const popover = (body) => `<div class="mac mac-popover">${body}</div>`;
  // Items: { title, icon, keys, on, disabled } or '-' for a separator.
  const menu = (items) => `<div class="mac mac-menu" role="menu">${items.map((i) => (i === '-' ? '<hr>' :
    `<div role="menuitem" class="${i.disabled ? 'disabled' : ''}" ${i.on ? 'data-on' : ''}>${i.icon ? icon(i.icon) : ''}<span>${esc(i.title)}</span><span class="spacer"></span><span class="secondary">${esc(i.keys || '')}</span></div>`)).join('')}</div>`;
  const empty = ({ title, message = '', action, icon: name = 'folder', busy }) =>
    `<div class="mac mac-empty">${busy ? spinner() : icon(name)}<b>${esc(title)}</b><span class="secondary">${esc(message)}</span>${action ? button(action) : ''}</div>`;

  return { esc, icon, icons: Object.keys(paths), lights, iconButton, toolgroup, toolbar, sidebar, windowFrame, section, row, worktreeRow,
    spinner, status, stats, pullRequest, tabStrip, terminal, pane, split, button, field, popup, toggle, segmented, group, sheet, popover, menu, empty };
})();
