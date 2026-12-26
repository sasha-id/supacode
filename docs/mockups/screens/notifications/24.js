// The pull request of the selected worktree, as the right column of the main window.
(() => {
  const { esc, icon, status, tool, button, byId } = K;
  const mark = (name) => `<span class="st second">${icon(name)}</span>`;
  const blocker = (sign, text, note = '') => `<div class="lineh">${sign}<span>${text}</span>${note ? `<span class="spacer"></span><span class="second">${note}</span>` : ''}</div>`;
  const top = (o) => `<header><span class="st second">${icon(o.icon || 'pull')}</span><b>${o.state}</b><span class="num second">${o.sign || '#'}${o.number}</span><span class="spacer"></span>${tool('refresh', 'Check again, last checked 1m ago')}${tool('external', `Open in Browser (⌃⌘G)`)}</header>`;
  const about = (o) => `<div class="about"><div class="name13">${esc(o.title)}</div><div class="lineh second into">${K.branch(o.branch)}<span>into ${o.base || 'main'}</span></div>${o.lines ? `<div>${K.lines(o.lines)}</div>` : ''}</div>`;
  const verdict = (o) => `<div class="verdict"><b>${o.verdict}</b>${(o.reasons || []).join('')}${o.acts ? `<div class="acts">${o.acts}</div>` : ''}</div>`;
  const pane = (o) => `${top(o)}<div class="body">${about(o)}${verdict(o)}${o.checks || ''}</div>${o.foot === undefined ? '' : `<footer>${o.foot}</footer>`}`;
  const check = (name, state, time = '') => `<div class="r">${{ Failed: status('failed'), Running: status('working'), Skipped: mark('minus') }[state] || mark('check')}<span class="truncate">${name}</span><span class="end">${state}<span class="num took">${time}</span></span></div>`;
  const fold = (label, open) => `<div class="r">${mark(open ? 'down' : 'right')}<span>${label}</span></div>`;
  const checks = `<div class="checks"><div class="h"><span class="label">Checks</span><span class="num">42</span></div>${check('Browser tests', 'Failed', '4m 03s')}${check('Preview', 'Running', '1m')}${check('Nightly benchmark', 'Skipped')}${fold('39 passed', false)}</div>`;
  const w = K.selected; const build = byId('atlas-web/chore/upgrade-build-tools-to-version-nine');
  const merge = (disabled = false) => button('Merge…', { kind: disabled ? '' : 'primary', disabled, title: disabled ? 'Merge: see above what blocks it' : 'Merge, asks first' });
  const close = button('Close…', { kind: 'plain', title: 'Close without merging, asks first' });
  const feet = (disabled) => `${merge(disabled)}<span class="spacer"></span>${close}`;
  const main = pane({ state: 'Open', number: 318, title: 'Keep map tiles available offline', branch: w.branch, lines: w, verdict: 'Cannot be merged yet',
    reasons: [blocker(status('failed'), '1 check failed'), blocker(mark('eye'), 'A reviewer asked for changes')],
    acts: button('Copy Failure Log', { icon: 'copy' }) + button('Run Again', { icon: 'refresh', title: 'Run the failed checks again' }), checks, foot: feet(true) });
  const bar = K.bar(w, { end: `<button class="chip on" title="Hide pull request (⌥⌘G)">${K.lines(w)}${K.pr(w)}</button><button class="chip second" title="Next agent that needs you (⇧⌘U)">${status('waiting')}<span class="num">3</span>${status('failed')}<span class="num">2</span></button>${tool('run', 'Run (⌘R)')}${tool('files', 'Files (⌥⌘F)')}` });
  const small = (html) => `<div class="inspector small">${html}</div>`;
  const facts = (rows) => `<div class="facts24">${rows.map(([k, v]) => `<span class="second">${k}</span><span class="wrap">${v}</span>`).join('')}</div>`;
  const cancel = button('Cancel', { key: 'Esc' });

  Screens.define(24, {
    changed: 'The first thing you read is whether it can be merged and what is in the way, in words. Merge and Close ask first and name the pull request. Passed checks are one line.',
    cost: 'Merging and closing take one more click. The column takes 320 points from the terminals while it is open.',
    css: `.s24 { --inspector: 320px; } .s24 .win > .main > .bar { margin-right: -326px; } .s24 .inspector { --pad: 14px; } .s24 .inspector > header { height: 40px; flex: none; display: flex; align-items: center; gap: 7px; padding: 0 7px 0 var(--pad); } .s24 .inspector b { font-weight: 600; }
      .s24 .inspector .body { flex: 1; min-height: 0; display: flex; flex-direction: column; gap: 16px; padding: 4px var(--pad) 14px; } .s24 .about { display: flex; flex-direction: column; gap: 5px; } .s24 .name13 { font-size: 13px; line-height: 18px; font-weight: 600; } .s24 .into > :last-child { flex: none; } .s24 .into .name { color: var(--text); }
      .s24 .verdict { display: flex; flex-direction: column; gap: 7px; padding: 11px 12px 12px; border-radius: var(--r-control); background: var(--hover); } .s24 .verdict > b { font-size: 13px; line-height: 17px; } .s24 .verdict .acts { display: flex; gap: 6px; margin-top: 5px; }
      .s24 .checks { margin: 0 -8px; } .s24 .checks .h { background: none; } .s24 .checks .r { height: 25px; } .s24 .took { min-width: 42px; text-align: right; }
      .s24 .inspector > footer { flex: none; display: flex; align-items: center; padding: 9px 8px 9px var(--pad); border-top: 1px solid var(--line); } .s24 .chip.on { box-shadow: inset 0 0 0 1px var(--line-2); }
      .s24 .small { width: 320px; margin: 0; box-shadow: 0 0 0 1px var(--line-2); } .s24 .small .body { flex: none; } .s24 .facts24 { display: grid; grid-template-columns: max-content 1fr; gap: 6px 12px; font-size: 13px; line-height: 18px; }`,
    drawings: [
      { label: 'A pull request that cannot be merged yet, beside the terminals', width: 1440, height: 900, render: () => K.win({ side: K.side(), bar, inspector: main }) },
      { label: 'The questions before merging and closing', width: 1356, height: 370, render: () => K.board([
        ['Merge', K.dialog({ title: 'Merge pull request #315 into main?', body: facts([['Title', 'Upgrade the build tools'], ['Repository', 'atlas-web'], ['Branch', esc(build.branch)], ['Method', 'Merge commit'], ['Checks', '41 passed']]), text: 'This cannot be undone from Supacode.', actions: `<span class="spacer"></span>${cancel}${button('Merge #315', { kind: 'primary', key: '↩' })}`, width: 420 })],
        ['Merge while a check is still running', K.dialog({ title: 'Merge pull request #332 into main?', body: facts([['Title', 'Keep tiles when the language changes'], ['Repository', 'atlas-web'], ['Branch', 'bugfix/stop-map-tiles-reloading-when-the-language-changes'], ['Method', 'Merge commit'], ['Checks', `<span class="lineh">${status('working')}1 still running, 40 passed</span>`]]), text: 'One check has not finished. This cannot be undone from Supacode.', actions: `<span class="spacer"></span>${cancel}${button('Merge Anyway', { kind: 'primary' })}`, width: 420 })],
        ['Close', K.dialog({ title: 'Close pull request #311 without merging?', text: '“Keep the legend below the toolbar” in atlas-web. Its branch and worktree stay, and it can be opened again in the browser.', actions: `<span class="spacer"></span>${cancel}${button('Close #311', { kind: 'danger' })}`, width: 420 })],
      ], { columns: 3 }) },
      { label: 'Other states', width: 1056, height: 806, render: () => K.board([
        ['Ready', small(pane({ state: 'Open', number: 315, title: 'Upgrade the build tools', branch: build.branch, lines: build, verdict: 'Ready to merge', reasons: [blocker(mark('check'), '41 checks passed')], foot: feet(false) }))],
        ['Conflicts', small(pane({ state: 'Open', number: 332, title: 'Keep tiles when the language changes', branch: 'bugfix/stop-map-tiles-reloading-when-the-language-changes', lines: { added: 31, removed: 9 }, verdict: 'Cannot be merged yet', reasons: [blocker(mark('warning'), 'Conflicts with main')], foot: feet(true) }))],
        ['Draft', small(pane({ state: 'Draft', number: 309, title: 'Plan a route with several stops', branch: 'feature/route-planner', lines: { added: 1284, removed: 340 }, verdict: 'Still a draft', reasons: [blocker(status('working'), '3 checks running')], foot: `${button('Mark as Ready', { title: 'Mark as ready for review' })}<span class="spacer"></span>${close}` }))],
        ['Waiting in the merge queue', small(pane({ state: 'In merge queue', number: 330, title: 'Remember the second stop', branch: 'bugfix/route-planner-forgets-the-second-stop', lines: { added: 102, removed: 31 }, verdict: 'Third in the queue', reasons: ['<span class="second">About 12 minutes left</span>'], foot: `<span class="spacer"></span>${close}` }))],
        ['Merged', small(pane({ icon: 'merge', state: 'Merged', number: 297, title: 'Add a collapsible map legend', branch: 'feature/legend-panel', lines: { added: 76, removed: 8 }, verdict: 'Merged 7 days ago', reasons: ['<span class="second">The worktree is still here.</span>'], foot: button('Archive Worktree…', { icon: 'archive' }) }))],
        ['On GitLab', small(pane({ state: 'Open', sign: '!', number: 77, title: 'Send invoices as attachments', branch: 'feature/send-as-attachment', lines: { added: 40, removed: 6 }, verdict: 'Cannot be merged yet', reasons: [blocker(status('failed'), '1 of 6 pipeline checks failed')], foot: feet(true) }))],
        ['No pull request', small(`<div style="display:flex;height:170px">${K.empty({ icon: 'pull', title: 'No pull request', text: 'This branch has none yet.', actions: button('Check Again', { icon: 'refresh' }) })}</div>`)],
        ['Looking for one', small(`<div style="display:flex;height:170px">${K.empty({ icon: 'pull', title: 'Checking for a pull request' })}</div>`)],
        ['Could not be loaded', small(`<div style="display:flex;height:170px">${K.empty({ icon: 'warning', title: 'Could not load the pull request', text: 'You are signed out of the code host. Last checked 2h ago.', actions: button('Sign In…', { kind: 'primary' }) + button('Try Again') })}</div>`)],
      ], { columns: 3 }) },
    ],
  });
})();
