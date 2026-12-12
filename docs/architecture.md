# Architecture

## Responsibilities

| Boundary | Ownership |
| --- | --- |
| Rust document module | Notebook and page metadata, ordered page elements, stable IDs, and document limits |
| Rust ink module | Page-space sample validation, pressure-to-radius mapping, bounded smoothing, and geometric outlines |
| Rust library, workspace, storage, and archive modules | Notebook and folder IDs, membership, preferences, version 1 migration, portable backups, writer locks, and atomic publication |
| Rust bridge crate | Typed Flutter-facing DTOs, one opaque session, and mapping of failures and incremental updates |
| Flutter features | Editor controls, stylus and touch routing, page transforms, active and pending input, and accessibility |
| Flutter rendering | Canvas paths, clipping, and independent committed and preview layers |

Two Rust crates keep the core testable independently of Flutter and platform frameworks. Separate crates for each core concern would add public interfaces before the boundaries have been exercised. Keep PDF export and editing commands inside the core until a separate dependency boundary pays for itself.

## Writing and saving

1. Flutter converts pointer positions into page units. Stylus is the default drawing input. The optional library setting enables drawing with one finger. The stroke records normalized pressure, elapsed sample time, and the angles Flutter reports for a stylus.
2. Flutter appends preview geometry locally and repaints the preview layer. It keeps the last stroke on screen after pointer-up while its work crosses the bridge. Background and committed ink are unaffected by pointer moves.
3. Handwritten APIs in `rust/crates/bridge/src/api.rs` expose asynchronous Dart calls. The library opens storage and lists notebooks. A notebook session returns stable page IDs and a visible-page snapshot. Each stroke commit takes the target page ID. The Dart controller serializes strokes in input order and keeps the current page active until pending ink saves or is discarded. Flutter Rust Bridge runs Rust operations off the UI isolate.
4. Rust validates and writes one immutable stroke record, commits it in memory, and returns its ID and authoritative render geometry. The initial geometry uses bounded smoothing of interior points and retains the original samples. Flutter updates the two paint layers in the same event-loop turn. Failed writes preserve the preview and offer retry or discard. A post-publication directory-flush failure has its own status because the stroke may already exist on disk.

The preview estimates the brush radius using the same pressure curve. Only Rust assigns IDs, validates model data, and produces committed geometry. Raw samples are the source of truth. Canvas paths are disposable render data. Notebook dimensions and coordinates are independent of zoom and device pixel density.

The editor lays out ordered pages as one vertical document, with a gap between sheets. Flutter uses one document scale and offset for touch navigation and maps pen events into the touched page's local coordinates. The viewport mounts visible paper and ink layers, prefetches snapshots for adjacent pages, and drops cached geometry as pages leave that range. Pinching zooms around the touch midpoint. Touch scrolls the document or pans across a zoomed page. With finger drawing enabled, a second contact cancels the uncommitted finger stroke and begins navigation. The transform stays fixed while the stylus is down. The current page follows the viewport or contact, and the editor keeps a page active while it has pending writes or edits. Adding a page appends a sheet below the existing pages while preserving the current viewport. The page browser can jump directly to any sheet.

Each page has its own persistent undo and redo history. Rust tests the eraser sweep against visible stroke geometry and updates visibility by stable stroke ID. Ink stays in immutable stroke records. Undo, redo, erase, and paper changes publish a separate page journal, so every command has one atomic write and reopening can reconstruct both history stacks. The bridge returns removed IDs, restored geometry, and paper and history state. Flutter paints the paper beneath the ink and keeps the eraser trace transient. The eraser width controls the sweep in both modes. The sweep targets ink and shapes. The selection menu handles deletion of text and images. Whole-stroke erasing hides touched strokes. Partial erasing splits the visible geometry at the edges of the sweep and records the remaining fragments as a single undoable command. The bridge marks fragment boundaries so the editor and thumbnails leave the erased areas open.

The Shapes tool draws lines, rectangles, and ellipses from two page-relative endpoints using the pen's color and width. Flutter paints a transient outline during the drag. Rust stores the shape kind and endpoints in an immutable element record. Shapes share page order, IDs, history, and rendering with freehand ink.

