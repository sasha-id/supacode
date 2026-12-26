// Delete worktree: work to lose, several at once, and no work to lose.
(() => {
  const { button, esc, status } = UI;
  const items = MOCK.deletion.map((d) => ({ ...d, w: D.byId(d.id) }));
  const [one, , safe] = items;
  const count = (n, noun) => `${n} ${noun}${n === 1 ? '' : 's'}`;
  const busy = (w) => (w.state === 'waiting' ? `${D.agentName(w)} is waiting for you in it` : w.state === 'working' ? `${D.agentName(w)} is still working in it` : '');
  const losses = ({ files, commits }) => [files.length && `${count(files.length, 'changed file')}`, commits && `${count(commits, 'commit')} not pushed`].filter(Boolean);
  const cancel = button('Cancel', '', 'title="Cancel (Esc or Return)"');
  const remove = (label) => button(label, 'destructive', `title="${label} (⌘Return)"`);
  const clean = 'No uncommitted or unpushed work';
  const ignored = 'Ignored files such as .env are deleted too.';
  Viewer.define('delete-worktree', {
    a: {
      name: 'Native',
      improves: 'The question names the worktree and lists what would be lost, or says that no work would be; Return cancels.',
      costs: 'Medium effort: one Git check per worktree when the question opens, a short wait on a large repository. No cost otherwise. ⌘Return replaces Return for deleting.',
      css: '.loss li { padding: 3px 0; } .loss li::before { content: "•"; } .opt { display: flex; gap: 6px; align-items: center; } .many { display: flex; flex-direction: column; gap: 10px; }',
      render: () => D.wrap('a', D.states(
        ['Something would be lost', D.sheet({ title: `Delete “${esc(one.w.branch)}”?`, width: 420, body: `<p>This will be lost for good:</p><ul class="loss">${losses(one).map((l) => `<li>${esc(l)}</li>`).join('')}</ul><p>${esc(busy(one.w))} and will be stopped. ${ignored}</p><label class="opt"><input type="checkbox" checked>Delete the local branch too</label>`, actions: cancel + remove('Delete') })],
        ['Several at once', D.sheet({ title: `Delete ${items.length} worktrees?`, width: 440, body: `<div class="many">${items.map((d) => `<div><b>${D.mid(d.w.branch)}</b><span class="secondary">${esc([...losses(d), busy(d.w)].filter(Boolean).join(', ') || clean)}</span></div>`).join('')}</div><p>${ignored}</p><label class="opt"><input type="checkbox" checked>Delete the local branches too</label>`, actions: cancel + remove('Delete 3') })],
        ['No work would be lost', D.sheet({ title: `Delete “${esc(safe.w.branch)}”?`, width: 420, body: `<p>${clean}. ${ignored}</p><label class="opt"><input type="checkbox" checked>Delete the local branch too</label>`, actions: cancel + remove('Delete') })])),
    },
    b: {
      name: 'Paradev style',
      improves: 'The name is the heading; below it a short table counts what would be lost, and with several worktrees you can untick one before deleting the rest.',
      costs: 'Medium to large effort: the same Git checks as A plus a table with choices and own buttons. Red appears only on the numbers, so the Delete button itself warns less.',
      closer: 'Fixed near-black greys instead of the terminal’s own background, and a geometric typeface in light weights instead of the system font.',
      css: '.fix { width: 24px; } .n { width: 70px; } .who { width: 104px; } td input { display: block; margin: 0; } .sheet p { color: var(--text-2); } .top { color: var(--text-2); margin-bottom: -12px; } .facts2 { display: grid; grid-template-columns: 130px 1fr; } .facts2 > * { padding: 8px 0; border-top: 1px solid var(--separator); } .facts2 > .label { color: var(--text-2); }',
      render: () => {
        const l = D.b.label;
        const sheet = (label, title, body, action) => D.sheet({ title, width: 520, body, actions: cancel + button(action, 'primary', `title="${action} (⌘Return)"`) }).replace('<h2>', `<div class="top">${l(label)}</div><h2>`);
        const facts = `<div class="facts2">${l('Changed files')}<span><b class="num t-red">${one.files.length}</b> <span class="secondary">${one.files.map((f) => esc(f.split('/').pop())).join(', ')}</span></span>${l('Not pushed')}<span><b class="num t-red">${one.commits}</b> <span class="secondary">commits</span></span>${l('Agent')}<span class="line">${status(one.w.state)}${esc(busy(one.w))}</span></div><p>Files and commits are lost for good, and the agent is stopped. ${ignored}</p>`;
        const table = `<table><thead><tr><th class="fix"></th><th>${l('Worktree')}</th><th class="n">${l('Files')}</th><th class="n">${l('Commits')}</th><th class="who">${l('Agent')}</th></tr></thead><tbody>${items.map((d) => `<tr><td class="fix"><input type="checkbox" checked aria-label="Delete ${esc(d.w.branch)}"></td><td>${D.mid(d.w.branch, 8)}</td><td class="n num ${d.files.length ? 't-red' : 'secondary'}">${d.files.length}</td><td class="n num ${d.commits ? 't-red' : 'secondary'}">${d.commits}</td><td class="who"><span class="line">${d.w.agent ? `${status(d.w.state)}${MOCK.states[d.w.state]}` : '<span class="secondary">None</span>'}</span></td></tr>`).join('')}</tbody></table><p>Files and commits are lost for good, and agents are stopped. ${ignored}</p>`;
        return D.wrap('b', D.states(['Something would be lost', sheet('Delete worktree', esc(one.w.branch), facts, 'Delete')], ['Several at once', sheet('Delete', `${items.length} worktrees`, table, 'Delete 3')], ['No work would be lost', sheet('Delete worktree', esc(safe.w.branch), `<div class="facts2">${l('Changed files')}<span class="num">0</span>${l('Not pushed')}<span class="num">0</span>${l('Agent')}<span class="secondary">None</span></div><p>${clean}. ${ignored}</p>`, 'Delete')]));
      },
    },
    c: {
      name: 'Calm',
      improves: 'One plain sentence says what goes, and archiving, which keeps the files, is offered as the safe way out.',
      costs: 'Little effort on top of the same Git check as A. The sentence gets long when much would be lost, and there is a third button to read.',
      css: '.sheet p { font-size: 14px; line-height: 21px; }',
      render: () => D.wrap('c', D.states(
        ['Something would be lost', D.sheet({ title: `Delete ${esc(one.w.branch)}?`, width: 470, body: `<p>${count(one.files.length, 'changed file')} and ${count(one.commits, 'commit')} that exist nowhere else will be lost. ${esc(busy(one.w))} and will be stopped. ${ignored}</p>`, actions: `<span style="margin-right:auto">${remove('Delete')}</span>${cancel}${button('Archive Instead', 'primary')}` })],
        ['Several at once', D.sheet({ title: `Delete ${items.length} worktrees?`, width: 470, body: `<p>Work would be lost in two of them, <b>${esc(items[0].w.branch)}</b> and <b>${esc(items[1].w.branch)}</b>. <b>${esc(safe.w.branch)}</b> has no uncommitted or unpushed work. ${ignored}</p>`, actions: `<span style="margin-right:auto">${remove('Delete All')}</span>${cancel}${button('Delete Only the Safe One', 'primary')}` })],
        ['No work would be lost', D.sheet({ title: `Delete ${esc(safe.w.branch)}?`, width: 470, body: `<p>${clean}. ${ignored}</p>`, actions: `<span style="margin-right:auto">${remove('Delete')}</span>${cancel}${button('Archive Instead', 'primary')}` })])),
    },
  });
})();
