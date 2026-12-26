(() => {
  const { esc, icon, setting, setGroup, popup, toggle, field, button, check, key, stripe, head } = K;
  const host = '<span class="end" style="font-size:11px">build-box</span>';
  const win = (o) => K.settings(o).replace('<span class="truncate">ml-train</span>', `$&${host}`);
  const hit = (text, word, { on = false, end = '' } = {}) => {
    const i = text.toLowerCase().indexOf(word);
    const name = i < 0 ? esc(text) : `${esc(text.slice(0, i))}<b class="strong">${esc(text.slice(i, i + word.length))}</b>${esc(text.slice(i + word.length))}`;
    return `<div class="r" aria-selected="${on}" style="padding-left:8px" title="${esc(text)}"><span class="truncate">${name}</span>${end ? `<span class="end">${end}</span>` : ''}</div>`;
  };
  const place = (mark, label) => `<div class="h" style="align-items:center;padding:4px 8px 0;height:27px">${mark}<span class="label">${esc(label)}</span></div>`;
  const found = `<div class="scroll">${place(icon('branch'), 'Worktrees')}${hit('When a pull request is merged', 'delete')}${hit('Delete archived worktrees', 'delete', { on: true })}${hit('Delete the local branch too', 'delete')}
    ${place(icon('keyboard'), 'Shortcuts')}${hit('Delete worktree', 'delete', { end: key('⇧⌘⌫') })}
    ${place(stripe('atlas-web'), 'atlas-web')}${hit('Before deleting', 'delet')}
    ${place(stripe('ledger-api'), 'ledger-api')}${hit('When a pull request is merged', 'delete')}</div>`;
  const marked = (html) => `<div style="margin:0 -12px;padding:0 12px;border-radius:var(--r-control);background:var(--on)">${html}</div>`;
  const page = [
    setGroup('Creating', setting('Ask for a branch name', toggle(true, 'Ask for a branch name')), setting('Fetch first', toggle(true, 'Fetch first')),
      setting('Folder for new worktrees', field({ value: '~/Code/worktrees', width: 210 }) + button('Choose…')),
      setting('Also copy', check('Ignored files', true) + check('Untracked files'))),
    setGroup('After a merge', setting('When a pull request is merged', popup('Archive the worktree'))),
    setGroup('Cleaning up', marked(setting('Delete archived worktrees', popup('After 7 days'), 'Changes that were never committed are lost, and so are ignored files such as .env.')),
      setting('Delete the local branch too', toggle(true, 'Delete the local branch too'), 'Only the branch checked out in that worktree. The branch on GitHub or GitLab stays.')),
  ].join('');

  const rail = (query, body, height, width = 190) => `<div style="width:${width}px;height:${height}px;display:flex;flex-direction:column">${field({ value: query, placeholder: 'Search settings', icon: 'search', focus: Boolean(query) })}<div style="height:8px;flex:none"></div>${body}</div>`;
  const rest = `${K.panes.map(([i, label]) => `<div class="r" style="height:25px" aria-selected="${label === 'Notifications'}">${icon(i)}<span>${label}</span></div>`).join('')}${head('Repositories', '')}${K.repositories.map((r) => `<div class="r" style="height:25px">${stripe(r.id)}<span class="truncate">${r.id}</span>${r.id === 'ml-train' ? host : ''}</div>`).join('')}`;
  const figure = (caption, html, style = '') => `<figure style="${style}"><figcaption>${caption}</figcaption><div class="surface">${html}</div></figure>`;
  const palette = `<div style="width:300px;height:284px">${field({ value: 'settings', icon: 'search', focus: true })}<div style="height:8px"></div>${[['gear', 'Settings', '⌘,'], ['branch', 'Settings for atlas-web'], ['agent', 'Settings: Agents'], ['bell', 'Settings: Notifications'], ['terminal', 'Settings: Terminal'], ['branch', 'Settings: Worktrees']]
    .map(([i, label, k], n) => `<div class="r" aria-selected="${n === 0}">${n === 1 ? `<span class="st">${stripe('atlas-web')}</span>` : icon(i)}<span>${label}</span>${k ? `<span class="end">${key(k)}</span>` : ''}</div>`).join('')}</div>`;
  const states = `<div class="mac k board" style="grid-template-columns:repeat(3, max-content);grid-template-rows:max-content max-content">
    ${figure('Opens where you left it', rail('', rest, 640), 'grid-row:span 2')}
    ${figure('Everyday words work too', rail('kill', `${place(icon('terminal'), 'Terminal')}${hit('When quitting', 'kill', { on: true })}${hit('Ask before quitting', 'kill')}${hit('Ask before closing a tab', 'kill')}`, 284))}
    ${figure('From the command palette', palette)}
    ${figure('Search also finds repositories', rail('ledger', `${head('Repositories', '')}<div class="r" style="height:25px" aria-selected="true">${stripe('ledger-api')}<span><b class="strong">ledger</b>-api</span></div>`, 284))}
    ${figure('Nothing found', rail('tiels', K.empty({ title: 'No results for “tiels”', text: 'Try another word.' }), 284, 300))}</div>`;

  Screens.define(50, {
    changed: 'One search covers every setting, shortcut and repository, and a result opens its page with the row marked. Each repository takes one row instead of up to three.',
    cost: 'Every setting needs a short list of search words that has to be kept up to date.',
    drawings: [
      { label: 'Searching: results on the left, the chosen setting marked in its page', width: 900, height: 540, render: () => win({ selected: 'Worktrees', query: 'delete', side: found, body: page }) },
      { label: 'The sidebar in other situations', width: 850, height: 734, render: () => states },
    ],
  });
})();
