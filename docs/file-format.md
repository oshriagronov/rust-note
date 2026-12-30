# Notebook format version 3

A notebook is a directory in the app's private Application Support directory, under `notebooks-v1/<notebook-id>/`. The library directory name stays stable across manifest versions. Each notebook declares its own format version. Version 3 keeps each page in one append-only file. Versions 1 and 2 kept each stroke in a JSON file and are [converted when opened](#conversion-from-versions-1-and-2). The first app version used `notebook-v1/` for its single document.

## Files

- `manifest.json` describes the notebook and its ordered pages.
- `page-0000000001.ink` holds the elements and editing history of one page. The name carries the ten-digit page ID.
- `pages.index` caches a summary of every page so that opening a notebook does not read them all. It is written when the notebook closes. A missing, damaged or outdated index is rebuilt from the page files.
- `page-transfer.bin` exists only while a selection moves between pages.
- `.writer.lock` is the OS writer lock. Names starting with `.pending-` are staging files that may remain after interruption. Readers ignore both kinds.

### Page files

A page file starts with a 16-byte header: the bytes `RNPAGE`, `0x03`, `0x0a`, then an unsigned 64-bit little-endian generation that changes whenever the file is rewritten. Records follow, each with a 12-byte prefix:

| Bytes | Content |
| --- | --- |
| 4 | `0xa5`, `R`, `N`, `0x5a` |
| 4 | Payload length, unsigned little-endian |
| 4 | CRC-32 of the length and payload, little-endian |

The payload is MessagePack with named fields. A `Base` record can only come first. It holds the page's elements, the edits undo and redo can still reach, and the largest element ID ever used. `Stroke`, `Paste` and `Edit` records each add one element, paste batch or command, with the same fields as the JSON records below. Sample and path coordinates are packed into columns that keep every bit of the original numbers. Images are stored as binary PNG data.

Every added record carries its history `sequence` and a `floor`, the newest edit that undo can no longer reach. An incomplete record at the end of a file comes from an interrupted save and is dropped. Damage anywhere else, or a missing page file, is reported as an error.

Element IDs start at 1 on each page and render from the lowest to the highest. They increase but can have gaps, because erased elements are removed once undo cannot restore them. A removed ID is never reused.

### Undo limit

Undo and redo together keep the last 100 edits of the whole notebook, set by `UNDO_LIMIT` in `rust/crates/notebook/src/edit.rs`. A stroke, paste, erase or other command counts as one edit. A move between two pages also counts as one. Older edits become permanent. When at least 64 KiB and half of a page file is no longer needed, the page is rewritten as a single `Base` record through a staging file and a rename.

### Conversion from versions 1 and 2

Opening an older notebook under its writer lock writes the new page files, reads each one back to check it, then replaces the manifest with version 3. The manifest replacement commits the conversion. Before it the old files are still the notebook, and afterwards they are deleted. Conversion keeps the last 100 edits. App versions before RN-269 refuse a converted notebook and leave it unchanged.

## Manifest

A notebook manifest can contain multiple pages.

```json
{
  "format_version": 3,
  "notebook_id": "first-notebook",
  "title": "Physics",
  "created_ms": 1796472000000,
  "pages": [
    { "id": 1, "width": 768.0, "height": 1024.0, "background": "blank" },
    { "id": 2, "width": 768.0, "height": 1024.0, "background": "blank" }
  ]
}
```

New paged notebooks can use the existing page dimensions in either orientation. Standard is 768 × 1024, Letter is 768 × 994 and A4 is 768 × 1086 in portrait. The default background stays `"blank"`. A custom background uses `{"tint": 16775113}` with a 24-bit RGB value. A non-plain default pattern initializes the existing retained template at revision 1 without creating an undo entry. New pages inherit the paper.

