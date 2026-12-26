// The neutral base put together into whole windows. Not the app's current look and not a proposal.
window.SAMPLES = (() => {
  const { esc, icon, iconButton, toolgroup } = UI;
  const selected = MOCK.worktrees.find((w) => w.id === MOCK.selectedWorktree);

  const sidebar = () => UI.sidebar({
    header: iconButton('plus', 'New Worktree (⌘N)', 'class="mac-button"'),
    body: MOCK.repositories.map((r) => UI.section(r.name, r.color, r.host) + MOCK.worktrees.filter((w) => w.repo === r.id).map(UI.worktreeRow).join('')).join(''),
  });

  const mainWindow = () => UI.windowFrame({
    sidebar: sidebar(),
    toolbar: UI.toolbar({
      title: selected.branch, subtitle: selected.repo,
      leading: toolgroup(iconButton('chevronLeft', 'Back (⌃⌘←)'), iconButton('chevronRight', 'Forward (⌃⌘→)')),
      trailing: toolgroup(`<button title="Run script (⌘R)">${icon('play')}Run</button>`)
        + toolgroup(iconButton('pullRequest', 'Pull Request'), iconButton('bell', 'Notifications'), iconButton('list', 'Files')),
    }),
    body: UI.split('',
      UI.pane({ tabs: MOCK.tabs, lines: MOCK.terminal.agent, trailing: iconButton('plus', 'New Tab (⌘T)', 'class="mac-button"') }),
      UI.split('vertical',
        UI.pane({ tabs: [{ title: 'npm run dev', state: 'working', selected: true }], lines: MOCK.terminal.server }),
        UI.pane({ tabs: [{ title: 'npm test', state: 'failed', selected: true }], lines: MOCK.terminal.tests, cursor: true }))),
  });

  const situation = (kind) => UI.windowFrame({
    sidebar: UI.sidebar({ body: '' }),
    toolbar: UI.toolbar({ title: 'Supacode' }),
    body: {
      empty: UI.empty(MOCK.empty.worktrees),
      loading: UI.empty({ ...MOCK.loading.worktrees, busy: true }),
      error: UI.empty({ ...MOCK.errors.repository, icon: 'warning' }),
    }[kind],
  });

  const settingsWindow = () => UI.windowFrame({
    sidebar: UI.sidebar({
      width: 220,
      body: [['General', 'gear'], ['Terminal', 'terminal'], ['Notifications', 'bell'], ['Worktrees', 'list'], ['Developer', 'hammer'], ['Git Forges', 'branch'], ['Shortcuts', 'keyboard'], ['Global Scripts', 'play']]
        .map(([label, name]) => UI.row({ label, icon: name, selected: label === 'General' })).join('')
        + [['Local', (r) => !r.host], ['Remote', (r) => r.host]].map(([label, matches]) => UI.section(label)
          + MOCK.repositories.filter(matches).map((r) => UI.row({ label: r.name, icon: 'folder' })).join('')).join(''),
    }),
    toolbar: UI.toolbar({ title: 'General' }),
    body: `<div class="mac-form" style="flex:1;padding:12px 24px;overflow:auto">${
      UI.group('Appearance', [
        ['Theme', UI.segmented(['Light', 'Dark', 'System'], 'System')],
        ['Interface text size', UI.popup('Default')],
      ])}${
      UI.group('Startup', [
        ['Reopen the last worktree', UI.toggle('Reopen the last worktree', true)],
        ['Show a menu bar icon', UI.toggle('Show a menu bar icon', false), 'Unread worktrees are counted next to it.'],
      ])}${
      UI.group('Updates', [
        ['Download updates automatically', UI.toggle('Download updates automatically', true)],
        ['Version 1.0', UI.button('Check for Updates')],
      ])}</div>`,
  });

  const sheet = () => UI.sheet({
    title: 'New Worktree',
    body: `<label>Branch name${UI.field('Branch name', '', 'feature/share-map-link')}</label>
      <div style="display:flex;align-items:center;gap:8px">Start from <span class="spacer"></span>${UI.popup('main')}</div>
      <label style="display:flex;gap:6px"><input type="checkbox" checked>Copy untracked files</label>`,
    actions: UI.button('Cancel') + UI.button('Create Worktree', 'primary', 'title="Create Worktree (Return)"'),
  });

  const menu = () => UI.menu([
    { title: 'Open in Editor', icon: 'file', keys: '⌘O' }, { title: 'Copy Path', icon: 'copy', on: true }, '-',
    { title: 'Rename Branch…', icon: 'branch' }, { title: 'Open Pull Request', icon: 'pullRequest', disabled: true }, '-',
    { title: 'Archive Worktree…', icon: 'archive', keys: '⌘⌫' },
  ]);

  const popover = () => UI.popover(`<b>Checks</b>${MOCK.checks.map((c) => {
    const mark = { passing: ['check', 't-green'], failing: ['close', 't-red'], pending: ['ellipsis', 't-yellow'], skipped: ['chevronRight', 't-dim'] }[c.state];
    return `<div class="mac-row"><span class="${mark[1]}" title="${c.state}">${icon(mark[0])}</span><span class="label">${esc(c.name)}</span><span class="caption secondary">${c.time || c.state}</span></div>`;
  }).join('')}`);

  return { mainWindow, settingsWindow, situation, sheet, menu, popover };
})();
