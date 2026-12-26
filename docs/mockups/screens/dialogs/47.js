// Remote connection: hosts from the SSH config, and one error per cause.
(() => {
  const { button, dialog, field, icon, status } = K;
  const lab = (text) => `<span class="lab">${text}</span>`;
  const under = (html) => `<div class="full" style="margin-top:-5px">${html}</div>`;
  const wrong = (what, fix) => under(`<div class="red">${what}</div><div class="second">${fix}</div>`);
  const cmd = (text) => `<span class="num" style="color:var(--text)">${text}</span>`;
  const sheet = ({ host = 'build-box', hostO = {}, hostUnder = '', path = '~/ml-train', pathO = {}, pathUnder = '', advanced = '', left = '', label = 'Connect', off = false, title = 'Connect to Remote Host' }) => dialog({ title, width: 420,
    body: `<div class="form">${lab('Host')}${field({ value: host, placeholder: 'Name or address', ...hostO })}${hostUnder}${lab('Folder')}${field({ value: path, ...pathO })}${pathUnder}${advanced}</div>${advanced ? '' : `<button class="lineh second" style="gap:6px;align-self:flex-start">${icon('right')}Advanced</button>`}`,
    actions: `${left}<span class="spacer"></span>${button('Cancel', { key: 'Esc' })}${button(label, { kind: 'primary', key: '↩', disabled: off })}` });
  const hosts = () => `<div class="full" style="margin-top:-5px;padding:4px;border-radius:var(--r-control);box-shadow:inset 0 0 0 1px var(--line)">${K.head('From your SSH config', 3)}${[['build-box', 'dev'], ['gpu-lab', 'trainer'], ['staging-box', 'deploy']].map(([h, u], i) => `<div class="r ${i ? '' : 'hover'}">${icon('remote')}<span>${h}</span><span class="end">${u}</span></div>`).join('')}</div>`;
  const again = { label: 'Try Again' };
  Screens.define(47, {
    changed: 'Each cause has its own message at the field concerned, with what to do about it. Hosts from your SSH config are offered, and the folder starts at your home folder. Editing a connection keeps its title and colour.',
    cost: 'Medium effort: Supacode must read the SSH config and tell the causes of a failed connection apart. User and port move to Advanced, as the SSH config normally has them.',
    drawings: [
      { label: 'Just opened, with the hosts from the SSH config', width: 1440, height: 900, render: () => K.win({ overlay: K.centered(sheet({ host: '', hostO: { focus: true }, hostUnder: hosts(), path: '~', off: true })) }) },
      { label: 'One message per cause', width: 1356, height: 700, render: () => K.board([
        ['Connecting', sheet({ off: true, left: `<span class="lineh second">${status('working')}Connecting to build-box…</span>` })],
        ['The name is unknown', sheet({ ...again, host: 'biuld-box', hostO: { wrong: true, focus: true }, hostUnder: wrong('No host with this name.', 'Check the spelling, or pick one from your SSH config.') })],
        ['The host refuses the sign-in', sheet({ ...again, hostO: { wrong: true }, hostUnder: wrong('build-box did not accept your SSH key.', `Load the key with ${cmd('ssh-add')}, or check the user under Advanced.`) })],
        ['No answer', sheet({ ...again, hostO: { wrong: true }, hostUnder: wrong('build-box did not answer within 10 seconds.', 'Is it switched on? Does it need a VPN?') })],
        ['The folder is not there', sheet({ ...again, path: '~/ml-trian', pathO: { wrong: true, focus: true }, pathUnder: wrong('build-box has no such folder.', 'The connection works. Only the folder is wrong.') })],
        ['Wrong port, shown while typing', sheet({ off: true, advanced: `<button class="lineh second" style="gap:6px;grid-column:1/-1;justify-self:start">${icon('down')}Advanced</button>${lab('User')}${field({ placeholder: 'dev, from your SSH config' })}${lab('Port')}${field({ value: '22a', wrong: true, focus: true, width: 90 })}${wrong('A port is a number from 1 to 65535.', 'Leave it blank to use the SSH config.')}` })],
      ], { columns: 3 }) },
      { label: 'Edit Connection', width: 468, height: 366, render: () => K.board([
        ['The same sheet, filled in', sheet({ title: 'Edit Connection', label: 'Save', host: 'gpu-lab', hostO: { focus: true }, path: '~/tile-server', advanced: `<button class="lineh second" style="gap:6px;grid-column:1/-1;justify-self:start">${icon('down')}Advanced</button>${lab('User')}${field({ value: 'trainer' })}${lab('Port')}${field({ placeholder: '22', width: 90 })}` })],
      ]) },
    ],
  });
})();
