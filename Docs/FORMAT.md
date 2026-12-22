# The .devdraw file format, version 1

A `.devdraw` file is one drawing as UTF-8 JSON. This guide is all you need to write or edit one by hand or with an AI. [devdraw.schema.json](devdraw.schema.json) lists the same fields for tools, and [sample.devdraw](sample.devdraw) is a larger example.

After every change, run the checker. It names each object that has a problem and says how to fix it:

```sh
swift run devdraw check my.devdraw
```

## A small drawing

```json
{
  "format": "devdraw",
  "version": 1,
  "pages": [
    {
      "id": "page-1",
      "objects": [
        {"id": "data", "type": "cylinder", "x": 40, "y": 60, "width": 140, "height": 90, "text": "Survey data"},
        {"id": "model", "type": "rectangle", "x": 300, "y": 40, "width": 260, "height": 130, "fill": "#E3F0FF", "text": [
          "## Model",
          "Estimate $\\hat{\\beta} = \\frac{\\sum x_i y_i}{\\sum x_i^2}$",
          "with **robust** errors."
        ]},
        {"id": "data-to-model", "type": "connector", "from": {"shape": "data"}, "to": {"shape": "model"}, "text": "clean"}
      ]
    }
  ]
}
```

## Two rules that matter most

**1. Write every backslash twice.** In JSON a single backslash starts an escape, so LaTeX written with one is damaged, often without an error from JSON itself. `\frac`, `\beta`, `\nu`, `\theta` and `\rho` with one backslash turn into a control character and the rest of the word.

| LaTeX you want | Write in the file |
|---|---|
| `$\frac{a}{b}$` | `"$\\frac{a}{b}$"` |
| `$\beta$` | `"$\\beta$"` |
| A new row in a matrix, `\\` | `"\\\\"` |

**2. Write text with several lines as a list, one string per line.** A string must never contain a line break (`\n`), a tab (`\t`) or any other control character. This is what makes every damaged LaTeX command detectable, so a file that breaks this rule cannot be opened.

## Units

Positions and sizes are in points. `x` runs to the right, `y` runs **down**, and `x`, `y` is the top left corner of a shape before rotation. A point is 1/72 inch. A page either has a paper size, whose top left corner is 0, 0, or is an infinite canvas; a drawing on one opens with the part from 0, 0 to 1180, 820 in view. Numbers are rounded to 2 decimals.

## The drawing

| Field | Required | Meaning |
|---|---|---|
| `format` | yes | Always `"devdraw"` |
| `version` | yes | Always `1` |
| `data` | no | Linked data files, see Variables |
| `pages` | yes | A list with at least one page |

## Pages

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | An ID that is used nowhere else in the file |
| `name` | no | The page's name |
| `paper` | no | `[width, height]` of the paper, from 10 to 14400. Letter is `[612, 792]`, Legal `[612, 1008]` and Ledger `[792, 1224]`; swap the two for landscape. Without it, the page is an infinite canvas |
| `layers` | no | The page's layers, see below. Without it, the page has a single layer |
| `objects` | no | Shapes and connectors, from back to front within each layer |

## Layers

`layers` lists the layers of a page from back to front. An object names its layer in `layer`, and everything on a layer is in front of everything on the layers before it, wherever the object is in the list. An object without `layer` is on the first one.

```
"layers": [{"id": "base", "name": "Base", "locked": true}, {"id": "notes", "name": "Notes", "print": false}],
```

| Field | Default | Meaning |
|---|---|---|
| `id` | required | An ID that no other layer of the page has |
| `name` | the ID | The name shown in the app |
| `hidden` | `false` | `true` hides the layer on the canvas |
| `locked` | `false` | `true` keeps its objects from being selected or changed on the canvas |
| `print` | `true` | `false` leaves the layer out of prints, exports and `devdraw render`. This is independent of `hidden`: a hidden layer is printed unless this is `false` |

## Shapes

