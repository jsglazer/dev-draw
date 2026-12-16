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

Positions and sizes are in points. `x` runs to the right, `y` runs **down**, and `x`, `y` is the top left corner of a shape before rotation. The standard sheet runs from 0, 0 to 1180, 820, and grows if objects lie outside it. Numbers are rounded to 2 decimals.

## The drawing

| Field | Required | Meaning |
|---|---|---|
| `format` | yes | Always `"devdraw"` |
| `version` | yes | Always `1` |
| `pages` | yes | A list with at least one page |

## Pages

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | An ID that is used nowhere else in the file |
| `name` | no | The page's name |
| `objects` | no | Shapes and connectors, from back to front |

## Shapes

`type` is one of `rectangle`, `ellipse`, `diamond`, `triangle`, `parallelogram`, `cylinder` and `text`. A `text` shape is a label without an outline. Everything except the first six fields may be left out.

| Field | Default | Meaning |
|---|---|---|
| `id` | required | An ID that is used nowhere else in the file. Keep it when you change the shape |
| `type` | required | See above |
| `x`, `y` | required | Top left corner, from -100000 to 100000 |
| `width`, `height` | required | Size, from 0.01 to 100000 |
| `rotation` | `0` | Degrees clockwise about the centre, from -360 to 360 |
| `fill` | `"#FFFFFF"` (`text`: `"none"`) | A colour, or `"none"` |
| `stroke` | `"#596678"` (`text`: `"none"`) | Colour of the outline, or `"none"` |
| `strokeWidth` | `1.5` | From 0 to 1000 |
| `dash` | `"solid"` | `"solid"`, `"dashed"` or `"dotted"` |
| `radius` | `0` | Corner radius of a rectangle, from 0 to 10000 |
| `font` | `"Inter"` | `"Inter"`, `"STIX Two Text"` or `"JetBrains Mono"` |
| `fontSize` | `14` | From 1 to 1000 |
| `align` | `"center"` (`text`: `"left"`) | `"left"`, `"center"` or `"right"` |
| `textColor` | `"#000000"` | Colour of the text and its equations |
| `verticalAlign` | `"middle"` (`text`: `"top"`) | `"top"`, `"middle"` or `"bottom"` |
| `padding` | `10` (`text`: `0`) | Space between the frame and the text, from 0 to 10000 |
| `text` | none | See Text |

A colour is `"#RRGGBB"`, or `"#RRGGBBAA"` to make it partly transparent: `"#3366CC80"` is half transparent. Fill, stroke and text each have their own.

## Connectors

A connector is a line from one end to the other, with `type` `"connector"`. It is drawn straight from point to point.

| Field | Default | Meaning |
|---|---|---|
| `id` | required | An ID that is used nowhere else in the file |
| `type` | required | `"connector"` |
| `from`, `to` | required | The two ends, see below |
| `points` | none | Bend points on the way, such as `[[200, 80], [200, 300]]` |
| `stroke`, `strokeWidth`, `dash` | as for shapes | The line |
| `startArrow` | `"none"` | `"none"` or `"arrow"` |
| `endArrow` | `"arrow"` | `"none"` or `"arrow"` |
| `font`, `fontSize`, `align`, `textColor`, `text` | as for shapes | A label in the middle of the line. It wraps at 160 points |

An end is one of these:

| End | Meaning |
|---|---|
| `{"shape": "model"}` | Attached to the side of the shape that is nearest to the other end |
| `{"shape": "model", "at": [1, 0.5]}` | Attached to a fixed place on the shape: `[0, 0]` is the top left of its frame and `[1, 1]` the bottom right |
| `{"point": [400, 120]}` | Not attached |

`shape` must be the ID of a shape on the same page.

## Text

Text is Markdown: `**bold**`, `*italic*`, `` `code` ``, `[links](https://example.com)`, `# headings`, `- lists` and `1. lists`. Indent a nested list item by two spaces. A label holds at most 20000 characters.

Equations are LaTeX, between `$…$` inside a line or `$$…$$` for one on its own line. Prices such as `$100` stay text; write `\\$` for a dollar sign that would otherwise start an equation. A `%` in an equation is drawn as a percent sign, never read as a comment.

An equation never wraps. If it is wider than its shape the checker warns, so make the shape wider.

## What the checker reports

| | The app | `devdraw check` |
|---|---|---|
| Invalid JSON, a control character in a string, a missing or invalid required field, an ID used twice, a connector to a missing shape | Refuses the file | Error |
| An equation that cannot be typeset | Opens it and shows the source in red | Error |
| An optional field with an unusable value | Opens it, uses the default and keeps the value in the file | Error |
| An equation wider than its shape, a character the font lacks | Opens it | Warning |

The exit code is 0 if there are no errors.

## Editing a file that is open in the app

You can change the file while the app has it open. The app loads the new version at once, and the user can undo that. If the user has unsaved edits, the app asks which version to keep. Replace the file in one step if you can (write a temporary file, then rename it).

Fields the app does not know are kept at every level. The app writes fields in a fixed order, leaves out values that equal their default, and starts each object on a line of its own, so small changes give small diffs.
