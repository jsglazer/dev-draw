# DevDraw

A drawing app for Mac and iPad in which every label is Markdown with LaTeX math. It is native Swift: no web view and no JavaScript.

**Status: milestone 2 of 6, files.** The app creates, opens and saves `.devdraw` files, and you can edit the labels in them. There are no drawing tools yet, so shapes and connectors are added by writing the file, by hand or with a program such as Claude Code. New drawings start with a page of sample labels.

## What works now

**Files**

- Drawings are readable JSON with one object per line and a fixed field order, so version control shows small differences. Fields that DevDraw does not know are kept.
- Changes save by themselves, and undo and redo cover every change.
- If another program changes an open drawing, the new version loads at once, as one undo step.
- If you have unsaved changes at that moment, nothing is saved until you choose. "Use the Version on Disk" can be undone. "Keep Mine" first saves the other version as a separate copy, next to the drawing or, where the system does not allow that, in DevDraw's own Documents folder.
- A damaged file never replaces the drawing you have open. A notice says which line and object is wrong.
- Only the first page is shown, connectors are drawn straight, and connector labels cannot be edited in the app yet.

**Labels**

- Click or tap a label to edit it in place, on the Mac and on the iPad. On iPhone the page can only be viewed.
- An equation (`$x^2$` inline, `$$x^2$$` on its own line) shows its LaTeX while the cursor is in it, and is typeset otherwise.
- Markdown headings, bold, italic, code, links and lists. The markers (`**`, `#`) show only in the paragraph that holds the cursor.
- Prices such as `$100 or $200` stay text.
- An equation that cannot be typeset shows its source in red. One that is wider than its shape stays visible and gets an orange warning mark.
- A rotated label turns upright while you edit it and goes back afterwards.
- Copying gives the Markdown and LaTeX source. Pasting takes plain text.

## Checking files

`devdraw check` reports mistakes in a drawing with the object's ID and how to fix them, such as a backslash that is not doubled or an equation that cannot be typeset:

```sh
swift run devdraw check drawing.devdraw
```

It exits with 0 if there are no errors (warnings are allowed), 1 if there are errors or a file cannot be read, and 2 if it was called wrongly. [Docs/FORMAT.md](Docs/FORMAT.md) describes the format, [Docs/devdraw.schema.json](Docs/devdraw.schema.json) is its JSON Schema, and [Docs/sample.devdraw](Docs/sample.devdraw) is an example. The example contains one broken and one too wide equation on purpose.

## Planned

1. Text and math proof on Mac and iPad (done)
2. File format, undo, reloading after outside changes, command-line checker (this version)
3. Shapes, selection, snapping, connectors, export
4. Variables filled from data files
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

Labels must come out the same everywhere. `Tests/DevDrawRenderTests/Fixtures/label-geometry.json` holds the expected position of every line and equation for 150 layouts, and macOS and iPadOS must both match it within 0.01 pt. After a deliberate change to the layout, record it again and review the difference:

```sh
DEVDRAW_RECORD_GEOMETRY=$PWD/Tests/DevDrawRenderTests/Fixtures/label-geometry.json swift test --filter matchesTheCommitted
```

## Structure

| Folder | Contents |
|---|---|
| `Sources/DevDrawCore` | The drawing format, edit commands, undo, conflict handling and label parsing. No UI frameworks. |
| `Sources/DevDrawMath` | LaTeX typesetting. The only module that uses SwaTex. |
| `Sources/DevDrawRender` | Fonts, TextKit 2 layout, drawing and the checker. The canvas and the editor share it. |
| `Sources/devdraw` | The command-line checker. |
| `Docs` | The format guide, JSON Schema and sample drawing. |
| `Tools` | `make-icon.swift`, which draws the app icon. |
| `App` | The Mac, iPad and iPhone apps. |

## Credits

- [SwaTex](https://github.com/PhraseHQ/SwaTex) typesets the equations.
- [DevStyle](https://github.com/jsglazer/devstyle) styles the interface.
- The fonts Inter, STIX Two Text and JetBrains Mono are bundled under the SIL Open Font License. Their license texts are in `Sources/DevDrawRender/Resources/Fonts`.

## License

MIT. See [LICENSE](LICENSE).
