// Every screen to approve. A drawing file is screens/<group>/<number>.js and calls Screens.define(number, {...}).
window.Screens = (() => {
  const groups = [
    ['sidebar', 'A', 'Sidebar', { 1: 'Worktree row', 2: 'Needs you, Failed and Pinned', 3: 'Keyboard and shortcut hints', 4: 'Filter, sort, grouping', 5: 'Failed, blocked and remote repositories', 6: 'Repository heading, branch nesting', 7: 'Context menus', 8: 'Creating, archiving, deleting, missing', 9: 'Loading and empty', 10: 'Bottom cards' }],
    ['window', 'B', 'Main window', { 12: 'Toolbar', 13: 'Several worktrees selected', 14: 'Nothing selected', 15: 'Failure messages', 16: 'Archived worktrees', 17: 'Script and open-in menus', 18: 'Narrow window, inspector, remote', 19: 'Creating, first run, missing folder' }],
    ['notifications', 'C', 'Notifications and pull requests', { 21: 'Notifications list and bell', 22: 'Menu-bar extra', 23: 'System notifications', 24: 'Pull request pane', 25: 'Dock number', 26: 'App menus' }],
    ['terminal', 'D', 'Terminal', { 28: 'Tab status marks', 29: 'Too many tabs', 30: 'Right-click menu', 31: 'Empty worktree', 32: 'Exited program', 33: 'Splits, focus, zoom', 34: 'Script tabs, restoring, unavailable', 35: 'Find, detached window, close question' }],
    ['files', 'E', 'Files, palettes and other windows', { 37: 'Worktree switcher', 38: 'Command palette', 39: 'Changed files and file tree', 40: 'File menu, loading, empty, error', 57: 'Command line and link reference', 58: 'About and Help' }],
    ['dialogs', 'F', 'Dialogs', { 42: 'Delete worktree', 43: 'Archive worktree', 44: 'New worktree', 45: 'Link confirmation', 46: 'Customise worktree and repository', 47: 'Remote connection', 48: 'Quit, close tab, remove, clone' }],
    ['settings', 'G', 'Settings', { 50: 'Window and sidebar', 51: 'Agents', 52: 'General and Worktrees', 53: 'Repository pages', 54: 'Scripts', 55: 'Terminal, Notifications, Git, Shortcuts' }],
  ].map(([id, letter, title, screens]) => ({ id, letter, title, screens: Object.entries(screens).map(([n, name]) => ({ n: Number(n), name })) }));
  const restyled = [6, 7, 8, 9, 10, 17, 18, 19, 25, 26, 33, 34, 35, 40, 48, 55, 58];
  const daily = [1, 2, 12, 21, 24, 28, 37, 39, 42, 44];
  const all = groups.flatMap((g) => g.screens.map((s) => Object.assign(s, { group: g.id, daily: daily.includes(s.n), verdict: restyled.includes(s.n) ? 'Restyle' : 'Redesign' })));
  const byNumber = (n) => all.find((s) => s.n === Number(n));
  // changed, cost: one plain line each. drawings: [{ label, width, height, render }], the most important first.
  // css: optional rules for this screen only, every selector starting with .s<number>.
  const define = (n, screen) => { Object.assign(byNumber(n), screen); if (screen.css) { const style = document.createElement('style'); style.textContent = screen.css; document.head.append(style); } };
  const load = (numbers = all.map((s) => s.n)) => Promise.all(numbers.map((n) => new Promise((done) => {
    const script = document.createElement('script'); script.src = `screens/${byNumber(n).group}/${n}.js`; script.onload = script.onerror = done; document.head.append(script);
  })));
  // The drawing at its real size inside a box; the caller scales the box.
  const draw = (screen, i) => { const d = screen.drawings[i]; const el = document.createElement('div'); el.className = `drawing s${screen.n}`; el.style.width = `${d.width}px`; el.style.height = `${d.height}px`; el.innerHTML = d.render(); return el; };
  return { groups, all, daily, byNumber, define, load, draw };
})();
