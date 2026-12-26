(() => {
  const { esc } = UI; const { groups, all } = Screens; const store = 'supacode-mockups-approve';
  let answers = {}; try { answers = JSON.parse(localStorage.getItem(store)) || {}; } catch { /* Private window: answers last until the page closes. */ }
  const save = () => { try { localStorage.setItem(store, JSON.stringify(answers)); } catch { /* same */ } progress(); };
  const $ = (q, from = document) => from.querySelector(q); const $$ = (q, from = document) => [...from.querySelectorAll(q)];
  const drawn = (s) => Boolean(s.drawings);
  const label = (s) => `${s.n} ${s.name}`;

  const screen = (s) => `<article class="screen" id="n${s.n}" data-n="${s.n}"><h3>${esc(label(s))}<small>${s.verdict}${s.daily ? ', seen every day' : ''}</small></h3>${drawn(s) ? `<div class="shots">${s.drawings.map((d, i) => `<figure><button class="thumb-box" data-open="${s.n}.${i}" aria-label="${esc(`${label(s)}, ${d.label}: show at full size`)}"></button><figcaption>${esc(d.label)}</figcaption></figure>`).join('')}</div>
    <dl class="facts"><dt>Changed</dt><dd>${esc(s.changed)}</dd><dt>Cost</dt><dd>${esc(s.cost)}</dd></dl>
    <div class="answer"><button class="pb" data-say="approve" aria-pressed="false">Approve</button><button class="pb" data-say="change" aria-pressed="false">Change</button><textarea rows="1" placeholder="What should change?" aria-label="Note for ${esc(label(s))}"></textarea></div>` : '<div class="missing">Not drawn yet.</div>'}</article>`;

  const page = () => {
    document.body.innerHTML = `<div class="page-bar"><b>Supacode screens</b><nav>${groups.map((g) => `<a href="#${g.id}">${g.letter} ${esc(g.id === 'window' ? 'Window' : g.title.split(/,| and /)[0])}</a>`).join('')}</nav><span class="progress" role="status"></span><button class="pb" data-daily aria-pressed="false">Everyday first</button><button class="pb" data-light></button><button class="pb" data-copy>Copy my answers</button></div>
      <main><p>Approve a screen or say what should change. Your answers stay in this browser. When you are done, use “Copy my answers” and paste them into the chat. Click a drawing to see it at full size; the arrow keys go to the next one. All names are invented.</p>
      ${groups.map((g) => `<section class="screen-group" data-group="${g.id}"><header id="${g.id}"><h2>${g.letter} ${esc(g.title)}</h2><button class="pb" data-all="${g.id}">Approve all in this group</button></header>${g.screens.map(screen).join('')}</section>`).join('')}
      <p style="margin-top:32px">Not drawn because they stay as they are: 11 drag and drop, 20 back and forward, 36 tab dragging, 41 file dialogs, 49 rename branch and start-up alerts, 56 shortcut recorder. 27 hover popovers goes away.</p></main>
      <dialog aria-label="Full size"><header><b></b><span></span><button class="pb" data-step="-1">Previous</button><button class="pb" data-step="1">Next</button><button class="pb" data-light></button><button class="pb" data-close>Close</button></header><div class="stage" tabindex="0"></div></dialog>`;
  };

  /* Drawings are made when they come near the visible part. */
  const fit = (box) => { const [n, i] = box.dataset.open.split('.'); const d = Screens.byNumber(n).drawings[i]; const scale = Math.min(1, $('main').clientWidth - 64 > 0 ? ($('main').clientWidth - 64) / d.width : 1); box.style.width = `${d.width * scale}px`; box.style.height = `${d.height * scale}px`; if (box.firstChild) box.firstChild.style.transform = `scale(${scale})`; };
  const fill = (box) => { if (box.firstChild) return; const [n, i] = box.dataset.open.split('.'); const el = Screens.draw(Screens.byNumber(n), Number(i)); el.inert = true; box.append(el); fit(box); K.settle(el); };
  const progress = () => {
    const done = all.filter((s) => answers[s.n]?.say); const change = done.filter((s) => answers[s.n].say === 'change').length;
    $('.progress').textContent = `${done.length} of ${all.length} answered${change ? `, ${change} to change` : ''}`;
    $$('.screen').forEach((el) => { const a = answers[el.dataset.n] || {}; $$('[data-say]', el).forEach((b) => b.setAttribute('aria-pressed', b.dataset.say === a.say)); const note = $('textarea', el); if (note && note !== document.activeElement) note.value = a.note || ''; });
  };
  const text = () => {
    const line = (s) => { const a = answers[s.n]; return `${s.n} ${a.say}${a.note ? `: ${a.note.trim().replace(/\s+/g, ' ')}` : ''}`; };
    const open = all.filter((s) => !answers[s.n]?.say);
    return [...all.filter((s) => answers[s.n]?.say).map(line), open.length ? `open: ${open.map((s) => (answers[s.n]?.note ? `${s.n} (note: ${answers[s.n].note.trim().replace(/\s+/g, ' ')})` : s.n)).join(', ')}` : 'open: none'].join('\n');
  };
  const copy = async (button) => {
    try { await navigator.clipboard.writeText(text()); } catch {
      const area = document.createElement('textarea'); area.value = text(); document.body.append(area); area.select(); document.execCommand('copy'); area.remove();
    }
    button.textContent = 'Copied'; setTimeout(() => { button.textContent = 'Copy my answers'; }, 1600);
  };
  const theme = (value) => { document.documentElement.dataset.theme = value; $$('[data-light]').forEach((b) => { b.textContent = value === 'dark' ? 'Light' : 'Dark'; }); };

  let current = null; const boxes = () => $$('.thumb-box');
  const open = (box) => { current = box; const [n, i] = box.dataset.open.split('.'); const s = Screens.byNumber(n); const dialog = $('dialog'); const el = Screens.draw(s, Number(i)); $('b', dialog).textContent = label(s); $('header span', dialog).textContent = s.drawings[i].label; $('.stage').replaceChildren(el); if (!dialog.open) dialog.showModal(); K.settle(el); $('.stage').scrollTo(0, 0); $('.stage').focus(); };
  const step = (by) => { const list = boxes(); open(list[(list.indexOf(current) + by + list.length) % list.length]); };

  Screens.load().then(() => {
    page(); theme(document.documentElement.dataset.theme); progress();
    const near = new IntersectionObserver((seen) => seen.forEach((e) => { if (e.isIntersecting) { near.unobserve(e.target); fill(e.target); } }), { rootMargin: '1200px' });
    boxes().forEach((box) => { fit(box); near.observe(box); });
    addEventListener('resize', () => boxes().forEach(fit));
    if (location.hash) $(location.hash)?.scrollIntoView();
    $('dialog').addEventListener('close', () => { current?.scrollIntoView({ block: 'nearest' }); current?.focus({ preventScroll: true }); $('.stage').replaceChildren(); });
    document.addEventListener('click', (e) => {
      const b = e.target.closest('button'); if (!b) return; const d = b.dataset;
      if (d.open) open(b);
      else if (d.say) { const { n } = b.closest('.screen').dataset; const a = answers[n] || {}; answers[n] = { ...a, say: a.say === d.say ? '' : d.say }; save(); if (d.say === 'change' && answers[n].say) b.nextElementSibling.focus(); }
      else if (d.all) { groups.find((g) => g.id === d.all).screens.forEach((s) => { if (drawn(s) && answers[s.n]?.say !== 'change') answers[s.n] = { ...answers[s.n], say: 'approve' }; }); save(); }
      else if (d.light !== undefined) theme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark');
      else if (d.copy !== undefined) copy(b);
      else if (d.step) step(Number(d.step));
      else if (d.close !== undefined) $('dialog').close();
      else if (d.daily !== undefined) {
        const on = b.getAttribute('aria-pressed') !== 'true'; b.setAttribute('aria-pressed', on);
        const old = $('.daily');
        if (on) { const section = document.createElement('section'); section.className = 'screen-group daily'; section.innerHTML = '<header><h2>Everyday screens</h2></header>'; $('.screen-group').before(section); Screens.daily.forEach((n) => { const el = $(`#n${n}`); section.append(el); }); }
        groups.forEach((g) => { const section = $(`[data-group=${g.id}]`); g.screens.forEach((s) => { if (!(on && s.daily)) section.append($(`#n${s.n}`)); }); });
        if (!on) old?.remove();
        scrollTo(0, 0);
        // Moving a drawing resets how far it is scrolled, so draw again.
        boxes().forEach((box) => { box.replaceChildren(); near.observe(box); });
      }
    });
    document.addEventListener('input', (e) => { const el = e.target.closest('.answer textarea'); if (!el) return; const { n } = el.closest('.screen').dataset; answers[n] = { ...answers[n], note: el.value }; if (el.value && !answers[n].say) answers[n].say = 'change'; save(); });
    document.addEventListener('keydown', (e) => { if (!$('dialog').open || e.metaKey || e.ctrlKey || e.altKey) return; const by = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key]; if (by) { e.preventDefault(); step(by); } });
  });
})();
