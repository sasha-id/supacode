// Theme switch shared by all pages, and the page that compares the variants of one screen.
window.Viewer = (() => {
  const { esc } = UI;
  const params = new URLSearchParams(location.search);
  const root = document.documentElement;
  const slots = ['current', 'a', 'b', 'c'];
  const slotName = (k) => (k === 'current' ? 'Current' : k.toUpperCase());
  const definitions = {};
  const plain = 'plainAddress' in root.dataset; // review.html: always starts dark and leaves the address alone

  // The theme travels in the address too: some browsers keep no storage for files on disk.
  const stored = () => { try { return localStorage.getItem('mockup-theme'); } catch { return null; } };
  const setTheme = (theme) => {
    root.dataset.theme = theme;
    document.querySelectorAll('[data-theme-switch]').forEach((b) => { b.textContent = theme === 'dark' ? 'Light' : 'Dark'; b.title = `Switch to ${theme === 'dark' ? 'light' : 'dark'} (T)`; });
    if (plain) return;
    try { localStorage.setItem('mockup-theme', theme); } catch { /* storage is optional */ }
    const url = new URL(location.href);
    url.searchParams.set('theme', theme);
    history.replaceState(null, '', url);
    document.querySelectorAll('a[data-page]').forEach((a) => { const u = new URL(a.href); u.searchParams.set('theme', theme); a.href = u; });
    document.dispatchEvent(new Event('themechange'));
  };
  const toggleTheme = () => setTheme(root.dataset.theme === 'dark' ? 'light' : 'dark');
  if (!plain) root.dataset.theme = params.get('theme') || stored() || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
  document.addEventListener('DOMContentLoaded', () => setTheme(root.dataset.theme));
  document.addEventListener('click', (e) => { if (e.target.closest('[data-theme-switch]')) toggleTheme(); });
  document.addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey || e.target.matches('input, textarea')) return;
    if (e.key === 't') toggleTheme();
  });

  const verdictLabel = (v) => (v ? `<span class="verdict ${v}">${{ leave: 'Leave', restyle: 'Restyle', redesign: 'Redesign', remove: 'Remove' }[v]}</span>` : '<span class="muted">Not decided</span>');
  const statusLabel = (s) => ({ todo: 'Not started', drawing: 'Drawing', ready: 'Ready to look at', decided: 'Decided' })[s];
  const all = () => SCREENS.flatMap((g) => g.screens);

  const define = (id, variants) => { definitions[id] = variants; };
  const load = (id) => new Promise((resolve, reject) => {
    const script = document.createElement('script');
    script.src = `screens/${id}.js`;
    script.onload = resolve;
    script.onerror = () => reject(new Error(`screens/${id}.js is missing`));
    document.head.append(script);
  });

  const compare = async (host) => {
    const id = params.get('id');
    const list = all().filter((s) => s.drawn);
    const screen = id === '_sample' ? { id, name: 'Sample of this page', size: [1440, 900], verdict: null, status: 'ready', drawn: true, shots: {} } : all().find((s) => s.id === id && !s.with);
    if (!screen) {
      host.innerHTML = `<div class="page"><h1>Drawn screens</h1>${id ? `<p>There is no screen called “${esc(id)}”.</p>` : ''}<p><a href="review.html">All of them on one page</a></p><ul>${SCREENS.map((g) => g.screens.filter((s) => s.drawn).map((s) => `<li><a data-page href="screen.html?id=${s.id}">${esc(`${g.area}: ${s.name}`)}</a></li>`).join('')).join('')}</ul></div>`;
      setTheme(root.dataset.theme);
      return;
    }
    if (screen.drawn) await load(id);
    const variants = definitions[id] || {};
    const [w, h] = screen.size;
    const at = list.indexOf(screen);
    const step = (offset, label) => (list[at + offset] && at >= 0 ? `<a data-page href="screen.html?id=${list[at + offset].id}">${label}</a>` : '');
    document.title = `${screen.name} · Supacode mockups`;

    const drawing = (k) => (variants[k]
      ? `<div data-variant="${k}" style="width:100%;height:100%">${variants[k].render()}</div>`
      : `<div class="placeholder">${k === 'current' ? 'Empty until real screenshots<br>of the app exist' : `${slotName(k)} is not drawn yet<br>${w} × ${h}`}</div>`);
    const frame = (k) => `<div class="stage"><div class="frame" style="width:${w}px;height:${h}px">${drawing(k)}</div></div>`;
    const style = slots.filter((k) => variants[k]?.css).map((k) => `[data-variant=${k}] { ${variants[k].css} }`).join('\n');

    host.innerHTML = `<style>${style}</style>
      <div class="bar"><a data-page href="index.html">All screens</a><h1>${esc(screen.name)}</h1><span class="muted">${w} × ${h}</span>${verdictLabel(screen.verdict)}
        <span class="grow"></span>${step(-1, 'Previous')}${step(1, 'Next')}
        <div class="mac mac-segmented" data-zoom><button data-to="fit">Fit</button><button data-to="0.5">50%</button><button data-to="1">100%</button></div>
        <button class="mac mac-button" data-theme-switch></button></div>
      <main class="variants">${slots.map((k) => `<section class="variant"><header><h2>${slotName(k)}</h2><span class="muted truncate">${esc(variants[k]?.name || '')}</span><span class="grow" style="flex:1"></span>
        <button class="mac mac-button" data-full="${k}" title="Show ${slotName(k)} at full size (${slots.indexOf(k) + 1})">Full size</button></header>
        <div class="backdrop">${frame(k)}</div>${k === 'current' ? '<div class="shot"></div>'
          : `<dl><dt>Improves</dt><dd>${esc(variants[k]?.improves || 'Not written yet')}</dd><dt>Costs, including performance</dt><dd>${esc(variants[k]?.costs || 'Not written yet')}</dd>${variants[k]?.closer ? `<dt>A closer match would need</dt><dd>${esc(variants[k].closer)}</dd>` : ''}</dl>`}</section>`).join('')}</main>
      <dialog class="full"><div class="bar"><h1></h1><span class="muted">1 to 4 switches, Esc closes</span><span class="grow"></span>
        <div class="mac mac-segmented">${slots.map((k) => `<button data-full="${k}">${slotName(k)}</button>`).join('')}</div>
        <button class="mac mac-button" data-theme-switch></button><button class="mac mac-button" data-close>Close</button></div><div class="hold"></div></dialog>`;

    const grid = host.querySelector('.variants');
    const dialog = host.querySelector('dialog');
    const scaleTo = (stage, scale) => {
      stage.style.width = `${w * scale}px`; stage.style.height = `${h * scale}px`;
      stage.firstElementChild.style.transform = `scale(${scale})`;
    };
    let zoom = params.get('zoom') || 'fit';
    const applyZoom = () => {
      grid.classList.toggle('scroll', zoom !== 'fit');
      host.querySelectorAll('[data-to]').forEach((b) => b.setAttribute('aria-pressed', b.dataset.to === zoom));
      const column = (grid.clientWidth - 48 - 60) / 4 - 24;
      const scale = zoom === 'fit' ? Math.min(1, column / w, (innerHeight * 0.75) / h) : Number(zoom);
      grid.querySelectorAll('.stage').forEach((s) => scaleTo(s, scale));
    };
    const showShot = () => {
      const theme = root.dataset.theme;
      const file = screen.shots[theme];
      host.querySelector('.shot').innerHTML = file ? `<img src="shots/${esc(file)}" alt="Screenshot of the app, ${theme}">`
        : `<div class="slot">No ${theme} screenshot yet. Save it as shots/${esc(id)}-${theme}.png and name it in assets/screens.js.</div>`;
    };
    const showFull = (k) => {
      dialog.querySelector('h1').textContent = `${screen.name}, ${slotName(k)}`;
      dialog.querySelector('.hold').innerHTML = frame(k);
      scaleTo(dialog.querySelector('.stage'), 1);
      dialog.querySelectorAll('[data-full]').forEach((b) => b.setAttribute('aria-pressed', b.dataset.full === k));
      if (!dialog.open) dialog.showModal();
      history.replaceState(null, '', `#${k}`);
    };
    dialog.addEventListener('close', () => history.replaceState(null, '', location.pathname + location.search));
    host.addEventListener('click', (e) => {
      const b = e.target.closest('button');
      if (b?.dataset.full) showFull(b.dataset.full);
      if (b?.dataset.to) { zoom = b.dataset.to; applyZoom(); }
      if (b && 'close' in b.dataset) dialog.close();
    });
    document.addEventListener('keydown', (e) => {
      if (e.metaKey || e.ctrlKey || e.altKey || e.target.matches('input, textarea')) return;
      const k = slots[Number(e.key) - 1];
      if (k) showFull(k);
    });
    addEventListener('resize', applyZoom);
    document.addEventListener('themechange', showShot);
    applyZoom(); setTheme(root.dataset.theme);
    if (slots.includes(location.hash.slice(1))) showFull(location.hash.slice(1));
  };

  const index = (host) => {
    host.innerHTML = `<p>Ready to look at: ${all().filter((s) => s.drawn).map((s) => `<a data-page href="screen.html?id=${s.id}">${esc(s.name)}</a>`).join(', ')}.</p>` + SCREENS.map((g) => `<h2>${esc(g.area)}</h2><table class="screens"><thead><tr><th scope="col">Screen</th><th scope="col">Size</th><th scope="col">Verdict</th><th scope="col">Status</th></tr></thead><tbody>${
      g.screens.map((s) => `<tr><th scope="row"><a data-page href="screen.html?id=${s.with || s.id}">${esc(s.name)}</a>${s.with ? `<br><span class="muted">Drawn together with “${esc(all().find((o) => o.id === s.with).name)}”</span>` : ''}</th><td class="muted">${s.size.join(' × ')}</td><td>${verdictLabel(s.verdict)}</td><td>${statusLabel(s.status)}</td></tr>`).join('')}</tbody></table>`).join('');
  };

  return { define, load, variants: (id) => definitions[id], setTheme, compare, index };
})();