New notebook IDs are lowercase, hyphenated UUID v4 values. The migrated notebook keeps its original local ID `first-notebook`. The directory name matches the manifest ID. Titles have at most 1,024 UTF-8 bytes and contain a non-whitespace character. Library dates use Unix epoch milliseconds. The library derives modification time from the manifest and page files.

Page and stroke IDs are positive unsigned 32-bit integers. The manifest stores pages in display order. Without a layout record, IDs must increase. New pages inherit the preceding page's dimensions and background and receive a fresh ID. Page dimensions are finite and range from 1 to 32,768 logical units. Coordinates start at the upper left and increase rightward and downward. The page histories and the retained template determine the effective paper pattern.

### Page order and removal

Manifests since version 2 can include `"layout":{"original":1,"last_id":7,"retained_template":null}`. In version 2 the original ID owns the unprefixed stroke and paste names even after moving that page. IDs must be positive, unique and bounded by `last_id`, the largest allocated ID. Display order follows the pages array. Infinite canvases with a non-plain default pattern use this layout only to retain the initial template at revision 1. Both IDs equal the single page ID and the history floor is zero. Older builds that reject canvas layouts require an update to open these canvases or restore backups containing them.

A duplicate first reserves its ID by raising `last_id`. Visible elements retain their current geometry in the new page file. A final atomic manifest write publishes the new page. Moving pages publishes a new page order in one manifest replacement. Deleting one or more pages publishes the remaining page list in one replacement before removing files. Unlisted allocated IDs are retired and never reused. Their leftover records are ignored during recovery and excluded from backups. If a deleted page owned a notebook-wide template, `retained_template` keeps the most recent such deleted selection as a revision and paper pair. Older readers need an update to read manifests containing layout.

### Infinite canvas

Manifests since version 2 may include `"infinite_canvas": true`. This requires exactly one 32,768 × 32,768 page. The center is (16,384, 16,384) and the existing upper-left origin, coordinate limits, journals, and element formats apply. The viewport is transient. A missing flag means continuous pages, including for all version 1 notebooks. Writers omit the flag for continuous pages. Backup version 1 carries the flag in its embedded manifest. Older readers that reject unknown fields cannot open canvas notebooks or restore their backups.

## Stroke records

All versions use the same element data and rendering rules. The JSON below is how versions 1 and 2 stored it, and version 3 uses the same field names.

Versions 1 and 2 kept the original first page in `stroke-00000001.json` files. Later pages used `page-0000000002-stroke-00000001.json`, with a ten-digit page ID and an eight-digit element ID that matches the embedded one. A paste batch used `paste-00000003.json` or `page-0000000002-paste-00000003.json`, named after the first ID in the batch. IDs in these versions have no gaps.

```json
{
  "id": 1,
  "style": { "width": 3.2, "rgb": 2697282, "opacity": 1.0, "brush": "pen" },
  "samples": [
    { "x": 120.0, "y": 250.0, "pressure": 0.4, "time_ms": 0, "tilt": 0.25, "orientation": null },
    { "x": 123.0, "y": 251.0, "pressure": 0.6, "time_ms": 8, "tilt": null, "orientation": null }
  ]
}
```

Brush values are `pen`, `fountain`, `pencil` and `highlighter`. Builds before RN-208 need an update to open notebooks or backups containing either new brush. The optional `style.line_style` field accepts `variable`, `fixed`, `dashed`, and `dotted`. A missing field preserves pressure-sensitive pen and fixed-width highlighter behavior. Width is the maximum diameter in page units, between 0.25 and 128. Literal `rgb` values are packed unsigned `0xRRGGBB` integers. RN-264 reserves `0x01415554` for Auto Ink on pen, fountain, pencil and text records. The tag travels unchanged in history, paste batches and backups. Zero and `0xffffff` remain literal black and white. Older strict readers require an update to open records or preferences with this tag. Opacity is greater than zero and at most one, applied once per layer. Pencil applies this opacity to each grain layer. Samples contain finite in-page coordinates, pressure from zero to one and a nondecreasing unsigned 32-bit timestamp in milliseconds relative to the first sample. The first timestamp is zero. Tilt and orientation are optional numbers in radians, or null. Tilt is in the range 0 to π/2 and orientation from −π to π. Flutter sometimes supplies zero as its platform fallback for an angle.

