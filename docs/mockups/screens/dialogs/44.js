// New worktree: a sheet that keeps its input.
(() => {
  const { esc, button, dialog, field, popup, check, icon, menu, at } = K;
  const lab = (text) => `<span class="lab">${text}</span>`;
  const full = (html, style = 'margin-top:-5px') => `<div class="full" style="${style}">${html}</div>`;
  const second = (text) => full(`<span class="second">${text}</span>`);
  const path = (text) => full(`<span class="num second">${esc(text)}</span>`);
  const wrong = (text) => full(`<span class="red">${text}</span>`);
  const pick = (value) => `<span>${popup(value)}</span>`;
  const more = (open = false) => `<button class="lineh second" style="gap:6px;align-self:flex-start">${icon(open ? 'down' : 'right')}Advanced</button>`;
  const sheet = ({ repo = 'atlas-web', name = {}, under = path('~/Code/atlas-web.worktrees/swift-heron'), from = 'origin/main', fromUnder = '', above = '', advanced = '', another = false, label = 'Create', off = false }) => dialog({
    title: 'New Worktree', width: 420,
    body: `${above}<div class="form">${lab('Repository')}${pick(repo)}${lab('Name')}${field({ focus: true, placeholder: 'swift-heron', ...name })}${under}${from ? lab('Start from') + pick(from) : ''}${fromUnder}${advanced}</div>${advanced ? '' : more()}`,
    actions: `${check('Add another', another)}<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button(label, { kind: 'primary', key: '↩', disabled: off })}`,
  });
  const branches = () => K.popover(`${field({ value: 'offline', icon: 'search', focus: true })}<div style="margin:8px -4px 0">${['origin/feature/offline-map-tiles', 'origin/feature/offline-search-index', 'feature/offline-map-tiles', 'feature/offline-search-index'].map((b, i) => `<div class="r ${i ? '' : 'hover'}"><span class="st"></span><span class="truncate">${b}</span></div>`).join('')}</div><div class="second" style="padding:6px 4px 0">4 of 41 branches</div>`, { width: 290 });
  Screens.define(44, {
    changed: 'A blank name is allowed and takes the grey one, so ⌘N and Return are enough. Every error appears in the sheet, next to its field, and nothing you typed is lost. “Add another” keeps the sheet open.',
    cost: 'Medium effort: the sheet must wait for the checks, and come back with its input if Git still fails. Title and colour move out of the sheet to the right-click menu.',
    drawings: [
      { label: 'Just opened with ⌘N', width: 1440, height: 900, render: () => K.win({ overlay: K.centered(sheet({})) }) },
      { label: 'Errors keep the input; add another', width: 1356, height: 795, render: () => K.board([
        ['Git does not allow the name', sheet({ name: { value: 'feature/print..view', wrong: true }, under: wrong('A branch name cannot contain two dots in a row.'), off: true })],
        ['Creating failed: the sheet is back as it was', sheet({ name: { value: 'feature/print-view' }, under: path('~/Code/atlas-web.worktrees/print-view'), from: 'origin/release-9', fromUnder: wrong('This branch is no longer on the server. Pick another one.') })],
        ['The branch exists without a worktree', sheet({ name: { value: 'feature/scale-bar' }, under: second('This branch exists and has no worktree yet.'), from: '', label: 'Open Existing Branch' })],
        ['Add another: the first is being created', sheet({ another: true, above: K.message({ state: 'creating', inline: true, close: false, text: 'Creating feature/print-view' }), name: { placeholder: 'calm-otter' }, under: path('~/Code/atlas-web.worktrees/calm-otter') })],
        ['Start from, opened', `<div style="position:relative;height:375px">${sheet({ name: { value: 'feature/offline-hints' }, under: path('~/Code/atlas-web.worktrees/offline-hints') })}${at(92, 166, branches())}</div>`],
        ['Advanced, opened', sheet({ name: { value: 'feature/print-view' }, under: path('~/Code/atlas-web.worktrees/print-view'), advanced: `<div style="grid-column:1/-1">${more(true)}</div>${lab('Folder name')}${field({ placeholder: 'print-view' })}${lab('Parent folder')}${field({ placeholder: '~/Code/atlas-web.worktrees' })}${lab('Tracks')}${pick('Nothing')}${full(check('Fetch the branch first', true), '')}` })],
      ], { columns: 3 }) },
      { label: 'A repository on another computer', width: 468, height: 350, render: () => K.board([
        ['The path is the one on build-box', sheet({ repo: 'ml-train on build-box', name: { value: 'feature/early-stopping' }, under: path('build-box:~/ml-train.worktrees/early-stopping') })],
      ]) },
    ],
  });
})();