`type` is one of `rectangle`, `ellipse`, `diamond`, `triangle`, `parallelogram`, `cylinder`, `path`, `text` and `image`. A `text` shape is a label without an outline, a `path` is a line or outline of your own (see Paths), and an `image` is a picture (see Images). Everything except the first six fields may be left out.

| Field | Default | Meaning |
|---|---|---|
| `id` | required | An ID that is used nowhere else in the file. Keep it when you change the shape |
| `type` | required | See above |
| `x`, `y` | required | Top left corner, from -100000 to 100000 |
| `width`, `height` | required | Size, from 0.01 to 100000 |
| `rotation` | `0` | Degrees clockwise about the centre, from -360 to 360 |
| `fill` | `"#FFFFFF"` (`text`, `path` and `image`: `"none"`) | A colour, or `"none"` |
| `stroke` | `"#596678"` (`text` and `image`: `"none"`) | Colour of the outline, or `"none"` |
| `strokeWidth` | `1.5` | From 0 to 1000 |
| `dash` | `"solid"` | `"solid"`, `"dashed"` or `"dotted"` |
| `radius` | `0` | Corner radius of a rectangle, from 0 to 10000 |
| `font` | `"Inter"` | The name of a font family. See Fonts |
| `fontSize` | `14` | From 1 to 1000 |
| `align` | `"center"` (`text`: `"left"`) | `"left"`, `"center"` or `"right"` |
| `textColor` | `"#000000"` | Colour of the text and its equations |
| `verticalAlign` | `"middle"` (`text`: `"top"`) | `"top"`, `"middle"` or `"bottom"` |
| `padding` | `10` (`text`: `0`) | Space between the frame and the text, from 0 to 10000 |
| `name` | none | What the user calls the object, such as `Router 1`: one line, at most 200 characters. It is not drawn |
| `group` | none | The name of a group. Objects of a page with the same name are selected and moved together |
| `layer` | the lowest | The ID of a layer of the page. See Layers |
| `text` | none | See Text |

A colour is `"#RRGGBB"`, or `"#RRGGBBAA"` to make it partly transparent: `"#3366CC80"` is half transparent. Fill, stroke and text each have their own.

## Fonts

These fonts come with DevDraw, so labels in them look the same on every device: `"Inter"`, `"STIX Two Text"`, `"JetBrains Mono"`, `"Latin Modern Roman"` (the font of LaTeX documents, which matches the equations), `"Latin Modern Sans"` and `"Latin Modern Mono"`.

Any other name, such as `"Courier New"`, is looked up on the device. If it is not there, the label is shown in Inter and the name stays in the file. `devdraw check` warns about this.

## Paths

A shape of type `path` has these fields as well:

| Field | Default | Meaning |
|---|---|---|
| `points` | required | 2 to 5000 corners as fractions of the frame: `[0, 0]` is its top left and `[1, 1]` its bottom right. So the path follows when you change `x`, `y`, `width` or `height` |
| `closed` | `false` | `true` joins the last corner to the first |
| `smooth` | `false` | `true` draws a curve through the points |
| `mergedFrom` | none | Written by DevDraw's Merge: the shapes this path was made of, as in `objects`, followed by the connectors they had. The first is the one whose ID and looks the path has. Unmerge uses it to bring them back. Leave it as it is, or remove it to make the merge final |

```
{"id": "roof", "type": "path", "x": 40, "y": 40, "width": 80, "height": 60, "points": [[0, 1], [0.5, 0], [1, 1]], "closed": true}
```

## Images

A shape of type `image` also has an `image` field, which is required: a PNG, JPEG or GIF written out as a data URI of at most 16 MB. The picture is stretched over the frame, so keep `width` and `height` in its proportions. A fill shows through where the picture is transparent, the stroke is a border around it, and its text is drawn on top of it.

```
{"id": "logo", "type": "image", "x": 40, "y": 40, "width": 64, "height": 64, "image": "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="}
```

The picture is in the file, so a drawing with pictures needs nothing else to open on another device. Each picture is on one long line.

A picture can have texts at fixed spots, with placeholders that show values from a data file (see Variables):