Rendering keeps each endpoint and moves each interior point toward its adjacent-point average by one quarter of the distance, capped at one page unit. Variable diameter is `width × (0.35 + 0.65 × pressure)`. Fixed, dashed, and dotted marks use the full width. Dashes have a centerline length of 2.5 widths and a centerline gap of 1.8 widths. Dots repeat every 2.2 widths along the smoothed centerline. Extremely long paths increase the spacing to bound the number of repeats. Points connect within each visible fragment using their radii and round caps. The app derives geometry at load or commit time and retains the original samples.

Fountain and pencil strokes store the brush and explicit line style alongside the original samples. Fountain sweeps a nib tilted 30 degrees above horizontal with a round core 18% of the selected diameter. Pencil layers deterministic grain at 100%, 91%, 82%, 71% and 55% of the stroke diameter, with a grain spacing of 0.2 page units. Existing pencil records use the updated texture without migration. Neither texture data nor nib polygons are stored.

Corrected arrows, stars and hearts, and any dotted or dashed corrected outline, use the existing ink record without a `shape` field. Each interior vertex occurs three times so smoothing keeps the center sample on the corner. The whole outline has one ID and uses the normal stroke limits and line style.

Geometric elements use the same record and sequence, with an additional `shape` field of `line`, `rectangle`, `ellipse`, or `triangle`. Shape samples have pressure 1, time 0, and no stylus angles. A line connects two endpoints. A rectangle or ellipse uses two opposite corners of its bounds. Equal dimensions represent squares and circles. A triangle stores three non-collinear vertices. Rendering closes its third edge back to the first vertex. Builds before RN-205 need an update to open notebooks or backups containing triangles. Shapes use a fixed-width outline and skip freehand smoothing. Their generated outline points count toward the notebook's point limit. App builds that predate shapes need an update to read these records.

## Text and image records

Text and image records share the ID sequence of ink. They carry an empty `samples` array and a single `media` value in place of `shape`. The style carries the text color.

```json
{
  "id": 3,
  "style": { "width": 1.0, "rgb": 2697282, "opacity": 1.0, "brush": "pen", "line_style": "fixed" },
  "samples": [],
  "media": {
    "text": {
      "bounds": { "x": 120.0, "y": 250.0, "width": 180.0, "height": 28.8 },
      "text": "שלום Rust 123",
      "size": 24.0
    }
  }
}
```

The optional text `format` contains boolean `bold`, `italic`, `underline` and integer `spacing` in tenths (10, 12, 15 or 20). The optional integer `alignment` is 0 for the paragraph direction, 1 for left, 2 for center or 3 for right. Missing alignment uses 0. Automatic sizing uses up to 420 page units. A manually resized text record sets `manual_box` to true and stores its chosen width and height in `bounds`. Missing or false keeps automatic sizing. Rust wraps at the chosen width and increases height when needed to fit all lines. The font size is independent of these bounds. Older strict readers need an update to open manually resized boxes. Missing format uses plain text at the original line height. Older strict readers need an update for formatted text and tinted page backgrounds in notebooks and backups.

Text stores Unicode in logical order, including line breaks. It is limited to 1,024 Unicode scalars and 4,096 UTF-8 bytes. Font sizes range from 8 to 72 page units. Rust uses the bundled DejaVu Sans face and the paragraph's first strong character to shape and wrap a text box. It derives visual glyphs for the editor and PDF from the saved text and width.

