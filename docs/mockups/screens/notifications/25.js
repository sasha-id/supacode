// The number on Supacode's icon in the Dock. The other icons are plain tiles on purpose.
(() => {
  const icon = (n = '') => `<span class="app mine" role="img" aria-label="Supacode${n === '' ? '' : `, ${n}`}">SC${n === '' ? '' : `<span class="badge">${n}</span>`}</span>`;
  const dock = (n) => `<div class="dock">${['folder', 'inbox', 'book'].map((i) => `<span class="app">${K.icon(i)}</span>`).join('')}${icon(n)}${['edit', 'palette', 'gear'].map((i) => `<span class="app">${K.icon(i)}</span>`).join('')}<i></i><span class="app">${K.icon('trash')}</span></div>`;
  const tile = (n) => `<div style="padding:8px 10px 2px 2px">${icon(n)}</div>`;
  const rows = [['One agent asked a question and sent 6 messages', 6, 1], ['3 agents need you, 2 failed, 5 finished', 10, 5], ['5 agents finished', 5, 'no number'], ['1 agent failed', 1, 1], ['You looked at a question but did not answer', 'no number', 1]];

  Screens.define(25, {
    changed: 'The number counts agents, not messages: one agent that sent six messages is 1. Waiting and failed agents count, finished ones do not.',
    cost: 'The number can be higher than “Needs you” in the window, because failed agents count too. macOS draws it in its own red.',
    css: `.s25 .desk { position: relative; background: var(--desktop); overflow: hidden; } .s25 .dock { display: flex; align-items: center; gap: 9px; padding: 8px 10px; border-radius: 16px; background: var(--raised); box-shadow: 0 0 0 1px var(--line-2); } .s25 .dock > i { width: 1px; height: 36px; background: var(--line-2); }
      .s25 .app { position: relative; width: 46px; height: 46px; flex: none; display: grid; place-items: center; border-radius: var(--r-dialog); background: var(--on); color: var(--text-2); } .s25 .app .icon { width: 20px; height: 20px; } .s25 .mine { background: var(--frame); color: var(--text); box-shadow: inset 0 0 0 1px var(--text-3); font-size: 15px; font-weight: 600; }
      .s25 .badge { position: absolute; right: -7px; top: -7px; min-width: 20px; height: 20px; display: grid; place-items: center; padding: 0 5px; border-radius: 10px; background: var(--m-red); color: var(--terminal); font-size: 12px; font-weight: 600; } .s25 table { font-size: 13px; } .s25 td + td, .s25 th + th { text-align: right; width: 96px; white-space: nowrap; } .s25 td, .s25 th { height: 31px; } .s25 tr:last-child td { border-bottom: 0; } .s25 .tiles { display: flex; gap: 38px; } .s25 .tiles > div { display: flex; align-items: center; gap: 6px; }`,
    drawings: [
      { label: '3 agents that need you and 2 failed make 5', width: 1440, height: 900, render: () => `<div class="mac k desk"><div class="at" style="left:110px;right:110px;top:32px;height:768px">${K.win({ side: K.side() })}</div><div class="at" style="left:0;right:0;bottom:14px;display:flex;justify-content:center">${dock(5)}</div></div>` },
      { label: 'How the number is counted', width: 620, height: 414, render: () => K.board([
        ['The icon', `<div class="tiles"><div>${tile(5)}<span>3 need you,<br>2 failed</span></div><div>${tile(1)}<span>1 failed</span></div><div>${tile()}<span>None waiting,<br>none failed</span></div></div>`, { surface: true, width: 572 }],
        ['What counts', `<table><thead><tr><th>What happened</th><th>Today</th><th>New</th></tr></thead><tbody>${rows.map(([a, b, c]) => `<tr><td>${a}</td><td class="second">${b}</td><td class="strong">${c}</td></tr>`).join('')}</tbody></table>`, { surface: true, width: 572 }],
      ], { columns: 1 }) },
    ],
  });
})();