| Field | Default | Meaning |
|---|---|---|
| `fields` | none | A list of at most 100 texts, see below |
| `fieldValues` | none | The variable of each placeholder, without percent signs: `{"ip": "inv.nas01_ip"}`. A placeholder without one is shown as it is written |

Each text in `fields` has these fields. They use the `font` of the shape:

| Field | Default | Meaning |
|---|---|---|
| `text` | required | One line such as `"IP: {{ip}}"`. Names in double curly brackets are placeholders, and everything else is literal, without Markdown |
| `at` | required | Where the baseline starts, has its middle or ends, depending on `align`: `[0, 0]` is the top left of the picture and `[1, 1]` its bottom right |
| `size` | `0.1` | Font size as a fraction of the shape's height, from 0.005 to 1 |
| `align` | `"center"` | `"left"`, `"center"` or `"right"` |
| `color` | `"#000000"` | Colour of the text |
| `bold` | `false` | `true` makes it bold |

## Connectors

A connector is a line from one end to the other, with `type` `"connector"`. Use one for every line and arrow, whether it joins shapes or not. An attached end follows its shape, so you never have to work out where a line meets a shape.

| Field | Default | Meaning |
|---|---|---|
| `id` | required | An ID that is used nowhere else in the file |
| `type` | required | `"connector"` |
| `from`, `to` | required | The two ends, see below |
| `points` | none | Bend points on the way, such as `[[200, 80], [200, 300]]` |
| `route` | `"straight"` | `"straight"`, `"elbow"` (only horizontal and vertical lines) or `"curved"`. An elbow route finds its own corners, so it seldom needs `points` |
| `stroke`, `strokeWidth`, `dash` | as for shapes | The line |
| `startArrow` | `"none"` | `"none"` or `"arrow"` |
| `endArrow` | `"arrow"` | `"none"` or `"arrow"` |
| `jumps` | `"none"` | Where the line crosses a connector behind it: `"none"` crosses plainly, `"arc"` hops over it in a small half circle, and `"gap"` leaves a short gap. Only straight pieces jump, and not within a few points of either line's ends. The app gives new lines `"arc"` |
| `font`, `fontSize`, `align`, `textColor`, `text` | as for shapes | A label in the middle of the line. It wraps at 160 points |
| `name`, `group`, `layer` | none | As for shapes |

An end is one of these:

| End | Meaning |
|---|---|
| `{"shape": "model"}` | Attached to the whole shape. The end goes to the middle of the side that a straight line from the middle of the shape towards the other end, or towards the first or last bend point, passes through, and changes side when the shapes move. On a path it goes where that line crosses the outline |
| `{"shape": "model", "at": [1, 0.5]}` | Attached to a fixed place on the shape: `[0, 0]` is the top left of its frame and `[1, 1]` the bottom right |
| `{"point": [400, 120]}` | Not attached |

`shape` must be the ID of a shape on the same page.

## Text

Text is Markdown: `**bold**`, `*italic*`, `` `code` ``, `[links](https://example.com)`, `# headings`, `- lists` and `1. lists`. Indent a nested list item by two spaces. A label holds at most 20000 characters.

Equations are LaTeX, between `$…$` inside a line or `$$…$$` for one on its own line. Prices such as `$100` stay text; write `\\$` for a dollar sign that would otherwise start an equation. A `%` in an equation is drawn as a percent sign, never read as a comment.

An equation never wraps. If it is wider than its shape the checker warns, so make the shape wider.

## Variables

A label can show values from CSV, JSON and JSONC files: `%results.n%` in a text stands for the value `n` of the file with the alias `results`. The drawing holds the last loaded values, so it looks the same without the files.

```
"data": [
  {"alias": "results", "path": "../output/results.json", "queries": [
    {"name": "se_x", "table": "rows", "query": "se WHERE term = \"x\""}
  ], "values": {
    "fit.r2": "0.90",
    "n": "120",
    "se_x": "0.50"
  }}
],
```

A file has these fields:

