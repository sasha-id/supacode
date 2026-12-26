# UI mockups

Open `approve.html` in a browser to approve: every screen in the chosen style, on one page. `kit.html` shows the shared parts. `review.html` and `index.html` hold the first round with A, B and C. There is no build step and nothing is loaded from the network.

| File | Holds |
| --- | --- |
| `assets/screens.js` | Every screen with its size, verdict and status |
| `assets/review.js` | The page for choosing: headings, recommendations and the short notes |
| `kit/kit.css`, `kit/kit.js` | The shared kit: colours, spacing, icons, states, rows, tabs, buttons, menus, dialogs, scroll line, whole windows |
| `kit/screens.js` | The screens to approve, by group; each is drawn in `screens/<group>/<number>.js` |
| `kit/approve.js`, `kit/approve.css`, `kit/sheet.js` | The pages around the drawings |
| `main-window.html`, `assets/main-window.js`, `assets/main-window.css` | Five variants of the main window; the first was chosen |
| `assets/main-window-data.js` | The larger made-up data set: 15 repositories, 60 worktrees |
| `assets/data.js` | The one made-up data set |
| `assets/macos.css`, `assets/ui.js` | The neutral macOS base: colours, window parts, controls, icons |
| `assets/samples.js` | The base put together into whole windows, shown in `base.html` |
| `assets/directions.js`, `assets/directions.css` | The shared parts of directions A (Native), B (Paradev style) and C (Calm) |
| `screens/<id>.js` | The drawings of one screen; copy `_sample.js` to start |
| `shots/` | Real screenshots of the app |

To add a drawing to the first round, copy `screens/_sample.js` to `screens/<id>.js`, change the id in it, and set `drawn: true` for that screen in `assets/screens.js`.

Keys: T switches light and dark, 1 to 4 shows one variant at full size, Esc closes it.

The repository is public, so use invented names only.
