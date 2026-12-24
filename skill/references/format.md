# The `.idfit` document

JSON in the folder of scans, named after the folder: `Passport/Passport.idfit`. A folder that already
has an `.idfit` under another name keeps using it. All paths are relative, so the folder can move
between machines.

`version` 2 is what this describes. The app refuses a document of a later version, and drops fields it
does not know without a word — `idfit check` reports them.

## Document

| Field | |
| --- | --- |
| `version` | `2` |
| `pages` | the pages, in the order of the document |
| `exportedFiles` | names of files the app exported into this folder, so that they are not read as scans. Leave as it is, `[]` in a new one |
| `retainedSources` | left over from older versions; same |
| `straightenByDefault` | whether Auto-Straighten may use four corners; `true` |

A scan of the folder no page stands on is added at the end when the folder is opened: leaving one out
does not hide it.

## Coordinates

Everything is measured on **the scan as it is displayed, before the page's `rotation`**: EXIF
orientation applied; for a PDF, the page's own rotation and crop box. Values are fractions of its width
and height, `0…1`, from the **top left** corner, `y` downwards. That is what the grid of `idfit view`
shows. Fractions of the two sides are different lengths unless the scan is square: ratios and angles
have to be worked out in pixels, from the sizes `idfit sources` gives.

## Page

| Field | |
| --- | --- |
| `id` | a UUID, its own for every page. Keep the one a page has; a new page needs a new one (`uuidgen`) |
| `source` | `{ "file": "scan.jpg" }`, or `{ "file": "scans.pdf", "pdfPage": 0 }` — `pdfPage` counts from **0** and is there for PDFs only |
| `rotation` | clockwise degrees: `0`, `90`, `180`, `270`. Applied after the framing |
| `crop` | `{ "x", "y", "width", "height" }`: the rectangle kept |
| `tilt` | fine turn in clockwise degrees, up to ±45, in steps of 0.2; absent when 0 |
| `quad` | four corners of a sheet seen at an angle |
| `composition` | parts of the scan put together |
| `format` | `{ "width", "height" }`: the proportions the page is held to; absent for a free shape |
| `transposedRatio` | `true` when the *result* holds its format sideways |
| `deleted` | `true` marks the page for deletion on the next apply |
| `merge` | a UUID shared by the pages to be combined into one PDF on the next apply |
| `autoDetected` | that edge detection has been over the page; a note, it changes nothing |
| `ignoresSharedRatio` | that the page was put back to its bare scan on purpose, or its edits are in the file already. Such a bare page keeps its file when another page shares it. Leave as it is |

`id`, `source`, `rotation`, `autoDetected` and `transposedRatio` are always written; only `source` is
required. A page with nothing else is the scan as it is.

### Rotation

What the page has to be turned by, clockwise, to read upright. Text running from top to bottom (its
first line at the right edge) needs `270`; from bottom to top (first line at the left edge) `90`;
upside down `180`. The crop and the corners stay in the coordinates of the unturned scan.

### Crop and tilt

```json
"crop": { "x": 0.08, "y": 0.05, "width": 0.84, "height": 0.9 }
```

`tilt` turns the scan clockwise under the crop, which stays upright: a sheet leaning **clockwise** by 3°
(its top edge falling to the right) takes `tilt: -3`. The turn is about the crop's own centre, so the
crop is the sheet's own width and height, placed around the sheet's centre — not the box around the
leaning sheet. `idfit draft --detect` or `--level` works out both; correcting its answer is easier than
making one up.

A tilted crop covers a turned rectangle, which has to lie within the scan; the app moves or shrinks one
that does not. A tilt without a crop gets the largest crop that fits.

A crop without a tilt may reach past the scan (`x` or `y` below 0, or an end past 1). What is outside is
white paper: this is how a scan trimmed too narrow is made up to A4.

### Corners

```json
"quad": {
  "topLeft": [0.11, 0.08], "topRight": [0.9, 0.12],
  "bottomRight": [0.94, 0.93], "bottomLeft": [0.06, 0.9]
}
```

Corners are `[x, y]` pairs, named by where they are on the **unrotated scan**, not by the text: on a
sheet lying sideways `topLeft` is still the corner nearest the scan's top left, and `rotation` does the
turning. They have to go round clockwise without crossing, inside the scan. The app maps them onto a
rectangle, of the page's `format` or of the shape they describe themselves.

