// Toolbar title inside the whole main window.
Viewer.define('main-window', {
  a: {
    name: 'Native',
    improves: 'Branch and repository in neutral text with your colour as a thin stripe; the agent’s state is in words, and the title opens a menu.',
    costs: 'Little effort: standard toolbar parts. The state is its own small view, so agent updates do not redraw the toolbar. Two lines stay two lines.',
    render: () => D.windowOf('a'),
  },
  b: {
    name: 'Paradev style',
    improves: 'Terminals sit as panels on a quieter frame, so your eye goes to them; one line on top holds repository, branch, state, question and line counts.',
    costs: 'Medium to large effort: panels with gaps and round corners need an own window layout. Each split loses about 8 points of terminal. No blur or shadow, so no expected effect on speed. The frame grey is computed from the terminal theme, not a named system colour.',
    closer: 'Fixed near-black greys instead of the terminal’s own background, and a geometric typeface in light weights instead of the system font. Tabs would move up beside the window buttons, which does not work with split panes.',
    render: () => D.windowOf('b'),
  },
  c: {
    name: 'Calm',
    improves: 'The name on the left and, only when there is one, the agent’s question in the middle; line counts and pull request stay grey on the right.',
    costs: 'Run, bell and back or forward leave the toolbar for menus and keys, a change of habit. Little effort, fewest views to draw; the question shows only its first line.',
    render: () => D.windowOf('c'),
  },
});
