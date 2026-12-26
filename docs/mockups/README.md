# UI mockups

These drawings are the specification for the interface of the app. When the design changes on purpose, update the drawing in the same pull request.

Open `approve.html` in a browser, straight from disk: all 51 screens on one page, each with what changed and what it costs. Click a drawing for its full size. `kit.html` shows the shared parts. There is no build step and nothing is loaded from the network.

| File | Holds |
| --- | --- |
| `screens/<group>/<number>.js` | The drawings of one screen |
| `kit/screens.js` | The list of screens: numbers, names and groups |
| `kit/kit.css`, `kit/kit.js` | Colours, spacing, icons, states, rows, tabs, menus, dialogs, windows |
| `kit/approve.*`, `kit/sheet.js` | The two pages around the drawings |
| `assets/` | Made-up data, and the base under the kit |

Screen numbers stay as they are. 11, 20, 36, 41, 49 and 56 are missing because those parts of the app do not change, and 27 because it goes away.

The repository is public, so use invented names only.