Use corners for perspective — opposite edges that are not parallel. For a sheet merely lying crooked use
`tilt`; the two exclude each other. The app writes the box around the corners as `crop` beside them;
the corners decide.

### Format

| | `width` × `height` |
| --- | --- |
| A4 | 210 × 297 |
| A5 | 148 × 210 |
| Passport page | 88 × 125 |
| ID card | 85.6 × 54 |

Any other proportion will do. Only the ratio counts, and nothing is resampled to a size.

The ratio is that of the **result**, in pixels, after `rotation`. With a scan of `W` × `H` pixels:

- `rotation` 0 or 180: `crop.width·W / (crop.height·H) = format.width / format.height`;
- `rotation` 90 or 270: `crop.height·H / (crop.width·W) = format.width / format.height`;
- `transposedRatio: true` turns the right side over: an A4 page whose result lies in landscape.

A crop that does not keep the ratio is refitted when the folder is opened, and a page with a format and
no crop gets the largest one in the middle. `idfit check` says what the crop becomes, and `save` writes
it that way. With a `quad` the sheet itself decides `transposedRatio`.

### Composition

```json
"composition": {
  "layout": "vertical",
  "partCount": 2,
  "regions": [ { "topLeft": […], … }, { "topLeft": […], … } ]
}
```

Two to four parts of one scan, each with corners as above, joined `vertical`ly or `horizontal`ly on
white, in the order of `regions`. There have to be `partCount` regions. Each part is straightened at its
own shape and turned by the page's `rotation`. It takes the place of `crop`, `quad`, `tilt` and `format`.

### Two pages on one scan

Two pages with the same `source`, each with its own `id` and `crop`. On applying, the first keeps the
file and the second gets a new one beside it (`scan-2.png`).

### Deleting and combining

`deleted`: applying moves the file to the Trash, or cuts the page out of its PDF; if another page stands
on the same scan, only the page goes. Until then the app shows it faded and leaves it out of exports.

`merge`: applying makes one PDF of the pages sharing the value, in their order in `pages`, named after
the first one's file, puts it in their place, and removes their scans the way deletion does. A page is
not both `deleted` and in a `merge`.

## Example

A contract photographed page by page, a card scanned with both sides on one sheet, a blank back page:

```json
{
  "version": 2,
  "exportedFiles": [],
  "retainedSources": [],
  "straightenByDefault": true,
  "pages": [
    {
      "id": "0B7E1C62-7C0B-4E0E-9C53-1B2B7B6C0A01",
      "source": { "file": "IMG_0412.jpg" },
      "rotation": 0, "autoDetected": false, "transposedRatio": false,
      "format": { "width": 210, "height": 297 },
      "quad": {
        "topLeft": [0.11, 0.08], "topRight": [0.9, 0.12],
        "bottomRight": [0.94, 0.93], "bottomLeft": [0.06, 0.9]
      }
    },
    {
      "id": "0B7E1C62-7C0B-4E0E-9C53-1B2B7B6C0A02",
      "source": { "file": "contract.pdf", "pdfPage": 1 },
      "rotation": 270, "autoDetected": false, "transposedRatio": false,
      "crop": { "x": 0.08, "y": 0.05, "width": 0.84, "height": 0.9 }, "tilt": -1.4
    },
    {
      "id": "0B7E1C62-7C0B-4E0E-9C53-1B2B7B6C0A03",
      "source": { "file": "card.png" },
      "rotation": 0, "autoDetected": false, "transposedRatio": false,
      "composition": {
        "layout": "vertical", "partCount": 2,
        "regions": [
          { "topLeft": [0.2, 0.09], "topRight": [0.79, 0.09], "bottomRight": [0.79, 0.36], "bottomLeft": [0.2, 0.36] },
          { "topLeft": [0.23, 0.52], "topRight": [0.81, 0.52], "bottomRight": [0.81, 0.79], "bottomLeft": [0.23, 0.79] }
        ]
      }
    },
    {
      "id": "0B7E1C62-7C0B-4E0E-9C53-1B2B7B6C0A04",
      "source": { "file": "contract.pdf", "pdfPage": 0 },
      "rotation": 0, "autoDetected": false, "transposedRatio": false,
      "deleted": true
    }
  ]
}
```
