// A link from outside asks for something: the title and the button name the real action.
(() => {
  const { esc, button, dialog, icon } = K;
  const from = (more) => `<span class="lineh" style="align-items:flex-start"><span class="st">${icon('link')}</span><span>A link opened outside Supacode asks for this.${more ? ` ${more}` : ''}</span></span>`;
  const box = (text, height = '') => `<div style="border-radius:var(--r-control);background:var(--hover);box-shadow:inset 0 0 0 1px var(--line);display:flex;${height ? `height:${height}px` : 'padding:8px 10px'}">${height ? K.scroller(`<div class="num" style="white-space:pre-wrap;padding:8px 14px 8px 10px">${esc(text)}</div>`) : `<span class="num" style="white-space:pre-wrap">${esc(text)}</span>`}</div>`;
  const foot = (label, kind = 'primary', key = '') => `${button('Link Settings…', { kind: 'plain', title: 'Settings > Agents: when links ask' })}<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button(label, { kind, key })}`;
  const ask = ({ title, more = '', body = '', label, kind, key, width = 420 }) => dialog({ title, text: from(more), body, actions: foot(label, kind, key), width });
  const lost = (name, text) => `<div class="lineh" style="align-items:flex-start;padding:7px 0;border-top:1px solid var(--line)"><span class="st second">${name}</span><span>${text}</span></div>`;
  const long = ['set -e', 'npm ci', 'npm run build', 'npm run migrate:tiles', 'node scripts/copy-tiles.js --from data/tiles.db --to dist', 'npm test -- --run', 'npm run report', 'rm -rf dist/tmp'].join('\n');
  Screens.define(45, {
    changed: 'The title and the button say what will really happen, such as Delete, Run or Close, with the worktree or tab by name. Before, everything was called “Run Deeplink Command”.',
    cost: 'Small to medium effort. “Always allow” is gone from the question, because it also allowed deleting; it is now only in Settings. No action from a link has a key, so typing cannot start one by accident.',
    drawings: [
      { label: 'A link wants to delete a worktree', width: 1440, height: 900, render: () => K.win({ overlay: K.centered(dialog({ title: 'Delete feature/voice-memos?', width: 460, text: from('This cannot be undone. In field-notes, these will be lost:'),
        body: `<div style="border-bottom:1px solid var(--line)">${lost(icon('diff'), '5 changed files')}${lost(icon('branch'), '1 commit that is not pushed')}${lost(icon('file'), 'Ignored files: <span class="num second">.env, build</span>')}${lost(K.status('working'), 'Claude Code is working and will be stopped')}</div><div class="second">The local branch is deleted too, because it is checked out here.</div>`,
        actions: `${button('Archive Instead')}<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button('Delete Worktree', { kind: 'danger' })}` })) }) },
      { label: 'The other actions', width: 1356, height: 565, render: () => K.board([
        ['Run a command', ask({ title: 'Run a command in feature/offline-map-tiles?', body: box('npm run migrate:tiles'), label: 'Run Command' })],
        ['Open a tab with a command', ask({ title: 'Open a tab in feature/audit-trail?', more: 'The new tab starts with this command:', body: box('npm run dev'), label: 'Open Tab and Run' })],
        ['Run a script', ask({ title: 'Run the script Deploy preview?', more: 'It runs in feature/legend-panel:', body: box('./scripts/preview.sh'), label: 'Run Script' })],
        ['A long command scrolls', ask({ title: 'Run a command in feature/legend-panel?', more: 'The command has 8 lines:', body: box(long, 96), label: 'Run Command' })],
        ['Archive a worktree', ask({ title: 'Archive feature/route-planner?', more: 'Claude Code is working in it and will be stopped. Files and the branch stay.', label: 'Stop and Archive' })],
        ['Close a tab; a second link waits', ask({ title: 'Close the tab “Marker flicker”?', more: 'Codex is working in it and will be stopped.', body: '<div class="second">Another link is waiting. It is shown after this one.</div>', label: 'Close Tab', kind: 'danger' })],
      ], { columns: 3 }) },
    ],
  });
})();
