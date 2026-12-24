# DevDraw

[![GitHub release](https://img.shields.io/github/v/release/jsglazer/dev-draw?logo=github)](https://github.com/jsglazer/dev-draw/releases) [![License](https://img.shields.io/badge/License-MIT-blue.svg)](https://github.com/jsglazer/dev-draw/blob/main/LICENSE) [![Made with Claude](https://img.shields.io/badge/Made_with-Claude-D97756?logo=anthropic)](https://claude.ai) [![CI](https://github.com/jsglazer/dev-draw/actions/workflows/ci.yml/badge.svg)](https://github.com/jsglazer/dev-draw/actions/workflows/ci.yml) [![CodeQL](https://github.com/jsglazer/dev-draw/actions/workflows/codeql.yml/badge.svg)](https://github.com/jsglazer/dev-draw/actions/workflows/codeql.yml) [![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/jsglazer/dev-draw/badge)](https://securityscorecards.dev/viewer/?uri=github.com/jsglazer/dev-draw)

A drawing app for Mac and iPad in which every label is Markdown with LaTeX math. It is native Swift, without JavaScript. The only web view reads SVG files for the image library on iPad.

**Status: milestone 4 of 6.** You can draw, connect, arrange, print and export on Mac and iPad, import pictures and SVG files, and fill labels and pictures with values from data files. On iPhone you can view, reload data and export.

## What works now

**Drawing**

- Rectangle, rounded rectangle, ellipse, diamond, triangle, parallelogram, cylinder, text, line, arrow, polygon and freehand path.
- Polygon: click for each corner, then click the first one to close it. Click the last corner again, or press Return, to leave it open. Delete takes back a corner and Esc drops the polygon. Like every shape it has a line, a fill and text.
- A polygon's corners snap onto the corners and outlines of other shapes, so it can be drawn against them. An open line that starts or ends on the loose end of another open line joins it, and ending on that line's other end closes it.
- Edit Nodes (the tool after Select) moves the corners of polygons, rectangles, diamonds, triangles, parallelograms and ellipses. A shape that is not a polygon becomes one with the same look. Drag a midpoint handle to add a corner, and drop a corner on its neighbour to remove it.
- Merge shapes started at a corner, next to Grid and Snap to shapes and off at first: a shape or polygon drawn from another shape's corner, or on two of its corners, merges into that shape. A polygon can also end on the shape instead of where it began. Only the outer edge is kept, and the shape keeps its looks and connections.
- Merge, in the menu of the selected objects, joins shapes that touch or overlap into one with a single outer edge, unless that would leave a hole. Unmerge brings the original shapes back.
- Select one or several objects, move, resize, rotate, group, align, distribute, and change which is in front.
- Objects snap to the grid and to the edges and centres of others, and guides show what they line up with.
- Connectors stay attached when a shape moves, at a fixed point or to the whole shape. An end dropped on a shape's centre attaches to the whole shape and uses the side that the straight line toward the other end passes through, so it changes side as shapes move. While you drag an end, a shape shows its connection points and a centre target. Connectors run straight, at right angles or curved, and can have bends and a label.
- Line jumps: in the inspector, Line → Jumps is None, Arc or Gap. A line hops over the lines behind it, on screen and in every export. New lines use Arc.
- The inspector sets fill, line and text colours, each with its own transparency, and line width, dash, arrowheads, corner radius, font and alignment.
- Fonts: Inter, STIX Two Text, JetBrains Mono and Latin Modern (the font of LaTeX) are in the app and look the same on every device. Labels can also use system fonts such as Courier New, and any font you have installed on the Mac or added on iPad and iPhone in the settings. A device without the font shows Inter and says so; the drawing keeps the name.
- Any object can have a name of its own, such as "Router 1", in the inspector under Object. It is not drawn; the status bar and the history use it. The history calls an object without a name by its ID, such as "rectangle-2".
- The inspector and the status bar show the perimeter and area of a shape, or the length of a line or an open path, in the units you have chosen. Line width does not count, and where an outline crosses itself each place counts once.
- Copy Format (⌥⌘C) and Paste Format (⌥⌘V) give the looks of one object to others, also in another drawing.
- Pictures: paste a copied picture (PNG, JPEG, GIF, TIFF, HEIC) or a picture file copied in Finder. A large picture is shown at most 600 points wide or high and keeps all its pixels. The picture is stored in the drawing, so it needs nothing else on another device.
- Import PNG, JPEG and SVG files with File → Import Pictures… or the button in the tool strip, by dragging them onto the page from Finder or Files, or by pasting files copied in Finder. A PNG or JPEG is placed on the page to draw on; its pixels are not edited.
- An imported SVG becomes shapes that can be edited: rectangles, ellipses, lines, paths, pictures and texts, in one group. DevDraw has no gradients, filters, masks or clipping, so gradients and patterns become one plain colour and the rest is left out. The status bar says what was simplified. A path with holes gets its line as separate paths. An SVG with more than 3000 parts comes in as a picture, and so does one inserted from the image library, where its data fields keep working.
- What you paste, import or insert from the library lands in the middle of what is on screen, or where you drop it. Objects copied in DevDraw go beside the original if that is on screen.
- Image library: choose a folder in the settings or in the Library tab, and its JPEG, PNG and SVG files are there for every drawing. Double-click a picture or drag it to the page. ⌘-click or ⇧-click selects several (on iPad, use the Select Several button), and Insert and dragging then work on all of them. Delete… in the menu of a picture (right-click, or a long press) asks first; it moves the files to the Trash on a Mac and deletes them at once on iPad. Pictures already in a drawing stay there. A picture can have data fields, see [Linking library shapes to data](#linking-library-shapes-to-data).
- Paste from draw.io: copy one or many pictures in draw.io and paste them here. They keep their sizes and places to each other and land in the middle of the screen. Text boxes come along, and a picture's label becomes a text box under it, grouped with it. Other draw.io shapes and lines are left out.

| | Mac | iPad |
|---|---|---|
| Select | Click | Tap |
| Edit a label | Double-click, Return, or just type | Tap a selected object |
| Select several | ⇧-click, or drag around them | The checklist button, or drag around them with the Pencil |
| Scroll | Scroll as usual | One finger where nothing is selected, or two anywhere |
| No snapping | Hold ⌘ | Switch it off in the inspector |
| Keep proportions or direction | Hold ⇧ | Hold ⇧ on a keyboard |

**Layers, tabs and the status bar**

- Layers can be hidden, locked, left out of prints and exports, renamed, merged and deleted. The list shows how many objects each has and is at the bottom of the sidebar from the start, or in a window of its own. New objects go to the layer with the pencil.
- Drag a layer in the list to change the order. If several are picked, dragging one of them moves them all.
- On the Mac, drawings open as tabs of one window, and the plus button beside the tabs starts a new one. Drag a tab out to get a window of its own.
- On the Mac, DevDraw opens again with the drawings, tabs and windows you had when you quit, each with its zoom and side panel.
- On the Mac, File → Open Recent lists the last 15 drawings, also after a restart. Files with the same name show their folder too.
- The status bar shows the history on the left: each command with the objects it was for, such as "Delete rectangle-2", and also saving, exporting, printing, linking data and changes loaded from disk. Saves that happen by themselves are left out unless one fails. On the right are the selected object, its name and the last thing done to it, such as "Router 1 (Rectangle): Resize", then its layer and ID, and its perimeter and area.

**Page, units and settings**

- A drawing is an infinite canvas or a page: Letter, Legal, Ledger or any size of your own, upright or wide. It can be changed at any time in the inspector, and the settings decide what new drawings start with.
- Positions, sizes and the grid are in pixels, inches, centimetres or millimetres. Files always hold points (1/72 inch), so the unit changes nothing in a drawing.
- Keyboard shortcuts are in a file, `shortcuts.json`, with one line per command, such as `"toolPolygon": "cmd+shift+p"`. The settings open it, show every command, and say what is wrong with it. Shortcuts that all apps share, such as ⌘S, cannot be changed.

**Single keys**

These work while nothing is selected. With an object selected, typing writes into it. They cannot be changed in the shortcuts file.

| Key | Command |
|---|---|
| S | Select |
| N | Edit Nodes |
| T | Text |
| L | Line |
| A | Arrow |
| D | Next Shape: goes through the shapes, the polygon and the freehand line |
| C | Look of New Objects |
| G | Show or hide the grid |
| F | Link a data file |
| R | Reload Data |
| E | Export |
| P | Print |

**Variables**

- Link a CSV, JSON or JSONC file in the Data panel, then write `%results.n%` in a label, or use the Insert button. It works in equations too: `$\beta = %results.beta%$`.
- Values are shown exactly as they are in the file: `0.50` stays `0.50`, and `*` or `\` in a value has no effect on the label.
- A query takes values from a table, such as `est WHERE State = "MS" AND year >= 2020 SORT year DESC`.
- Reload Data (⌘R on the Mac) reads the files again. Nothing is read before that, and undo brings the old values back.
- The drawing holds the last loaded values, so it looks the same on a device without the files. If a file cannot be read, its values stay, get an orange clock on screen only, and the panel says why. A name that is gone from the file shows as `[missing: results.n]` in red.
- JSONC is JSON with `//` and `/* */` comments and commas after the last item. A `.json` file has to be plain JSON.
- Edit in DevData, under each linked file, opens the file in the DevData app if that is installed. It opens the address `devdata://open?file=` followed by the full path of the file, percent-encoded. Use Reload Data afterwards to see the changes.
- DevDraw reads only `.csv`, `.json` and `.jsonc` files that you have chosen, or that are in a folder you have allowed, on that device. A drawing from someone else cannot make it read anything else.
- Links are relative to the drawing, so keep the data near it. Then one "Allow a Folder…" on each device is enough.

**Export and print**

- PNG, JPEG, PDF and SVG. All but JPEG can leave out the background. Text and equations are outlines in PDF and SVG, so they look the same everywhere and need no fonts. Pictures and emoji are images; SVG embeds them.
- The area is everything that is drawn, the selection, what is on screen, or the whole page if it has a size. Printing has the same choices.

**Files**

- Drawings are readable JSON with one object per line and a fixed field order, so version control shows small differences. Fields that DevDraw does not know are kept.
- Changes save by themselves, and undo and redo cover every change.
- If another program changes an open drawing, the new version loads at once, as one undo step.
- If you have unsaved changes at that moment, nothing is saved until you choose. "Use the Version on Disk" can be undone. "Keep Mine" first saves the other version as a separate copy, next to the drawing or, where the system does not allow that, in DevDraw's own Documents folder.
- A damaged file never replaces the drawing you have open. A notice says which line and object is wrong.
- Only the first page is shown.

**Labels**

- Labels are edited in place, on shapes and on connectors.
- An equation (`$x^2$` inline, `$$x^2$$` on its own line) shows its LaTeX while the cursor is in it, and is typeset otherwise.
- Markdown headings, bold, italic, code, links and lists. The markers (`**`, `#`) show only in the paragraph that holds the cursor.
- Prices such as `$100 or $200` stay text.
- An equation that cannot be typeset shows its source in red. One that is wider than its shape stays visible and gets an orange warning mark.
- A rotated label turns upright while you edit it and goes back afterwards.
- Copying gives the Markdown and LaTeX source. Pasting (⌘V, and Paste and Match Style) takes plain text.

## Linking library shapes to data

A picture in the image library can have data fields, such as a name or an IP address. Each copy that you insert is linked to its own row of a data file, so one shape serves for every device in a list.

**1. Give the picture its fields.** There are two ways:

- In an SVG file, write the fields as `<text>` with the name of a column in double braces. Position, size, colour, alignment and bold are kept; italics are not.

  ```svg
  <svg xmlns="http://www.w3.org/2000/svg" width="200" height="120" viewBox="0 0 200 120">
    <rect x="1" y="1" width="198" height="118" fill="#FFF0B8" stroke="#B550AC" stroke-width="1.5"/>
    <g font-size="14" text-anchor="middle">
      <text x="100" y="45" font-weight="bold">{{Name}}</text>
      <text x="100" y="65">{{Type}}</text>
      <text x="100" y="85">{{IP Address}}</text>
    </g>
  </svg>
  ```

- For any PNG, JPEG or SVG, select it in the Library tab, click Data Fields…, add a field for each column and drag its dot into place.

**2. Insert it.** Put the file in the library's folder, click Look for New Files in the Library tab, then double-click the picture or drag it to the page.

**3. Link it to a row.**

1. Link the CSV, JSON or JSONC file in the Data tab, if the drawing does not have it yet.
2. Select the picture on the page and open the inspector (⌥⌘I, or the Inspector button in the toolbar).
3. In the Style tab, under Data fields, click Link to a Data Row….
4. Choose the file, the column to find the row by, such as `ID`, and the row. Fields with the name of a column are matched to it; choose the column for any others. Then click Link.

Change Row… and Unlink are in the same place afterwards.

**If the values do not appear**

- `%alias.name%` works only in labels. A library picture needs `{{name}}`.
- An SVG exported from DevDraw has no fields, because its text is saved as outlines. Export the shape without its label and add the fields in the Library tab, or write the text into the SVG as above.
- Data fields shows in the inspector only while a single picture with fields is selected.
- A picture that is already on the page does not change when its library file does. Delete it and insert it again.

## Checking files

`devdraw check` reports mistakes in a drawing with the object's ID and how to fix them, such as a backslash that is not doubled or an equation that cannot be typeset:

```sh
swift run devdraw check drawing.devdraw
```

It exits with 0 if there are no errors (warnings are allowed), 1 if there are errors or a file cannot be read, and 2 if it was called wrongly. [Docs/FORMAT.md](Docs/FORMAT.md) describes the format, [Docs/devdraw.schema.json](Docs/devdraw.schema.json) is its JSON Schema, and [Docs/sample.devdraw](Docs/sample.devdraw) is an example. The example contains one broken and one too wide equation on purpose.

## Exporting from the command line

```sh
swift run devdraw render drawing.devdraw -o drawing.svg
```

The output's extension (`.png`, `.jpg`, `.pdf` or `.svg`) chooses the format. `--transparent` leaves out the background except in a JPEG, `--whole-page` shows the whole page instead of cutting the picture to the drawing, `--scale N` sets the size of a PNG or JPEG and `--page ID` picks a page. Variables get the values that are stored in the drawing; data files are never opened. It opens no window and writes only the output file. The exit codes are those of `check`.

## Planned

1. Text and math proof on Mac and iPad (done)
2. File format, undo, reloading after outside changes, command-line checker (done)
3. Shapes, selection, snapping, connectors, export (done)
4. Variables filled from data files, then page setup, units, polygons, format copying, shortcuts and more fonts (this version)
5. Equation library
6. Ink, pages, reusable shapes and styles

## Building

Requires Xcode with Swift 6.1 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The apps run on macOS 15 and iOS 18 or later.

```sh
cd App
xcodegen generate
open DevDraw.xcodeproj
```

Choose the `DevDraw-macOS` or `DevDraw-iOS` scheme. To sign it yourself, change `DEVELOPMENT_TEAM`, the bundle identifiers and the app group in `App/project.yml`. `MakeiOSDeploy.sh` builds the iOS app and installs it on paired devices.

## Testing

```sh
swift test                                  # parsing, files, undo, conflicts, math and layout
cd App && xcodegen generate
xcodebuild test -project DevDraw.xcodeproj -scheme DevDraw-macOS -destination 'platform=macOS'
xcodebuild test -project DevDraw.xcodeproj -scheme DevDraw-iOS -destination 'platform=iOS Simulator,name=iPad Air 11-inch (M4)'
xcodebuild test -project DevDraw.xcodeproj -scheme DevDrawUITests-iOS -destination 'platform=iOS Simulator,name=iPad Air 11-inch (M4)'
```

Labels must come out the same everywhere. `Tests/DevDrawRenderTests/Fixtures/label-geometry.json` holds the expected position of every line and equation for 168 layouts, and macOS and iPadOS must both match it within 0.01 pt. After a deliberate change to the layout, record it again and review the difference:

```sh
DEVDRAW_RECORD_GEOMETRY=$PWD/Tests/DevDrawRenderTests/Fixtures/label-geometry.json swift test --filter matchesTheCommitted
```

## Structure

| Folder | Contents |
|---|---|
| `Sources/DevDrawCore` | The drawing format, edit commands, undo, conflict handling, label parsing, data files and queries, shortcuts, and the geometry of selecting, dragging, snapping and connecting. No UI frameworks. |
| `Sources/DevDrawMath` | LaTeX typesetting. The only module that uses SwaTex. |
| `Sources/DevDrawRender` | Fonts, TextKit 2 layout, drawing, export and the checker. The canvas and the editor share it. |
| `Sources/devdraw` | The command-line tool: `check` and `render`. |
| `Docs` | The format guide, JSON Schema and sample drawing. |
| `Tools` | `make-icon.swift`, which draws the app icon. |
| `App` | The Mac, iPad and iPhone apps. |

## Credits

- [SwaTex](https://github.com/PhraseHQ/SwaTex) typesets the equations.
- [DevStyle](https://github.com/jsglazer/devstyle) styles the interface.
- The fonts Inter, STIX Two Text and JetBrains Mono are bundled under the SIL Open Font License, and Latin Modern, by B. Jackowski and J. M. Nowacki, under the GUST Font License. Their license texts are in `Sources/DevDrawRender/Resources/Fonts`.

## License

MIT. See [LICENSE](LICENSE).