Images use `"media": {"image": {"bounds": {…}, "png": "…"}}`. The payload is standard padded Base64 of a normalized PNG. The photo importer accepts PNG or JPEG up to 16 MiB and 20 million source pixels, applies orientation, and reduces the longest edge to at most 800 pixels. PNG transparency is retained. The saved copy is self-contained and remains available after the source file moves or disappears.

Imported PDF images cover the page from its origin. New PDF imports store the displayed page dimensions in points in both the manifest and image bounds, and set the optional image field `source_page` to `true`. Older strict readers require an update to open these records. PPTX imports and documents imported before RN-223 use a 1,024-unit long edge. Readers continue to recognize those full-page images as fixed sources without a marker. Existing page coordinates and annotations reopen as saved. Readers accept PNGs up to 1,920 pixels per edge. Earlier builds limited decoding to 1,600 or 800 pixels and may reject notebooks containing these larger records. The importer keeps validated renderer PNGs up to 3,000,000 bytes unchanged. It re-encodes larger images and reduces resolution only when needed to fit the record limit.

A media rectangle and all its transformed corners must fit inside its page. Text and photos use the same append, undo, redo, and transform commands as ink. Both eraser modes target ink and shapes. Deleting a text or photo selection records an erase entry, and existing erase entries continue to replay. Existing v1 and v2 ink and shape records remain readable. App builds that predate the optional media field require an update to open a notebook or backup with media records.

## Editing text

RN-234 saves an edit in a single-item paste batch. Its geometry has a `replaces_text` field referencing the earlier visible text ID on the same page. Both records must contain text. The replacement keeps the selection transform, carries the new style and content, and has its own ID and history sequence. Undo hides the replacement and restores its predecessor. Redo reverses that swap. A copied or duplicated box omits the predecessor link. Readers predating RN-234 need an update to open notebooks and backups containing these edits or explicit alignment.

## Paste batches

A paste record has a nonempty `paste` array. Each item contains a regular `stroke` record with its new ID and a `geometry` object containing the starting `transform` and optional `trimmed` paths. The samples and trimmed paths remain in the original coordinate space. The starting transform places their visible centerlines or media bounds on the destination page. An ordinary paste publishes the whole batch as one immutable record and adds one undoable history entry. An edit journal's `after_stroke` counts all elements and cannot split a paste batch. Earlier app builds require an update to open notebooks containing paste records. Builds before RN-267 also reject paste records above 4 MiB, which they could not create.

## Page edits

In version 3 each command is one `Edit` record in the page file. In versions 1 and 2 a page with editing commands has a `page-0000000001-edits.json` file, using the ten-digit page ID. The file contains an `entries` array. Each entry records `after_stroke`, the count of published strokes on that page at the time of the command, and a `command`. For example:

```json
{
  "entries": [
    { "after_stroke": 2, "command": { "erase": [1] } },
    { "after_stroke": 2, "command": { "paper": "grid" } },
    { "after_stroke": 2, "command": "undo" }
  ]
}
```

Replay inserts each immutable stroke at its original position in command order, including strokes appended after the final edit entry. Erase records contain sorted, unique, visible stroke IDs. Page replay moves commands between local stacks that provide the affected page’s geometry and paper when a notebook-wide undo or redo selects that page. Invisible strokes stay in storage and count toward its limits while undo can restore them. A move command stores `{"move":{"ids":[1],"delta":[12.0,-4.0]}}`. IDs are sorted, unique and visible. The delta is measured in page units and accumulated per stroke. Replay validates moved sample coordinates against the page bounds. The source samples, style, IDs, and stroke order stay intact. Undo and redo restore the previous and next offsets. Reading a journal with move commands requires an app build that supports them. Without an active notebook template, each page uses its last applied `paper` command or defaults to plain paper (`blank`). Ruled paper (`lined`) and `grid` use 32-unit spacing from the page origin. The `dense_grid` spacing is 16 units. The `dots` pattern places 3-unit diameter dots every 32 units starting at (16, 16). Readers predating RN-209 require an update to replay journals containing `dense_grid` or `dots`, even after undo or a later paper change.

