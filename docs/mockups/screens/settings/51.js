(() => {
  const { toggle, esc, icon, tool, setting, setGroup, popup, button, field, menu, dialog, message } = K;
  const host = '<span class="end" style="font-size:11px">build-box</span>';
  const win = (o) => K.settings(o).replace('<span class="truncate">ml-train</span>', `$&${host}`);
  // One agent: name, state in words, one action when there is one, the rest in the menu.
  const agent = (name, state, { action = '', tone = '', note = '', more = true } = {}) => setting(name, `<span class="${tone || 'second'}" style="font-size:12px">${esc(state)}</span>${action ? button(action) : ''}${more ? tool('more', `More for ${name}`) : '<span style="width:26px"></span>'}`, note);
  const body = [
    setGroup('Integrations', agent('Claude Code', 'Ready'), agent('Codex', 'Ready'), agent('Copilot CLI', 'Ready'),
      agent('OpenCode', 'Needs update', { action: 'Update', tone: 'yellow' }),
      setting('7 more agents', `${button('Install…')}<span style="width:26px"></span>`, 'Antigravity, Grok Code, Hermes, Kimi Code, Kiro CLI, Oh My Pi, Pi')),
    `<div class="lineh second" style="padding:4px 0 2px;font-size:11px;line-height:14px">${icon('remote')}<span>For agents on an SSH host, install the integration on that host. Until then they show no status.</span></div>`,
    setGroup('Sidebar', setting('Show agents that need you at the top of the sidebar', toggle(true, 'Show agents that need you at the top of the sidebar'), 'Also agents that failed. Off: these worktrees stay in their normal place and keep their status icon.')),
    setGroup('Command line', setting('supacode command', `<span class="second" style="font-size:12px">Installed</span>${tool('more', 'More for the supacode command')}`, 'Lets scripts and agents open worktrees and tabs.'),
      setting('Commands and links', button('Open Reference'), 'All commands and supacode:// links, with examples.')),
    setGroup('Permissions', setting('Ask before changes from', popup('Links only'), 'Links can come from any app or web page. Commands come from your own terminals.')),
  ].join('');

  const w = 430;
  const states = [
    ['Every state of an integration', `<div style="margin:-6px 0">${agent('Claude Code', 'Checking…', { more: false })}${agent('Codex', 'Installing…', { more: false })}${agent('OpenCode', 'Update failed', { action: 'Try Again', tone: 'red', note: 'The settings file is locked by another program.' })}${agent('Pi', 'Cannot read file', { action: 'Show File', tone: 'red', note: '~/.pi/settings.json is not valid JSON. Nothing was changed.' })}</div>`, { surface: true, width: w }],
    ['Install…: only agents that are missing', dialog({ title: 'Install integrations', text: 'Supacode adds a small hook to each agent, so it can show when the agent works, finishes or needs you.', width: w,
      body: `<div>${[['Antigravity', 'Install'], ['Grok Code', 'Install'], ['Hermes', 'Install'], ['Kimi Code', 'Installed'], ['Kiro CLI', 'Install'], ['Oh My Pi', 'Install'], ['Pi', 'Install']].map(([name, s]) => setting(name, s === 'Install' ? button('Install') : `<span class="second lineh" style="font-size:12px">${icon('check')}${s}</span>`)).join('')}</div>`,
      actions: `${button('Install All')}<span class="spacer"></span>${button('Done', { kind: 'primary', key: '↩' })}` })],
    ['The menu of one agent', menu([{ group: '~/.claude/settings.json' }, { title: 'Show Hook File in Finder', icon: 'folder', over: true }, { title: 'Copy Path', icon: 'copy' }, { title: 'Install Again', icon: 'refresh' }, '-', { title: 'Uninstall…', icon: 'trash', danger: true }], { width: 250 })],
    ['Uninstall asks first', dialog({ title: 'Uninstall the Claude Code integration?', text: 'Claude Code keeps working. Supacode can no longer show when it works, finishes or needs you.', width: w, actions: `<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button('Uninstall', { kind: 'danger' })}` })],
    ['Which changes ask first', menu([{ title: 'Links and the command line', checked: false, over: true }, { title: 'Links only', checked: true, end: 'Recommended' }, { title: 'The command line only', checked: false }, { title: 'Never ask', checked: false }], { width: 250 })],
    ['The command is not installed', `<div style="margin:-6px 0">${setting('supacode command', button('Install'), 'Lets scripts and agents open worktrees and tabs.')}</div>`, { surface: true, width: w }],
  ];
  const figure = ([caption, html, o]) => `<figure style="margin:0"><figcaption style="margin:0 0 7px">${esc(caption)}</figcaption>${o ? `<div class="surface" style="width:${o.width}px">${html}</div>` : html}</figure>`;
  const column = (...list) => `<div style="display:flex;flex-direction:column;gap:24px">${list.map((i) => figure(states[i])).join('')}</div>`;

  Screens.define(51, {
    changed: 'Developer becomes Agents: one line per agent with its state in words, then the command line and who has to ask. The badge switch is gone, because it also turned off agent status and the question before quitting. A new switch decides whether agents that need you come first in the sidebar.',
    cost: 'File paths and Uninstall are one click further away, in the menu of each row.',
    css: '.s51 .surface .set:first-child { border-top: 0; }',
    drawings: [
      { label: 'Agents', width: 900, height: 670, render: () => win({ selected: 'Agents', body }) },
      { label: 'Trouble, installing, menus and questions', width: 932, height: 724, render: () => `<div class="mac k board" style="grid-template-columns:max-content max-content">${column(0, 5, 2, 4)}${column(1, 3)}</div>` },
    ],
  });
})();