| Field | Required | Meaning |
|---|---|---|
| `alias` | yes | The first part of `%alias.name%`. Letters, digits, `_` and `-`, starting with a letter or `_`. Not `id`, `date`, `time`, `timestamp`, `page`, `filename`, `label`, `tooltip`, `placeholder`, `placeholders` or `devdraw`, and nothing that starts with `width`, `height`, `length`, `pagecount` or `pagenumber` |
| `path` | yes | A `.csv`, `.json` or `.jsonc` file, relative to the folder of the drawing. Absolute paths are not allowed |
| `queries` | no | Values taken from a table in the file |
| `values` | no | The last loaded values by name, always as text, such as `"0.50"` |

**You can write `values` yourself**, with the same text as in the data file. DevDraw replaces all of them when the user reloads the data: it reads a file only then, and only if the user has given it access. `devdraw` never opens data files.

Where the values come from:

- **JSON:** every number, text, `true` and `false` is a value. Its name is its path, such as `fit.r2`. `null` is `NA`. A list of single values is one text, such as `0.10, 0.90`, and a list with one item counts as that item. A list of objects is a table.
- **JSONC:** as JSON, and it may also have `//` and `/* */` comments and a comma after the last item. A `.json` file may not.
- **CSV:** the file is one table and has no values of its own. Use queries.

A query takes the cells of one column, joined by commas. It has these fields:

| Field | Required | Meaning |
|---|---|---|
| `name` | yes | The second part of `%alias.name%` |
| `table` | no | The path of the table in a JSON file. Leave it out for a CSV file, or for a JSON file that is itself a list |
| `query` | yes | `column [WHERE conditions] [UNIQUE] [SORT column [ASC\|DESC]]` |

Conditions are joined by `AND` and `OR`, and `AND` binds first. The comparisons are `=`, `!=`, `<`, `<=`, `>` and `>=`. Text needs quotes, and so do column names with spaces: `est WHERE "p value" < 0.05 AND State = "MS" SORT year DESC`. `NA` and empty cells match only `= "NA"` and `= ""`.

In a text:

- A value is shown exactly as it is. Markdown or LaTeX in it has no effect.
- In an equation, a plain number is set as a number and anything else as text: `$\\beta = %results.n%$`.
- Only a name whose alias is in `data` is a variable. Other percent signs, such as in `50%`, stay as they are. `\\%` is always a percent sign.
- A variable without a value is shown as `[missing: results.x]` in red, and the checker warns.

## Looking at a drawing

`devdraw render` draws a page as PNG, JPEG, PDF or SVG, so you can see what you made. In an SVG all text is drawn as outlines, so it needs no fonts:

```sh
swift run devdraw render my.devdraw -o my.png
```

`--page` takes the ID or number of a page, `--scale` the pixels per point of a PNG or JPEG, `--transparent` leaves out the white background, and `--whole-page` shows the whole paper instead of cutting the picture to the drawing.

## What the checker reports

| | The app | `devdraw check` |
|---|---|---|
| Invalid JSON, a control character in a string, a missing or invalid required field, an ID used twice, a connector to a missing shape | Refuses the file | Error |
| An equation that cannot be typeset | Opens it and shows the source in red | Error |
| An optional field with an unusable value | Opens it, uses the default and keeps the value in the file | Error |
| A `data` list with something unusable in it | Opens it without any linked data, and keeps the list in the file | Error |
| A data file with an absolute path or of another type, a query that cannot be read | Opens it and shows the stored values | Error |
| An equation wider than its shape, a character the font lacks, a variable without a value | Opens it | Warning |

The exit code is 0 if there are no errors.

## Editing a file that is open in the app

You can change the file while the app has it open. The app loads the new version at once, and the user can undo that. If the user has unsaved edits, the app asks which version to keep. Replace the file in one step if you can (write a temporary file, then rename it).

Fields the app does not know are kept at every level. The app writes fields in a fixed order, leaves out values that equal their default, and starts each object on a line of its own, so small changes give small diffs.
