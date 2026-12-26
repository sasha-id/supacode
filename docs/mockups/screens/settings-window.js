// Settings window with its new grouping, opened on Agents.
(() => {
  const { esc, icon, popup, toggle, button } = UI;
  const control = ([label, kind, value]) => ({ switch: () => toggle(label, value), choice: () => popup(value), button: () => button(value), text: () => `<span class="secondary">${esc(value)}</span>` })[kind]();
  const pane = (name) => MOCK.settings.find((s) => s.name === name);
  const groups = (s) => s.groups.map(([title, rows]) => UI.group(title, rows.map((r) => [r[0], control(r), r[3]]))).join('');
  const search = '<input class="mac-field" aria-label="Search settings and repositories" placeholder="Search">';
  const repositories = MOCK.repositories.map((r) => `<div class="s" tabindex="0"><i class="stripe" style="background:var(--${r.color || 'gray'})"></i><span class="name">${esc(r.name)}</span>${r.host ? `<span class="secondary caption truncate">${esc(r.host)}</span>` : ''}</div>`).join('');
  const base = '.s { display: flex; align-items: center; gap: 9px; border-radius: 8px; } .s .name { white-space: nowrap; flex: none; } .s:hover { background: var(--hover); } .s[aria-selected=true] { background: var(--on); } .dir { --side: var(--sidebar); } .win { background: var(--window); }';
  Viewer.define('settings-window', {
    a: {
      name: 'Native',
      improves: 'Search covers every setting, eight panes each have one clear subject, agents get their own, and a repository is one row instead of three.',
      costs: 'Medium effort: many rows move, none is new, and old links need an alias. Faster, as owner photos and their Git calls go. You must relearn a few places.',
      css: `${base} .side { width: 230px; } .side .scroll { padding: 10px; } .s { height: 28px; padding: 0 8px; } .s .stripe { margin: 0 6px; } .g { padding: 16px 8px 4px; font-size: 11px; font-weight: 600; color: var(--text-2); } .t { height: 52px; display: flex; align-items: center; padding: 0 24px; font-size: 15px; font-weight: 600; } .in { padding: 4px 24px 24px; overflow: auto; }`,
      render: () => D.wrap('a', `<div class="win"><nav class="side"><header>${UI.lights()}</header><div style="padding:0 12px">${search}</div><div class="scroll">${MOCK.settings.map((s) => `<div class="s" tabindex="0" aria-selected="${s.name === 'Agents'}">${icon(s.icon)}${s.name}</div>`).join('')}<div class="g">Repositories</div>${repositories}</div></nav><div class="main"><div class="t">Agents</div><div class="mac-form in">${groups(pane('Agents'))}</div></div></div>`),
    },
    b: {
      name: 'Paradev style',
      improves: 'A plain list on the left, one large heading, and settings as ruled lines: about 15 rows fit on a pane, and nothing is boxed in.',
      costs: 'Large effort: a form of our own instead of the system’s, with keyboard and VoiceOver to redo. No effect on speed. It looks least like a Mac settings window.',
      closer: 'Fixed near-black greys instead of the terminal’s own background, and a geometric typeface in light weights instead of the system font.',
      css: `${base} .win { background: var(--side); } .side { width: 210px; } .side .scroll { padding: 0 14px 14px 18px; } .side .mac-field { margin-bottom: 14px; } .set { border-left: 1px solid var(--separator); } .s { height: 28px; padding: 0 12px; border-radius: 0; color: var(--text-2); font-size: 13px; white-space: nowrap; } .s[aria-selected=true] { background: none; color: var(--text); box-shadow: inset 2px 0 0 var(--strong); margin-left: -1px; } .g { padding: 20px 0 8px; color: var(--text-2); }
        .page2 { flex: 1; min-height: 0; margin-top: 6px; border: 1px solid var(--separator); border-radius: 10px 10px 20px 10px; background: var(--terminal); padding: 28px 36px; overflow: auto; } .big { margin: 0 0 6px; } .sec { padding: 20px 0 7px; color: var(--text-2); } .k { display: flex; align-items: center; gap: 10px; min-height: 34px; border-top: 1px solid var(--separator); font-size: 13px; } .k > span:first-child { flex: 1; } .k small { color: var(--text-2); font-size: 11px; margin-left: 10px; } .k .mac-button { height: 24px; }`,
      render: () => D.wrap('b', `<div class="win"><nav class="side"><header>${UI.lights()}</header><div class="scroll">${search}<div class="set">${MOCK.settings.map((s) => `<div class="s" tabindex="0" aria-selected="${s.name === 'Agents'}">${s.name}</div>`).join('')}</div><div class="g">${D.b.label('Repositories')}</div>${repositories}</div></nav><div class="main"><div class="page2"><div class="big">Agents</div>${pane('Agents').groups.map(([title, rows]) => `<div class="sec">${D.b.label(title)}</div>${rows.map((r) => `<div class="k"><span>${esc(r[0])}${r[3] ? `<small>${esc(r[3])}</small>` : ''}</span>${control(r)}</div>`).join('')}`).join('')}</div></div></div>`),
    },
    c: {
      name: 'Calm',
      improves: 'One column that starts with search; each subject is a line that says what is inside and opens in place, so you never lose the overview.',
      costs: 'Medium effort: sections that open need care for keyboard and VoiceOver. No effect on speed. Going between two subjects means more scrolling than a sidebar.',
      css: `${base} .main > header { height: 52px; display: flex; align-items: center; padding: 0 18px; } .col { width: 620px; margin: 0 auto; display: flex; flex-direction: column; min-height: 0; flex: 1; } .col > .mac-field { flex: none; margin-bottom: 8px; } .p { border-bottom: 1px solid var(--separator); } .p > .s { height: 38px; padding: 0 10px; gap: 14px; } .p b { width: 120px; font-size: 14px; } .p > .s .spacer + .icon { width: 11px; height: 11px; } .in { padding: 2px 0 12px 39px; } .in .mac-group > * { min-height: 30px; padding-block: 3px; } .in .mac-button { height: 22px; } .in .mac-form { gap: 10px; }`,
      render: () => D.wrap('c', `<div class="win"><div class="main"><header>${UI.lights()}</header><div class="col">${search.replace('"Search"', '"Search settings and repositories"')}${[...MOCK.settings, { name: 'Repositories', icon: 'folder', summary: MOCK.repositories.map((r) => r.name).join(', ') }].map((s) => `<section class="p"><div class="s" tabindex="0" role="button" aria-expanded="${s.name === 'Agents'}">${icon(s.icon)}<b>${s.name}</b><span class="secondary truncate">${esc(s.summary)}</span><span class="spacer"></span>${icon(s.name === 'Agents' ? 'chevronDown' : 'chevronRight')}</div>${s.name === 'Agents' ? `<div class="in"><div class="mac-form">${UI.group('', s.groups.flatMap(([, rows]) => rows).filter((r) => r[1] !== 'text' || r[0] !== 'Copilot CLI').map((r) => [r[0], control(r)]))}</div></div>` : ''}</section>`).join('')}</div></div></div>`),
    },
  });
})();
