(() => {
  const { setting, setGroup, popup, toggle, segmented, field, button, check, key, stripe, dialog, icon } = K;
  const host = '<span class="end" style="font-size:11px">build-box</span>';
  const win = (o) => K.settings(o).replace('<span class="truncate">ml-train</span>', `$&${host}`);
  const sw = (label, on, note) => setting(label, toggle(on, label), note);
  // The way from a global value to the repositories that ignore it.
  const others = (n) => `<button class="btn plain" title="Show these repositories" style="padding:0 6px;font-size:11px">${n} ${n === 1 ? 'repository differs' : 'repositories differ'}</button>`;
  const general = [
    setGroup('Look', setting('Appearance', segmented(['System', 'Light', 'Dark'], 'System')), setting('Text size', segmented(['Regular', 'Large', 'Extra Large'], 'Regular')), sw('Animations', true)),
    setGroup('App', setting('Show Supacode in', segmented(['Dock', 'Menu Bar', 'Both'], 'Both')), setting('Show Supacode from any app', key('⌃⌥Space') + button('Change…', { title: 'Opens Shortcuts' }))),
    setGroup('Opening files', setting('Open worktrees with', others(3) + popup('Automatic (Xcode)')), setting('Open files with', popup('Default app'), 'For files you click in the file tree or in a terminal.')),
  ].join('');
  const worktrees = [
    '<p class="second" style="padding-top:6px;font-size:13px;line-height:18px">After a merge the worktree is archived. It is deleted 7 days later, with its local branch.</p>',
    setGroup('Creating', sw('Ask for a branch name', true), sw('Fetch first', true, 'Starts from the newest state of the remote branch.'),
      setting('Folder for new worktrees', field({ value: '~/Code/worktrees', width: 210 }) + button('Choose…'), 'For example ~/Code/worktrees/atlas-web/legend-panel'),
      setting('Also copy', check('Ignored files', true) + check('Untracked files'), 'A supaignore file in the repository can leave files out.')),
    setGroup('After a merge', setting('When a pull request is merged', others(2) + popup('Archive the worktree'))),
    setGroup('Cleaning up', setting('Delete archived worktrees', popup('After 7 days'), 'Changes that were never committed are lost, and so are ignored files such as .env.'),
      sw('Delete the local branch too', true, 'Only the branch checked out in that worktree. The branch on GitHub or GitLab stays.')),
  ].join('');

  const w = 420;
  const differs = (repo, value) => `<div class="r" style="height:26px">${stripe(repo)}<span>${repo}</span><span class="end">${value}${icon('right')}</span></div>`;
  const figure = (caption, html, surface) => `<figure style="margin:0"><figcaption style="margin:0 0 7px">${caption}</figcaption>${surface ? `<div class="surface" style="width:${w}px"><div style="margin:-6px 0">${html}</div></div>` : html}</figure>`;
  const column = (...list) => `<div style="display:flex;flex-direction:column;gap:24px">${list.join('')}</div>`;
  const states = `<div class="mac k board" style="grid-template-columns:max-content max-content">${column(
    figure('A shorter period asks first and names what goes', dialog({ title: 'Delete 2 archived worktrees now?', width: w, text: 'They were archived more than 7 days ago. Uncommitted changes, ignored files such as .env and their local branches are lost.',
      body: `<div>${[['atlas-web', 'fix/print-margins', 'atlas-web, 1 changed file'], ['ledger-api', 'chore/rename-accounts-table', 'ledger-api, all committed']].map(([r, b, t]) => `<div class="r" style="height:26px">${stripe(r)}${K.branch(b)}<span class="end">${t}</span></div>`).join('')}</div>`,
      actions: `${button('Keep Them')}<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button('Delete Worktrees', { kind: 'danger' })}` })),
    figure('“2 repositories differ” lists them', K.popover(`<p class="second" style="padding:0 8px 6px">When a pull request is merged</p>${differs('ledger-api', 'Delete')}${differs('ml-train', 'Do nothing')}`, { width: 300 })))}${column(
    figure('What to do after a merge', K.menu([{ title: 'Do nothing', checked: false }, { title: 'Archive the worktree', checked: true, over: true }, { title: 'Delete the worktree', checked: false }], { width: 230 })),
    figure('The folder cannot be used', setting('Folder for new worktrees', field({ value: '/Volumes/Work/worktrees', width: 180, wrong: true }) + button('Choose…')) + '<p class="red" style="padding:0 0 8px;font-size:11px;line-height:14px">This folder does not exist. New worktrees go to the built-in folder until you choose another.</p>', true),
    figure('Everything off: the sentence follows', '<p class="second" style="padding:6px 0;font-size:13px;line-height:18px">After a merge the worktree stays. Archived worktrees are kept until you delete them.</p>', true),
    figure('Supacode stays reachable', setting('Show Supacode in', segmented(['Dock', 'Menu Bar', 'Both'], 'Menu Bar'), 'Without the Dock icon there is no number for agents that need you.'), true))}</div>`;

  Screens.define(52, {
    changed: 'General keeps only looks, the app itself and opening files, with plain controls instead of six pictures. Worktrees follows one worktree from creating to cleaning up, and says in one sentence what happens after a merge.',
    cost: 'Closing and quitting move to Terminal. The two privacy switches go, because the code shows no effect in builds made from this fork; say so if you want them back.',
    css: '.s52 .surface .set:first-child { border-top: 0; }',
    drawings: [
      { label: 'Worktrees', width: 900, height: 570, render: () => win({ selected: 'Worktrees', body: worktrees }) },
      { label: 'General', width: 900, height: 500, render: () => win({ selected: 'General', body: general }) },
      { label: 'Questions, lists and mistakes', width: 912, height: 516, render: () => states },
    ],
  });
})();
