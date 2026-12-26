// New worktree: ready to create, and a name that is already taken.
(() => {
  const { button, field, popup, esc, status } = UI;
  const taken = 'feature/scale-bar';
  const actions = (create, enabled = true) => button('Cancel', '', 'title="Cancel (Esc)"') + button(create, 'primary', enabled ? `title="${create} (Return)"` : 'disabled');
  Viewer.define('new-worktree', {
    a: {
      name: 'Native',
      improves: 'An empty name gets a made-up one, so ⌘N and Return are enough; errors appear in the sheet and nothing you typed is lost.',
      costs: 'Medium effort: every check must run before the sheet closes. No effect on speed. Several worktrees still go one after another, with the sheet staying open.',
      css: '.fr { display: grid; grid-template-columns: 90px 1fr; gap: 10px; align-items: center; } .fr > .l { text-align: right; } .opt { display: flex; gap: 6px; align-items: center; } .fr .error { grid-column: 2; }',
      render: () => {
        const form = (value, note, enabled) => D.sheet({ title: 'New Worktree', width: 460, body: `<div class="fr"><span class="l">Repository</span><span>${popup('atlas-web')}</span><span class="l">Name</span>${field('Name', value, 'quiet-harbour')}${note}<span class="l">Start from</span><span>${popup('main')}</span><span class="l"></span><label class="opt"><input type="checkbox">Keep open to add another</label></div><span class="secondary">› More options</span>`, actions: actions('Create', enabled) });
        return D.wrap('a', D.states(['Opened with ⌘N', form('', '', true)], ['The name is taken', form(taken, `<div class="error">${status('failed')}<span>This branch exists and has no worktree.</span>${button('Open It')}</div>`, false)]));
      },
    },
    b: {
      name: 'Compact',
      improves: 'Several worktrees in one go: each line is one, Return adds the next, and a problem is shown on its own line.',
      costs: 'Large effort: a new table and a queue that creates them one by one per repository, so a big one is not slowed down. More than you need for a single worktree.',
      css: '.wide { width: 46%; } .fix { width: 24px; } td .mac-popup { background: none; padding: 0; } td .icon.mark { display: block; }',
      render: () => {
        const line = (name, repo, note = '') => `<tr><td class="fix">${note ? status('failed') : ''}</td><td class="wide">${field('Name', name, 'quiet-harbour')}</td><td>${popup(repo)}</td><td>${note || popup('main')}</td></tr>`;
        const table = (rows, create, enabled) => D.sheet({ title: 'New Worktrees', width: 530, body: `<table><thead><tr><th class="fix"></th><th class="wide">Name</th><th>Repository</th><th>Start from</th></tr></thead><tbody>${rows}</tbody></table>`, actions: `<span class="secondary" style="margin-right:auto">Return adds a line, ⌘Return creates</span>${button('Cancel')}${button(create, 'primary', enabled ? '' : 'disabled')}` });
        return D.wrap('b', D.states(['Opened with ⌘N', table(line('', 'atlas-web'), 'Create', true)], ['Three at once, one name is taken', table(line('feature/print-view', 'atlas-web') + line(taken, 'atlas-web', button('Open Existing')) + line('fix/late-fees', 'ledger-api'), 'Create 3', false)]));
      },
    },
    c: {
      name: 'Calm',
      improves: 'One field and one sentence; repository and starting point are in the sentence and can be changed there.',
      costs: 'Little effort, no effect on speed. Folder, tracking and other options move to Settings or the command line, so rare cases take longer.',
      css: '.say2 { font-size: 14px; line-height: 28px; } .say2 .mac-popup { background: var(--fill); }',
      render: () => {
        const form = (value, note, enabled) => D.sheet({ title: 'What are you working on?', width: 460, body: `${field('Name', value, 'quiet-harbour')}${note}<div class="say2 secondary">A new worktree in ${popup('atlas-web')} from ${popup('main')}</div>`, actions: actions('Create', enabled) });
        return D.wrap('c', D.states(['Opened with ⌘N', form('', '', true)], ['The name is taken', form(taken, `<div class="error">${status('failed')}<span>“${esc(taken)}” already exists, without a worktree.</span>${button('Open It')}</div>`, false)]));
      },
    },
  });
})();
