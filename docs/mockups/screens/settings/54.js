(() => {
  const { esc, icon, tool, setGroup, segmented, field, button, popup, key, stripe, menu, dialog, popover } = K;
  const host = '<span class="end" style="font-size:11px">build-box</span>';
  const win = (o) => K.settings(o).replace('<span class="truncate">ml-train</span>', `$&${host}`);
  const mono = 'font:12px/18px ui-monospace,\'SF Mono\',Menlo,monospace';
  const tint = { run: 'green', check: 'yellow', bolt: 'red', warning: 'blue', edit: 'purple' };
  const mark = (name, quiet) => `<span style="flex:none;color:var(${quiet ? '--text-2' : `--m-${tint[name]}`})">${icon(name)}</span>`;
  // One line each: mark, name, first line of the command, key, arrow.
  const line = (name, label, command, { k = '', open = false, quiet = false, end = '', style = '' } = {}) => `<div class="set" role="button" aria-expanded="${open}" style="font-size:12px;${style}">${mark(name, quiet)}<span class="truncate" style="width:132px;flex:none;font-size:13px">${esc(label)}</span><span class="truncate second" style="flex:1;${command === null ? '' : mono}">${open ? '' : command === null ? 'Not set' : esc(command)}</span>${k ? key(k) : ''}${end || `<span class="second">${icon(open ? 'down' : 'right')}</span>`}</div>`;
  const code = (text, height = '') => `<div role="textbox" aria-label="Command" style="${mono};${height ? `height:${height}px;` : ''}display:flex;gap:12px;padding:8px 10px;border-radius:var(--r-control);background:var(--hover);box-shadow:inset 0 0 0 1px var(--text-2);white-space:pre"><span class="second" style="text-align:right">${text.map((_, i) => i + 1).join('\n')}</span><span>${text.map(esc).join('\n')}</span></div>`;
  const colours = (on) => `<span class="lineh" style="gap:4px">${['green', 'yellow', 'orange', 'red', 'purple', 'blue', 'gray'].map((c) => `<button title="${c[0].toUpperCase() + c.slice(1)}" aria-pressed="${c === on}" style="width:20px;height:20px;display:grid;place-items:center;border-radius:var(--r-control);${c === on ? 'box-shadow:inset 0 0 0 1px var(--text-2)' : ''}"><i style="width:10px;height:10px;border-radius:var(--r-row);background:var(--m-${c})"></i></button>`).join('')}</span>`;
  const editor = ({ name, colour, text, k }) => `<div style="display:flex;flex-direction:column;gap:10px;padding:2px 0 14px 24px">
    <div class="lineh">${field({ value: name, width: 170 })}${colours(colour)}<span class="spacer"></span>${k ? `<span class="second">Shortcut</span><button class="popup" title="Record another shortcut" style="padding-right:9px">${key(k)}</button>` : ''}</div>
    ${code(text)}
    <div class="lineh">${button('Variables', { icon: 'tag' })}<span class="second">Saved</span><span class="spacer"></span>${button('Remove…', { kind: 'plain' })}</div></div>`;
  const header = (repo, path, tabs = true) => `<div class="lineh" style="font-weight:400"><span class="lineh" style="flex:1">${stripe(repo)}<span><span class="strong" style="display:block">${repo}</span><span class="second" style="display:block;font-size:11px;line-height:14px">${esc(path)}</span></span></span><span style="font-size:12px;line-height:15px;display:flex">${K.tool('more', 'Rename, colour')}</span></div>${tabs ? `<div style="font-size:12px;line-height:15px;font-weight:400;padding-top:12px">${segmented(['Settings', 'Scripts'], 'Scripts')}</div>` : ''}`;
  const group = (title, end, ...rows) => `<div class="setgroup"><div class="lineh" style="min-height:24px;padding-bottom:4px"><span class="second" style="flex:1;font-weight:500">${title}</span>${end}</div>${rows.join('')}</div>`;
  const add = button('Add Script', { icon: 'plus' });
  const runText = ['source .env.local', 'npm install --prefer-offline', 'npm run dev -- --port 5173'];
  const auto = (one, two, three) => group('Runs automatically', '', line('download', 'After creating', one, { quiet: true }), line('archive', 'Before archiving', two, { quiet: true }), line('trash', 'Before deleting', three, { quiet: true }));
  const globals = [line('warning', 'Lint', 'npm run lint', { quiet: true, end: ' ' }), line('edit', 'Clean caches', 'rm -rf .cache dist', { quiet: true, end: ' ' })];
  const body = [
    auto('npm ci', 'docker compose down', null),
    group('Run by you', add, line('run', 'Run', '', { k: '⌘R', open: true }), editor({ name: 'Run', colour: 'green', text: runText, k: '⌘R' }), line('check', 'Test', 'npm test'), line('bolt', 'Deploy preview', './scripts/preview.sh --branch "$(git branch --show-current)"')),
    group('For every repository', button('Edit Global Scripts', { kind: 'plain' }), ...globals),
  ].join('');
  const globalBody = `<p class="second" style="padding-top:4px;font-size:13px;line-height:18px">These scripts are in the Run menu of every repository.</p>${group('Run by you', add, line('warning', 'Lint', 'npm run lint'), line('edit', 'Clean caches', 'rm -rf .cache dist'), line('edit', 'Update everything', 'git fetch --all --prune'), line('check', 'Quick check', 'make format && make lint && make test'))}`;

  const w = 420;
  const figure = (caption, html, surface) => `<figure style="margin:0"><figcaption style="margin:0 0 7px">${caption}</figcaption>${surface ? `<div class="surface term" style="width:${w}px">${html}</div>` : html}</figure>`;
  const column = (...list) => `<div style="display:flex;flex-direction:column;gap:24px">${list.join('')}</div>`;
  const variable = (name, text) => `<div class="lineh" style="padding:5px 0;border-top:1px solid var(--line)"><span style="flex:1;min-width:0"><span style="display:block;${mono}">${name}</span><span class="second" style="font-size:11px">${text}</span></span>${tool('copy', `Copy ${name}`)}</div>`;
  const dragged = `<div style="margin:-6px 0">${line('run', 'Run', 'npm run dev')}<div style="margin:0 -6px;padding:0 6px;border-radius:var(--r-control);background:var(--raised);box-shadow:0 0 0 1px var(--line-2),var(--cast)">${line('bolt', 'Deploy preview', './scripts/preview.sh', { style: 'border:0' })}</div>${line('check', 'Test', 'npm test', { style: 'border:0' })}</div>`;
  const states = `<div class="mac k board" style="grid-template-columns:max-content max-content">${column(
    figure('A folder without git', `<div style="font-size:17px;line-height:22px">${header('field-notes', '~/Documents/recipes', false).replace('>field-notes<', '>recipes<')}</div>${group('Runs automatically', '', line('trash', 'Before deleting', null, { quiet: true }))}${group('Run by you', add, '<p class="second" style="padding:10px 0 4px;border-top:1px solid var(--line)">No scripts yet. The first Run script gets ⌘R.</p>')}`, true),
    figure('Add Script: a kind that exists is off', menu([{ title: 'Run', icon: 'run', off: true, end: 'Added' }, { title: 'Test', icon: 'check', off: true, end: 'Added' }, { title: 'Deploy', icon: 'bolt', over: true }, { title: 'Lint', icon: 'warning' }, { title: 'Format', icon: 'list' }, '-', { title: 'Custom', icon: 'edit' }], { width: 220 })))}${column(
    figure('Dragging changes the order, here and in the Run menu', dragged, true),
    figure('Variables for this script', popover(`<p class="strong" style="padding-bottom:6px">Variables</p>${variable('SUPACODE_WORKTREE_PATH', 'The folder of this worktree')}${variable('SUPACODE_ROOT_PATH', 'The folder of the repository')}`, { width: 300 })),
    figure('Remove asks first', dialog({ title: 'Remove “Deploy preview”?', text: 'The command is deleted from supacode.json. This cannot be undone here.', width: w, actions: `<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button('Remove Script', { kind: 'danger' })}` })))}</div>`;

  Screens.define(54, {
    changed: 'Scripts are one line each in two groups, “Runs automatically” and “Run by you”. A click opens one editor; before, every editor was open all the time.',
    cost: 'You see only the first line of each command until you open it.',
    css: '.s54 .surface .set:first-child { border-top: 0; }',
    drawings: [
      { label: 'Scripts of a repository, one open', width: 900, height: 710, render: () => win({ selected: 'atlas-web', header: header('atlas-web', '~/Code/atlas-web'), body }) },
      { label: 'Scripts for every repository', width: 900, height: 440, render: () => win({ selected: 'Scripts', body: globalBody }) },
      { label: 'Adding, ordering, removing, and a plain folder', width: 912, height: 568, render: () => states },
    ],
  });
})();
