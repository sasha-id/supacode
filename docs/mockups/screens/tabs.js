// Tab strip: status marks, twelve tabs in one pane, and which split has the focus.
(() => {
  const entry = (t, i) => `<div class="e" role="menuitem" tabindex="0">${UI.status(t.state)}<span class="truncate">${UI.esc(t.title)}</span><span class="spacer"></span><span class="secondary num">${i < 9 ? `⌘${i + 1}` : ''}</span></div>`;
  const tabs = MOCK.manyTabs;
  const list = (from) => tabs.map((t, i) => [t, i]).slice(from).map(([t, i]) => entry(t, i)).join('');
  const group = (label, ...states) => `<div class="g">${label}</div>${tabs.map((t, i) => [t, i]).filter(([t]) => states.includes(t.state)).map(([t, i]) => entry(t, i)).join('')}`;
  const board = (name, options, pop) => D.wrap(name, `<div class="crop"><div class="mac-split vertical">
    <section class="mac-pane" style="flex:1.7">${D[name].tabs(tabs, options)}${D.term()}</section>
    <div class="mac-split">${D.pane(D[name], [{ title: 'npm run dev', state: 'working', selected: true }], 'server', { focus: false })}${D.pane(D[name], [{ title: 'npm test', state: 'failed', selected: true }, { title: 'zsh', state: 'idle' }], 'tests', { focus: false })}</div></div>${pop}</div>`);
  const css = '.e { display: flex; align-items: center; gap: 8px; height: 28px; padding: 0 10px; border-radius: 8px; } .e:hover { background: var(--hover); } .g { padding: 10px 10px 4px; font-weight: 600; }';
  Viewer.define('tabs', {
    a: {
      name: 'Native',
      improves: 'Each tab starts with its status mark, and the button at the end says how many tabs are hidden and how many of them need you.',
      costs: 'Little effort. Faster than today: still marks replace the moving titles. The button reads only states, not titles. Hidden tabs take one click.',
      css, render: () => board('a', { shown: 6, menuOpen: true }, `<div class="pop" role="menu" style="right:66px;top:38px;width:250px;padding:6px">${list(6)}</div>`),
    },
    b: {
      name: 'Paradev style',
      improves: 'All twelve tabs stay visible with mark and number, so a waiting agent is never hidden; the focused pane has the only outlined tab.',
      costs: 'Medium effort because of the panels, none for speed. Titles shorten to a few letters from about ten tabs on, so you go by number and tooltip; beyond about 20 it scrolls.',
      closer: 'Fixed near-black greys instead of the terminal’s own background, and a geometric typeface in light weights instead of the system font. Agent logos would stand in front of each title.',
      render: () => board('b', {}, ''),
    },
    c: {
      name: 'Calm',
      improves: 'The pane shows only the current title and one summary; the list behind it is sorted by what needs you.',
      costs: 'Fastest to draw, since background titles are not shown at all. Switching by mouse takes two clicks instead of one, a real change of habit.',
      css, render: () => board('c', { open: true }, `<div class="pop" role="menu" style="right:44px;top:38px;width:280px;padding:4px 8px 10px">${group('Needs you', 'waiting', 'failed')}${group('Working', 'working')}${group('Done', 'unread')}${group('Terminals', 'idle')}</div>`),
    },
  });
})();
