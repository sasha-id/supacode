// Quit, stop all sessions, close tab, remove, clone: each names the agents and worktrees it touches.
(() => {
  const { esc, button, dialog, field, icon, status, byId, inState, stripe } = K;
  const waiting = inState('waiting'); const working = inState('working').filter((w) => w.state === 'working');
  const shown = 5; const cancel = button('Cancel', { key: 'Esc' });
  const foot = (left, ...right) => `${left}<span class="spacer"></span>${right.join('')}`;
  const list = (html) => `<div style="margin:0 -8px">${html}</div>`;
  const row = (w) => K.row(w, { repo: true });
  const tab = (state, title, sub) => `<div class="r">${status(state)}<span class="truncate" style="flex:1">${esc(title)}</span><span class="end">${sub}</span></div>`;
  const second = (text) => `<div class="second">${text}</div>`;
  const quit = () => dialog({ title: 'Quit Supacode?', width: 460, text: `${working.length} agents are working and ${waiting.length} need you. They keep running after you quit, and are here again when you open Supacode.`,
    body: list(`${K.head('Needs you', waiting.length)}${waiting.map(row).join('')}${K.head('Working', working.length)}${working.slice(0, shown).map(row).join('')}<div class="r second"><span class="st"></span>and ${working.length - shown} more</div>`),
    actions: foot(button('Quit and Stop All Agents', { kind: 'danger' }), button('Cancel', { kind: 'primary', key: '↩' }), button('Quit')) });
  const lab = (text) => `<span class="lab">${text}</span>`;
  const mono = (text) => `<span class="num second wrap" style="white-space:normal">${esc(text)}</span>`;
  const clone = ({ url = 'https://example.com/tools/tide-tables.git', urlO = {}, under = '', label = 'Clone' } = {}) => dialog({ title: 'Clone Repository',
    body: `<div class="form">${lab('Address')}${field({ value: url, ...urlO })}${under ? `<div class="full" style="margin-top:-5px">${under}</div>` : ''}${lab('Into')}<div class="lineh"><span class="num truncate" style="flex:1">~/Code</span>${button('Choose…')}</div>${lab('Folder name')}${field({ placeholder: 'tide-tables' })}<div class="full" style="margin-top:-5px">${mono('~/Code/tide-tables')}</div></div><button class="lineh second" style="gap:6px;align-self:flex-start">${icon('right')}Advanced</button>`,
    actions: foot('', cancel, button(label, { kind: 'primary', key: '↩' })) });
  const cloneRow = (state, sub, end) => `<div class="r two ${state === 'failed' ? 'need' : ''}">${status(state)}<span class="stack"><span class="name">tide-tables</span><span class="sub">${sub}</span></span><span class="end">${end}</span></div>`;
  const around = (html) => `${html}${K.row(byId('tile-server/main'), { single: true })}${K.row(byId('weather-widget/main'), { single: true })}`;
  Screens.define(48, {
    changed: 'Every question says which agents and worktrees it touches, by name. Cloning no longer blocks the window: it goes on as a row in the sidebar, where it can be cancelled.',
    cost: 'Small effort for the texts, medium for cloning in the background. That agents really survive quitting has to be tested before the text may promise it.',
    css: '.s48 .board:has(figure:nth-child(7)) { display: flex; flex-flow: column wrap; align-content: start; }',
    drawings: [
      { label: 'Quit while agents are busy', width: 1440, height: 900, render: () => K.win({ overlay: K.centered(quit()) }) },
      { label: 'Quit with scripts, stop all, close tabs, remove', width: 1356, height: 660, render: () => K.board([
        ['Close a tab', dialog({ title: 'Close the tab “Marker flicker”?', text: 'Codex is working in it and will be stopped.', actions: foot('', cancel, button('Close Tab', { kind: 'danger', key: '⌘↩' })) })],
        ['Close several tabs, some busy', dialog({ title: 'Close 8 tabs?', text: 'Two of them are busy and will be stopped.', body: list(tab('waiting', 'Upgrade map library', 'Claude Code needs you') + tab('working', 'Benchmark zoom', 'Kimi Code is working')), actions: foot(button('Close the 6 Idle'), cancel, button('Close All 8', { kind: 'danger', key: '⌘↩' })) })],
        ['A tab that is asleep', dialog({ title: 'Close the tab “psql atlas”?', text: 'It is asleep, so Supacode cannot tell whether something is still running in it.', actions: foot('', cancel, button('Close Tab', { kind: 'danger', key: '⌘↩' })) })],
        ['Quit while a script is running', dialog({ title: 'Quit Supacode?', text: 'The script “npm run dev” in feature/offline-map-tiles will be stopped. Agents and terminals keep running.', actions: foot(button('Quit and Stop All', { kind: 'danger' }), button('Cancel', { kind: 'primary', key: '↩' }), button('Quit')) })],
        ['Stop all sessions', dialog({ title: 'Stop all 24 terminals?', text: `They run in 19 worktrees. ${working.length} agents are working and ${waiting.length} need you; all of them will be stopped. Files stay as they are.`, actions: foot('', cancel, button('Stop All', { kind: 'danger', key: '⌘↩' })) })],
        ['Remove a repository, local or remote', dialog({ title: 'Remove ledger-api from Supacode?', text: 'All files stay on disk. 4 agents will be stopped:', body: list(['feature/monthly-statements', 'main', 'refactor/split-journal-service', 'feature/currency-rates'].map((b) => K.row(byId(`ledger-api/${b}`))).join('')), actions: foot('', cancel, button('Remove Repository', { kind: 'danger', key: '⌘↩' })) })],
        ['Remove a folder', dialog({ title: 'Remove the folder meeting-notes?', text: 'No agent is running in it. “Remove from Supacode” leaves the files on disk.', actions: foot(button('Move to Trash', { kind: 'danger' }), cancel, button('Remove from Supacode')) })],
      ], { columns: 3 }) },
      { label: 'Clone in the background', width: 1356, height: 370, render: () => K.board([
        ['Opened with an address on the clipboard', clone({ urlO: { focus: true } })],
        ['The server says no: the input stays', clone({ urlO: { wrong: true, focus: true }, under: '<div class="red">There is no repository at this address, or you have no access to it.</div>', label: 'Try Again' })],
        ['In the sidebar while it clones', `<div class="surface" style="width:396px">${around(cloneRow('creating', 'Cloning, 45 %', button('Cancel')))}</div><figcaption style="margin:24px 0 7px">If it fails on the way</figcaption><div class="surface" style="width:396px">${around(cloneRow('failed', 'The connection was lost at 45 %', button('Try Again', { icon: 'refresh' })))}</div>`],
      ], { columns: 3 }) },
    ],
  });
})();
