# UI mockups

Open `index.html` in a browser. There is no build step and nothing is loaded from the network.

| File | Holds |
| --- | --- |
| `assets/screens.js` | Every screen with its size, verdict and status |
| `assets/data.js` | The one made-up data set |
| `assets/macos.css`, `assets/ui.js` | The neutral macOS base: colours, window parts, controls, icons |
| `assets/samples.js` | The base put together into whole windows, shown in `base.html` |
| `assets/directions.js`, `assets/directions.css` | The shared parts of directions A (Native), B (Paradev style) and C (Calm) |
| `screens/<id>.js` | The drawings of one screen; copy `_sample.js` to start |
| `shots/` | Real screenshots of the app |

To add a drawing, copy `screens/_sample.js` to `screens/<id>.js`, change the id in it, and set `drawn: true` for that screen in `assets/screens.js`.

Keys: T switches light and dark, 1 to 4 shows one variant at full size, Esc closes it.

The repository is public, so use invented names only.
