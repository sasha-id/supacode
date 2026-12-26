(() => {
  const top = (o = {}) => [{ title: 'Open in Zed', icon: 'external', key: '⌘O', over: o.over }, { title: 'Open With', icon: 'window', sub: true }, ...(o.pr ? [{ title: 'Open Pull Request', icon: 'pull', key: '⌃⌘G' }] : []), { title: 'Run Script', icon: 'run', key: '⌘R' }, ...(o.unread ? [{ title: 'Mark as Read', icon: 'check' }] : [])];
  const copy = { title: 'Copy', icon: 'copy', sub: true };
  const end = [{ title: 'Archive', icon: 'archive', key: '⌘⌫' }, { title: 'Delete…', icon: 'trash', key: '⇧⌘⌫', danger: true }];
  const worktree = (o = {}) => [...top(o), '-', { title: 'Pin', icon: 'pin' }, { title: 'Rename Branch…', icon: 'branch' }, { title: 'Rename in Sidebar', icon: 'edit' }, { title: 'Colour', icon: 'palette', sub: true }, copy, '-', ...end];
  const w = 230;
  const id = 'ledger-api/feature/monthly-statements';
  Screens.define(7, {
    changed: 'Every row and heading has a right-click menu in the same order: open and run, then name and colour, then archive and delete. Pull request, Run Script and Mark as Read are new here.',
    cost: 'Reveal in Finder, Copy Path and Copy Branch Name are now one step deeper, in Open With and Copy. Their keys still work.',
    css: '.s7 .win > .at { z-index: 5; }',
    drawings: [
      { label: 'Right-click on a worktree that needs you', width: 1440, height: 900, render: () => K.win({ side: K.side({ hovered: id }), overlay: K.at(150, 136, K.menu(worktree({ pr: true, unread: true, over: true }), { width: w })) }) },
      { label: 'The same order everywhere', width: 1040, height: 488, render: () => K.board([
        ['Repository heading', K.menu([{ title: 'New Worktree…', icon: 'plus', key: '⌘N' }, { title: 'Reveal in Finder', icon: 'folder' }, { title: 'Collapse Others', icon: 'list' }, '-', { title: 'Rename in Sidebar', icon: 'edit' }, { title: 'Colour', icon: 'palette', sub: true }, copy, { title: 'Repository Settings…', icon: 'gear' }, '-', { title: 'Remove Repository…', icon: 'trash', danger: true }], { width: w })],
        ['Main worktree: no Delete', K.menu([...top(), '-', { title: 'Pin', icon: 'pin' }, { title: 'Rename Branch…', icon: 'branch' }, copy], { width: w })],
        ['A plain folder', K.menu([...top(), '-', { title: 'Pin', icon: 'pin' }, { title: 'Rename in Sidebar', icon: 'edit' }, { title: 'Colour', icon: 'palette', sub: true }, copy, { title: 'Folder Settings…', icon: 'gear' }, '-', { title: 'Remove Folder…', icon: 'trash', danger: true }], { width: w })],
        ['While it is being created', K.menu([{ title: 'Pin', icon: 'pin' }, '-', { title: 'Cancel Creation', icon: 'close', danger: true }], { width: w })],
        ['Three worktrees selected', K.menu([{ title: 'Mark as Read', icon: 'check' }, { title: 'Pin 3 Worktrees', icon: 'pin' }, { title: 'Colour', icon: 'palette', sub: true }, '-', { title: 'Archive 3 Worktrees', icon: 'archive', key: '⌘⌫' }, { title: 'Delete 3 Worktrees…', icon: 'trash', key: '⇧⌘⌫', danger: true }], { width: w })],
        ['Folders and worktrees mixed', K.menu([{ title: 'Select one kind at a time', off: true }], { width: w })],
        ['Open With', K.menu([{ title: 'Zed', icon: 'edit', key: '⌘O' }, { title: 'Visual Studio Code', icon: 'edit' }, { title: 'Terminal', icon: 'terminal' }, '-', { title: 'Reveal in Finder', icon: 'folder', key: '⌥⌘R' }], { width: w })],
        ['Copy', K.menu([{ title: 'Path', key: '⇧⌘C' }, { title: 'Branch Name' }], { width: w })],
      ], { columns: 4 }) },
    ],
  });
})();
