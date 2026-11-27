# The `.notes` file (format v1)

An OctoNotes note as one file: the Typewriter text, the voice quotes, the
materials it came from and the Magic Pencil pages, packed together so the
notes editor can open it, edit it and save it again. Only OctoNotes files
open in the notes editor.

A `.notes` file is a **zip** (like `.docx` or `.pptx`). Media type:
`application/vnd.octopilot.notes+zip`.

```
Cell respiration.notes
├── manifest.json          what this is, where it came from
├── content.json           the note: blocks in order
├── ink/
│   ├── <pageId>.json      Magic Pencil strokes (vector, still editable)
│   └── <pageId>.png       the page as a picture, for showing it
├── materials/
│   └── <materialId>-<page>.png   a slide or PDF page a block came from
├── audio/
│   └── <quoteId>.m4a      a short clip around each voice quote
└── media/
    └── <mediaId>.<ext>    pictures the student added
```

Every path inside the zip is relative, lowercase ASCII, with no `..`.
Readers ignore files they don't know (newer writers may add some).

## manifest.json

```json
{
  "format": "octopilot.notes",
  "version": 1,
  "id": "6f1c…",                     // the note's id (uuid), stable across saves
  "title": "Cell respiration",
  "course": { "id": "…", "name": "Biology 101", "code": "BIO101", "color": "#3FB27F" },
  "source": { "sessionId": "…", "finalNotesId": "…", "finalNotesVersion": 2, "lectureDate": "2026-11-24" },
  "createdAt": "2026-11-24T03:12:00Z",
  "modifiedAt": "2026-11-25T08:40:11Z",
  "revision": 14,                     // goes up by one on every save
  "app": "Octopilot 1.0.12 (2126)"
}
```

A reader refuses `version` greater than it knows, with "This note needs a
newer Octopilot." It never guesses.

## content.json

```json
{ "blocks": [ … ] }
```

Blocks are in reading order. Each has an `id` (uuid, kept across saves) and a
`type`. The text types are the Typewriter's; the embed types point at a file
in the package.

### Text blocks

Types: `paragraph`, `h1`, `h2`, `h3`, `bulleted`, `numbered`, `checklist`,
`quote`, and the academic ones `definition`, `keyIdea`, `formula`, `example`,
`question`, `examHint`, `warning`, `assignment`, `summary`.

```json
{
  "id": "…", "type": "paragraph",
  "text": "Cells turn glucose into ATP, the energy every cell spends.",
  "marks": [
    { "start": 24, "end": 27, "bold": true },
    { "start": 50, "end": 56, "italic": true },
    { "start": 0, "end": 5, "link": "https://khanacademy.org" }
  ],
  "indent": 0,                // 0–8, lists only
  "checked": false,           // checklist only
  "origin": "student",        // student | aiInsertedByStudent | fromInk | fromTranscript | fromSlide
  "provenance": { "sourceRef": { "material": "Week 4 slides", "location": "Slide 7" }, "transcriptAnchor": null, "aiSources": [] }
}
```

- `text` is plain text. Formatting is in `marks`: ranges over `text` in UTF-16
  code units (what Dart and JavaScript count), `start` inclusive, `end`
  exclusive. A mark has one or more of `bold`, `italic`, `underline`,
  `strike` (`true`), and `link` (an `https` or `mailto` URL).
- Marks may overlap. Writers merge touching marks with the same styles and
  drop empty ones; readers accept them either way.
- `formula` keeps its LaTeX in `text`.
- `provenance` is kept as it is through edits, so the AI can still say where
  a line came from.

### Embeds

Embeds are shown, moved and deleted in the editor; their content is changed
in the tool that made them (or not at all).

**Voice quote** — words a speaker said, with a short clip around them.

```json
{ "id": "…", "type": "voice",
  "text": "If you remember one number, remember thirty-six.",
  "speaker": "professor", "at": "18:32", "atMs": 1112000,
  "clip": "audio/q-1832.m4a", "clipStartMs": 1106000, "clipEndMs": 1124000,
  "transcriptSegmentId": "…" }
```

The quote's words are not editable (they are what was said). The clip is
AAC in `.m4a`, mono, at most 30 seconds. If `clip` is missing the editor
shows the words only.

**Material** — a slide or PDF page the note points at.

```json
{ "id": "…", "type": "material",
  "materialId": "…", "filename": "Week 4 slides.pptx", "kind": "pptx",
  "page": 7, "title": "The Krebs cycle", "ocrText": "Krebs cycle: 2 ATP, 6 NADH…",
  "image": "materials/<materialId>-7.png" }
```

Only the page's picture travels in the file; the whole material stays in
Backpack. Tapping it opens the material at that page when the student has it.

**Magic Pencil page**

```json
{ "id": "…", "type": "ink",
  "pageId": "…", "title": "Page 3",
  "strokes": "ink/<pageId>.json", "image": "ink/<pageId>.png",
  "picture": "materials/<materialId>-3.png",
  "recognizedText": "ATP ≈ 36 per glucose", "formula": "\\text{ATP} \\approx 36" }
```

`picture` is the photo or PDF page the page was written on, if any; `image`
is the finished page as a picture. Both are optional: a reader without
`image` draws the strokes itself.

`ink/<pageId>.json` is the page as Magic Pencil keeps it: background (`blank`,
`lined`, `grid`, `dotted`), the picture it was written on if any
(`materials/…png`), and every stroke (tool, points, pressures, colour, width).
"Edit in Magic Pencil" opens it there; saving writes a new `.png` and
`recognizedText`.

**Picture**

```json
{ "id": "…", "type": "image", "src": "media/<mediaId>.jpg", "alt": "Mitochondrion diagram", "width": 1600, "height": 1200 }
```

JPEG, PNG or WebP, at most 10 MB each, longest side at most 4096 px (the
editor scales larger pictures down when they are added).

**Others** — `divider`, and `table`:

```json
{ "id": "…", "type": "table", "rows": [["Stage", "Where", "ATP"], ["Glycolysis", "Cytoplasm", "2"]], "header": true }
```

A reader that meets a block type it doesn't know keeps it as it is, shows
"This part needs a newer Octopilot", and writes it back unchanged.

## Saving

- The server keeps the note (the same `content.json` and files), and saves
  as the student types: a change is sent a moment after typing stops, with
  the `revision` it was based on. A save against an older `revision` (the
  note changed on another device) is refused, and the editor reloads and
  reapplies its unsaved change.
- The `.notes` file is that note, packed: for download, sharing, and opening
  from Files. Opening a `.notes` file that is already in the student's account
  opens that note; one from somebody else becomes a new note (new `id`).
- Final notes stay as they are (each finalize is a version). Opening one in
  the editor makes the editable note from it, with `source` pointing back.
  Finalizing again from the lecture makes a new version, not an edit of this
  note.

## Limits

- A `.notes` file is at most 200 MB.
- `content.json` is at most 5 MB; a note has at most 5,000 blocks.
- At most 200 voice clips, 200 Magic Pencil pages, 200 pictures.

## Export

Markdown, plain text, Word and PDF, as final notes export today. Voice quotes
become quotes with their time; materials and Magic Pencil pages become their
picture with a caption.