A notebook template selection stores `{"template":{"revision":1,"paper":"grid"}}` in the journal of the page where the user saved it. Revisions are positive unsigned 64-bit integers. Each new selection takes the highest revision ever recorded across all journals plus one, including undone selections. Undo and redo deactivate and reactivate the selection in its originating journal. The active selection with the highest revision applies to every page, including later additions. If none remains, earlier per-page paper choices become visible again. This preserves older mixed-paper notebooks until the user saves a template. Backups carry the same journal entries. Builds predating this command need an update to open notebooks that contain it.

A page-specific selection uses `{"page_template":{"revision":2,"paper":"dots"}}` in that page's journal. It shares the notebook revision sequence. Each page uses the newer of its own active selection and the active notebook selection. Undo and redo restore each scope independently. Clear uses a single erase command covering every visible editable element, including text and inserted photos, and preserves paper and fixed source images. Older builds require an update to read page-specific selections.

A lasso resize stores `{"resize":{"ids":[1,2],"transform":{"a":1.5,"b":0.0,"tx":-20.0,"ty":-30.0}}}`. It maps each centerline position `(x,y)` to `(a*x - b*y + tx, b*x + a*y + ty)` while preserving the current ink radii. Media retains its uniform scale. The older `transform` command applies its accumulated scale to ink radii during replay. Paste geometry stores the optional `ink_scale` multiplier separately so a copied stroke keeps its visible width. When absent it defaults to the original transform scale. Earlier readers need an update to open records with `resize` or `ink_scale`. Each command and each resulting accumulated scale must stay between 1/64 and 64. Rust checks the transformed centerlines against the page, with the outer caps clipped during rendering. Undo and redo restore the previous and next transforms. Existing move entries still replay as translations, and deleting a selection records an erase entry with its IDs.

A control-point edit uses one `trim` entry for the existing stroke ID. Solid ink stores the edited path with its sample radii. Dashed and dotted ink also stores the continuous source outline in an optional `centerline` array of local points with the same fields as the path points. Rendering and export use the marked paths. Subsequent edits use the centerline to regenerate the pattern. Paste geometry carries this optional array through copying and page transfers. Partial erasure clears it to preserve the erased gaps. Older records omit this field. Builds predating RN-254 require an update to read records containing it.

A partial-erase command stores `{"trim":[{"id":1,"paths":[[{"x":12.0,"y":20.0,"radius":1.0}]]}]}`. The paths are the remaining rendered fragments in the element's original coordinate space. An empty paths array hides the element. Each non-empty path has at least one point, and a trimmed element can contain up to 65,536 render points. Undo restores the previous fragments or original geometry. The current transform applies to the remaining fragments when they render. App builds that predate these edit commands need an update to read journals that contain them.

Version 1 and version 2 notebooks without edit files open with their original strokes visible and blank paper. In those versions an edit file is bounded to 8 MiB. Older app builds require an update to open a notebook containing edit files.

### Notebook-wide history

Each new undoable stroke, edit entry and history step includes a positive `history_sequence`. An ordinary paste carries its sequence only on its first stroke. Since RN-233, a duplicate can pack several editable elements into one paste record. In this case every stroke carries a consecutive positive sequence, so each element remains individually undoable. Readers predating RN-233 need an update to open notebooks and backups containing these records. Single-element duplicates from older versions replay unchanged. Sequences increase across the entire notebook and are written with their command under the writer lock. Undo and redo journal entries stay on the affected page. The latest stack position across pages determines the next step. Redo positions older than the last new content edit are discarded, even after that edit is undone. When a page is deleted or excluded from a page backup, the layout can retain the last edit’s sequence in `history_floor` to keep discarded redo unavailable.

