# DevDraw

A drawing app for Mac and iPad in which every label is Markdown with LaTeX math. It is native Swift: no web view and no JavaScript.

**Status: milestone 1 of 6, the text and math proof.** The app shows one page of sample labels for trying out editing. It cannot create, open or save drawings yet, and changes are lost when it quits.

## What works now

- Click or tap a label to edit it in place, on the Mac and on the iPad. On iPhone the page can only be viewed.
- An equation (`$x^2$` inline, `$$x^2$$` on its own line) shows its LaTeX while the cursor is in it, and is typeset otherwise.
- Markdown headings, bold, italic, code, links and lists. The markers (`**`, `#`) show only in the paragraph that holds the cursor.
- Prices such as `$100 or $200` stay text.
- An equation that cannot be typeset shows its source in red. One that is wider than its shape stays visible and gets an orange warning mark.
- A rotated label turns upright while you edit it and goes back afterwards.
- Copying gives the Markdown and LaTeX source. Pasting takes plain text.

## Planned

1. Text and math proof on Mac and iPad (this version)
2. File format, undo, reloading after outside changes, command-line checker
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
swift test                                  # parsing, editing, math and layout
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
| `Sources/DevDrawCore` | Label parsing and the editing session. No UI frameworks. |
| `Sources/DevDrawMath` | LaTeX typesetting. The only module that uses SwaTex. |
| `Sources/DevDrawRender` | Fonts, TextKit 2 layout and drawing. The canvas and the editor share it. |
| `App` | The Mac, iPad and iPhone apps. |

## Credits

- [SwaTex](https://github.com/PhraseHQ/SwaTex) typesets the equations.
- [DevStyle](https://github.com/jsglazer/devstyle) styles the interface.
- The fonts Inter, STIX Two Text and JetBrains Mono are bundled under the SIL Open Font License. Their license texts are in `Sources/DevDrawRender/Resources/Fonts`.

## License

MIT. See [LICENSE](LICENSE).