The lasso traces a page-relative polygon. Rust selects visible outline and ink geometry that intersects it, including partial overlaps. A finger tap on text or an image uses the lasso's selection state, transform handles, and double-tap menu. Selection actions keep the writing tool active. A finger tap outside the selection dismisses it, and a tap on another media box selects that box. Flutter checks the transformed media box in page coordinates and chooses the topmost hit. A drag or pinch keeps its drawing or navigation behavior. Flutter keeps the selection handles at a consistent screen size and previews the move, proportional resize, or rotation. Each completed gesture publishes one edit for the whole selection. Rust composes the scale, rotation, and translation in page coordinates and retains the original records. The eraser maps its sweep through the inverse transform so trimmed fragments stay in their original coordinate space. The editor, thumbnails, and PDF export all use the transformed geometry.

Typed text and imported images are immutable page records interleaved with ink and shapes. Rust normalizes PNG and JPEG imports and keeps the embedded PNG bytes in the existing atomic records and portable backup. Rust resolves bidirectional paragraphs, wraps lines, and shapes glyphs with a bundled font. Flutter renders those glyph outlines and decodes embedded images for visible pages and thumbnails. A shared page transform keeps drawing, hit testing, and PDF export in the same coordinate space.

The Rust library holds the selection clipboard in memory across notebooks while the app is open. Copy takes a snapshot of the selected records, transforms, and trimmed paths. Cut captures the same snapshot and publishes a single deletion. Paste centers the group near the tap and moves it within the page bounds as needed. Text and images use their transformed box corners to measure the group. It assigns fresh IDs in the original order and publishes a single batch, so Undo restores the page in one step. [Paste batch format](file-format.md#paste-batches)

The laser pointer lives entirely in the Flutter canvas. It paints page-relative paths in a separate repaint boundary and uses screen-sized dots and lines at every zoom level. Each released path retains its original color and width and fades independently. No Tail tracks only the current tip position. Laser input bypasses stroke capture and the Rust session, so it cannot create history entries, saved records, backup content, or PDF marks.

## Local notebook library

The Flutter app starts in the library. A notebook route owns one Rust writer session. Returning to the library releases the session and restores the selected filter or folder, search, and scroll position. Search sits above the notebook gallery and follows the active view. The landscape sidebar stays visible on tablets. Portrait uses a leading drawer opened from the library heading. Hebrew mirrors navigation. The floating notebook creation button stays at the bottom right in both languages. The editor's handedness preference places the page controls on the chosen physical side, and the floating writing palette stays centered.

The Rust library owns create, list, open, rename and delete. The migrated notebook remains `first-notebook` and appears in All notebooks without a folder. A separate workspace record owns the folder tree, membership, favorites, recent access and preferences. Moving a notebook changes membership in that record and preserves the notebook's file paths. Flutter filters, sorts and displays the workspace snapshot. It requests bounded first-page geometry for visible thumbnails and caches recently visible previews. Square thumbnails fill the paper area and scale the ink uniformly.

Page IDs are scoped to the notebook and stroke IDs are scoped to the page. The manifest determines page order, while each page has its own ordered stroke journal. A page command can publish an empty page with one atomic manifest update. The editor gets geometry for the active and nearby pages and incremental updates for each completed stroke. [Library layout and upgrade](file-format.md#library-layout-and-upgrade)

## Portable backups and recovery

Rust exports a locked snapshot as gzip-compressed JSON Lines. Flutter stages the result in the export cache. Android writes the backup to the location selected in the system Save dialog, and iPad offers Save to Files through its share sheet. On restore, the file picker passes a local copy to Rust, which streams the records into a staging directory under the library root. The normal store reader validates every stroke and replays the edit journals before the library publishes the directory in one rename. Each restore receives a fresh ID and appears unfiled. A damaged active manifest is preserved and counted in the library warning, so other notebooks and the restore action remain available. [Portable backup format](file-format.md#portable-backups)

## Page overview and PDF sharing

The editor uses a vertical action rail. The page browser loads bounded Rust thumbnails as rows enter the viewport and keeps the existing writing viewport in place. The current page thumbnail refreshes after editing.

Rust exports from a locked snapshot of the session. PDF page boxes use the notebook dimensions, with one point per page unit. Each stroke or shape uses committed geometry and one vector fill, so translucent segments keep a consistent opacity. The export includes the effective paper template and honors current transforms, trims, and visibility. It embeds each image as a PDF image object with an alpha mask for transparency. It positions shaped text with an embedded TrueType font and includes a Unicode map for selection and search. Rust compresses each page's drawing commands as it writes them and limits the resulting PDF to 128 MiB. Flutter stages the result in the application cache and opens the platform share sheet. Android grants read access to the selected PDF through a non-exported FileProvider, and iPad anchors its share popover to the rail. Export does not update any notebook records.

## Technical risks and decisions

| Risk | Initial decision and follow-up |
| --- | --- |
| Pen lag, pressure and palm contact vary by hardware | Start with Flutter pointer events and an isolated preview layer. Use the Galaxy Tab S9 as the primary tracing device and repeat the same matrix on iPad Air. Add native coalesced samples, hover, buttons or predicted input only where a measured gap warrants it. |
| Disk latency and interruption | Publish one record per stroke in app-private storage. Read a contiguous journal after restart. Measure save queue depth, directory entry costs and reopen time before choosing checkpoint or segment thresholds. |
| Big notes can strain UI memory and rasterization | Build visible paper surfaces and cache stroke paths for nearby pages. Repaint the committed and preview layers independently. Profile dense document scrolling and mobile raster costs before expanding the cache. |
| Document changes can strand data | Version the schema, bound reads, preserve source vectors and validate data before use. Introduce migrations and portable packaging with round-trip fixtures before promising general exchange. |
| Geometry and appearance can diverge between canvas and PDF | Specify logical units and stroke geometry once. Validate vector PDF output against reference pages with color, opacity, backgrounds, text and images. |
| Native tooling can drift on either OS | Pin Flutter in CI, pin the Rust mobile toolchain and use matching bridge generator and runtime versions. Use Flutter code assets to build both platforms. Keep unsigned iPad builds independent of distribution. |

## Initial measurements

The release-mode Rust benchmark on the Apple Silicon development Mac measured a mean of 0.8 µs to generate geometry for a 256-point stroke, an 8.1 ms p95 local commit, and 17.6 ms to reopen 200 such strokes. The [RN-102 baseline](roadmap.md#simulated-performance-baseline) records Flutter frame and Rust bridge timings on the emulator and simulator. Use the [verification procedures](../CONTRIBUTING.md#device-verification) to repeat the simulated workload or measure pen-tip-to-ink on hardware.

## Dependency and license choices

Serde and serde_json cover readable, versioned data with exact `f64` round trips. Tempfile supplies same-directory staging and no-clobber publication. The UUID crate supplies new notebook IDs through the OS random source. Thiserror defines core failure types and Anyhow carries errors through the bridge. Flate2 uses the pure-Rust miniz_oxide backend for gzip (MIT or Apache-2.0), and rmp-serde (MIT) is used by the format benchmark. The image crate (MIT or Apache-2.0) is built with PNG and JPEG support for bounded image imports. Base64 (MIT or Apache-2.0) encodes embedded PNG bytes in the existing JSON journal. Rustybuzz (MIT), unicode-bidi (MIT or Apache-2.0), unicode-linebreak (Apache-2.0), and unicode-segmentation (MIT or Apache-2.0) shape and wrap text. The [DejaVu Sans font and its license](../rust/crates/notebook/assets/DejaVu-LICENSE.txt) are bundled for consistent appearance and offline PDF export. Flutter's file_selector plugin (BSD-3-Clause) supplies the backup document picker. Flutter's image_picker plugin (Apache-2.0 or BSD-3-Clause) opens the system camera and photo library. Flutter Material supplies standard focus and accessibility semantics. Path Provider supplies private storage roots. Flutter Rust Bridge 2.13.0 uses typed asynchronous calls and Flutter Native Assets packaging. Pin related bridge versions together and verify both mobile builds before updating. Keep dependency choices grounded in active maintenance, licensing and measured resource use. [Flutter Rust Bridge](https://pub.dev/packages/flutter_rust_bridge/versions) · [Flutter Native Assets integration](https://cjycode.com/flutter_rust_bridge/manual/integrate/builtin)

Rust Note source code and documentation are distributed under the [MIT License](../LICENSE). Third-party dependencies retain their respective licenses.
