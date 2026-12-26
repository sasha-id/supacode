(() => {
  const { esc, icon, tool, setting, setGroup, popup, toggle, segmented, field, button, check, key, message } = K;
  const host = '<span class="end" style="font-size:11px">build-box</span>';
  const win = (o) => K.settings(o).replace('<span class="truncate">ml-train</span>', `$&${host}`);
  const sw = (label, on, note) => setting(label, toggle(on, label), note);
  const quiet = (text, tone = 'second') => `<span class="${tone}" style="font-size:12px">${esc(text)}</span>`;
  const terminal = [
    setGroup('Look', sw('Use Supacode’s colours', true, 'Off: the colours of your Ghostty theme.'), sw('Translucent background', false)),
    setGroup('Behaviour', sw('Focus a pane when the pointer is over it', false), sw('Free memory of terminals in the background', true, 'Programs keep running. The text comes back when you open the tab.')),
    setGroup('Closing and quitting', setting('Ask before closing a tab', popup('When something is running')), setting('When quitting', popup('Keep agents running')),
      setting('Ask before quitting', popup('When needed'), 'If an agent is working or needs you, or a script is running.')),
    setGroup('Remote hosts', sw('Keep remote sessions after a disconnect', true), `<div class="set" role="button">${icon('right')}<span class="lab second">Advanced</span></div>`),
    setGroup('Ghostty files', setting('Your Ghostty settings', button('Open') + tool('folder', 'Show in Finder'), '~/.config/ghostty/config'),
      setting('Settings for Supacode only', button('Reload') + button('Open') + tool('folder', 'Show in Finder'), '~/.config/supacode/config.ghostty, read after your Ghostty settings'),
      sw('Ignore my Ghostty settings', false)),
  ].join('').replaceAll('class="setgroup"', 'class="setgroup" style="padding-top:14px"');
  const alert = (value) => setting('Alert me with', segmented(['macOS Notifications', 'Sound Only', 'Nothing'], value));
  const notifications = [
    setGroup('Alerts', alert('Sound Only'), setting('Sound', popup('Hero') + tool('sound', 'Play')), sw('Stay quiet for the terminal I am looking at', true),
      sw('Show the agent’s last message', true, 'Off: only the agent, the worktree and its state.'), setting('Try it', button('Send Test Alert'))),
    setGroup('Unread list', sw('Keep a list of unread notifications', true, 'Off: the bell stays empty and nothing is marked as unread.'), sw('Show unread worktrees first', false, 'Inside Pinned and Working.')),
  ].join('');
  const service = (name, on, control, note) => setting(name, `${control}${toggle(on, name)}`, note);
  const command = (text) => `<span class="lineh" style="gap:2px;font:11px/15px ui-monospace,'SF Mono',Menlo,monospace">${esc(text)}${tool('copy', 'Copy Command')}</span>`;
  const hosting = [
    `<div class="setgroup"><div class="lineh" style="min-height:24px;padding-bottom:4px"><span class="second" style="flex:1;font-weight:500">Accounts</span>${button('Check Again', { icon: 'refresh' })}</div>${service('GitHub', true, quiet('Signed in'), 'demo-user')}${service('GitLab', true, command('glab auth login'), 'Not signed in. Run this in a terminal.')}</div>`,
    setGroup('Pull requests', setting('Merge method', `<button class="btn plain" title="Show this repository" style="padding:0 6px;font-size:11px">1 repository differs</button>${segmented(['Merge', 'Squash', 'Rebase'], 'Merge')}`, 'Rebase is not available on GitLab.')),
    setGroup('Updates', sw('Check for changes in the background', true, 'Branches, pull requests and remote hosts.')),
  ].join('');
  // A click on the key records a new one; a changed key shows a reset button.
  const cap = (text, { state = '', wide = false } = {}) => `<button class="popup" title="Click, then press the new keys" style="justify-content:center;padding:0 9px;min-width:${wide ? 0 : 76}px;${state ? `box-shadow:inset 0 0 0 1px ${state}` : ''}"><span class="key" style="color:inherit">${esc(text)}</span></button>`;
  const short = (label, k, { on = true, was = '', note = '', state } = {}) => setting(label, `${was ? `<span class="second" style="font-size:11px">Changed, was ${esc(was)}</span>` : ''}${was ? tool('undo', `Reset to ${was}`) : ''}${cap(k, { state })}<span title="${on ? 'On' : 'Off'}: ${esc(label)}">${check('', on)}</span>`, note).replace('class="set"', 'class="set" style="min-height:32px;padding:3px 0"');
  const filter = `<div class="lineh" style="padding-top:12px">${field({ placeholder: 'Search by name or keys', icon: 'search', width: 230 })}${check('Changed only')}<span class="spacer"></span>${button('Restore Defaults…')}</div>`;
  const shortcuts = filter + [
    setGroup('From any app', short('Show Supacode', '⌃⌥Space')),
    setGroup('General', short('Go to worktree', '⌘P'), short('Command palette', '⌘K', { was: '⇧⌘P' }), short('Next agent that needs you', '⇧⌘U')),
    setGroup('Worktrees', short('New worktree', '⌘N'), short('Archive worktree', '⌘⌫'), short('Delete worktree', '⇧⌘⌫'), short('Worktree 1 to 9', '⌃1 … ⌃9')),
    setGroup('Tabs', short('New tab', '⌘T'), short('Tab 1 to 9', '⌘1 … ⌘9'), short('Rename tab', '⌃⇧R')),
    setGroup('Panes', short('Split right', '⌘D'), short('Split down', '⇧⌘D'), short('Split left', '⌥⌘D', { on: false }), short('Full size', '⇧⌘↩')),
    setGroup('Pull requests and files', short('Open pull request', '⌃⌘G'), short('Files', '⌥⌘F'), short('Open worktree', '⌘O'), short('Show in Finder', '⌥⌘R')),
    setGroup('Scripts', short('Run', '⌘R'), short('Stop', '⌘.')),
  ].join('');

  const w = 430;
  const figure = (caption, html) => `<figure style="margin:0"><figcaption style="margin:0 0 7px">${caption}</figcaption><div class="surface term" style="width:${w}px"><div style="margin:-6px 0">${html}</div></div></figure>`;
  const column = (...list) => `<div style="display:flex;flex-direction:column;gap:24px">${list.join('')}</div>`;
  const states = `<div class="mac k board" style="grid-template-columns:max-content max-content">${column(
    figure('Notifications: macOS does not allow them', `<div style="padding:6px 0 10px">${message({ inline: true, close: false, icon: 'warning', text: 'macOS blocks notifications from Supacode.', actions: button('Open System Settings') })}</div>${setting('Alert me with', popup('macOS Notifications'))}`),
    figure('Git Hosting: a service that is off, one that is too old', `${service('GitLab', false, quiet('Not in use'))}${service('GitHub', true, command('brew upgrade gh'), 'The gh command is too old. Update it.')}`),
    figure('Terminal: no Supacode file yet', setting('Settings for Supacode only', button('Create and Open'), 'For terminal settings that apply only here.')),
    figure('Terminal: Advanced opened', `<div class="set" role="button" style="border:0">${icon('down')}<span class="lab second">Advanced</span></div>${sw('Receive agent status over SSH', true, 'Shows working, finished and needs you for agents on the host.')}`))}${column(
    figure('Shortcuts: searching for keys finds your own too', `<div class="lineh" style="padding:6px 0 10px">${field({ value: '⌘K', icon: 'search', focus: true, width: 200 })}${check('Changed only')}</div>${short('Command palette', '⌘K', { was: '⇧⌘P' })}`),
    figure('Recording: a click on the key, also when it is off', short('Split left', 'Press keys…', { on: false, state: 'var(--text-2)', note: 'Esc cancels. New keys turn it on.' })),
    figure('Keys that are already taken', `${short('Split left', '⌘D', { state: 'var(--m-red)' })}<div class="lineh" style="padding:2px 0 8px"><span class="red" style="flex:1">⌘D is used by “Split right”.</span>${button('Cancel')}${button('Use Here Instead')}</div>`),
    figure('Shortcuts: nothing found', `<div style="height:92px;display:flex">${K.empty({ title: 'No shortcut uses ⌘J', text: 'Click any key to give it ⌘J.' })}</div>`))}</div>`;

  Screens.define(55, {
    changed: 'Settings have plain names and at most one line of help. Closing and quitting are together, both 1 to 9 sets are one row each, and the lists of what GitHub and GitLab can do are gone.',
    cost: 'You can no longer choose how many notifications are kept: it is always the last 200 per worktree.',
    css: '.s55 .surface .set:first-child { border-top: 0; } .s55 .check > span:empty { display: none; }',
    drawings: [
      { label: 'Terminal', width: 900, height: 730, render: () => win({ selected: 'Terminal', body: terminal }) },
      { label: 'Notifications', width: 900, height: 460, render: () => win({ selected: 'Notifications', body: notifications }) },
      { label: 'Git Hosting', width: 900, height: 420, render: () => win({ selected: 'Git Hosting', body: hosting }) },
      { label: 'Shortcuts', width: 900, height: 720, render: () => win({ selected: 'Shortcuts', body: shortcuts }) },
      { label: 'Trouble, searching and recording', width: 936, height: 560, render: () => states },
    ],
  });
})();
