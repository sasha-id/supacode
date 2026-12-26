// Delete worktree: one with work, several, and the smaller cases.
(() => {
  const { esc, button, dialog, icon, status, byId } = K;
  const w = (branch, repo = 'atlas-web') => byId(`${repo}/${branch}`);
  const mono = (list) => `<span class="num second" style="white-space:normal">${list.map(esc).join(', ')}</span>`;
  const lost = (mark, title, detail) => `<div class="lineh" style="align-items:flex-start;padding:8px 0;border-top:1px solid var(--line)"><span class="st second">${mark}</span><div style="min-width:0;display:flex;flex-direction:column;gap:2px"><span>${title}</span>${detail}</div></div>`;
  const note = (html) => `<div class="second">${html}</div>`;
  const foot = (label, { archive = true, off = false } = {}) => `${archive ? button('Archive Instead') : ''}<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button(label, { kind: 'danger', key: '⌘↩', disabled: off })}`;
  const one = () => dialog({
    title: 'Delete feature/offline-map-tiles?', width: 460, text: 'This cannot be undone. These exist only in this worktree and will be lost:',
    body: `<div style="border-bottom:1px solid var(--line)">${lost(icon('diff'), '3 changed files', mono(['src/tiles/TileStore.ts', 'src/worker/cache.ts', 'package.json']))}${lost(icon('branch'), '2 commits that are not pushed', '<span class="second">Store tiles by region; Drop the oldest region at 50 MB</span>')}${lost(icon('file'), '4 ignored files and folders', mono(['.env', '.env.local', 'data/tiles.db', 'node_modules']))}${lost(status('waiting'), 'Claude Code needs you', '<span class="second">It will be stopped, with 2 other terminals</span>')}</div>${note('The local branch is deleted too, because it is checked out here. Pull request #318 stays open.')}`,
    actions: foot('Delete Worktree'),
  });
  const line = (branch, sub) => K.row(w(branch), { sub, end: '' });
  const several = () => dialog({
    title: 'Delete 5 worktrees?', text: 'This cannot be undone. Three of them hold something that exists nowhere else.',
    body: `<div style="margin:0 -8px">${K.head('Will be lost', 3)}${line('feature/offline-map-tiles', '3 changed files, 2 commits, .env, Claude Code needs you')}${line('bugfix/route-planner-forgets-the-second-stop', '6 changed files, .env, Codex is working')}${line('bugfix/legend-loses-its-place-after-a-reload', '1 changed file')}${K.head('Nothing to lose', 2)}${K.row(w('feature/legend-panel'), { end: '' })}${K.row(w('docs/getting-started'), { end: '' })}</div>${note('Both agents will be stopped. The five local branches are deleted too, because each is checked out in its worktree.')}`,
    actions: foot('Delete 5 Worktrees'),
  });
  const small = (title, text, body, actions) => dialog({ title, text, body, actions });
  Screens.define(42, {
    changed: 'The question names the worktree and lists what is lost: changed files, commits that are not pushed, ignored files such as .env, and the agent that stops. Archiving is offered as the safe way out.',
    cost: 'Medium effort: one Git check per worktree when the question opens, so on a large or remote repository the list can take a moment. Return no longer deletes, ⌘↩ does.',
    css: '.s42 .board > figure:first-child { grid-row: span 2; }',
    drawings: [
      { label: 'One worktree with work in it', width: 1440, height: 900, render: () => K.win({ overlay: K.centered(one()) }) },
      { label: 'Several at once, and the smaller cases', width: 1356, height: 775, render: () => K.board([
        ['Several at once, those with something to lose first', several()],
        ['Nothing to lose', small('Delete feature/legend-panel?', 'Nothing is lost: no changed files, no ignored files, and every commit is pushed.', note('The folder and its local branch are deleted.'), foot('Delete Worktree'))],
        ['The branch is not checked out here', small('Delete feature/smaller-corners?', 'Nothing is lost: no changed files and no ignored files.', note('The local branch stays, because this folder has another one checked out: main-before-corners.'), foot('Delete Worktree'))],
        ['While Git is asked', small('Delete feature/smaller-batches?', '', `<div class="lineh second">${status('working')}Looking for work that would be lost…</div>`, foot('Delete Worktree', { off: true }))],
        ['Git gives no answer', small('Delete feature/smaller-batches?', 'Supacode could not check this worktree. Changed files, commits and ignored files in it may be lost.', '', foot('Delete Anyway'))],
        ['Several, nothing to lose', small('Delete 3 worktrees?', 'Nothing is lost: no changed files, no ignored files, and every commit is pushed.', `<div style="margin:0 -8px">${['bugfix/legend-scrolls-behind-the-toolbar', 'docs/getting-started', 'feature/legend-panel'].map((b) => K.row(w(b), { end: '' })).join('')}</div>`, foot('Delete 3 Worktrees'))],
        ['The folder is already gone', small('Delete spike/draw-the-map-without-a-library?', 'Its folder is missing, so only the entry in the list and the local branch are left. 1 commit is not pushed and will be lost.', '', foot('Delete Worktree', { archive: false }))],
        ['The main worktree', small('main cannot be deleted', 'It is the folder of the repository itself. You can remove atlas-web from Supacode; its files stay on disk.', '', `<span class="spacer"></span>${button('OK', { kind: 'primary', key: '↩' })}`)],
      ], { columns: 3 }) },
    ],
  });
})();
