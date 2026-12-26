(() => {
  const { esc, icon, tool, setting, setGroup, popup, segmented, field, button, check, stripe, menu, message, popover } = K;
  const host = '<span class="end" style="font-size:11px">build-box</span>';
  const win = (o) => K.settings(o).replace('<span class="truncate">ml-train</span>', `$&${host}`);
  const slot = '<span style="width:26px;flex:none"></span>';
  // One rule for every row: a quiet value follows the global one; a changed one says so and can be put back.
  const same = (value) => `<button class="popup" title="Uses the global value"><span class="second">Global: ${esc(value)}</span>${icon('updown')}</button>`;
  const inherits = (label, value, note) => setting(label, same(value) + slot, note);
  const own = (label, control, global) => setting(label, `<span style="font-size:11px">Overridden</span>${control}${tool('undo', `Reset to global: ${global}`)}`, `Global: ${global}`);
  const plain = (label, control, note) => setting(label, control + slot, note);
  const header = (repo, path, tab = 'Settings', edit = '', tabs = ['Settings', 'Scripts']) => `<div class="lineh" style="font-weight:400"><span class="lineh" style="flex:1;align-items:center">${stripe(repo)}<span><span class="strong" style="display:block">${repo}</span><span class="second" style="display:block;font-size:11px;line-height:14px">${esc(path)}</span></span></span><span style="font-size:12px;line-height:15px;display:flex">${edit ? button(edit) : K.tool('more', 'Rename, colour')}</span></div>${tabs ? `<div style="font-size:12px;line-height:15px;font-weight:400;padding-top:12px">${segmented(tabs, tab)}</div>` : ''}`;
  const saved = (text, end) => `<div class="lineh second" style="padding-top:14px;min-height:38px">${icon('file')}<span style="flex:1">${text}</span>${end}</div>`;
  const body = [
    saved('Saved in supacode.json and shared through git.', `<span>3 overridden</span>${button('Reset All…')}`),
    setGroup('Creating', plain('Base branch', popup('Automatic (main)')), inherits('Folder for new worktrees', '~/Code/worktrees'), own('Also copy', check('Ignored files', true) + check('Untracked files', true), 'Ignored files')),
    setGroup('After a merge', inherits('When a pull request is merged', 'Archive the worktree')),
    setGroup('Git hosting', plain('Service', popup('Automatic (GitHub)')), own('Merge method', popup('Squash'), 'Merge')),
    setGroup('Opening files', own('Open worktrees with', popup('Zed'), 'Automatic (Xcode)'), inherits('Open files with', 'Default app')),
  ].join('').replaceAll('class="setgroup"', 'class="setgroup" style="padding-top:12px"');

  const w = 460;
  const figure = (caption, html, surface) => `<figure style="margin:0"><figcaption style="margin:0 0 7px">${caption}</figcaption>${surface ? `<div class="surface term" style="width:${w}px">${html}</div>` : html}</figure>`;
  const column = (...list) => `<div style="display:flex;flex-direction:column;gap:24px">${list.join('')}</div>`;
  const rows = (html) => `<div style="margin:-6px 0">${html}</div>`;
  const branches = popover(`${field({ value: 'release', icon: 'search', focus: true })}<div style="padding-top:8px">${['release/2.4', 'release/2.3', 'release/2.2', 'chore/release-checklist'].map((b, i) => `<div class="r" aria-selected="${i === 0}">${K.branch(b).replace('class="pre"', 'class="pre" style="color:var(--text)"')}</div>`).join('')}</div><p class="second" style="padding:8px 8px 0;font-size:11px">4 of 312 branches</p>`, { width: 260 });
  const states = `<div class="mac k board" style="grid-template-columns:max-content max-content">${column(
    figure('supacode.json cannot be read: nothing is written over it', message({ inline: true, close: false, icon: 'warning', text: '<b class="strong">supacode.json has a mistake in line 14</b><br><span class="second">Your last good settings are used. Changes are off until it is fixed.</span>', actions: button('Open File') }), true),
    figure('A value of its own, with the way back', `${rows(own('After a merge', popup('Delete the worktree'), 'Archive the worktree'))}`, true),
    figure('Without a supacode.json', saved('Saved on this Mac only.', '<span>Nothing overridden</span>').replace('padding-top:14px;min-height:38px', ''), true),
    figure('A repository on another machine', `<div style="font-size:17px;line-height:22px">${header('ml-train', 'dev@build-box, ~/ml-train', 'Settings', 'Edit Connection…')}</div>${setGroup('Creating', plain('Base branch', popup('Automatic (main)')), setting('Also copy', `<span class="second">Not possible over SSH</span>${slot}`))}`, true),
    figure('Branches could not be loaded', rows(setting('Base branch', `<span class="red" style="font-size:12px">build-box did not answer</span>${button('Try Again')}`)), true))}${column(
    figure('The first choice always follows the global value', menu([{ title: 'Use global: Archive the worktree', checked: true }, '-', { title: 'Do nothing', checked: false }, { title: 'Archive the worktree', checked: false }, { title: 'Delete the worktree', checked: false, over: true }], { width: 260 })),
    figure('Base branch, with search', branches),
    figure('Reset All asks first', K.dialog({ title: 'Reset atlas-web to the global values?', text: 'Changes 3 settings: Also copy, Merge method and Open worktrees with. Scripts stay.', width: 434, actions: `<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button('Reset 3 Settings', { kind: 'primary', key: '↩' })}` })))}</div>`;

  Screens.define(53, {
    changed: 'A value that differs from the global one says “Overridden” and has a reset button; all others read “Global: …”. The page also shows where it is saved, and the editor can be changed back here.',
    cost: 'Every row that follows a global value needs this extra state, so it is a bigger change than moving rows.',
    css: '.s53 .surface .set:first-child { border-top: 0; }',
    drawings: [
      { label: 'One repository, with three values of its own', width: 900, height: 660, render: () => win({ selected: 'atlas-web', header: header('atlas-web', '~/Code/atlas-web'), body }) },
      { label: 'Choosing, resetting, remote and broken', width: 1000, height: 706, render: () => states },
    ],
  });
})();
