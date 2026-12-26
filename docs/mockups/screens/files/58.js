(() => {
  const apps = ['File', 'Edit', 'View', 'Pane', 'Worktrees', 'Agents', 'Window', 'Help'];
  const bar = (open) => `<div class="menubar"><span class="${open === 'Supacode' ? 'open' : ''}"><b class="strong">Supacode</b></span>${apps.map((a) => `<span class="${a === open ? 'open' : ''}">${a}</span>`).join('')}</div>`;
  const help = K.menu([{ title: 'Keyboard Shortcuts' }, { title: 'Command and Link Reference' }, '-', { title: 'Report a Problem…', over: true }]);
  const about = `<div class="about"><div class="lights">${UI.lights()}</div><span class="mark title">SC</span><div class="title">Supacode</div><div class="second">Version 0.12.6 (164)</div><div class="num second">Commit 3f9c2ab</div><p class="second">An independent version. Report problems here, not to the original project.</p><div>${K.button('Report a Problem…')}</div></div>`;

  Screens.define(58, {
    changed: 'Help opens the shortcuts, the reference and this version’s own problem page. About says that this is an independent version and which commit it was built from.',
    cost: 'You need to name a page where problems should go. Until you do, that entry and the button are left out.',
    css: `.s58 .desk { background: var(--desktop); position: relative; } .s58 .menubar { height: 28px; display: flex; align-items: center; padding: 0 10px; gap: 2px; background: var(--raised); border-bottom: 1px solid var(--line); font-size: 13px; } .s58 .menubar span { height: 22px; display: flex; align-items: center; padding: 0 9px; border-radius: var(--r-control); } .s58 .menubar .open { background: var(--on); }
      .s58 .about { width: 300px; position: relative; padding: 46px 28px 24px; border-radius: var(--r-dialog); background: var(--raised); box-shadow: 0 0 0 1px var(--line-2), var(--cast); display: flex; flex-direction: column; align-items: center; gap: 5px; text-align: center; } .s58 .about .lights { position: absolute; left: 12px; top: 12px; } .s58 .about p { margin: 10px 0 12px; text-wrap: balance; }
      .s58 .mark { width: 56px; height: 56px; margin-bottom: 8px; display: grid; place-items: center; border-radius: var(--r-dialog); background: var(--on); box-shadow: inset 0 0 0 1px var(--line-2); } .s58 .mark .icon { width: 30px; height: 30px; stroke-width: 1; } .s58 .strip { position: relative; }`,
    drawings: [
      { label: 'The Help menu and the About window', width: 690, height: 400, render: () => `<div class="mac k desk">${bar('Help')}${K.at(423, 30, help)}${K.at(60, 66, about)}</div>` },
      { label: 'The app menu, and Help without a problem page', width: 566, height: 238, render: () => K.board([
        ['The app menu', K.menu([{ title: 'About Supacode', over: true }, '-', { title: 'Settings…', key: '⌘,' }, '-', { title: 'Hide Supacode', key: '⌘H' }, { title: 'Hide Others', key: '⌥⌘H' }, '-', { title: 'Quit Supacode', key: '⌘Q' }], { width: 230 })],
        ['Help, as long as no problem page is set', K.menu([{ title: 'Keyboard Shortcuts' }, { title: 'Command and Link Reference' }], { width: 230 })],
      ]) },
    ],
  });
})();