A cross-page transfer writes a destination paste batch and a source erase entry with the same positive sequence. Paired undo or redo entries likewise share a new sequence. The writer first publishes both records in `page-transfer.bin`, then appends each to its page and removes the marker. Opening under the writer lock finishes any published transfer. Backups store the finished records, including their shared sequences. A selected-page backup retains the history for the included pages. Readers predating RN-232 can replay finished records but need an update to undo or redo both sides together.

Legacy records omit the sequence. Conversion preserves each legacy journal’s stack order and resolves ties between pages by stable page ID. It gives those records new positions that keep this order, ahead of which all new work is placed. Imported source images omit the sequence and remain visible through history operations. When opening an older notebook, Rust replays its original commands before making those images permanent, so source images hidden by old undo or erase records become visible again.

Readers predating RN-222 require an update to open notebooks or backups containing the new fields.

### Notebook appearance

A manifest since version 2 may include `cover` with a 24-bit integer `rgb`, a `pattern` number (0 for no pattern, 1–8 for the built-in designs), and an optional `jpeg` (standard base64, at most 20 KiB decoded and 256 pixels on the longest edge). A photo requires pattern 0. The original photo is never stored. An absent cover preserves the old thumbnail. These fields travel in the manifest in both backup formats. Older strict readers need an update to read notebooks with a cover.

## Library layout and upgrade

- `notebooks-v1/.library.lock` serializes library operations and the upgrade from the original layout. Each notebook has a writer lock for ink and manifest updates.
- Creation stages a valid manifest in `.creating-*` and publishes the directory by rename. Deleting a closed notebook moves its directory to `.deleted-<notebook-id>`. The deleted ID stays out of the active list and its bytes remain available for recovery. Repeating the deletion is safe. Recently deleted lists retained directories with valid matching manifests. Recovery validates the notebook and its journals under the writer lock before renaming it back to its original ID. Both recovery and permanent removal reject a collision with an active notebook.
- Confirmed permanent removal renames the retained directory to `.deleted-purging-<notebook-id>` and syncs the library before removing files. Library opening retries cleanup of interrupted removals. Retained notebooks have no automatic expiry.
- The library validates the legacy document and holds its writer lock while moving it from `notebook-v1/` to `notebooks-v1/first-notebook/`. The notebook is converted when it is next opened. The library syncs both parent directories. An interrupted first launch can complete creation of a document that contains only staging files. A missing manifest with committed strokes or a conflicting destination reports an error and leaves the original files in place.
- A version 1 manifest has a single `page` field and no `created_ms`. Opening converts it to version 3. Rust estimates its creation date from the original manifest's filesystem creation time, falling back to the modification time where needed.

## Library workspace

The optional `notebooks-v1/.workspace.json` uses its own schema version 1. It stores folders keyed by UUID, notebook organization keyed by notebook ID, and global preferences. A folder has a name, optional parent ID and at most one marker. The marker is either a packed RGB `color` or an `emoji` string containing one symbol from U+2600–U+27BF, U+1F300–U+1FAFF or U+2B50, optionally followed by U+FE0F. Missing `emoji` means no emoji marker. Writers omit it for color and unmarked folders. Existing names are preserved verbatim during loading. Older strict readers cannot open a workspace containing an emoji marker. Notebook organization stores an optional folder ID, a favorite flag and an optional most recent open time. A notebook without an organization entry is Unfiled. The preferences cover system, light or dark appearance, grid or list view, name, date created or last modified sorting, sort direction, writing hand and finger drawing. The optional preference `presets` lists customized tools. Each entry names a unique `tool` (pen, fountain, pencil, highlighter, eraser, laser or text), three `widths_tenths` integers from 3 through 1280, and 1–64 distinct packed RGB integers in `colors`. The editor accepts older saved widths through 1280 for compatibility and limits active and newly customized widths to 120 tenths. The highlighter may also store `opacity_percents`, exactly three integer percentages from 1 through 100 in legacy slot order. Equal values are allowed. Without this field the slots use 30%, 45% and 60%. The eraser ignores color. Missing entries use built-in presets. Older builds with strict workspace readers cannot open a workspace containing this new field. Notebook and backup formats are unchanged.

