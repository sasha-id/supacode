// Delete worktree: something to lose, several at once, and nothing to lose.
(() => {
  const { button, esc, status } = UI;
  const items = MOCK.deletion.map((d) => ({ ...d, w: D.byId(d.id) }));
  const [one] = items;
  const count = (n, noun) => `${n} ${noun}${n === 1 ? '' : 's'}`;
  const busy = (w) => (w.state === 'waiting' ? `${D.agentName(w)} is waiting for you in it` : w.state === 'working' ? `${D.agentName(w)} is still working in it` : '');
  const losses = ({ files, commits }) => [files.length && `${count(files.length, 'changed file')}`, commits && `${count(commits, 'commit')} not pushed`].filter(Boolean);
  const cancel = button('Cancel', '', 'title="Cancel (Esc or Return)"');
  const remove = (label) => button(label, 'destructive', `title="${label} (⌘Return)"`);
  const gone = D.message(`Deleted ${esc(items[2].w.branch)}. Nothing was lost.`);
  Viewer.define('delete-worktree', {
    a: {
      name: 'Native',
      improves: 'The question names the worktree and lists what would be lost; Return cancels, and deleting something with nothing to lose asks nothing.',
      costs: 'Medium effort: one Git check per worktree when the question opens, a short wait on a large repository. No cost otherwise. ⌘Return replaces Return for deleting.',
      css: '.loss li { padding: 3px 0; } .loss li::before { content: "•"; } .opt { display: flex; gap: 6px; align-items: center; } .many { display: flex; flex-direction: column; gap: 10px; }',
      render: () => D.wrap('a', D.states(
        ['Something would be lost', D.sheet({ title: `Delete “${esc(one.w.branch)}”?`, width: 420, body: `<p>This will be lost for good:</p><ul class="loss">${losses(one).map((l) => `<li>${esc(l)}</li>`).join('')}</ul><p>${esc(busy(one.w))} and will be stopped.</p><label class="opt"><input type="checkbox" checked>Delete the local branch too</label>`, actions: cancel + remove('Delete') })],
        ['Several at once', D.sheet({ title: `Delete ${items.length} worktrees?`, width: 440, body: `<div class="many">${items.map((d) => `<div><b>${D.mid(d.w.branch)}</b><span class="secondary">${esc([...losses(d), busy(d.w)].filter(Boolean).join(', ') || 'Nothing would be lost')}</span></div>`).join('')}</div><label class="opt"><input type="checkbox" checked>Delete the local branches too</label>`, actions: cancel + remove('Delete 3') })],
        ['Nothing would be lost: no question, only a message', gone])),
    },
    b: {
      name: 'Compact',
      improves: 'A table shows files, commits and agent for each worktree side by side, and you can untick one before deleting the rest.',
      costs: 'Medium to large effort: the same Git checks as A plus a table with choices. For a single worktree it is more than the question needs.',
      css: '.fix { width: 24px; } .n { width: 58px; } .who { width: 118px; } .files { margin: 0; color: var(--text-2); line-height: 17px; } td input { display: block; margin: 0; }',
      render: () => {
        const table = (list) => `<table><thead><tr><th class="fix"></th><th>Worktree</th><th class="n">Files</th><th class="n">Commits</th><th class="who">Agent</th></tr></thead><tbody>${list.map((d) => `<tr><td class="fix"><input type="checkbox" checked aria-label="Delete ${esc(d.w.branch)}"></td><td>${D.mid(d.w.branch, 8)}</td><td class="n num ${d.files.length ? 't-red' : 'secondary'}">${d.files.length}</td><td class="n num ${d.commits ? 't-red' : 'secondary'}">${d.commits}</td><td class="who"><span class="line">${d.w.agent ? `${status(d.w.state)}${MOCK.states[d.w.state]}` : '<span class="secondary">None</span>'}</span></td></tr>`).join('')}</tbody></table>`;
        return D.wrap('b', D.states(
          ['Something would be lost', D.sheet({ title: `Delete ${esc(one.w.branch)}`, width: 520, body: `${table([one])}<p class="files mono">${one.files.map(esc).join('<br>')}</p><span>Changed files and commits that were not pushed are lost for good.</span>`, actions: cancel + remove('Delete') })],
          ['Several at once', D.sheet({ title: 'Delete worktrees', width: 520, body: `${table(items)}<span>Changed files and commits that were not pushed are lost for good.</span>`, actions: cancel + remove('Delete 3') })],
          ['Nothing would be lost: no question, only a message', gone]));
      },
    },
    c: {
      name: 'Calm',
      improves: 'One plain sentence says what goes, and archiving, which keeps the files, is offered as the safe way out.',
      costs: 'Little effort on top of the same Git check as A. The sentence gets long when much would be lost, and there is a third button to read.',
      css: '.sheet p { font-size: 14px; line-height: 21px; }',
      render: () => D.wrap('c', D.states(
        ['Something would be lost', D.sheet({ title: `Delete ${esc(one.w.branch)}?`, width: 470, body: `<p>${count(one.files.length, 'changed file')} and ${count(one.commits, 'commit')} that exist nowhere else will be lost. ${esc(busy(one.w))} and will be stopped.</p>`, actions: `<span style="margin-right:auto">${remove('Delete')}</span>${cancel}${button('Archive Instead', 'primary')}` })],
        ['Several at once', D.sheet({ title: `Delete ${items.length} worktrees?`, width: 470, body: `<p>Work would be lost in two of them, <b>${esc(items[0].w.branch)}</b> and <b>${esc(items[1].w.branch)}</b>. Nothing would be lost in <b>${esc(items[2].w.branch)}</b>.</p>`, actions: `<span style="margin-right:auto">${remove('Delete All')}</span>${cancel}${button('Delete Only the Safe One', 'primary')}` })],
        ['Nothing would be lost: no question, only a message', gone])),
    },
  });
})();
