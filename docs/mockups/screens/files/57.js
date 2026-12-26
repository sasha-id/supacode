(() => {
  // [what it does, command, link, asks first in links]. In a command, [parts] can be left out.
  const groups = [
    ['Worktrees', [
      ['Go to a worktree', 'supacode worktree focus [-w <id>]', 'supacode://worktree/<id>'],
      ['List worktrees', 'supacode worktree list [--focused] [--not-archived] [--with-status]', ''],
      ['Run a script', 'supacode worktree run [-w <id>] [-c <script>]', 'supacode://worktree/<id>/run', 1],
      ['Stop a script', 'supacode worktree stop [-w <id>] [-c <script>]', 'supacode://worktree/<id>/stop'],
      ['Pin a worktree', 'supacode worktree pin [-w <id>]', 'supacode://worktree/<id>/pin'],
      ['Archive a worktree', 'supacode worktree archive -w <id>', 'supacode://worktree/<id>/archive', 1],
      ['Delete a worktree', 'supacode worktree delete -w <id>', 'supacode://worktree/<id>/delete', 1]]],
    ['Tabs', [
      ['Open a tab, with a command if you like', 'supacode tab new [-w <id>] [-i <command>] [--title <title>]', 'supacode://worktree/<id>/tab/new?input=<command>', 1],
      ['Rename a tab', 'supacode tab rename [-t <id>] --title <title>', 'supacode://worktree/<id>/tab/<tab>/rename?title=<title>'],
      ['Move a tab into a new split', 'supacode tab move [-t <id>] -d left|right|up|down', 'supacode://worktree/<id>/tab/<tab>/move?direction=right']]],
    ['Panes', [
      ['Split a pane', 'supacode pane split [-p <id>] [-d horizontal|vertical] [-i <command>]', 'supacode://worktree/<id>/pane/<pane>/split?direction=vertical', 1],
      ['Make all splits equal', 'supacode pane equalize [-w <id>]', 'supacode://worktree/<id>/pane/equalize']]],
  ];
  const examples = [['Start a branch from main', 'supacode repo worktree-new --branch feature/map --base main'], ['Run the tests in a new tab', 'supacode tab new -i "npm test"']];
  const mark = (text, find) => { const html = K.esc(text); if (!find) return html; const low = html.toLowerCase(); const at = low.indexOf(find); return at < 0 ? html : `${html.slice(0, at)}<b class="strong hit">${html.slice(at, at + find.length)}</b>${html.slice(at + find.length)}`; };
  const code = (text, find) => mark(text, find).replace(/\[[^\]]*\]/g, (part) => `<span class="second">${part}</span>`);
  const row = ([title, command, link, asks], { links = false, find = '', copied = false, hover = false } = {}) => `<div class="ref ${hover ? 'hover' : ''}"><div class="what"><div>${mark(title, find)}${links && asks ? '<span class="sub">Asks first</span>' : ''}</div><code>${code(links ? link : command, find)}</code></div>${copied ? `<span class="lineh second">${K.icon('check')}Copied</span>` : K.tool('copy', links ? 'Copy link' : 'Copy command')}</div>`;
  const part = (title, rows, o = {}) => `<div class="setgroup"><h3>${title}</h3>${rows.map((r, i) => row(r, { ...o, hover: i === o.over, copied: i === o.copied })).join('')}</div>`;
  const names = ['Examples', 'Worktrees', 'Tabs', 'Panes', 'Repositories', 'Settings', 'App', 'Options'];
  const window_ = ({ query = '', links = false, body, counts = null, selected = 'Examples', old = false }) => `<div class="mac k"><div class="win"><nav class="settings-side"><div class="top" style="padding-left:8px">${UI.lights()}</div>${K.field({ value: query, placeholder: 'Search', icon: 'search', focus: Boolean(query) })}${names.filter((n) => !counts || counts[n]).map((n) => `<div class="r" aria-selected="${!query && n === selected}"><span>${n}</span>${counts ? `<span class="end num">${counts[n]}</span>` : ''}</div>`).join('')}<span class="spacer"></span><div style="padding:0 8px">${K.check('Show outdated ones', old)}</div></nav>
    <div class="page"><header class="lineh"><span class="truncate">Command and Link Reference</span><span class="spacer"></span>${K.segmented(['Commands', 'Links'], links ? 'Links' : 'Commands')}</header>${body}</div></div></div>`;
  const hint = (text) => `<p class="second" style="padding-top:8px">${text}</p>`;

  Screens.define(57, {
    changed: 'One window instead of two, with a search field. Every entry starts with what it does in plain words; a switch shows it as a command or as a link, with a copy button.',
    cost: 'The two texts have to be merged into one list. Commands that are going away are hidden until you tick “Show outdated ones”.',
    css: `.s57 .page > header { padding-right: 20px; } .s57 .segmented { font-size: 12px; line-height: 15px; font-weight: 400; } .s57 .ref { display: flex; align-items: center; gap: 12px; min-height: 48px; padding: 7px 0; border-top: 1px solid var(--line); } .s57 .what { flex: 1; min-width: 0; font-size: 13px; line-height: 17px; display: flex; flex-direction: column; gap: 3px; }
      .s57 .what .sub { margin-left: 8px; } .s57 code { font: 12px/16px ui-monospace, "SF Mono", Menlo, monospace; overflow-wrap: anywhere; } .s57 .hit { text-decoration: underline; text-underline-offset: 3px; } .s57 .ref.hover .tool { background: var(--on); color: var(--text); } .s57.drawing .ref:first-of-type { border-top: 0; } .s57 .settings-side .num { font-size: 11px; }
      .s57 .surface .ref:first-child { border-top: 0; }`,
    drawings: [
      { label: 'Just opened: examples first, then every command by topic', width: 900, height: 640, render: () => window_({ body: K.scroller(hint('Commands use the worktree, tab and pane you are in, except Archive and Delete. Parts in [brackets] can be left out.') + part('Examples', examples, { over: 0 }) + groups.map(([t, rows]) => part(t, rows)).join('')) }) },
      { label: 'Searching, shown as links', width: 900, height: 360, render: () => window_({ query: 'split', links: true, counts: { Tabs: 1, Panes: 2 }, body: K.scroller(part('Tabs', [groups[1][1][2]], { links: true, find: 'split' }) + part('Panes', groups[2][1], { links: true, find: 'split' })) }) },
      { label: 'Small states', width: 1048, height: 330, render: () => K.board([
        ['After a click on Copy', row(groups[0][1][5], { copied: true }), { surface: 'term', width: 488 }],
        ['Links that change something say that they ask first', row(groups[0][1][6], { links: true }), { surface: 'term', width: 488 }],
        ['With “Show outdated ones”: what to use instead', row(['Split a surface', 'supacode surface split']).replace('</div><code>', '<span class="sub">Outdated, use “supacode pane split”</span></div><code>') + row(['Close a surface', 'supacode surface close']).replace('</div><code>', '<span class="sub">Outdated, use “supacode tab close”</span></div><code>'), { surface: 'term', width: 488 }],
        ['Nothing found', `<div style="display:flex;height:98px">${K.empty({ title: 'No results for “teleport”', text: 'Try another word, such as “tab” or “archive”.' }).replace('class="empty"', 'class="empty" style="padding:0"')}</div>`, { surface: 'term', width: 488 }],
      ]) },
    ],
  });
})();
