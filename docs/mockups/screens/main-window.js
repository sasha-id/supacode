// Toolbar title inside the whole main window.
Viewer.define('main-window', {
  a: {
    name: 'Native',
    improves: 'Branch and repository in neutral text with your colour as a thin stripe; the agent’s state is in words, and the title opens a menu.',
    costs: 'Little effort: standard toolbar parts. The state is its own small view, so agent updates do not redraw the toolbar. Two lines stay two lines.',
    render: () => D.windowOf('a'),
  },
  b: {
    name: 'Compact',
    improves: 'One 38-point line holds repository, branch, state, line counts, pull request and how many others need you; terminals gain a row.',
    costs: 'A lower toolbar than the system’s means custom placing of the window buttons, medium effort. Speed-neutral. Much to read in one line.',
    render: () => D.windowOf('b'),
  },
  c: {
    name: 'Calm',
    improves: 'The name on the left and, only when there is one, the agent’s question in the middle; line counts and pull request stay grey on the right.',
    costs: 'Run, bell and back or forward leave the toolbar for menus and keys, a change of habit. Little effort, fewest views to draw; the question shows only its first line.',
    render: () => D.windowOf('c'),
  },
});