The optional `editor` preference holds the title (up to 160 Unicode scalars), date and time positions (none, prefix, suffix), paper (plain, ruled, grid, dots, dense grid), size (standard, Letter, A4), landscape flag, RGB paper and font colors, font size and style, line spacing, text placement, shape correction, history gesture (tap, double tap, swipe, none), focus tap and stylus action (eraser, previous tool, undo, options, none). The indexed choices start at zero in the order listed. Older strict workspace readers require an update once this field is written.

Notebook organization may include `last_viewed_page`, the stable unsigned page ID of the last viewed page in a paged notebook. The editor opens the first remaining page if the field is absent or the ID is no longer in the manifest. The location stays in the local workspace and is excluded from portable backups. Older strict workspace readers require an update once this field is written.

The optional `tool_selections` preference records the active settings for each tool across the library. Each entry has a unique `tool` name from the preset list or `lasso`. The optional `width_slot` selects slot 0–2 from the tool's existing preset widths and is omitted for lasso and text. Pen, fountain, pencil, text, highlighter and laser can store a packed RGB `color`. Pen, fountain, pencil and text selections and `editor.font_rgb` also accept the Auto Ink tag. The app supplies the pinned slot separately, so saved color arrays contain literal RGB only. Text ignores preset widths. For backward compatibility the highlighter selection uses `opacity_percent` (30, 45 or 60) as the stable identifier for the first, second or third slot. A missing selection uses the second slot. The single opacity slider reads and updates the selected slot for new strokes. Older strict workspace readers require an update after a level is saved. The four ink tools can store a `line` of variable, fixed, dashed or dotted. When `alternate_mode` is true, eraser uses partial erase, laser uses no tail and lasso uses box selection. Missing entries or fields use the editor defaults and any existing customized presets. Older strict workspace readers require an update once this field is written.

The optional `editor.paper_colors` and `editor.font_colors` arrays store custom template backgrounds and typing colors separately as 24-bit RGB values in the order added. Missing arrays default to empty. When switching colors, the editor also saves a previously selected custom `paper_rgb` or `font_rgb` from older workspaces. Writers omit empty arrays. Older strict readers require an update when either field is present.

The optional `toolbar_at_top` editor preference defaults to false (side toolbar). Writers omit it when false. Older strict readers require an update when it is true.

The optional booleans `scribble_to_erase`, `smart_highlighter` and `canvas_haptics` default to true. Missing `straight_lines` and `square_roots` values inherit `shape_hold` to preserve earlier preferences. Changing shape detection preserves the previous effective values of both independent switches. `content_matches_theme`, `keep_device_awake`, `hide_status_bar` and `hide_navigation_bar` default to false.


Missing workspace data defaults to grid view, last modified descending, system appearance, right-handed tools and stylus drawing.

The library lock serializes updates. Rust validates references and folder depth before atomically replacing the workspace file. Workspace data can contain up to 1,024 folders across 32 levels and occupies at most 8 MiB. Creating a notebook in a folder records membership before publishing the notebook directory. An interrupted creation can leave unused metadata outside the visible notebook list. A later workspace write prunes entries with neither an active nor a retained notebook. This preserves folder, favorite and recent metadata across recovery when available. A notebook whose metadata was already pruned by an older build returns to Unfiled.

Deleting a folder and moving its contents updates its immediate notebook memberships and subfolder parents in one workspace write. For subtree deletion, Rust checks each affected active notebook's writer lock and syncs a temporary `.folder-deletion.json` record with the folder ID and active notebook IDs. The library lock prevents new editors from opening during deletion. Rust moves those notebooks into their retained directories and syncs the library before publishing the new workspace. The workspace publication commits the deletion. If the folder still exists when the library next acquires its lock, Rust moves any retained directories in the record back to their active paths. If the folder is gone, Rust keeps the deletion. It syncs the result before clearing the record. Retained notebooks from removed folders recover into the surviving parent or Unfiled and keep their other organization metadata.

