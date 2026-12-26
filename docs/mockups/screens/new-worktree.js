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
      name: 'Paradev style',
      improves: 'One box where each line is a worktree, so one or five take the same steps; repository and starting point sit below it as two small menus.',
      costs: 'Medium to large effort: a field that checks each line, and a queue that creates them one by one per repository. All lines share one repository and starting point.',
      closer: 'Fixed near-black greys instead of the terminal’s own background, and a geometric typeface in light weights instead of the system font. A prompt for the agent in the same box, which would be a new feature.',
      css: '.box { border: 1px solid var(--text-3); border-radius: 10px; background: var(--hover); padding: 6px 12px; } .ln { display: flex; align-items: center; gap: 8px; min-height: 32px; font-size: 15px; } .ln .num { width: 14px; color: var(--text-2); } .ln .ph { color: var(--text-2); } .ln .why { font-size: 12px; margin-left: auto; color: var(--text-2); } .caret { width: 1px; height: 17px; background: var(--strong); margin-right: -8px; } .ctx { display: flex; gap: 6px; align-items: center; margin-top: -6px; } .sheet { padding: 24px; }',
      render: () => {
        const line = (n, name, note = '') => `<div class="ln"><span class="num">${n}</span>${name ? `<span>${esc(name)}</span>` : '<i class="caret"></i><span class="ph">quiet-harbour</span>'}${note}</div>`;
        const form = (rows, create, enabled) => D.sheet({ title: 'New worktree', width: 500, body: `<div class="box" role="textbox" aria-multiline="true" aria-label="Names, one per line">${rows}</div><div class="ctx">${popup('atlas-web')}${popup('main')}<span class="spacer"></span><span class="secondary">⇧Return adds a line</span></div>`, actions: actions(create, enabled) });
        return D.wrap('b', D.states(['Opened with ⌘N', form(line(1, ''), 'Create', true)], ['Three at once, one name is taken', form(line(1, 'feature/print-view') + line(2, taken, `<span class="why">Exists, no worktree</span>${status('failed')}${button('Open it')}`) + line(3, 'fix/legend-overlap'), 'Create 3', false)]));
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
