// The menus at the top of the screen, regrouped.
(() => {
  const titles = ['File', 'Edit', 'View', 'Pane', 'Worktrees', 'Agents', 'Window', 'Help'];
  const m = (title, key = '', o = {}) => ({ title, key, ...o }); const more = (title) => ({ title, sub: true });
  const agents = (off = false) => K.menu([m('Next Agent That Needs You', '⇧⌘U', { off, over: !off }), m('Previous Agent That Needs You', '', { off }), '-', m('Show Notifications', '⌥⌘N'), m('Mark Finished as Read', '', { off }), '-', m('Stop All Terminals…', '', { off })], { width: 300 });
  const menus = {
    file: [more('Add Repository or Folder'), '-', m('New Terminal Tab', '⌘T'), m('Rename Tab', '⌃⇧R'), more('Select Tab'), '-', m('Close Tab', '⌘W'), m('Close Window')],
    view: [m('Hide Sidebar', '⌘['), m('Reveal in Sidebar', '⇧⌘E'), '-', m('Expand All', '⌃⌘]'), m('Collapse All', '⌃⌘['), '-', m('Show Pull Request', '⌥⌘G'), m('Show Files', '⌥⌘F'), m('Show Notifications', '⌥⌘N'), '-', more('Sort Repositories'), m('Group Worktrees by Prefix', '', { checked: false })],
    pane: [m('Split Right', '⌘D'), m('Split Left'), m('Split Down', '⇧⌘D'), m('Split Up'), '-', m('Focus Right', '⌥⌘→'), m('Focus Left', '⌥⌘←'), m('Focus Down', '⌥⌘↓'), m('Focus Up', '⌥⌘↑'), '-', m('Zoom Pane', '⇧⌘↩'), m('Make Panes Equal'), '-', m('Move to New Window', '⇧⌘M')],
    worktrees: [m('New Worktree…', '⌘N'), '-', m('Open in Editor', '⌘O'), m('Reveal in Finder', '⌥⌘R'), m('Copy Path', '⇧⌘C'), m('Open Pull Request', '⌃⌘G'), '-', m('Run Script', '⌘R'), m('Stop Script', '⌘.', { off: true }), '-', m('Next Worktree', '⌃⌘↓'), m('Previous Worktree', '⌃⌘↑'), m('Back', '⌃⌘←'), m('Forward', '⌃⌘→', { off: true }), more('Select Worktree'), '-', m('Archived Worktrees', '⌃⌘A'), m('Refresh', '⇧⌘R'), '-', m('Archive Worktree…', '⌘⌫'), m('Delete Worktree…', '⇧⌘⌫')],
    asking: [m('Archive “legend-panel”', '⌘↩')],
    help: [m('Keyboard Shortcuts'), m('Command and Link Reference'), '-', m('Report a Problem…')],
  };
  const figure = (caption, html) => `<figure><figcaption>${caption}</figcaption>${html}</figure>`;
  const menu = (id) => K.menu(menus[id], { width: id === 'view' ? 310 : 272 });

  Screens.define(26, {
    changed: 'Everything about agents has its own menu, with the jump to the next one first. Splits move from File to a Pane menu, and unclear names become plain ones. Shortcuts stay.',
    cost: 'Splits and “Stop All Terminals…” (today “Terminate All…”) are no longer where you are used to finding them. ⇧⌘U now takes the longest wait instead of the newest message.',
    css: `.s26 .desk { position: relative; background: var(--desktop); overflow: hidden; } .s26 .menubar { position: relative; z-index: 6; height: 26px; display: flex; align-items: center; gap: 2px; padding: 0 12px; background: var(--frame); border-bottom: 1px solid var(--line); font-size: 13px; } .s26 .menubar > span { position: relative; height: 22px; display: flex; align-items: center; padding: 0 9px; border-radius: var(--r-control); } .s26 .menubar > .on { background: var(--on); } .s26 .menubar .at { top: 26px; left: 0; font-size: 12px; }
      .s26 .cols { grid-template-columns: repeat(4, max-content) !important; } .s26 .cols > div { display: flex; flex-direction: column; gap: 24px; } .s26 .cols figure { margin: 0; } .s26 .cols figcaption { margin: 0 0 7px; color: color-mix(in oklab, var(--text) 78%, var(--terminal)); }`,
    drawings: [
      { label: 'The Agents menu', width: 1440, height: 900, render: () => `<div class="mac k desk"><div class="menubar"><span style="font-weight:600">Supacode</span>${titles.map((t) => (t === 'Agents' ? `<span class="on">${t}<div class="at">${agents()}</div></span>` : `<span>${t}</span>`)).join('')}<span class="spacer"></span><span>Sat 26 Dec</span><span>10:42</span></div><div class="at" style="left:16px;right:16px;top:40px;bottom:16px">${K.win({ side: K.side() })}</div></div>` },
      { label: 'The other changed menus', width: 1246, height: 492, render: () => `<div class="mac k board cols"><div>${figure('File, without splits', menu('file'))}${figure('File, first line while Supacode asks', menu('asking'))}${figure('Help', menu('help'))}</div><div>${figure('View, with plain names', menu('view'))}</div><div>${figure('Pane, new', menu('pane'))}</div><div>${figure('Worktrees, without agents', menu('worktrees'))}</div></div>` },
      { label: 'The Agents menu when nothing needs you and nothing runs', width: 348, height: 210, render: () => K.board([['Nothing to go to', agents(true)]], { columns: 1 }) },
    ],
  });
})();
