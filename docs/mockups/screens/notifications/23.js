// What Supacode writes into system notifications. macOS draws them; only the words and the choice are ours.
(() => {
  const { esc } = K;
  const banner = (title, event, text = '', { time = 'now', stack = false } = {}) => `<div class="banner-wrap ${stack ? 'stack' : ''}"><div class="popover banner"><span class="tile">SC</span><div class="words"><div class="lineh"><b class="truncate">${esc(title)}</b><span class="spacer"></span><span class="second time">${time}</span></div><div>${esc(event)}</div>${text ? `<div class="said">${esc(text)}</div>` : ''}</div></div></div>`;
  const ask = banner('ledger-api / monthly-statements', 'Codex needs you', 'Which rounding rule should statements use?');
  const fail = banner('ledger-api / duplicate-refunds', 'Claude Code failed', 'The session stopped on an error.');
  const table = `<table><thead><tr><th></th><th>Banner</th><th>Sound</th><th>In the list</th></tr></thead><tbody>${[['waiting', 'Yes', 'Yes'], ['failed', 'Yes', 'Yes'], ['unread', 'No', 'No']].map(([s, b, a]) => `<tr><td><span class="lineh">${K.status(s)}${K.words[s]}</span></td><td class="${b === 'No' ? 'second' : ''}">${b}</td><td class="${a === 'No' ? 'second' : ''}">${a}</td><td>Yes</td></tr>`).join('')}</tbody></table>`;

  Screens.define(23, {
    changed: 'Each notification names the repository and worktree first, then who needs you or failed, then the question if there is one. Finished agents no longer make a sound.',
    cost: 'A finished agent may go unnoticed for longer unless you turn its banner on. macOS decides the look and shortens long lines.',
    css: `.s23 .desk { position: relative; background: var(--desktop); overflow: hidden; } .s23 .menubar { height: 26px; display: flex; align-items: center; justify-content: flex-end; gap: 14px; padding: 0 12px; background: var(--frame); border-bottom: 1px solid var(--line); font-size: 13px; }
      .s23 .banner { width: 360px; display: flex; gap: 11px; align-items: flex-start; border-radius: var(--r-dialog); font-size: 13px; line-height: 17px; } .s23 .banner .words { flex: 1; min-width: 0; } .s23 .banner b { font-weight: 600; } .s23 .time { font-size: 11px; flex: none; }
      .s23 .said { color: var(--text-2); display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; } .s23 .tile { width: 34px; height: 34px; flex: none; display: grid; place-items: center; border-radius: var(--r-pop); background: var(--frame); box-shadow: inset 0 0 0 1px var(--line-2); font-weight: 600; font-size: 13px; }
      .s23 .banner-wrap { position: relative; width: 360px; } .s23 .stack { padding-bottom: 7px; } .s23 .stack::before { content: ""; position: absolute; left: 10px; right: 10px; bottom: 0; height: 30px; border-radius: var(--r-dialog); background: var(--raised); box-shadow: 0 0 0 1px var(--line-2); } .s23 .stack .banner { position: relative; }
      .s23 table { font-size: 13px; } .s23 tr:last-child td { border-bottom: 0; } .s23 .notes { display: flex; flex-direction: column; gap: 10px; }`,
    drawings: [
      { label: 'Two notifications at the top right of the screen, while another app is in front', width: 520, height: 270, render: () => `<div class="mac k desk"><div class="menubar"><b style="font-weight:600">SC <span style="font-weight:400">5</span></b><span>Sat 26 Dec</span><span>10:42</span></div><div class="at notes" style="right:14px;top:42px">${ask}${fail}</div></div>` },
      { label: 'Other states', width: 1176, height: 480, render: () => K.board([
        ['An agent that sends no question', banner('atlas-web / offline-map-tiles', 'Claude Code needs you')],
        ['A long name: the middle goes, the end stays', banner('atlas-web / legend…the-toolbar', 'Codex needs you', 'Allow changing the saved settings?')],
        ['A long question: two lines', banner('ledger-api / monthly-statements', 'Codex needs you', 'Which rounding rule should statements use? The old export rounds every line, the new one only the total, so sums differ by a cent.')],
        ['Several from one worktree lie on one pile', banner('atlas-web / offline-map-tiles', 'Claude Code needs you', 'Allow running “npm run migrate:tiles”?', { time: '2m', stack: true })],
        ['Finished, only if you turn it on; without sound', banner('atlas-web / upgrade-build-tools', 'Claude Code finished', '', { time: '14m' })],
        ['On a remote computer', banner('ml-train / smaller-batches', 'Codex on build-box needs you')],
        ['What alerts you, unless you change it', table, { surface: true, width: 360 }],
        ['macOS does not allow notifications', K.message({ icon: 'mute', text: 'macOS blocks notifications. Supacode plays a sound instead.', actions: K.button('Open Settings', { title: 'Open System Settings' }), close: false, inline: true, width: 360 })],
      ], { columns: 3 }) },
    ],
  });
})();
