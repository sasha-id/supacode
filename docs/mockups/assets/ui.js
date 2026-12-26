// Three small helpers. Each returns an HTML string; pass text through UI.esc.
window.UI = (() => {
  const esc = (v) => String(v).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);

  const lights = () => '<div class="mac-lights" aria-hidden="true"><i></i><i></i><i></i></div>';
  const terminal = (lines, cursor = false) => `<pre class="mac-terminal">${lines.map(([style, text]) =>
    (style ? `<span class="t-${style}">${esc(text)}</span>` : esc(text))).join('\n')}${cursor ? '\n<span class="cursor"> </span>' : ''}</pre>`;
  return { esc, lights, terminal };
})();
