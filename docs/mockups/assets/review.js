// The page for choosing: every drawn screen with A, B and C. It needs nothing in the address, because
// links to files on disk lose what follows the file name.
(() => {
  const { esc } = UI;
  const keys = ['a', 'b', 'c'];
  // id, heading, recommended variant, then [better, cost] for A, B and C.
  const screens = [
    ['sidebar', 'Sidebar', 'b',
      ['Agents that need you are on top, with their question. The rest stays under its repository.', 'About 22 rows fit; beyond that you scroll.'],
      ['All 24 worktrees fit without scrolling, and the counts on top filter the list.', 'Small text, and rows move when an agent starts or stops.'],
      ['Only three groups: needs you, working, done.', 'No longer sorted by repository, the biggest change of habit.']],
    ['main-window', 'Main window and toolbar', 'b',
      ['A calm title and the agent’s state in words, built from standard parts.', 'The title takes two lines.'],
      ['One line shows repository, branch, state, question and line counts.', 'The terminal panels need a window layout of our own, the most work of the three.'],
      ['The agent’s question is in the middle, and only when there is one.', 'Run, notifications, back and forward move to menus and keys.']],
    ['tabs', 'Tabs', 'a',
      ['Readable titles, and a button that says how many hidden tabs need you.', 'Hidden tabs take one more click.'],
      ['All twelve tabs stay visible, with status and number.', 'Titles shrink to a few letters from about ten tabs.'],
      ['One title and a list sorted by what needs you.', 'Switching with the mouse takes two clicks instead of one.']],
    ['notifications', 'Notifications', 'b',
      ['One entry per agent, with two lines of its message.', 'Fewer agents fit than in B.'],
      ['One line per agent, so about 33 fit. The selected one opens in place.', 'You see only the start of a message until you select it.'],
      ['One agent at a time, longest wait first, with its whole question.', 'You cannot scan all messages at a glance.']],
    ['switcher', 'Worktree switcher, Command-P', 'b',
      ['The way back is first, then the agents that need you, with their status in words.', 'Fewer worktrees in view than in B.'],
      ['Every worktree in view at once, with its last message.', 'Covers much of the terminal, and the selection stands out less.'],
      ['Only the way back and the agents that need you, until you type.', 'You cannot browse all worktrees without typing.']],
    ['new-worktree', 'New worktree', 'a',
      ['Command-N and Return are enough. Errors show in the dialog and keep what you typed.', 'Several worktrees are still made one after another.'],
      ['Make several at once, one per line.', 'More work to build, and all lines share one repository and starting point.'],
      ['One field and one sentence.', 'Rare options move to Settings or the command line.']],
    ['delete-worktree', 'Delete worktree', 'a',
      ['Names the worktree and lists what would be lost. Return cancels.', 'Can take a moment to open on a large repository.'],
      ['A table counts what would be lost, and you can untick a worktree.', 'The Delete button is not red, so it warns less.'],
      ['One plain sentence, and archiving is offered instead.', 'A third button to read, and the sentence can get long.']],
    ['settings-window', 'Settings', 'a',
      ['Eight clear panes, and search covers every setting.', 'Some settings move, so you must relearn a few places.'],
      ['One quiet list with nothing in boxes.', 'The most work, and it looks least like a Mac settings window.'],
      ['Everything in one column that opens in place.', 'More scrolling between two subjects.']],
  ].map(([id, title, pick, ...notes]) => ({ id, title, pick, notes, ...SCREENS.flatMap((g) => g.screens).find((s) => s.id === id) })).filter((s) => s.drawn);

  const variant = (s, k) => Viewer.variants(s.id)[k];
  const tag = (s, k) => (s.pick === k ? '<span class="pick">Recommended</span>' : '');
  const stage = (s, k, attributes = '') => `<div class="stage"><div class="frame" ${attributes} style="width:${s.size[0]}px;height:${s.size[1]}px"><div data-drawing="${s.id}-${k}" style="width:100%;height:100%">${variant(s, k).render()}</div></div></div>`;
  const choice = (s, k, i) => `<article data-choice="${k}"><header><h3>${k.toUpperCase()}</h3><span class="muted">${esc(variant(s, k).name)}</span>${tag(s, k)}</header>
    <div class="backdrop">${stage(s, k, 'inert')}<button class="enlarge" data-open="${k}" aria-label="${esc(`${s.title}, ${k.toUpperCase()}: open at full size`)}" title="Open at full size"></button></div>
    <p><b>Better</b> ${esc(s.notes[i][0])}</p><p><b>Cost</b> ${esc(s.notes[i][1])}</p>
    ${variant(s, k).closer ? `<details><summary>A closer match would need</summary><p>${esc(variant(s, k).closer)}</p></details>` : ''}</article>`;

  const start = async (host) => {
    await Promise.all(screens.map((s) => Viewer.load(s.id)));
    host.innerHTML = `<style>${screens.flatMap((s) => keys.map((k) => `[data-drawing=${s.id}-${k}] { ${variant(s, k).css || ''} }`)).join('\n')}</style>
      <nav class="bar jump" aria-label="Screens">${screens.map((s) => `<a href="#${s.id}">${esc(s.title)}</a>`).join('')}<span class="grow"></span><button class="mac mac-button" data-theme-switch></button></nav>
      <main class="review">${screens.map((s) => `<section id="${s.id}"><h2>${esc(s.title)}</h2><div class="choices">${keys.map((k, i) => choice(s, k, i)).join('')}</div></section>`).join('')}</main>
      <dialog class="full"><div class="bar"><h1></h1><span class="tag"></span><span class="grow"></span><span class="muted">←→ or 1 2 3: A, B, C &nbsp; ↑↓: screen &nbsp; Esc: close</span>
        <div class="mac mac-segmented">${keys.map((k) => `<button data-show="${k}">${k.toUpperCase()}</button>`).join('')}</div>
        <button class="mac mac-button" data-theme-switch></button><button class="mac mac-button" data-close>Close</button></div><div class="hold" tabindex="-1" autofocus></div></dialog>`;

    const dialog = host.querySelector('dialog');
    const nav = host.querySelector('.jump');
    const main = host.querySelector('.review');
    const scaleTo = (el, [w, h], scale) => {
      el.style.width = `${w * scale}px`; el.style.height = `${h * scale}px`;
      el.firstElementChild.style.transform = `scale(${scale})`;
    };
    // The most columns that keep the drawings readable; a whole drawing should also fit in the window.
    const layout = () => {
      root.style.setProperty('--nav', `${nav.offsetHeight}px`);
      screens.forEach((s) => {
        const [w, h] = s.size;
        const fit = (n) => ((main.clientWidth - 32 - (n - 1) * 12) / n - 16) / w;
        const columns = [3, 2].find((n) => fit(n) >= 0.65) || 1;
        const scale = Math.min(1, fit(columns), Math.max(0.8, (innerHeight - nav.offsetHeight - 140) / h));
        const grid = document.getElementById(s.id).querySelector('.choices');
        grid.style.gridTemplateColumns = `repeat(${columns}, ${w * scale + 16}px)`;
        grid.querySelectorAll('.stage').forEach((el) => scaleTo(el, s.size, scale));
      });
    };
    const root = document.documentElement;

    let at = 0; let shown = 'a'; let opened = 0;
    const show = (index, k) => {
      at = index; shown = k;
      const s = screens[at];
      dialog.querySelector('h1').textContent = `${s.title}, ${k.toUpperCase()}`;
      dialog.querySelector('.tag').innerHTML = tag(s, k);
      dialog.querySelector('.hold').innerHTML = stage(s, k);
      scaleTo(dialog.querySelector('.stage'), s.size, 1);
      dialog.querySelectorAll('[data-show]').forEach((b) => b.setAttribute('aria-pressed', b.dataset.show === k));
      if (!dialog.open) { opened = at; dialog.showModal(); }
      dialog.scrollTo(0, 0);
    };
    dialog.addEventListener('close', () => { if (at !== opened) document.getElementById(screens[at].id).scrollIntoView(); });
    host.addEventListener('click', (e) => {
      const b = e.target.closest('button');
      if (b?.dataset.open) show(screens.findIndex((s) => s.id === b.closest('section').id), b.dataset.open);
      if (b?.dataset.show) show(at, b.dataset.show);
      if (b && 'close' in b.dataset) dialog.close();
    });
    document.addEventListener('keydown', (e) => {
      if (!dialog.open || e.metaKey || e.ctrlKey || e.altKey) return;
      const side = { ArrowLeft: 2, ArrowRight: 1 }[e.key];
      const step = { ArrowUp: -1, ArrowDown: 1 }[e.key];
      if (side) show(at, keys[(keys.indexOf(shown) + side) % 3]);
      else if (step) { if (screens[at + step]) show(at + step, shown); }
      else if (keys[Number(e.key) - 1]) show(at, keys[Number(e.key) - 1]);
      else return;
      e.preventDefault();
    });
    addEventListener('resize', layout);
    layout();
    Viewer.setTheme(root.dataset.theme);
    if (location.hash) document.getElementById(location.hash.slice(1))?.scrollIntoView();
  };

  const host = document.getElementById('review');
  start(host).catch((error) => { host.textContent = error.message; });
})();
