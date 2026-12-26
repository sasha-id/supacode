// Shows how a screen file works. All four slots hold the same neutral base on purpose.
// Copy it to screens/<id>.js, then set `drawn: true` for that id in assets/screens.js.
Viewer.define('_sample', {
  current: { name: 'Neutral base', render: SAMPLES.mainWindow },
  a: {
    name: 'Neutral base',
    improves: 'One line: what gets better for the person using it.',
    costs: 'One line: what it costs to build and what it does to speed.',
    // Styles here apply to this variant only.
    css: '',
    render: SAMPLES.mainWindow,
  },
  b: { name: 'Neutral base', improves: 'One line.', costs: 'One line.', render: SAMPLES.mainWindow },
  c: { name: 'Neutral base', improves: 'One line.', costs: 'One line.', render: SAMPLES.mainWindow },
});