## Durability and limits

A writer appends one record to the page file and syncs it before reporting the edit as saved. A failed append is cut off again, so the page returns to its previous state. New page files, rewritten pages and manifests are staged beside the original, synced, renamed into place, and followed by a directory sync. Opening takes the writer lock and reads the pages that changed since the index was saved. Other pages load when they are shown, edited or exported, and about 64 MiB of them stay in memory. Damaged records, unknown versions, symlinked data files and unsupported sizes return an error. Changes that publish but fail the final directory sync report unconfirmed durability.

The manifest limit is 64 KiB. Other limits are 256 pages, 32 MiB per record, 16,384 samples per stroke, and 250,000 elements, 16,000,000 samples and 1 GiB of page files per notebook. Erased elements count until undo can no longer restore them. Conversion and restore preserve the original data until the replacement has been validated.

## Portable backups

### Whole library

**Settings → Backup and restore → Back up library** creates one `.rustnote` file. Use **Restore library** on Android or iPad to add editable copies. Each restore preserves nested and empty folders, names, colors, emoji, favorites, recent access, last viewed pages, notebooks and infinite canvases. Repeating the restore creates another set of copies. Recently deleted items and device preferences stay local. **Export all as PDFs** produces a separate ZIP with one numbered PDF per notebook for reading and sharing.

The library file is a ZIP with stored entries. Its `library-v1.json` index follows the version 1 workspace schema and 8 MiB limit, with default preferences and exactly one organization record per active notebook. Each key identifies a `<notebook-id>.rustnote` member in the single-notebook format below. The reader checks membership, original manifest IDs and per-notebook limits. It never uses ZIP paths as filesystem destinations.

### Single notebook

Open the notebook and choose **Share → Note** to send a `.note` file. All pages are selected by default. **+ → Import** in the library reads it into a new editable notebook in All notebooks. This action also accepts older single-notebook `.rustnote` files. The archive contents are unchanged. A restore preserves the title, creation date, page and stroke IDs, raw samples, styles, embedded text and images, paper, and editing history. It assigns a new notebook ID and leaves the backup and any existing notebook intact. Folders, favorites, recent access and global preferences belong to the local library and are outside the backup.

Backup version 2 is a single gzip member. Its first line is a JSON object containing `archive_version` (2), `manifest` (the manifest above) and `page_bytes`, the size of each page file in manifest order. The page files follow in the same order without separators, exactly as they are stored. To inspect the header, run `gzip -dc < notebook.note | head -1`. App versions before RN-269 refuse these backups.

Backup version 1 holds versions 1 and 2 notebooks as UTF-8 JSON Lines and can still be restored. The first line is an object containing `archive_version` (1), `manifest` (a version 2 manifest), and `journals`. The `journals` array has one object per manifest page in the same order. Each object declares `strokes` (the number of elements, including every element in a paste batch) and `edits` (whether an edit journal follows them).

After the header, each page contributes its stroke and paste records in increasing ID order, followed by its edit journal if declared. Each paste batch occupies one line and advances the element count by the number of items it contains. The lines use the JSON objects described above. The header determines where each page ends, including blank pages.

The header is limited to 80 KiB. In version 1 each stroke line is limited to 4 MiB, each paste line to 32 MiB, and each edit line to 8 MiB, excluding newlines. The limits on notebook size, pages, elements and samples also apply. The importer checks the declared sizes and counts, gzip checksum and end of input, and validates the manifest, strokes and replayed edit history before installing the new directory. A truncated or malformed backup, unexpected trailing data or failed write leaves the notebook out of the library. The app-private staging directory is ignored after an interruption. A final directory-sync failure after publication is reported as unconfirmed durability.
