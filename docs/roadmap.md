# Rust Note roadmap

## Current focus

**Ready** · RN-233 faster page duplication and RN-234 direct on-page text editing.

## Verification policy

Use the Android tablet emulator and iPad simulator for platform acceptance. Run the isolated Android integration suite and the Flutter integration suite on a booted iPad simulator, alongside the relevant host checks. Record the simulated model, OS, and build mode when reporting performance. [Test commands](../CONTRIBUTING.md#checks-and-builds)

Physical tablet testing and signed iPad installation are optional. Report S Pen and Apple Pencil pressure, tilt, palm rejection, and pen-tip-to-ink latency only when measured on hardware. [Optional physical device checklists](../CONTRIBUTING.md#optional-galaxy-tab-s9-checks)

## Editor & navigation

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-234 | Ready | Replace the text-entry dialog with direct editing on the page at the user's chosen location, inspired by Notability. Show a bottom formatting toolbar while editing, with controls for text size, alignment, bold, underline and other relevant formatting. Support editing existing text in place. | On the Android tablet emulator and iPad simulator, create and edit text directly on the page and use the bottom toolbar with the keyboard visible. Verify size, alignment, bold and underline, mixed Hebrew and English, cursor and selection, zoom, portrait and landscape. Check undo and redo, reopening, backup and restore, PDF export, and existing notebooks with text; add regression coverage. |
| RN-242 | Ready | Record lectures, meetings, and ideas from the notebook editor while continuing to write. Store recordings with the notebook for offline playback. Let users rename and trim recordings and adjust playback speed. [Interaction details](#rn-242-notebook-audio) | On Android tablets and iPad, record while writing, then verify that both the ink and recording survive reopening offline. Check playback, seeking, skip controls, speed changes, renaming, trimming, and cancellation of edits. Verify that microphone denial or recording interruption leaves writing and existing recordings usable. Exercise the controls in portrait, landscape, and Hebrew RTL. |
| RN-253 | Ready | Recognize hand-drawn mathematical square root symbols and straighten and refine them using the existing hold-to-shape correction approach. Builds on RN-205. | On the Android tablet emulator and iPad simulator, correct square root symbols at different sizes and orientations, including with nearby mathematical handwriting. Verify the symbol remains recognizable, retains the writing style, and ordinary handwriting and existing shape corrections remain unaffected. Check undo and redo, reopening, backup and restore, and PDF export; add regression coverage. |
| RN-264 | Ready | Prevent paper color changes from inverting or recoloring inserted images and imported PDF content. Preserve existing handwriting color adaptation. | On the Android tablet emulator and iPad simulator, compare photos, screenshots and PDF diagrams with their originals after repeated switches between white, black and colored paper. Include images inserted on dark paper. Verify original colors after reopening, in page thumbnails and in exported PDFs. Check that handwriting still adapts as before. |

## Library & notebook management

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-241 | Ready | Add a menu button beside the library heading to collapse and reopen the navigation sidebar. When collapsed, let the notebook gallery fill the available width below search. | On the Android tablet emulator and iPad simulator, collapse and reopen the sidebar in portrait and landscape. Verify that the gallery reflows, the selected folder or filter and search query are preserved, and the button remains accessible in English and Hebrew RTL. |
| RN-251 | Ready | Preserve the appearance of mathematical symbols, graphs, photos and other slide or page assets when creating notebooks from PPTX and PDF files. Build on RN-211 and RN-223. | On the Android tablet emulator and iPad simulator, compare representative PPTX slides and PDF pages with their sources, including equations, special symbols, graphs, photos and other embedded assets. Verify page order, dimensions, proportions and legibility, including after annotation, reopening, backup and restore, and PDF export. Handle unsupported or damaged content without silently producing incomplete notebooks or losing existing data; add regression coverage. |

## Performance

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-233 | Ready | Investigate and speed up duplicating pages with content, especially dense pages, while preserving the existing duplicate behavior and independent page history. | Measure duplication before and after on representative populated pages on the Android tablet emulator and iPad simulator, recording model, OS, build mode and workload. Demonstrate an improvement without blocking the editor unnecessarily. Verify copied content, transforms, paper and page order, independent editing, undo and redo, reopening, backup and restore, PDF export, and failure recovery. |

## Stability & data integrity

No active tasks.

## CI/CD & distribution

Automated checks and builds, device packaging, signing, installation, and releases.

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-265 | In progress | Prepare Google Play distribution alongside RN-229 GitHub releases. Restrict RN-245 updates to direct Android APKs. | Verify a signed ARM64 AAB, target API, 16 KB compatibility and merged permissions. On Android via ADB and on iPad verify About and startup skip updates for Play and Apple, and direct APK updates still work. Verify internal-track upgrades preserve notebooks before rollout. |

## Active task details

### RN-265 Google Play readiness

- Host verification on RN-265 passed Flutter analysis, focused updater and library settings tests with and without the Play flag, both release Kotlin compiles and local unsigned Play bundle checks. Target API 36, five ARM64 ELF libraries with 16 KB or greater LOAD alignment, no installer channel or install/network permissions in the Play release. Direct release manifest retains both permissions.
- [Play setup, listing draft and release checks](google-play.md). Local actionlint passed. The signing script verified a throwaway PKCS12 signature and rejected a mismatched SHA-256 pin. The host Rust and Flutter suites passed. Settings → About now links the privacy policy.
- Physical Galaxy Tab S9 (4 KB pages) over ADB: used a fresh QA package and local test signer. Direct build 44 showed both update controls. After opting in and creating a notebook, upgraded in place to bundletool-generated Play build 45. The notebook reopened and About omitted updates. Verified package permissions, APK alignment and unchanged production install timestamps. Removed only the QA app. This exercise used a local test certificate and preceded the privacy link addition.
- [Play preview workflow](https://github.com/oshriagronov/rust-note/actions/runs/52259152527) passed on ae090de. Tag-only signing correctly skipped the branch push. Locally, bundletool 1.18.3 validated the final AAB and all 249 generated splits passed zipalign with 16 KB pages. On a fresh API 36 16 KB ARM64 tablet emulator, installed the matching splits, cold-launched the library, verified About showed Privacy policy with no updater, created a note and returned to the library.
- Full local premerge passed on the host, isolated Android tablet emulator (870 seconds) and iPad Air 11-inch M4 simulator (558 seconds), including About updater visibility for direct Android and iPad. Physical iPad installation was not tested.
- Play Console setup saved without submission. All ten app-content declarations, the English listing and graphics, and Alpha country targeting are configured. No testers were invited and no release was uploaded.
- Pending before Play rollout: configure the protected upload key, enroll in Play App Signing with signing continuity, and verify Play-delivered upgrades preserve sample notebooks. Recruit closed testers and complete the production-access requirements.

- Keep the public APK, IPA and external SideStore feed. Separate Play packaging and upload signing from publication. Review app identity and signing continuity before enrollment.
- Check tablet targeting, privacy policy, Data safety, content rating, store listing and testing requirements in Play Console before submission.

### RN-242 notebook audio

- Place a recording control in the editor toolbar. Show the active recording state and provide stop and pause controls while leaving the writing tools usable.
- When playing a recording, show a compact strip below the editor toolbar with 10-second back and forward buttons, a scrubber with elapsed and total time, and a More button. Use the toolbar audio control to pause and resume playback.
- Open a Recordings popover from More. List each recording with its title, date, duration, and playback control. Provide an **Edit** action for renaming and trimming the start or end, and put **Playback speed** under playback settings.

## Updating the roadmap

Add work to the group that best fits its main outcome. Keep task IDs stable and list required dependencies in the task row. Use **Ready** when a task can start, **In progress** when work begins, **Blocked** when a required dependency prevents progress, and **Done** once the acceptance checks have evidence. Move completed rows and their details to the collapsed sections below, preserving acceptance checks and evidence. Add a PR or test result to the row when it changes status. Record optional hardware results in the verification notes. Commit each completed step with its roadmap update and a concise, clear message that describes the changes. Update **Current focus** if the next action changes. See [AGENTS.md](../AGENTS.md) for coding and verification conventions.

## Completed tasks

Completed tasks retain their original work groups, acceptance checks and verification links.

<details>
<summary>Completed task list</summary>

### Editor & navigation

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-252 | Done | Erase existing handwritten content by scribbling over it with the pen, fountain pen or pencil, without switching to the eraser. Use the existing eraser and history. Add **Scribble to erase** under **Handwriting & drawing**. | On the Android tablet emulator and iPad simulator, scribble over existing handwriting with each of the pen, fountain pen and pencil and verify the intended content is erased without leaving the gesture as ink. Check that the switch persists after restart and allows drawing over ink when off. Check ordinary writing and deliberate scribbles that do not target content, zoom and both notebook modes. Verify undo and redo, reopening, backup and restore, and PDF export; add regression coverage. |
| RN-258 | Done | Add enough initial top padding before the first notebook page or canvas so the toolbars do not overlap the initial writing area and users can write comfortably without repositioning it. Coordinate with RN-256 and RN-257 toolbar layouts. | On the Android tablet emulator and iPad simulator, open new paged and canvas notebooks and write at the beginning without manually repositioning the view. Verify toolbar clearance in portrait, landscape, Hebrew RTL and available toolbar orientations. Check existing notebook reopening, scrolling, panning and zoom without changing saved content; add regression coverage. [Verification](#rn-258-opening-clearance) |
| RN-257 | Done | Reduce the size and screen footprint of both the writing and notebook management toolbars while maintaining usability and accessibility. Coordinate with RN-256 when changing toolbar layouts. | On the Android tablet emulator and iPad simulator, compare the footprint and exercise all toolbar actions and menus in portrait, landscape, Hebrew RTL and both RN-256 orientations when available. Verify readable controls, usable touch targets, accessibility labels, and access to the writing area; add regression coverage. [Verification](#rn-257-compact-toolbars). |
| RN-262 | Done | Give the laser dot and temporary strokes a soft glow in the selected laser color so they stand out from regular ink. | On the Android tablet emulator and iPad simulator, compare laser and pen strokes on light and dark paper at multiple widths and colors. Verify a sharp center, smooth drawing, unchanged pen ink and a glow that fades with the trail, preserving the two-second timing from RN-236. All 76 editor widget tests passed in an isolated Windows Flutter copy without the native Rust hook, including glow, fade and cancellation checks. [Verification](#rn-262-laser-glow). |
| RN-255 | Done | When the user draws a line and holds to straighten it, snap by default to horizontal or vertical within ±7° and to 45° or 135° diagonals within ±5°. Apply these limits inclusively in both drawing directions on all paper types. Keep other angles unchanged. Let the user adjust the angle until pen lift. Align nearby lines with the active grid or ruling when compatible with the corrected angle, respecting template spacing and orientation. | On the Android tablet emulator and iPad simulator, test both sides of each angle at, just inside and just outside the limits in both directions. Verify that moving the pen into and out of range updates the preview and lifting it commits the result. Check that freehand writing is unaffected. Test blank pages, lines near and far from guides, grid and ruled templates, spacing and orientation changes, zoom, page and canvas modes. Verify color, width and solid, dashed or dotted styles survive correction, Undo/Redo, reopening and PDF export. Add regression tests. All 103 editor and shape correction tests passed in an isolated Windows Flutter copy without the native Rust hook. Analysis passed for all seven changed Dart files. [Verification](#rn-255-straight-line-snapping). |
| RN-214 | Done | Add a page by pulling past the end of the last page in continuous pages. A single-finger swipe that keeps scrolling down beyond the last page shows a stretch with an add-page cue, and releasing past a threshold appends a page below and scrolls to it, like the Add page action. Builds on RN-213 momentum flicking. | On the Android tablet emulator and iPad simulator, a deliberate pull past the threshold adds exactly one page that reopens, backs up, restores and exports to PDF; a short pull springs back without adding one. Verify that momentum flicks reaching the end never add pages, stylus and pinch input never trigger it, a one-page notebook can be pulled to add its second page, infinite-canvas notebooks are unchanged, the added page can be deleted with page actions, and the cue works in portrait, landscape and Hebrew RTL. [Verification](#rn-214-pull-to-add-a-page) |
| RN-224 | Done | Reopen each paged notebook on the page the user last viewed before leaving it. Remember the location independently for each notebook and keep it associated with the page when pages are reordered. Preserve existing infinite-canvas reopening behavior. | On the Android tablet emulator and iPad simulator, navigate to different pages in two notebooks, exit and reopen each, and verify each returns to its own last viewed page, including after an app restart and when navigating through the page grid or scrolling. Reorder the remembered page and verify it still opens; if it has been deleted, open a valid remaining page. Check new and existing notebooks without a saved page, single-page notebooks, portrait and landscape, and infinite canvases. Add regression coverage. [Verification](#rn-224-last-viewed-page) |
| RN-227 | Done | Show the current page and total as `3 of 12` while scrolling, then fade it out when scrolling stops. Keep the localized screen reader label. | Verify the counter shows correct page numbers without “Page” as navigation and page counts change, in portrait, landscape and Hebrew RTL. Verify it appears during scrolling and hides when idle, including with reduced motion. Pre-merge host checks and integration suites passed on the Android 15 tablet emulator and iPad Air 11-inch (M4) iOS 27 simulator. Host editor tests cover visibility, reduced motion and the localized spoken label in English landscape and Hebrew portrait; integration tests cover page navigation and changed counts. |
| RN-231 | Done | When Lasso is selected, only the pen can draw a freehand or box selection. Finger input must not draw a lasso. Preserve finger navigation and existing selection actions. | On the Android tablet emulator and iPad simulator, verify stylus selection in both lasso modes and that finger drags do not create a selection, including when finger drawing is enabled. Check finger scrolling, pinch-to-zoom and existing selection actions in portrait and landscape. [Verification](#rn-231-pen-only-lasso) |
| RN-232 | Done | Let users move lasso-selected objects from one page to another in a notebook. Keep imported PDF source pages fixed, while allowing their editable annotations to move. | On the Android tablet emulator and iPad simulator, move mixed ink, shapes, text and inserted images between pages, including pages of different sizes and imported PDF pages. Verify placement and appearance, source removal, undo and redo, cancellation, reopening, backup and restore, and PDF export. Check both lasso modes and add regression coverage. [Verification](#rn-232-cross-page-lasso-move) |
| RN-235 | Done | Extend hold-to-shape correction to recognize hand-drawn stars, hearts, and arrows. Preserve the original dotted or dashed line style for all corrected shapes, including those already supported by RN-205. | On the Android tablet emulator and iPad simulator, correct rough examples of each shape at different sizes and orientations. Test both dotted and dashed strokes on new and existing shapes. Verify that dots remain dots and dashes remain dashes in the corrected preview, after lifting the pen, and after reopening the notebook. Confirm that arrows retain their direction, existing shapes still correct, and ordinary handwriting remains freehand. |
| RN-236 | Done | Shorten the laser pointer trail to two seconds after the last stroke ends. Builds on RN-207 and RN-212. | On the Android tablet emulator and iPad simulator, verify that the trail stays visible during drawing and clears two seconds after the last stroke ends. Confirm that multiple marks clear together and that the pointing dot remains visible while pointing. [Verification](#rn-236-laser-trail-duration) |
| RN-256 | Done | Let users choose the notebook management toolbar orientation: vertical along the side, as today, or horizontal at the top alongside the writing toolbar. | On the Android tablet emulator and iPad simulator, switch layouts and verify page management, page creation, sharing and other notebook actions remain usable. Check persistence, page and canvas modes, portrait, landscape and Hebrew RTL, including toolbar controls and writing area access; add regression coverage. [Verification](#rn-256-notebook-toolbar) |
| RN-254 | Done | Add interactive control points for shape manipulation. Drag vertices to resize recognized geometric shapes such as rectangles and triangles; dragging a control point on a custom or unrecognized shape stretches and deforms it rather than merely scaling it. Builds on RN-201 and RN-205. | On the Android tablet emulator and iPad simulator, drag individual vertices of rectangles and triangles and deform custom shapes at different zoom levels. Verify the intended geometry changes, existing selection, moving and rotation still work, and edits survive undo and redo, reopening, backup and restore, and PDF export. Check page and canvas modes; add regression coverage. [Verification](#rn-254-shape-controls) |
| RN-237 | Done | Customize three highlighter buttons from 1% to 100%, initially 30%, 45% (default) and 60%. Remember the choice independently of color and width. | On the Android tablet emulator and iPad simulator, draw strokes of the same color and width at each opacity level. Verify a second tap edits only the selected button, equal values remain selectable, the custom levels survive restart, new strokes use the selected level, previous strokes retain their opacity, and each stroke looks consistent after reopening and in PDF export. [Verification](#rn-237-highlighter-opacity) |
| RN-238 | Done | Render finished highlighter strokes behind pen handwriting so highlighting preserves the ink color. | On the Android tablet emulator and iPad simulator, highlight existing handwriting and write over an existing highlight. In both cases, verify that the highlight is visible and the pen ink retains its color once the stroke is committed, after reopening, and in PDF export. [Verification](#rn-238-highlighter-layering) |
| RN-239 | Done | Use Small, Medium, Large and Extra Large in typing settings and the text dialog. Reuse these choices in the on-page formatter planned in RN-234. | On the Android tablet emulator and iPad simulator, verify that both controls show the same four names in English and Hebrew, with no numeric size labels. Apply each size and check the saved default after restarting. Reopen notebooks with existing text and verify that it retains its original size. [Verification](#rn-239-named-text-sizes) |
| RN-240 | Done | Support the Xiaomi stylus button as an eraser shortcut using the existing Samsung S Pen interaction. Builds on RN-204. | On a physical Xiaomi tablet and stylus, verify that the applicable button activates the eraser and that the shortcut follows the existing Samsung behavior for returning to the writing tool. Confirm the shortcut still works on a physical Samsung tablet with S Pen. Record both tablet and stylus models and the Android versions. [Verification](#rn-240-stylus-button-verification) |
| RN-246 | Done | Make every choice in Settings → Note editor → Gestures work in the editor, including undo/redo touch gestures, focus mode, stylus shortcuts and finger drawing. Builds on RN-204 and RN-216. | Verify each setting and its disabled choice on the Android tablet emulator and iPad simulator, including gesture cancellation, drawing and navigation, saving and reopening preferences, and portrait, landscape and Hebrew RTL. Exercise supported stylus input through simulated platform events and record any physical-device limitations. Add focused regressions. [Verification](#rn-246-editor-gestures) |
| RN-101 | Done | One-page writing and persistence slice. Immediate preview, pressure capture, pen and highlighter, Rust commit, autosave and reopen. | Android tablet emulator passed draw/save/reopen and cold restart. iPad simulator and unsigned device builds packaged Rust. Rust and Flutter checks passed. |
| RN-105 | Done | Add a compact editor toolbar with quick pen controls, persistent editing commands and history, whole-stroke erasing, undo and redo, and blank, lined, and grid paper. Depends on RN-104. | Switch tools and presets while writing. Verify stroke style, ordering, and templates after relaunch. Check tool access in both tablet orientations and with either handedness setting. [Verification](#rn-105-verification) |
| RN-106 | Done | Add pinch-to-zoom and pan with finger gestures and keep stylus input in page coordinates. Depends on RN-104. | Ink stays aligned at different zoom levels and orientations. Preview stays responsive during saves and pen and finger input route correctly. [Verification](#rn-106-verification) |
| RN-201 | Done | Add a lasso tool to the editor toolbar, with a live outline, selection handles, and contextual actions. Add hit testing, move/resize/rotate, and geometric elements. Shape correction is tracked in RN-205. Use spatial indexing when profiling justifies it. | Select, transform, and undo mixed elements at different zoom levels. Verify stable IDs, bounds, and persisted transforms after reopening. [Verification](#rn-201-lasso-and-contextual-controls) |
| RN-202 | Done | Add typed text with Hebrew and bidirectional layout, embedded images, and continuous vertical scrolling with lazy page rendering. Extend PDF export to include both new element types. Paper templates are tracked in RN-209. | Reopen ordered mixed-media notes offline. Check both orientations with dense documents on the Android tablet emulator and iPad simulator. Verify continuous page navigation as described below. Compare PDF viewers for selectable bidirectional text, image placement, and mixed-media appearance. [Verification](#rn-202-mixed-media-and-continuous-pages) |
| RN-205 | Done | Correct hand-drawn geometric shapes when the user pauses while keeping the pen on the screen. Depends on RN-201 geometric elements. | Held circles and squares snap to equal dimensions, Pen and Highlighter lines straighten, and rectangles and triangles close with straight sides; supported shapes correct only after a stationary hold, while ordinary writing and strokes released before the hold remain unchanged. Verify preview, undo, zoom, persistence, and PDF export. [Verification](#rn-205-shape-correction) |
| RN-206 | Done | Add a bounded, pannable and zoomable infinite-canvas notebook experience alongside continuous pages. | Draw and navigate in every direction within practical coordinate and zoom limits. Verify ink alignment, reopening, backup and restore, and a defined PDF export for occupied content. Check large canvases on both simulated platforms. [Verification](#rn-206-infinite-canvas) |
| RN-207 | Done | Add a transient laser pointer with a red pointing dot and disappearing handwriting. | Point and draw with a visible red dot and a trail that fades after a few seconds. Verify laser marks never enter saved ink, history, backups, or PDF exports. [Test results](#rn-207-laser-pointer) |
| RN-208 | Done | Add fountain pen and pencil immediately after the pen, with distinct nib and pencil icons and the same controls as the pen. | Verify contrasting fountain strokes and soft grainy pencil strokes across color, width and line styles, undo, redo, reopening, backup restore and PDF export. [Test results](#rn-208-fountain-pen-and-pencil) |
| RN-209 | Done | Support page actions, per-page templates and long-press reordering. Default PDF sharing to the entire notebook. Add an editor Share sheet for PDF, Note, JPG and PNG, modernize the notebook overflow menu, add a Templates dialog that applies plain, ruled, dots, grid or dense grid to all existing and future pages, and polish the toolbar: mark the active tool with a minimal underscore and use the selected ink on tool accents and underscores. Give the selected eraser a pink tip and gray underline. Keep the lasso outlined. Keep inactive tools empty as they are now. | Select each template, verify its appearance and persistence after reopening, and check PDF export, both orientations, Hebrew RTL, and both handedness settings. Verify the active tool and underscore reflect the selected color and inactive tools remain empty. [Verification](#rn-209-paper-and-tool-selection) |
| RN-213 | Done | Add momentum flicking to continuous pages so a quick single-finger flick carries the view across several pages at once, at any zoom level. Scale travel with release velocity and decelerate naturally. Builds on the RN-210 glide and fast-scrolling follow-up, which only boosts travel below 100% zoom. | On the Android tablet emulator and iPad simulator, a fast flick at 100% zoom advances several pages in a 12-page notebook, slow swipes stay precise, and a reverse flick returns. Verify that a new touch or stylus contact stops motion, travel clamps at the first and last pages, ink stays page-relative, and the infinite canvas and single-page limits are unchanged in portrait, landscape and Hebrew RTL. [Verification](#rn-213-momentum-page-flicking) |
| RN-218 | Done | Replace the page side menu with a responsive page thumbnail grid for page management. Show about three pages per row on a typical tablet, with more when space allows. Support selecting multiple pages to move or delete together, while retaining existing page actions and ordering. | On the Android tablet emulator and iPad simulator, open the grid in portrait and landscape, select multiple pages, move and delete them, and verify selection, live single and group drag previews, drop ordering, canceled drops and delete confirmation and cancellation. Reopen and export the notebook to check page order and content, preserve the last-page safeguard, and test Hebrew RTL and existing single-page actions. [Verification](#rn-218-page-thumbnail-grid) |
| RN-220 | Done | Remember the last selected settings independently for each tool across all notebooks until the user changes them, including width, line style, color and other applicable tool options. Fix selections resetting to defaults when exiting a notebook. Preserve existing customized presets. | On the Android tablet emulator and iPad simulator, choose different settings for multiple tools, switch between them, exit and reopen the notebook, open another notebook, and restart the app. Verify each tool retains its own selections and new strokes use them. Change a selection in the second notebook and verify the updated choice also applies in the first. Check customized presets remain intact and add regression coverage. [Verification](#rn-220-tool-settings) |

### Library & notebook management

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-266 | Done | Add Move to the folder long-press menu. Move a folder with all nested folders and notebooks into another folder or back to the top level. Builds on RN-104 and RN-225. | On the Android tablet emulator and iPad simulator, move populated and empty folders, check both parents, counts, selection and navigation, then reopen and verify notebook content and folder markers. Check cancellation, self and descendant targets, depth limits, portrait, landscape and Hebrew RTL. Add regression coverage. [Verification](#rn-266-moving-folders) |
| RN-248 | Done | Add Backup and restore below About in Settings. Preserve nested and empty folders, names, membership and editable content in one portable file. Let users export all notebooks as PDFs or as a `.rustnote` backup, and restore notebooks from a backup file. Build on RN-107 and RN-203; make the distinction between PDF export and an editable backup clear. | On the Android tablet emulator and iPad simulator, export a library with multiple paged and canvas notebooks in both formats and verify every notebook and its content is included. Restore the backup across platforms and verify editable content, page order and existing notebooks are preserved. Check empty libraries, cancellation, invalid or incomplete backups, interrupted operations, and insufficient space without losing existing data; add regression coverage. |
| RN-215 | Done | Delete notebooks and folders from the library. Add Delete to the notebook and folder menus with a confirmation that names what will be removed. Deleting a folder asks whether to move its notebooks and subfolders to the parent folder, or to Unfiled at the top level, or to delete them with it. Notebook deletion already exists in Rust storage and the bridge from RN-103; folder deletion needs a Rust command and a typed bridge call. | On the Android tablet emulator and iPad simulator, delete a notebook, an empty folder, and a nested folder with each content option. Verify the confirmation and cancel, updated folder counts, search, Recent and Favorites, and that deleted items stay gone after restart while other notebooks reopen unchanged. Check that a failed or interrupted delete keeps the last good library, and test portrait, landscape and Hebrew RTL. [Verification](#rn-215-library-deletion) |
| RN-261 | Done | Show a folder's immediate child folders in the library content area when viewing that parent folder, alongside its notebooks. Let users open a child folder from that view. Build on RN-225 folder navigation. | On the Android tablet emulator and iPad simulator, open a parent containing notebooks and nested folders and verify its immediate child folders and notebooks appear. Open a child and return to its parent; check deeper nesting, empty folders, folder creation, rename and deletion, and reopening the app. Verify sidebar navigation, search and sorting remain usable in portrait, landscape and Hebrew RTL; add regression coverage. [Verification](#rn-261-child-folders-in-the-library). |
| RN-225 | Done | Show each folder's immediate subfolders one level beneath it, indented from the parent. Show counts for notes only and omit zero counts beside labels. Show each folder's label in its chosen color with its text to the right of the label. Replace the folder's three-dot button with an expand control on the right; open the existing folder menu by long-pressing the folder. Coordinate with RN-215 for folder menu actions. | On the Android tablet emulator and iPad simulator, expand and collapse folders with empty and populated immediate subfolders and verify indentation, one-level presentation, note-only counts and hidden zero counts. Check chosen label colors and text placement, long-press access to existing folder actions, and selection and navigation without a three-dot button. Verify updates after creating, moving and deleting items, reopening, portrait, landscape and Hebrew RTL. [Verification](#rn-225-folder-navigation) |
| RN-226 | Done | Use the same Rust Note task on Android for launcher starts and PDFs opened from another app. Preserve the existing import and annotation workflow. | Cold and warm opens, repeated delivery, launcher and Recents navigation, Back, and annotation persistence passed on the Android tablet emulator. Native Open In, app switching, and Back passed on the iPad simulator. [Verification](#rn-226-external-pdf-opening) |
| RN-103 | Done | Stable notebook IDs and local multi-notebook storage, with an automatic upgrade from the original v1 directory. | Rust tests cover create, open, rename, delete, and migration failure/retry. The Android tablet emulator ran the isolated integration suite and an in-place upgrade with identical canvas pixels before and after. The iPad simulator build passed. |
| RN-104 | Done | Add page IDs, create and navigate pages, then build the tablet library with nested folders, notebook search and sorting, and local settings. Depends on RN-103. | Create and navigate books and pages through Flutter. Verify folder membership, page order, and preferences after restart. Exercise the library in portrait, landscape, and Hebrew RTL, with left- and right-handed access to editor tools. [Verification](#rn-104-verification) |
| RN-203 | Done | Export a single page or a full notebook to PDF from Rust. Preserve page order, dimensions, paper templates, vector ink and shapes, color, and opacity. | Both export scopes and native sharing passed on the Android tablet emulator and iPad simulator. Poppler and PDFKit verified the reference output. [Verification](#rn-203-pdf-export) |
| RN-211 | Done | Import PDF and PowerPoint (`.pptx`) files into a notebook, turning document pages or slides into notebook pages that can be annotated. Open PDF and PPTX files from other apps as new notebooks. Choose any set of pages for PDF, Note, JPG and PNG sharing. | On the Android tablet emulator and iPad simulator, open multi-page PDFs and presentations from other apps and verify page order, appearance, annotation alignment, reopening offline, backup and restore, and PDF export. Check cancellation and unsupported or damaged files without losing existing notebook data. [Test results](#rn-211-document-import-and-page-range) |

### Design & accessibility

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-250 | Done | Use the notebook tools' custom color picker for custom colors elsewhere in the app, including Settings → Note editor → Template → `+`, so custom color selection has a consistent style and interaction. Keep separate custom color presets for Template and Typing after switching colors and restarting. Long-press a custom swatch to delete it. Apply the default template pattern and background to new infinite canvases. | Verify built-in colors stay available and deleting the selected custom preset restores the default paper or text color. Verify new canvases retain their dimensions and saved paper after reopening. On the Android tablet emulator and iPad simulator, compare the template custom color picker with the pen picker and verify selection, applying and cancellation, persistence and existing color presets. Check light and dark themes, portrait, landscape and Hebrew RTL. [Host verification](#rn-250-custom-colors-and-canvas-templates) |
| RN-217 | Done | Review the app's color palette across all themes. Use a subtle, minimalist visual style inspired by OpenAI and Apple, with black, white and gray tones, while keeping controls, text, icons and selected states distinguishable. | On the Android tablet emulator and iPad simulator, inspect all themes and verify readable text, visible controls and clear selected states throughout the library, settings and editor. Check color presets and custom ink against the relevant backgrounds in portrait, landscape and Hebrew RTL. [Verification](#rn-217-monochrome-palette) |
| RN-210 | Done | Polish editor animations and motion for zooming, panning, continuous page navigation, and opening and closing tool menus. Coordinate with RN-202, RN-206, and RN-209 as those interactions are built. | On the Android tablet emulator and iPad simulator, check smooth, responsive zoom and movement across pages and the infinite canvas, and smooth tool-menu transitions. Verify ink stays aligned, gestures remain responsive, and reduced-motion settings are respected. Compare frame timings with the Phase 1 baseline on representative dense notes. [Verification](#rn-210-editor-motion) |
| RN-212 | Done | Polish the notebook editor: let users increase or decrease each tool's three default width presets; add color presets through the existing palette `+` button and a color picker, and let users long-press a color to open a delete menu styled like the image and camera `+` menu. Remove the red eraser trail. Add a box selection option alongside freehand lasso in a tool options menu like the pen's. Make all laser pointer marks stay visible and disappear together. | On the Android tablet emulator and iPad simulator, customize and use each width preset, add and delete color presets, and verify the menus in portrait, landscape, and Hebrew RTL. Check erasing without a red trail in both eraser modes, freehand and box selection with existing selection actions, and multiple laser marks disappearing together. Verify affected editor workflows, including undo, reopening, and export where relevant, and record test evidence. [Verification](#rn-212-editor-presets-and-selection) |
| RN-216 | Done | Redesign Settings with a left-side menu for Appearance, Note editor (Template and Note title under Document defaults, then Typing, Handwriting & drawing and Gestures under More options, with automatic saving), About, and Recently deleted. Selecting a subject shows its related settings or content alongside the menu. Use the subtle, minimalist visual style described in RN-217. Remove the Writing hand selector while preserving saved page control positions. Connect Recently deleted to the library deletion workflow. Coordinate with RN-215 for deleted items and their recovery or permanent removal. | On the Android tablet emulator and iPad simulator, switch between all menu subjects and verify each shows its related content, change and restore editor and appearance preferences after restart, and check Recently deleted, including recovery and permanent deletion where supported. Verify the RN-217 visual style and existing settings and deletion flows in portrait, landscape and Hebrew RTL. [Verification](#rn-216-settings-and-notebook-recovery) |
| RN-228 | Done | Make the library's `+` button for creating a new note bigger and more circular. Tapping it opens two buttons above it, one for a notebook and one for an infinite canvas, following the user's reference photo. Both actions open the new document directly with the configured title, date and time. | On the Android tablet emulator and iPad simulator, check the larger circular button reveals both actions above it and each opens the correct notebook type without a title dialog. Verify dismissal and usability in portrait, landscape and Hebrew RTL, and compare the layout with the reference photo. Host checks and both local integration suites passed on the Android 15 tablet emulator and iPad Air 11-inch (M4) iOS 27 simulator. Landscape checks cover action order, direct canvas entry, dated titles and reopening. Paged creation covers folder placement, saved titles and paper defaults. Hebrew portrait checks cover right alignment, dismissal via the plus and opening a canvas with the custom title. The resize test verifies the revised 64-pixel circle, 58-pixel actions and 10-pixel gaps. Compared the original button stack with the reference photo before reducing its size. |
| RN-249 | Done | Use the shared dialog surface and fade for library rename and deletion dialogs and for non-tool editor dialogs including Pages, Templates, text entry, page actions and sharing. Keep dedicated tool panels for colors, widths and line styles. Restore rounded two-column stroke samples and put one 1–100% opacity slider below the highlighter styles in place of its three buttons. Supersedes the RN-237 button layout. | On the Android tablet emulator and iPad simulator, check actions, confirmation, cancellation and accessibility in light and dark themes, reduced motion, portrait, landscape and Hebrew RTL. Check the four styles, palette, slider, existing opacity preferences, tool switching, reopening, stroke alpha and PDF export. [Verification](#rn-249-editor-dialogs-and-line-styles) |
| RN-259 | Done | Hide the page management button in canvas mode and automatically close the resulting gap in the toolbar. Keep the button available in page-based notebooks. | On the Android tablet emulator and iPad simulator, open canvas and paged notebooks and verify the button is absent only in canvas mode, remaining actions reflow without empty space, and page management still works in paged notebooks. Check portrait, landscape, Hebrew RTL and available toolbar orientations; add regression coverage. [Verification](#rn-259-canvas-toolbar) |
| RN-260 | Done | [Redesign the editor toolbar icons](#rn-260-toolbar-icons) to match the supplied artwork. | Compare all nine icons in both states on the Android tablet emulator and iPad simulator. Verify ink changes, contrast, tool selection, preset access and photo insertion in portrait and landscape. |

### Performance

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-243 | Done | Reduce lag when dragging and flicking through densely handwritten continuous pages, including transitions to blank sheets at fit width and after zooming. Builds on RN-204 and RN-213. | Compare UI and raster frame p95 and missed frames before and after with the same dense and blank pages on the Android tablet emulator and iPad simulator. Record workload, OS and build mode. Verify ink stays sharp and aligned through reversals, pinch, edits and page crossings, with unchanged momentum and bounded memory. [Verification](#rn-243-dense-handwriting-scrolling) |
| RN-204 | Done | Improve large-notebook performance, stylus integration, backup, and recovery based on emulator and simulator traces and any optional hardware findings. | Compare against Phase 1 timing and memory baselines. Verify a portable backup restores editable data across both simulated platforms. [Performance and recovery](#rn-204-performance-and-recovery) · [Stylus controls](#rn-204-stylus-controls) |

### Stability & data integrity

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-107 | Done | Harden storage and add a portable notebook format. Compare JSON, compressed JSON, and a binary candidate with representative notes. Measure replay before choosing checkpoints or segmentation. | Validate lossless round trips, v1 migration, rejection of malformed data, disk-full recovery, interrupted writes, and restore from a preserved copy. [Verification](#rn-107-verification) |
| RN-108 | Done | Complete the MVP quality pass on the Android tablet emulator and iPad simulator using the RN-102 baselines. | Run both integration suites. Smoke-test simulated drawing, tool changes, zoom and pan, orientation, Hebrew RTL, offline relaunch, and backup export and restore through the system file dialogs. Investigate visible lag, dropped simulated input, and save or restore regressions before opening Phase 2. [Verification](#rn-108-verification) |
| RN-219 | Done | Investigate and fix the loss of handwriting quality in exported PDFs. The reported example shows handwriting that looks less smooth and clear after export than it does in the notebook, including annotations on a document. Preserve the appearance of the original ink. | On the Android tablet emulator and iPad simulator, compare handwriting in the notebook with the exported PDF at equivalent scale, including fine strokes and annotations over an imported PDF. Check smoothness, stroke shape, width, color and placement at normal and enlarged zoom in PDF viewers. Verify current-page, selected-page and full-notebook exports, and preserve existing vector ink, page order and mixed-media content. Add a regression test that catches the identified cause and record comparison evidence. [Verification](#rn-219-pdf-handwriting-quality) |
| RN-221 | Done | Prevent imported PDF pages from being selected and transformed as editable objects. When a PDF is opened as a notebook, tapping or using the lasso on a page must not select, resize or rotate its PDF content. Keep annotations and intentionally inserted images and shapes editable. | On the Android tablet emulator and iPad simulator, open a multi-page PDF as a notebook and tap or use both lasso modes on its pages. Verify the PDF content is never selected and has no resize or rotation controls, including after reopening. Add ink, an image and a shape over a page and verify they remain selectable and transformable without changing the PDF content. Check page order and appearance after export and add regression coverage. [Verification](#rn-221-imported-page-selection) |
| RN-222 | Done | Rework undo and redo into one chronological history for the whole notebook instead of separate page histories. Prevent undo from removing an imported PDF's source pages and leaving blank pages; annotations and other user edits remain undoable. Preserve existing notebook content and supported history when opening older notebooks. | On the Android tablet emulator and iPad simulator, import a multi-page PDF and verify undo cannot remove its source pages, including after reopening. Make alternating edits on different pages and undo and redo them in notebook-wide chronological order from another page; check the affected pages, thumbnails and toolbar state. Verify a new edit clears redo across the notebook, and test annotations, inserted images, page and notebook templates, reopening, backup and restore, and PDF export. Open existing notebooks with page-local histories without losing content; add regression coverage for history persistence and failed writes. [Verification](#rn-222-notebook-wide-history) |
| RN-223 | Done | Improve the quality of notebook previews in the library grid and page previews in the page grid. When opening a PDF as a notebook, preserve each source page's original size and proportions rather than stretching its content to fit notebook pages, including documents with different page sizes and orientations. | On the Android tablet emulator and iPad simulator, compare grid previews with their notebook pages for sharpness, proportions and faithful rendering of handwriting, text, images and PDF content; verify previews refresh after edits and reopening in portrait and landscape. Import a PDF with different page sizes and orientations and verify each page's dimensions, orientation and content proportions without stretching, including after annotations, reopening, backup and restore, and PDF export. Check existing notebooks remain intact and add regression coverage. [Verification](#rn-223-grid-previews-and-pdf-page-sizes) |
| RN-244 | Done | Investigate and fix intermittent reopen failures when no editor is visible. The reported error is `Could not load notebook: AnyhowException(The notebook is already open for editing.)` Returning from another app after sharing a PDF is a suspected trigger. Builds on RN-203. | On Android and iPad, edit a notebook, share it as a PDF, switch apps, return, close the editor and immediately reopen the same notebook. Repeat with sharing cancelled and with ordinary app switching. Verify edits persist, editing resumes without restarting, and a genuine second writer remains blocked. See [host regression results](#rn-244-notebook-reopening). |

### CI/CD & distribution

| ID | Status | Work | Acceptance |
| --- | --- | --- | --- |
| RN-245 | Done | Add app updates under Settings → About with a persistent **Check for new version automatically** toggle and **Check for update** button. Compare the installed version with the latest stable GitHub release. On iPad, hand off to SideStore. On Android, download the signed APK after confirmation and open the Android installer. Depends on RN-229 and RN-230. | Verify manual and automatic checks, persistence, offline launch, current and newer versions, and English and Hebrew layouts. On Android, verify download progress and failures, install permission, cancellation, rejection of incompatible packages, and an in-place update with existing notebooks. On a physical iPad, verify SideStore handoff, a fallback when unavailable, and notebook preservation after updating. [Verification](#rn-245-app-updates) |
| RN-229 | Done | Automate release packaging for each approved app merge to `main`: build a signed Android APK and an unsigned iPad IPA from the final tagged commit and attach both files as assets to every corresponding GitHub release. Keep Android signing credentials in GitHub and document package distribution and iPad signing before installation. Preserve the existing policy that documentation-only and other non-app merges do not create tags or releases. | Exercise the workflow on a tagged app release and verify both artifacts are attached to the matching GitHub release and contain the tagged app version and build. Verify that the Android signature is valid and stable across updates, the IPA builds without Apple credentials, and missing or invalid Android credentials block publication. Check reruns do not overwrite existing tags or release assets unexpectedly, and non-app merges do not publish releases. [Verification](#rn-229-release-packages) |
| RN-230 | Done | Prepare and publish Rust Note's own SideStore source, with an app listing and release IPA linked to the artifacts produced by RN-229. Automate source metadata updates for each app release and document how to add the source, install and update Rust Note. Depends on RN-229. | Validate the publicly accessible source against the SideStore source format and check its app metadata, version, minimum OS, download URL and IPA size against the release artifact. Add the source in SideStore on an iPad, install and update the app using the user's own signing identity, and verify existing notebook data remains available. Document signing, refresh and device requirements and record the device and results. A free Apple account remains sufficient for the SideStore installation path. [Verification](#rn-230-sidestore-source) |
| RN-102 | Done | Verify test builds and collect repeatable baselines on the Android tablet emulator and iPad simulator. | Verify launch, app icon, offline relaunch, and both orientations. Record the simulated model, OS, and build mode, along with frame timings, stroke commit timing, and memory where supported. [App icon verification](#rn-102-app-icon-verification) · [Baseline](#simulated-performance-baseline) |
| RN-247 | Done | Run routine checks through [scripts/check.sh](../scripts/check.sh) and direct AI contributors to read full logs only for failed steps. | Verify concise output, local logs, nonzero failure status, focused host checks, pre-merge sequencing, backup transfers and benchmark summaries. [Verification](#rn-247-local-check-runner) |

</details>

## Task details and verification

<details>
<summary>Completed task details and verification</summary>

### RN-252 scribble to erase

- Host editor and settings tests passed for all three writing tools, queued strokes, ordinary writing, misses and disabling the gesture. Rust tests passed for preference migration, whole-stroke deletion, undo and redo after backup restore, and PDF output.
- A native host regression reproduced uneven sweeps being saved as ink. The revised recognizer passed short, uneven, diagonal and vertical sweeps across multiple strokes with undo, redo and a fresh page snapshot.
- A tight tangle with a long exit previously left all three strokes as ink. Host tests now verify erasure for that trace, moving loops, tight zigzags and a short final pass. A stylus widget test verifies the canvas clears after lift. A single handwritten O and advancing letter humps remain ink.
- A four-point scrawl previously stayed as ink. Host tests now verify a brief crossing, irregular curls and a small scrawl with lift drift over two existing strokes, including undo and redo. The writing surface test sends just three stylus moves before lift.
- Host tests replay approximate pen paths from both attempts in the December 28 screen recording at two scales. They check removal of five strokes, including gaps between arches, preservation of a nearby stroke and one-step undo.
- Rust formatting, Clippy, Dart formatting, Flutter analysis, the full Rust workspace suite and Flutter host suite passed. The user waived Android emulator and iPad simulator acceptance for this merge. The integration suite includes a right-to-left wave on a page and a zoomed canvas, history, reopening and switch persistence.

### RN-250 custom colors and canvas templates

Host checks passed for Rust formatting and Clippy, Flutter formatting and analysis, focused Rust canvas and creation tests, and the editor and settings widget tests. Template ran in light portrait English and Typing in dark landscape Hebrew RTL. Tests covered color controls, invalid and valid hex input, cancellation, reopening and presets. New canvases reopened at full size with the saved tint and pattern, restored from backup and returned to their initial pattern after undo.

The Template widget test retained a previously selected custom color and two new colors across preset changes without duplicates. A host Flutter test using the native Rust bridge reopened a temporary library and recovered both custom colors in order while white was selected. The Rust defaults test also verified that invalid RGB values are rejected. Template and Typing widget checks passed for dismissing the long-press menu, protecting built-in colors, removing an inactive swatch, restoring the default after deleting the selected swatch and removing the last custom color. A host Flutter check reopened the native library after saving two Typing colors and again after removing one. Template retained its own copy of the deleted color.

After integrating RN-255 from main, Rust formatting, Clippy, Dart formatting, Flutter analysis, the full Rust workspace tests and the Flutter host suite passed. The user requested merging with Android tablet emulator and iPad simulator checks deferred. Tablet acceptance for the picker, preset persistence and new canvas templates remains pending.

### RN-255 straight-line snapping

The reviewer approved the RN-255 test APK and authorized GitHub tablet testing for this change. The [first run](https://github.com/oshriagronov/rust-note/actions/runs/52286838361) passed Android and host checks. A new run superseded the iPad job after main advanced.

The [updated run](https://github.com/oshriagronov/rust-note/actions/runs/52289473806) checked 65abdf0 against main at f111dd8. All 54 Android 15 tablet tests and 163 Flutter host tests passed, along with formatting, analysis, Rust checks and workspace tests. Coverage includes angle thresholds in both directions, guide spacing, zoom, live adjustments, patterned strokes, Undo/Redo, reopening and PDF export. The reviewer authorized proceeding without an iPad result after the delay. The iPad job was still running at the merge decision.

### RN-248 library backup

The editor’s Share → Note action exports a single editable `.note` file. The library’s + → Import action handles PDF, PPTX and `.note` files and also accepts earlier single-notebook `.rustnote` files. The notebook menu omits export. Settings uses `.rustnote` for the whole library. Host tests checked the three creation actions after resizing and rejected a `.note` selection in Restore library. The Galaxy Tab S9 and iPad simulator opened two-page PDF and PPTX files through + → Import and imported an editable notebook through the same action. The picker was simulated, so native file filtering remains unverified. The host suites, isolated Galaxy Tab S9 debug suite and iPad Air simulator suite passed after this change. Both tablet suites verified the menu removal, shared filename, cancelled import, editable import beside a damaged original, paper, ink, undo and redo using simulated picker and share destinations.

Host coverage includes duplicate names, favorites, empty libraries and folders, deleted item exclusion, PDF members, picker cancellation, corruption of a later member, interrupted publication and a full 48 MiB test volume. Device acceptance uses the connected Galaxy Tab S9 in the isolated test package instead of the emulator, plus the iPad simulator.

The full premerge runner with `--backup` passed on the host, physical Galaxy Tab S9 (Android 17, debug and profile) and iPad Air 11-inch M4 simulator (iPadOS 27). Both platforms opened the Settings tab and exported a PDF ZIP and a single editable backup. Android → iPad and iPad → Android restores checked Hebrew names, nested folder color and emoji, canvas ink, two-page ink and paper, undo/redo, edits after reopening and existing content. Truncated input left the original library intact. Transfers used synthetic files through the bridge. Native document picker destinations and share sheets were not exercised.

### RN-258 opening clearance

The editor leaves 10 logical pixels below the collapsed writing toolbar. The sheet starts 68 logical pixels below the safe area’s top edge with one row and 122 with two. Infinite canvases open around the center of the available writing area. The inset belongs to the view and is independent of notebook storage.

At `8820fd5`, the local pre-merge runner passed formatting, Clippy, Flutter analysis, the Rust and Flutter host suites and the full integration suite on the isolated Android 15 emulator and the 11-inch iPad Air (M4) simulator running iPadOS 27.0. Widget tests write four logical pixels into the sheet with Top and Side in English and Hebrew at widths from 360 to 1194. View tests cover page jumps, scroll bounds, zoom, canvas reopening and rotation. Integration tests write below the toolbar on new pages and canvases, rotate to Hebrew portrait, and check saved ink, pinch, pan, scrolling and image placement.

All 54 integration tests passed on a physical Galaxy Tab S9 (SM-X710, Android 17) over USB using the isolated debug package. The tablet locked during the first run. The full rerun passed with the display awake. The suite uses simulated stylus events. Physical S Pen and Apple Pencil behavior was not measured.

### RN-257 compact toolbars

The writing row shrank from 468 × 52 to 432 × 48 logical pixels. Six notebook actions now occupy 288 × 48 at the top or 48 × 288 on the side, down from 292 × 52 or 52 × 292. At 800 logical pixels wide, paged notebooks can show Back, all nine writing controls and all six notebook actions in one row. The writing tools shift off center before wrapping. The laser shows two scrollable colors at once to leave room for both tail choices.

At [ed461f1](https://github.com/oshriagronov/rust-note/commit/ed461f1), the local pre-merge checks passed Rust formatting, Clippy, Dart formatting, Flutter analysis, both host suites and the full integration suite on the isolated Android 15 tablet emulator and iPad Air 11-inch (M4) simulator running iPadOS 27.0. Widget tests cover Side and Top in English and Hebrew across 360–1194 logical pixels, checking palette dimensions, 48 × 48 button targets, semantics tooltips, overlap and scrolling. Tablet tests check both top palettes together on pages and canvases in English landscape and Hebrew portrait. Existing regressions exercise tool selection, presets, menus, page actions, sharing and drawing. The automated checks sample combinations of actions and orientations. Physical stylus testing and manual screen-reader review remain unverified.

### RN-262 laser glow

The reviewer approved the RN-262 test APK. With permission to run tablet checks on GitHub for this change, [the acceptance run](https://github.com/oshriagronov/rust-note/actions/runs/52132173824) tested commit 7026290 against main at 2bad25f. All 54 Android 15 tablet tests and 155 Flutter host tests passed. Rust checks, workspace tests, Dart formatting and Flutter analysis passed. The tablet test checks for a blurred glow and a sharp core on each of two trails. Widget tests cover the dot, fade timing and cancellation.

The iPad simulator was still running after 16 minutes. The reviewer authorized proceeding without that result. Visual checks across all paper colors and widths and drawing performance were not independently measured.

### RN-256 notebook toolbar

Settings → Appearance → Note view → Notebook toolbar saves Side (default) or Top for the library. Top places notebook actions at the trailing end beside the centered writing tools. When space is limited, the writing tools move to a separate row below the actions.

Formatting, Clippy, Flutter analysis and both full host suites passed. Host tests cover saving the setting, reopening workspace preferences, rotating the editor in English and Hebrew, and reaching controls down to 360 logical pixels wide.

The isolated Android 15 tablet emulator and iPad Air 11-inch (M4) simulator passed the full integration suite. RN-256 selects Top in Appearance, restarts the app, checks paged and canvas actions in English landscape and Hebrew portrait, adds a page, opens it through Pages, and opens and cancels Share in both notebook types. Existing side toolbar, drawing and page management tests also passed.

### RN-240 stylus button verification

For two-button Xiaomi pens, identify the lower button while preserving the upper button's existing behavior. Compare hover and contact events on physical hardware before mapping the lower button to the existing stylus action. Verify that releasing the button restores the previous tool and its presets. Check that the S Pen shortcut still works.

On a Redmi Pad 2 Pro (25099RP13G, Android 16, HyperOS 3), the NVTCapacitivePen diagnostic showed no barrel mask. Short lower-button taps produced Page Down (93/109) during hover and contact, from vendor 34 and product 20099. The upper button sent Page Up (92/104). Holding the lower button can open Quick Notes. Use a short tap to toggle the eraser and another to restore the previous tool. The Samsung S Pen retains hold-to-erase and release-to-restore.

Local Flutter editor tests, formatting and analysis passed. A local Kotlin harness replayed the measured 102 ms and 149 ms taps and rejected unrelated keyboards, upper-button events, repeats, cancelled presses, focus loss and a two-second hold. These simulated inputs do not verify physical button delivery in Rust Note.

The contributor confirmed the [RN-240 preview](https://github.com/oshriagronov/rust-note/commit/5065ef0) worked on both physical tablets. Hardware tested included a Redmi Pad 2 Pro with a Redmi stylus (Android 16, HyperOS 3) and a Samsung Galaxy Tab S10 Lite with the standard S Pen (Android 16).

At [64618de](https://github.com/oshriagronov/rust-note/commit/64618de01e33ef5e3d4c7dd39e233dce4dea3462), the full local Flutter suite and [Linux Rust formatting, Clippy and workspace tests](https://github.com/oshriagronov/rust-note/actions/runs/52116787503/job/161152143970) passed. The contributor authorized GitHub Actions for these tablet checks. The [isolated Android 15 tablet emulator suite](https://github.com/oshriagronov/rust-note/actions/runs/52116787503/job/161152144339) and [iPad simulator suite](https://github.com/oshriagronov/rust-note/actions/runs/52116787503/job/161152144330) both passed.

### RN-254 shape controls

Tap a stroke with a finger to show only its blue control points. Drag a point to reshape the stroke. Tap outside the stroke to dismiss the points. Use the lasso to select the whole stroke or a group. Drag inside the frame to move it, use a corner to resize it or drag the rotation handle to turn it. Resizing preserves line width and pressure variation throughout the preview, saved notebook and PDF. Each drag adds one undo step.

Rust formatting, Clippy, Flutter formatting and analysis, and both full host suites passed. Host tests exercise control points on line endpoints, rectangles and squares, triangles, ellipses and circles, stars, hearts, arrows and custom strokes. The Rust reshape regression checks invalid edits, undo and redo, rotation, dashed and dotted patterns, reopening, PDF output and backup restoration.

The isolated Android 15 tablet emulator and iPad Air 11-inch simulator passed the integration suite. RN-254 drags a corrected rectangle corner on a page and an endpoint of a custom stroke on a zoomed infinite canvas. Both cases check the live preview, stationary opposite edge, undo, redo and reopening. Existing lasso tests passed for moving a short line and for transferring, resizing and rotating selections. The iPad restored the Android fixture and the Android profile build restored the iPad fixture. The Rust regression restored reshaped solid and patterned ink and compared exported PDF bytes.

The follow-up integration checks on both tablets leave control points hidden after stylus selection and a stylus tap. A finger tap on the selected outline or directly on unselected ink reveals them. Double-tapping a group preserves all selected elements for Cut. Host checks cover fixed-width previews, eraser hit testing, old transform journals, copy and paste, undo, redo, reopening and PDF line widths.

At `07383a6`, the full host, Android tablet emulator and iPad simulator suites passed. Page and zoomed canvas tests verified that direct finger taps and taps on a lasso-selected stroke switch to points alone. They check that the lasso border, corners, rotation handle and action menu stay hidden before, during and after a point drag. A widget test double-taps ink with Pen and Lasso active and dismisses points by tapping blank paper.

### RN-235 shape correction

Draw a five-point outline or crossing star, a heart, or an arrow in one stroke and hold for 500 ms. For arrows, draw the shaft to the tip, draw one wing, return to the tip and draw the other wing. The reverse drawing order also works.

Local Flutter formatting, analysis, shape recognition and editor tests passed. Coverage includes rotated and reversed traces, small marks, handwriting, existing shapes, lift drift and patterned stroke submission. A Flutter render confirmed separate dots and dashes on the retraced arrowhead.

At [c47a255](https://github.com/oshriagronov/rust-note/commit/c47a255d207c737f19970eb1ad23b203a6b3faed), the full local Flutter suite and [Linux Rust formatting, Clippy and workspace tests](https://github.com/oshriagronov/rust-note/actions/runs/51980197920/job/160714653577) passed. The contributor approved a one-time GitHub Actions run for the tablet checks. The [isolated Android 15 tablet suite](https://github.com/oshriagronov/rust-note/actions/runs/51980197920/job/160714653295) passed. GitHub could not allocate a Mac runner for the [first iPad attempt](https://github.com/oshriagronov/rust-note/actions/runs/51980197920/job/160714653502). The [iPad retry](https://github.com/oshriagronov/rust-note/actions/runs/51980197920/job/160721128288) was still running at the 30-minute cutoff including queue time. The contributor approved proceeding without an iPad result at that point. The new integration test compares dotted and dashed coverage for rectangles, arrows, crossing stars and hearts in the preview, after lift and after reopening. The contributor approved the ARM64 preview. No physical stylus measurements were recorded.

### RN-259 canvas toolbar

On infinite canvases, **Undo** follows **Paper template** directly. Paged notebooks show **Pages** and **Add page** when their respective actions are available.

After removing **Fit drawing** in [8b7d677](https://github.com/oshriagronov/rust-note/commit/8b7d6773ce882757c22989e2e706a7b6cee88be2), the local pre-merge checks passed. The Rust and Flutter host suites passed, including a left-side toolbar widget test with both page callbacks supplied. The Android 15 RustNoteTablet emulator and iPad Air 11-inch (M4) simulator on iPadOS 27 passed the debug integration suite. Both verified even button spacing in landscape and portrait, Hebrew RTL, automatic framing when reopening a canvas, and opening, reordering and deleting pages in paged notebooks.

### RN-260 toolbar icons

The [original toolbar preview](https://github.com/oshriagronov/rust-note/commit/b22d0a34450e3e39fea4e5cb019c7918494ca7cf) used RN-252 before that ID was assigned to scribble-to-erase on main.

- Draw matching outlines for pen, fountain pen, pencil, highlighter, eraser, laser, lasso, text and Add photo. Keep the existing tool order, tap targets, localized labels and menu behavior.
- Shade the selected writing tool with its current ink. Use a blue eraser, an orange Add button while its menu is open and outlined lasso and text symbols. Show a subtle selection tint and rounded underline for the current tool.
- Check light and dark themes, pale and dark inks, English and Hebrew layouts, disabled controls and repeated taps. Cover state changes with Flutter widget tests.
- Local Flutter editor and photo menu tests passed, including ink changes, the dark theme with right-to-left layout, stable button tints during writing and the Add photo menu.

At [c14cf90](https://github.com/oshriagronov/rust-note/commit/c14cf90fa3b242cccd90854e548bc31ab64c6c77), the toolbar uses RN-217 theme colors for outlines and lasso selection. Local Flutter formatting, analysis and the full serial widget and unit suite passed. The Windows Rust storage recovery test returned access denied. [Linux Rust formatting, Clippy and the full workspace suite](https://github.com/oshriagronov/rust-note/actions/runs/51953843604/job/160631840247) passed on the same revision.

With contributor approval, GitHub Actions ran the platform checks for this merge. The [first run after integrating RN-217](https://github.com/oshriagronov/rust-note/actions/runs/51953843604/job/160631839791) passed 49 tests and failed when the shapes test read the editor before it appeared. The test now waits for the canvas on open and reopen, without changing app code or assertions. The [full isolated Android 15 tablet suite](https://github.com/oshriagronov/rust-note/actions/runs/51955882718/job/160637993005) and [Linux Rust checks](https://github.com/oshriagronov/rust-note/actions/runs/51955882718/job/160637993173) passed at bf7402f. The [iPad simulator suite](https://github.com/oshriagronov/rust-note/actions/runs/51953843604/job/160631840044) passed on c14cf90 with identical app code. The contributor approved the earlier ARM64 preview. No physical-device measurements or exhaustive visual comparisons on either simulator were recorded.

### RN-217 monochrome palette

At `e61752b`, formatting, Clippy, Flutter analysis, both host suites and the debug integration suites passed on the isolated RustNoteTablet Android 15 emulator and iPad Air 11-inch (M4) simulator running iPadOS 27. Host tests checked neutral color channels and at least 4.5:1 contrast for the tested foreground and background pairs. Both tablet suites verified selection rings and unchanged black, white and custom purple swatches in light and dark themes.

Reviewed 12 renders per platform with System following light and dark brightness in English landscape (1200 × 800) and Hebrew RTL portrait (800 × 1200). Library navigation and creation, Settings selections, editor controls and custom ink remained distinct. The editor retained the original paper color with content matching off. Physical tablets were untested.

At `a647420`, host pixel tests verified a transparent selection interior, counterclockwise dashes, a stationary reduced-motion outline and contrasting rotation controls in both themes. Two earlier Android runs missed the cross-page drop during the two-second edge hold. After batching the dashes and accounting for delayed scroll ticks, the unchanged focused Android test and the full pre-merge checks passed on the host, Android 15 tablet emulator and iPadOS 27 simulator, including cross-page moves, resize and rotation. Physical devices were untested.

### RN-249 editor dialogs and line styles

At `9a6f8bd`, formatting, analysis, Clippy and the Rust and Flutter host suites passed. The isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator on iPadOS 27 passed the debug integration suite. The first Android run reported two outstanding semantics handles during a System UI timeout. A clean run passed all 46 tests. Coverage included text entry, page actions, templates, sharing and page ranges, color and width controls, stroke styles, highlighter changes, restart and PDF alpha values.

Host checks covered a previously customized 67% selection, changing style and retaining opacity after reopening. Additional tablet-size widget checks exercised light English landscape and dark Hebrew portrait, reduced motion, 1% and 100% endpoints, the slider's accessible value and its increase action. Physical devices, TalkBack and VoiceOver were untested.

The library follow-up uses the same dialog theme for folder, notebook and canvas rename and deletion, including permanent deletion. Host formatting, analysis and the focused folder and editor suites passed. Widget checks covered the rendered surface and outline, title submission and cancellation of folder and notebook deletion in English dark landscape and Hebrew light portrait. The final pre-merge run at `f5033cf` passed formatting, Clippy, Flutter analysis, both full host suites and both debug integration suites on the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27. This run included the library dialog changes.

### RN-245 app updates

Host verification covers stable-version selection, current-version handling, platform asset selection and rejection of an unexpected APK URL. Flutter analysis and six focused release and About tests passed. The Android arm64 debug APK built successfully and declares network access and package installation permissions. The live GitHub Latest endpoint returned the versioned APK and IPA in the expected format.

On the Android 15 tablet emulator, two debug APKs used the isolated `org.rustnote.rust_note.update_test` app ID and the same debug signing key. A local fixture served GitHub-style release metadata and the full 0.16.2 APK. The APK downloaded from About matched the fixture byte-for-byte. Android asked for install-source permission and opened its system update confirmation. Canceling left 0.16.1 installed and preserved the notebook. Retrying and confirming upgraded to 0.16.2, with the installation timestamp preserved. The notebook reopened with both pen strokes visible, and its manifest and stroke files matched their pre-update checksums. The isolated Android 15 tablet emulator suite and the iPad Air 11-inch simulator suite on iPadOS 27.0 each passed all 37 integration tests. A physical iPad SideStore handoff remains pending.

The project owner requested marking RN-245 done. The physical iPad SideStore handoff has not been verified in the recorded results.

### RN-247 local check runner

On v0.19.0, all nine local `premerge --backup` steps passed. Rust and Flutter formatting, analysis and host suites passed. RustNoteTablet (Android 15, debug, 616 s) exported a backup that the 11-inch iPad Air simulator (iPadOS 27, debug, 497 s) restored. Android profile (608 s) restored the iPad export. Both receivers confirmed a transferred restore. The runner kept passing logs local and printed one status line per step. A zero-match Rust filter failed as expected and stand-in commands verified failure propagation and rejection of a local restore.

`performance ink` printed two RN243 measurements per tablet. With 0 and 400 strokes respectively, Android profile reported 287 and 274 of 288 frames over 16 ms and iPad simulator debug reported 2 and 1. These runs verify summary extraction on simulated devices. [Runner commands](../CONTRIBUTING.md#local-check-runner)

### RN-102 app icon verification

The Android profile APK contains the Rust Note icon at all five densities. The unsigned iPad device build contains the icon in its asset catalog. RN-108 confirmed the icon in the Android emulator launcher and the iPad simulator App Library. The project owner also reported a successful optional Galaxy Tab S9 smoke test.

#### Simulated performance baseline

These runs used Flutter 3.50.2 on an Apple M2 with macOS 27.2.1. The `RustNoteTablet` ARM64 emulator ran Android 15 (API 35) with a 2560 × 1600 display. The iPad Air 11-inch (M4) simulator ran iPadOS 27.0. The [dense-page test](../CONTRIBUTING.md#required-emulator-and-simulator-checks) used the same 1200 × 800 Flutter view in each run. It timed 180 bridge commits for 64-sample strokes and then drew 24 simulated strokes on the 200-stroke page while sampling Flutter frame timings.

| Environment | Build mode | Frame samples | Build p95 (ms) | Bridge commit p95 (ms) | Process RSS (MiB) |
| --- | --- | ---: | ---: | ---: | ---: |
| Android tablet emulator | Debug | 103 | 21.9 | 23.5 | 469 |
| Android tablet emulator | Profile | 102 | 3.2 | 17.0 | 248 |
| iPad Air simulator | Debug | 103 | 14.3 | 9.7 | 496 |

Flutter reported a raster p95 of about 1 µs in the integration runner on both platforms. This reading is unsuitable for a raster baseline. These samples describe the simulated workload and vary with host load.

### RN-104 tablet library workspace

Use the supplied screenshot as an interaction reference. Keep Rust Note's own colors, typography, icons, and notebook previews.

1. **Library navigation.** Open the library as the main workspace. Put title search above the notebook gallery. Use a leading sidebar for library filters, the folder tree, and Settings. Keep it visible in landscape and open it from the library heading in portrait. Mirror navigation for Hebrew. Use a floating **+** in the bottom-right corner for **New notebook**. Return the reader to the same library location when leaving a notebook.
2. **Notebook organization.** Provide **All notebooks**, **Recent**, and **Favorites** views. Show notebooks without a folder in **All notebooks**. Support creating, renaming, and nesting folders, expanding and collapsing branches, and moving notebooks between folders or to Unfiled. Highlight a folder while viewing its notebooks. Show each folder’s initial in an outlined circle with its chosen color, alongside the notebook count. Persist folder membership locally and leave the migrated notebook without a folder so it appears in **All notebooks**.
3. **Notebook browsing.** Make a thumbnail grid the default, with a list view available for denser browsing. Show notebook titles above square, edge-to-edge paper previews derived from local pages. Put the last-modified date and a circular folder badge below the preview. Provide sorting by name, last modified, and date created, with ascending and descending order. Keep search and sorting available within folders.
4. **Settings.** Add a local settings screen for appearance, library view and sort defaults, editor handedness, and the finger-drawing preference. Restore saved preferences after relaunch.
5. **Test coverage.** Seed sample folders and notebooks with controlled titles and dates in the isolated test app. Cover creating a folder and subfolder, moving a notebook, searching and sorting, changing settings, and reopening after restart. Confirm the moved notebook still opens with its original pages and ink. Run the flow on the Android tablet emulator and iPad simulator.


#### RN-104 verification

- **Host.** Rust format, Clippy and 16 tests passed. Flutter format, analysis and three editor widget tests passed.
- **Android 15 tablet emulator.** The isolated test suite passed notebook creation, v1 migration, page order and ink, nested folders, notebook moves, search, sorting, saved preferences, portrait, landscape, Hebrew RTL and both handedness settings. After the library controls changed, all seven integration tests passed, including creating a notebook from the floating button, switching folder selection, and checking the button's position in Hebrew. The profile APK also passed a force-stop and relaunch that retained the first page's ink and the blank second page.
- **iPad.** The simulator build and unsigned device build both packaged the Rust library. The later [RN-107 integration run](#rn-107-verification) passed the library flow, including folder membership, reopening saved pages and ink, Hebrew RTL, both orientations, and both handedness settings on the iPad Air simulator.
- **Library layout refresh.** All seven isolated Android emulator tests passed, including square notebook previews, folder counts, circular folder badges below the paper after moving and reopening, and search placement in portrait and Hebrew RTL. The iPad simulator build passed.
- **Optional hardware smoke test.** The project owner reported that RN-104 worked on the Galaxy Tab S9 on 2026-12-05.

### RN-105 editor toolbar

Use the floating toolbar reference for its compact layout and quick presets. Use Rust Note's own icons, shapes, and colors.

1. **Writing tools.** Keep pen, highlighter, and eraser within easy stylus reach in a floating bar. Clearly show the active tool. Keep undo, redo, and page controls accessible and use an overflow menu for less frequent actions. Keep the tools centered in portrait and landscape, mirror the controls in Hebrew, and place page controls on the selected writing-hand side.
2. **Quick presets.** Tap an unselected tool to select it. Tap the selected pen, highlighter, or eraser to toggle its options. Pen and highlighter offer color and width presets plus a separate picker for variable, fixed, dashed, and dotted lines. The eraser offers width presets and whole-stroke or partial erasing. A new canvas contact closes the options. Finger drawing is configured in library Settings.
3. **Writing flow.** Keep the paper visible when a picker opens and return focus to the canvas when it closes. Verify that tool and preset changes apply to the next stroke, undo and redo update the canvas correctly, and saved strokes retain their appearance when reopened.

#### RN-105 verification

- **Host.** Rust format, Clippy, and 18 tests passed, including history replay, redo branching, and retry after an edit publication failure. Flutter format, analysis, and three editor widget tests passed.
- **Android 15 tablet emulator.** The isolated suite verified pen and highlighter presets, whole-stroke erasing, undo and redo, paper selection, and reopening with the saved ink and history. It also exercised editor access in portrait and landscape, Hebrew RTL, and both handedness settings.
- **iPad.** The unsigned simulator build passed and packaged the Rust library. The later [RN-107 integration run](#rn-107-verification) passed the editor presets, paper, and persistent history tests on the iPad Air simulator.

- **Tool options follow-up.** The Android 15 tablet emulator verified reopening tool options with a tap on the selected tool, opening the line-style picker separately, preserving dotted highlighter ink, and restoring partial erases through undo, redo, notebook reopen, and thumbnails. The iPad simulator build passed.

### RN-106 verification

- The paper fills the writing area on open. Floating controls sit above the page, with writing tools centered and navigation and history in separate groups.
- **Host.** Flutter format, analysis, and all three widget tests passed.
- **Android 15 tablet emulator.** The isolated suite verified single-tap tool selection, double-tap presets, two-finger zoom and pan, and the page-relative coordinates of saved strokes before and after navigation. With finger drawing enabled, a pinch canceled the initial finger preview without saving it. The suite also checked page controls in both orientations, Hebrew RTL, and both handedness settings. The floating layout was visually inspected on the emulator.
- **iPad.** The unsigned iPad simulator build passed. The later [RN-107 integration run](#rn-107-verification) verified that ink stays in page coordinates through pinch and pan on the iPad Air simulator.

### RN-107 verification

- **Storage and recovery.** Rust tests verified an editable round trip with multiple pages, exact samples, paper, partial erasing, moves and undo/redo. They verified an export from the original v1 fixture after migration, then restored it alongside the damaged original. Rejected inputs included truncated and concatenated gzip streams, a bad checksum, unknown versions, a path-like source ID, oversized records, invalid stroke IDs and invalid edit order. Abandoned staging directories stayed out of the library.
- **Disk full.** The disk-full regression filled a disposable 32 MiB HFS+ image on macOS. Actual `ENOSPC` failures during a stroke write, a paper change, an export and a restore preserved the previously committed ink, paper and backup. All four operations succeeded after space was freed.
- **App verification.** Rust format, Clippy and 24 default tests passed. Flutter format, analysis and three widget tests passed. All nine integration tests passed on the isolated Android 15 tablet emulator and iPad Air 11-inch M4 simulator. The backup integration test covered cancellation and restored the note with its ink, paper and pages beside a damaged original.
- **Native file dialogs and builds.** The Android emulator saved and reimported a three-page backup with 96 strokes using the system file dialogs. The iPad simulator saved a backup through Save to Files and restored it as a second notebook. The signed Android arm64 profile APK, iPad simulator build and unsigned iPad device build passed.

#### Format and replay measurements

Release builds ran on an Apple M2 with macOS 27.2.1. The synthetic notes use varied stroke lengths, pressure and angles, pen and highlighter styles, and edits on each page. Times below are medians of seven warm runs. Peak RSS measures a separate streaming decoder process for each format. The codec comparison decodes equivalent records to generic values and excludes filesystem publication and history validation. Local replay measures opening the journal and rebuilding edit history. [Reproduction commands](../CONTRIBUTING.md#checks-and-builds)

| Notebook | Encoding | Size (MiB) | Decode (ms) | Peak RSS (MiB) |
| --- | --- | ---: | ---: | ---: |
| Class notes, 3 pages and 96 strokes | Plain JSON Lines | 1.38 | 8.0 | 2.70 |
| | Gzip JSON Lines | 0.55 | 23.3 | 2.91 |
| | MessagePack | 0.80 | 5.8 | 2.27 |
| Dense notebook, 18 pages and 2,988 strokes | Plain JSON Lines | 93.87 | 491.3 | 3.17 |
| | Gzip JSON Lines | 37.34 | 858.7 | 3.25 |
| | MessagePack | 54.18 | 703.5 | 2.36 |

Gzip JSON Lines kept backups close to 40% of plain JSON size in both fixtures and can be inspected with standard gzip and JSON tools. The local journals remain plain JSON. Replay took 6.4 ms for the class notes and 520 ms for the dense notebook. Checkpoints and segmentation remain deferred until emulator and simulator measurements show where to improve reopen time.

### RN-108 verification

- **Host.** Rust format, Clippy, 24 default tests and the separate real `ENOSPC` test passed. Flutter format, analysis and three widget tests passed.
- **Integration.** Ten cases passed on the isolated Android 15 tablet emulator and iPadOS 27 simulator. The dense-page test checked that all 24 new strokes preserved their order and that the final stroke geometry survived reopening. The suite also covered tool and paper changes, zoom and pan, portrait and landscape layouts, Hebrew RTL, and backup recovery beside a damaged original.
- **Android profile follow-up.** The ten integration cases also passed in Android profile mode. The dense-page Flutter build p95 was 3.2 ms, and debug mode reported 21.9 to 37.9 ms across two runs. All strokes survived reopening in both modes. The integration harness uses simulated text entry to avoid native keyboard animations during dialog taps. A separate native Android check created a notebook through the real keyboard and Create button.
- **Offline relaunch.** Android had no active default network in airplane mode and reopened a saved three-page notebook after a force-stop. On iPad, an app-process test shim blocked IPv4 and IPv6 sockets, as verified with a socket probe. The simulator cold-launched and reopened the same imported notebook, with visible ink and page navigation in portrait and landscape.
- **System file dialogs.** The Android emulator saved and reimported a backup through its system dialogs. The iPad simulator imported an Android backup through Files and saved it back to local Files. Decoding both backups confirmed the same three pages, 96 strokes, and edit records after accounting for the new notebook ID.

### Continuous pages and canvas navigation

- In the paged experience, arrange pages in one continuous vertical surface. Adding a page appends it below the existing pages without replacing the current view with an empty screen. Users can scroll freely between pages without the floating page-switching controls in the corner. Render pages lazily for dense notebooks; preserve page order, page-relative ink, and current-page actions such as PDF export.
- Offer the infinite canvas as a distinct notebook experience so users can still choose continuous pages. Support panning and drawing in all directions, with practical bounds and zoom limits to keep navigation and performance manageable. Define the limits and the mapping to persistence, backup, and PDF export during implementation; preserve existing notebooks and their data.

### Shape correction and drawing tools

- Show ink immediately while drawing. When a supported shape is drawn and the pen remains down and still for a short hold, preview the corrected geometry in place; releasing commits it. A circle becomes a perfect circle. Avoid correcting normal handwriting or a stroke released before the hold, and make the correction undoable.
- The laser pointer supports both a red dot for pointing and temporary handwriting that disappears after a few seconds. These marks are presentation-only and do not modify the notebook.
- Order tools Pen, Fountain pen, Pencil, Highlighter. Use a broad angled nib for thin and thick curves and soft graphite grain for pencil. Both support pen colors, widths and variable, fixed, dashed and dotted lines.
- Style the notebook's dots menu to match the app, and provide a dedicated page-template option with plain, ruled, dots, grid, and denser grid choices. Preserve templates and ink when navigating and reopening.

### RN-201 lasso and contextual controls

- Give lasso a clearly marked toolbar mode. Show a live dashed outline while tracing, then highlight the selected elements and show a bounding box with resize and rotation handles.
- Use circular resize handles and a curved rotation arrow on a circular background. Double-tap inside the selection for Copy, Cut, and Delete. Tap outside the selection to dismiss it and keep Lasso active. After Copy or Cut, double-tap outside the selection to paste editable elements.
- Preview transforms on the canvas while dragging and commit each completed transform as one Rust editing command. Test partial overlaps, empty selections, and mixed elements. Verify that selection and handles stay aligned under zoom, undo restores the previous geometry, and reopening preserves the committed edits.

RN-205 replaces the original Shapes tool with a Pen hold gesture. The lasso selects both shapes and freehand ink. Drag inside the frame to move the selection, drag a corner to resize proportionally, and drag the curved arrow to rotate. Paste assigns new IDs and keeps the copied elements in order. Transforms, Cut, Delete, and Paste participate in persistent undo and redo.

The Flutter integration suite passed all 11 tests on both the Android 15 ARM64 tablet emulator and the iPad Air 11-inch (M4) simulator on iPadOS 27.0 in debug mode. It covered empty and mixed selections, moving ink, resizing at the opening scale, rotating after pinch zoom, clearing and deleting a selection, undo and redo, and reopening with the same bounds and IDs. The regular Android ARM64 debug build and unsigned iOS device build passed.

The tap-to-dismiss follow-up passed all 11 integration tests on the Android 15 ARM64 tablet emulator and iPad Pro 11-inch (M5) simulator on iPadOS 27.0. The lasso test verified that a tap inside keeps the selection, finger and stylus taps outside dismiss it, and the next trace selects again without switching tools.

The rotation arrow and clipboard follow-up passed all 11 integration tests on both simulated tablets. The lasso regression exercised stylus rotation, touch and stylus double-taps, Copy, Cut, Delete, and Paste with mixed ink and shapes. The Rust backup test also verified that a pasted group preserves its shape type, trimmed fragments, and grouped Undo after closing and restoring a notebook.

The lasso test verified circular backgrounds on all five handles and exercised resizing and rotation on the Android 15 tablet emulator and iPad Air 11-inch (M4) simulator.

Rust tests covered partial overlaps, page bounds, malformed transforms, erasing transformed outlines, immutable source records, transformed vector coordinates in the PDF, and restoring transformed shapes from a portable backup. Physical tablets and signed iPad installation were outside this verification.

### RN-202 mixed media and continuous pages

The toolbar adds text boxes with Hebrew and English bidirectional layout. The plus menu takes a picture or opens the gallery, then embeds the photo at the center of the visible page. A finger tap on text or a photo opens the lasso handles and actions while keeping the current writing tool active. Text and images share undo, redo, lasso transforms, backup, and display order with ink and shapes. The editor loads snapshots near the viewport, keeps the current sheet in place when appending pages, and uses the page browser for direct jumps.

The integration fixture opened a six-page notebook with 600 strokes, inserted Hebrew and English text and a PNG through the editor, exercised undo and redo, appended a blank page, and scrolled in portrait and landscape. It reopened the mixed page from local storage with the same order and bounds. It supplied the PNG via a picker test double. Rust tests also covered invalid inputs, grapheme-safe wrapping, lasso and erasing, and portable backup and restore.

Poppler and Apple PDFKit rendered the same image placement, transparency, and layering in the reference notebook. In each viewer, the first page of the notebook rendered identically to the standalone export of that page. The Hebrew and English glyphs were selectable, and PDFKit found Hebrew and English words by search. The viewers ordered some words and punctuation differently when extracting a full mixed-direction line.

All 12 Flutter integration tests passed in debug mode on the isolated Android 15 ARM64 tablet emulator and the iPad Air 11-inch (M4) simulator on iPadOS 27.0. The Rust suite, Flutter analysis and host tests, regular Android ARM64 debug build, and unsigned iPad device build passed. Physical tablets and signed iPad installation were outside this verification.

The updated photo flow was checked through the native iPad Photos picker and through automated camera, gallery, placement, and cancellation scenarios on both simulated platforms. The native Android camera attempt stalled the tablet emulator before capture completed.

The tap-selection update passed all 12 integration tests on the Android tablet emulator and iPad Air simulator. The mixed-media test taps both element types, moves, resizes, rotates, deletes, and restores the selected photo, moves the text independently, and scrolls from a touch that starts on the photo. The editor widget test checks overlapping and rotated hit areas and cancels selection when a second finger touches the page. The tablet suites also verify that Highlighter and Text stay active during tap selection and its editing actions. Host checks cover clearing or deleting a selection while Highlighter stays active, and writing over selected media with a stylus.

The outside-tap update passed all 12 integration tests on the Android tablet emulator and iPad Air simulator. An outside finger tap clears the selection while Lasso, Highlighter, or Text stays active. With Text active, the next tap opens the text dialog. The host editor test verifies that the dismissing tap leaves no ink and a drag still draws when finger drawing is enabled.

After merging RN-201 and RN-202, all 12 integration tests passed on the Android 15 tablet emulator and iPad Air M4 simulator. The merged suite verified the lasso clipboard and outside taps, then copied a rotated photo from a finger selection, pasted it through Lasso, and undid the paste. Rust tests also verified that pasted photos and text fit the destination page and survive backup and restore.

The unified selection passed all 12 integration tests on the Android tablet emulator and iPad Air simulator. Finger taps on photos and typed text use the lasso handles and double-tap Copy, Cut, and Delete menu. The tests verify deleting a photo while Highlighter stays active, deleting a lasso selection while Lasso stays active, and dismissing the selection while Text stays active. Flutter analysis and all five host tests passed.

Both eraser modes affect ink and shapes. The mixed-media regression sweeps over a photo and typed text with each mode and checks that both remain in place. The Rust regression also crosses ink and verifies that selection Delete can remove both media items and that Undo restores them after reopening. All 12 integration tests passed on both the Android tablet emulator and iPad Air simulator.

### RN-203 PDF export

The editor action rail has a page browser and a Share sheet. The browser shows scrollable thumbnails and opens the selected page. The PDF option exports the current page or the entire notebook. Rust writes each page's dimensions, paper template, and committed vector ink and shapes in notebook order. RN-202 extends export to selectable typed text and embedded images.

Poppler and Apple PDFKit agreed on the page order and dimensions of a three-page reference notebook and rendered the selected page identically to its counterpart within each viewer. The reference exercised grid, lined and blank paper, colored dashed ink, translucent highlighting over pen ink, a rotated shape, a partial erasure, and hidden ink. A separate three-page notebook with 720,000 samples exported as a 67.9 MiB PDF from 199.4 MiB of drawing commands.

All 11 Flutter integration tests passed in debug mode on the isolated Android 15 ARM64 tablet emulator and the iPad Air 11-inch (M4) simulator on iPadOS 27.0. Both native share sheets opened for the current page and entire notebook, and the staged files matched the reference PDFs byte for byte. Host Rust and Flutter checks, the Android ARM64 debug APK, the iPad simulator build, and the unsigned iPad device build passed. Physical tablets and signed iPad installation were outside this verification.

### RN-204 performance and recovery

The [RN-102 workload](#simulated-performance-baseline) uses 180 timed bridge commits and 24 new strokes over 200 saved strokes. The table compares Phase 1 with RN-204 on the same simulated tablet models and Flutter version. Each cell gives Phase 1 → RN-204. Integration runner raster times were again too small to be useful.

| Environment | Build p95 (ms) | Commit p95 (ms) | Process RSS (MiB) |
| --- | ---: | ---: | ---: |
| Android 15 tablet, debug | 21.9 → 17.5 | 23.5 → 17.4 | 469 → 476.2 |
| Android 15 tablet, profile | 3.2 → 1.2 | 17.0 → 25.2 | 248 → 248.9 |
| iPad Air M4, iPadOS 27, debug | 14.3 → 14.3 | 9.7 → 8.3 | 496 → 486.5 |

The debug runs recorded 103 frames each and the profile run recorded 102. Android profile commit p95 exceeded Phase 1 even with one emulator running. A concurrent run measured 30.3 ms. The timed commits go directly through the bridge before drawing begins. RN-204 leaves the per-stroke save path and file and directory syncs unchanged. These measurements do not establish why write time differed.

Flutter keeps the older part of a dense page in a separate repaint boundary and skips redundant toolbar updates while saves overlap. A widget test counted draw calls to verify that adding mark 201 left the first mark untouched, replacing geometry with the same ID repainted it and shrinking below the split restored the single layer. Simulated timings vary with host load and do not measure physical writing latency.

On the Mac, three fresh release processes per version restored the same 37.34 MiB backup with 18 pages and 2,988 strokes. Median peak RSS fell from 64.3 to 6.6 MiB after switching to page-by-page validation. Median restore time was 11.67 s before and 11.40 s after. Local replay on the dense fixture took 261 ms compared with 260.6 ms before the change and 520 ms in RN-107. The separate 256-point host benchmark measured 1.5 µs for geometry, 10.6 ms p95 local commit and 18.5 ms to reopen 200 strokes. The original host figures were 0.8 µs, 8.1 ms and 17.6 ms respectively.

The [portable fixture test](../CONTRIBUTING.md#required-emulator-and-simulator-checks) transferred actual gzip bytes between the Android emulator and iPad simulator in both directions. Each receiver rejected a truncated copy, imported the intact two-page notebook under a fresh ID, compared fountain ink geometry, undid and redid grid paper, added ink and reopened the result. The original note and the incoming archive remained unchanged. The test transfers bytes through the test runner and does not exercise system file dialogs.

On the host, a malformed final-page edit left no partially restored notebook. Retrying the intact file succeeded. A separate 32 MiB HFS+ volume ran out of space during writes, export and restore. The original ink, history and backup survived, and retries succeeded after freeing space.

All 16 integration cases passed in Android debug and profile builds and on the iPad simulator. The host passed 41 Flutter tests, 36 default Rust tests and the separate disk-full check.

### RN-204 stylus controls

Hold the S Pen side button or squeeze Apple Pencil Pro to erase with the current eraser mode and width. Release to restore the selected tool. When switching during a stroke, lift the tip and touch down again to start the new tool. On compatible Apple Pencils, double-tap toggles the eraser if selected in iPadOS settings.

Host tests covered release during a sweep, cancellation, finger input, double-tap, preserving a pencil preset and holding while Eraser was already selected. The isolated Android tablet emulator and iPad Air simulator received simulated barrel and squeeze messages respectively. Both kept the wide partial eraser active through tip lift, restored Highlighter on release, and verified the gap through undo, redo and reopening. Physical button delivery and iPad signing remain untested.

#### Settings research

- For a future **Stylus** section, separate continuous actions (hold to erase, hold to point, off) from discrete actions (toggle eraser, previous tool, undo, redo, open color presets). Keep the choices specific to the platform and gesture.
- Android exposes [primary and secondary stylus buttons](https://developer.android.com/reference/android/view/MotionEvent#BUTTON_STYLUS_PRIMARY). Samsung [Air Actions](https://developer.samsung.com/galaxy-spen-remote/air-actions.html) are a separate remote feature on supported hardware. Consider single and double clicks for page navigation after testing compatibility and conflicts with system shortcuts.
- Apple provides [squeeze phases on Pencil Pro](https://developer.apple.com/documentation/applepencil/handling-squeezes-from-apple-pencil) and [double-tap on compatible models](https://developer.apple.com/documentation/applepencil/handling-double-taps-from-apple-pencil). Offer a system preference option and respect disabled gestures and system shortcuts.

### RN-205 shape correction

Draw a line, rectangle, square, triangle, circle or ellipse with Pen and pause for half a second before lifting. Hold a Highlighter stroke to straighten a line. Corrections lock as soon as they appear and keep the stroke’s visible thickness, color and opacity through movement and lift. Variable pen strokes use a uniform outline based on average pressure along the path. The toolbar no longer has a Shapes menu. Uneven sides, small gaps and overshoots are allowed.

Host tests covered early release, jitter, movement, cancellation, an irregular stroke and retrying an ellipse after a failed save. Rough-shape tests run in both drawing directions and include a bowed rectangle, an overshot square, an unfinished triangle, a dented circle and a wavy line. Small loops, open arcs, retraced loops and handwriting examples stay freehand. The Android tablet emulator and iPad Air simulator verified a dented, partially open circle at 2× zoom, its circular preview before release, Undo and Redo, and matching PDF output after reopening. Both tablets also corrected a two-sample line, an overshot square, an unfinished triangle and a bowed highlighter line before lift, then reproduced the same PDF after restart. The mixed lasso test used a held rectangle with freehand ink. Rust tests verified triangle validation and closed outlines after reopening. Both simulated tablets verified that moving the tip after correction leaves the preview fixed, that a full-pressure Pen and Highlighter retain selected widths of 6 and 24 page units respectively, and that the translucent line survives reopening and PDF export. With simulated pressure of 20% and a Pen width of 6, both tablets measured 2.88 page units in the freehand preview, corrected outline, committed geometry and reopened notebook. Host tests covered changing pressure along the path, jitter during the hold and fixed-width ink. Physical stylus behavior remains untested.

### RN-206 infinite canvas

Enable **Infinite canvas** when creating a notebook. The 32,768 × 32,768 canvas starts at its center and supports panning in all directions and pinch zoom up to 8×. Panning stays close to the drawing and expands as you write. The minimum zoom is 50% or the scale needed to fit larger drawings, whichever is smaller. Reopening frames the saved content. The PDF contains one cropped page with grid-aligned padding and a maximum side of 14,400 points. A blank canvas exports a 768 × 1024 sheet.

All 15 integration tests passed on the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator on iPadOS 27.0. The canvas test drew at the center at 1× and 2× and at the moving pan limits in all four directions. It checked bounds after reopening, restored all six strokes from a portable backup, verified their coordinates and lengths, and exported the restored canvas to PDF.

Pinching pauses at the opening edge-to-edge page scale or 1× on the canvas. A 150 ms pause and an 18% pinch threshold make the stop noticeable. A small 100% badge fades in and out. Host gesture tests in both layouts checked intermediate opacity, the pause, continued zoom and one haptic request per stop. Both simulated tablets checked the badge when returning to page scale. The Android 15 emulator’s vibrator service recorded a completed 32 ms touch pulse from the isolated test app. The ARM64 profile APK includes the vibration permission. Physical Android vibration remains unverified. [iPad lacks built-in haptic feedback](https://developer.apple.com/documentation/corehaptics/preparing-your-app-to-play-haptics).

Host tests covered orientation changes, navigation limits after expanding and shrinking the drawing, fitting distant marks, manifest validation, restored grid and history, and PDF bounds after moving and hiding elements. Existing continuous-page and legacy notebook tests passed. Physical tablets and signing were not tested.

### RN-207 laser pointer

Tap the selected laser again to open its color, pointer size, and Tail or No Tail controls. The default is red with a fading tail. No Tail shows the dot only during contact. Presets stay separate from the pen for the current editor session.

Host Flutter tests verified the size and color of a blue pointer without a trail, independent pen settings, the red dot and halo during a stationary hold, the fading stroke and its removal three seconds after release, and cancellation when a second finger starts navigation. The laser follows the finger-drawing preference.

On the Android 15 tablet emulator and iPad Air 11-inch (M4) simulator running iPadOS 27.0, a simulated stylus drew over a notebook containing one saved stroke. The preview queue stayed empty, undo and redo availability stayed unchanged, and the page PDF matched its original bytes. Restoring the backup recovered only the original blue stroke. All 12 debug integration tests passed on each platform.

### RN-208 fountain pen and pencil

The angled fountain nib makes thin and broad strokes as writing direction changes. Pencil defaults to wide, translucent graphite. Tap either selected tool again to change its color, width or line style independently.

A rendering revision fixed gaps where overlapping fountain nib caps canceled the fill in one direction. Pencil now builds density with five layers of fine grain, with rounded ends and softer edges. Host pixel tests check solid ink in both drawing directions, texture through the pencil center and lower density at the edge.

Flutter host tests checked all four line styles with custom ink, broad and narrow diagonals, and repeatable grain in rendered pixels. Rust tests checked the vector nib and grain and identical PDF output after reopening. The revised lettering was inspected on a Flutter canvas and sample PDF strokes were checked in both Poppler and PDFKit. The apparent grain darkness varies with viewer and zoom.

On the Android tablet emulator and iPad Air simulator, the integration test drew with each new toolbar tool, exported and restored a backup, checked the brush order, undid and redid pencil, and reproduced the original page PDF byte for byte. All 14 integration tests passed on each platform. Physical stylus behavior remains untested.

### RN-209 paper and tool selection

The toolbar + menu inserts images from Files, Photos or Camera. All 48 host tests and 17 integration tests on each tablet target passed, including simulated image selection and cancellation on the Android emulator and iPad simulator.

Notebook options group backup separately from favorite, move and rename. The editor rail opens a Templates dialog with five large previews. The Current badge marks the original template. Cancel discards the selection and Save applies it to all current and future pages. Undo on the originating page restores the previous paper choices. Selected pens, pencil and highlighter use the chosen color on distinct parts of the icon and the underline. Lighter barrels, caps and tips distinguish the tools. The eraser has a pink tip, pale sleeve and gray underline. Lasso stays outlined. Text follows pen ink. Flutter host pixel tests check the accents, highlights, inactive outlines and underlines. The latest shading revision was verified on the host only.

Rust tests reopened all five templates and checked the exported PDF drawing commands. Poppler rendered the new dots and dense grid at the expected spacing. Flutter host tests checked paper pixels at two viewport offsets and tool fill and underline pixels before and after switching tools. All 48 host tests passed, including a late page load after a template change. Rust tests also checked mixed-paper fallback, multi-page PDF output, a failed save, retry and backup restore.

All 17 integration tests passed on both the Android tablet emulator and iPad Air simulator, including Cancel, Save for all five templates, second-page previews, undo, reopen, redo, a newly appended page, both orientations and handedness settings, and dense grid selection in Hebrew RTL. The final contrasting rim around the underline was checked in a dark host preview, host tests, a repeat iPad suite and an Android debug build. Physical devices and signing were not tested.

The editor Share sheet offers PDF for the current page or notebook, Note for an editable archive of the entire notebook, and JPG or PNG for the current page or canvas drawing. Host tests covered the Hebrew canvas sheet, canvas crop, image placement and ink order. Rust tests checked JPEG colors and invalid input. The Android tablet emulator and iPad simulator each passed all 17 integration tests. With the native handoff mocked, the share test canceled without exporting, checked both PDF scopes, restored the shared Note into another library and decoded both image formats to check dimensions and ink color. Receiving apps and physical devices were not tested.

The Pages menu inserts a blank page or duplicate after the selected sheet, sets paper for that page, clears visible content with undo, and confirms deletion while protecting the last page. Both tablet suites used all five actions, dragged a thumbnail after a long press, reopened the notebook and verified the new order and page-specific paper. The PDF test exported the entire notebook without changing the default scope. Rust tests checked duplicate failure recovery, page identity, template precedence, clear and undo, PDF ordering and restore after reordering.

### RN-210 editor motion

Single-finger swipes glide across continuous pages and the infinite canvas. Pinch and drag stay under direct touch control. New contact interrupts motion before the editor maps input to paper. Tool presets fade and slide, and the photo and laser size popups use shorter transitions.

All 50 Flutter host tests, all 18 debug integration tests on each tablet and the Android profile suite passed. Host checks interrupted a glide with a stylus and checked preset opacity and hit testing during transitions. Both tablet suites toggled Flutter’s reduced-motion setting, checked swipe travel and menu durations, verified that closing presets reject taps, centered the canvas artwork, preserved page-relative ink through pinch and pan and scrolled dense pages in both orientations. Android debug and unsigned iOS debug builds passed. Physical devices and signing were not tested.

The [Phase 1 workload](#simulated-performance-baseline) measured Flutter frame build time during dense-page drawing. The Android 15 RustNoteTablet emulator recorded debug p95 of 15.7 ms over 103 frames against 21.9 ms in Phase 1. The iPad Air 11-inch (M4) simulator on iPadOS 27.0 recorded 14.8 ms over 105 frames against 14.3 ms. Earlier debug samples were 13.5 ms and 10.2 ms respectively. Android profile p95 was 2.6 ms over 102 frames against 3.2 ms in Phase 1. Host load varied during testing. These timings do not measure physical pen latency or menu animation frame rates.

The fast-scrolling follow-up lets multi-page notebooks zoom out to show about 1.8 page heights. Below 100%, a quick vertical flick can travel up to four additional screen heights. On both tablet targets, one flick advanced at least three pages in a 12-page notebook and the reverse flick returned to page one. Host tests checked both ends of the document in portrait and landscape. The single-page and infinite-canvas zoom limits are unchanged.

### RN-211 document import and page range

Opening a PDF or PPTX from another app creates a notebook with static page images in source order. The editor’s **+** menu offers only image files, the photo library and the camera. Host and tablet tests check that the document import action is absent and that image selection still works. **Share → Page range** starts with all pages selected. The selection survives format changes, and sharing is disabled when no pages are selected. PDF and editable Note each export one file. JPG and PNG send one image per selected page together.

The Flutter host suite passed 52 tests, including empty, all and nonconsecutive selections. Rust verified that a damaged second image leaves the original PDF unchanged after reopening, and that selected archives preserve notebook order. All 43 active Rust tests passed. The disposable full-volume test was skipped.

All 19 debug integration tests passed on both the Android 15 tablet emulator and iPad Air 11-inch (M4) simulator running iPadOS 27.0. The tests import a two-page PDF and two slides, check a red mark near the bottom-right corner and the slide colors, add text annotations, reopen from disk and restore three selected pages. The restored PDF matches the selection byte for byte. The tests also cover picker cancellation, a damaged PPTX, PDF page counts, editable Note restore and multi-image sharing. The file picker and outgoing share channel are simulated. Native PDF rendering and PPTX rendering run on the tablets. Physical styluses, system dialogs and receiving apps are unverified.

**Opening files from other apps.** Android 15 listed Rust Note for both VIEW and SEND with both MIME types. VIEW opened a one-page PDF from a cold start and a two-slide presentation while the editor was running. The iPadOS 27 simulator showed Rust Note in the native Open In menu for both formats. Choosing it opened the presentation first, then the PDF. Each notebook had the source name and exact page count. The original files remained intact. A Rust test verified that a bad trailing page published no notebook. All 20 integration tests passed on each tablet, including opening a second file while editing and returning to the first notebook. The Android run used host graphics after a glide assertion failed with software graphics. The Android profile APK passed signature and manifest checks. All 52 Flutter host tests and 44 active Rust tests passed. Physical devices and signed iPad installation remain untested.

**Opening speed.** Median times over three runs for a 12-page grid PDF and a 12-slide solid-color presentation fell from 3,871 to 2,405 ms and 4,278 to 2,911 ms respectively on the Android 15 tablet emulator (profile). The iPad Air simulator (debug) measured 566 to 535 ms and 1,780 to 1,195 ms. The small iPad PDF difference is within run-to-run variation. Timings start at a simulated incoming file notification with the library open and end when the editor mounts. They exclude app startup and external file provider delays. Rust tests cover writer lock retention, identical content after reopening and rejection of a truncated PNG with a readable header. All 45 active Rust tests, 52 Flutter host tests and 20 debug integration tests on each tablet passed. The Android profile APK passed archive and signature checks.

**Merge verification.** With RN-213 momentum scrolling included, Flutter analysis passed, along with 55 Flutter host tests, 45 active Rust tests and all 20 debug integration tests on each of the Android 15 tablet emulator and iPadOS 27 simulator.

### RN-212 editor presets and selection

A second tap on the active tool opens its options. Tap a selected width again or long-press a slot to open a dotted slider with a live value in tenths. Tap the selected color to edit it in place, even with all 64 slots filled. Choosing another preset’s color swaps the two slots. Only **+** adds a preset. Both actions let you browse recent colors and four palettes, mix an RGB color or sample the page. A long press opens **Delete color**. Both eraser modes show a zoom-scaled ring at the tip without leaving a trail. Each palette retains at least one color. The local workspace saves each tool’s presets independently. A second tap on the dashed square Lasso icon opens **Box** and **Free** below the toolbar divider. The active mode has a blue outline. Freehand selection remains the default.

Host checks passed for all 56 Flutter tests, static analysis, formatting, Rust Clippy and 45 Rust tests. The brush test checked all three custom widths and colors sent to the stroke queue for pen, fountain pen, pencil and highlighter. Rust rejected invalid palettes and widths without replacing the saved workspace. The disposable full-volume test was skipped.

All 21 debug integration tests passed on both the Android 15 tablet emulator and iPad Air 11-inch (M4) simulator running iPadOS 27.0. Tests adjusted and selected 18 width slots in landscape, added a color, restarted, verified pen presets and opened the width, color, delete and box menus in Hebrew portrait. Both eraser modes kept the preview empty. A reverse box drag selected one stroke for move, undo and reopening. Freehand mixed-element transforms still passed. Two laser paths remained together beyond the first path’s original timeout, then disappeared with unchanged history and PDF bytes. Physical styluses and signed installs were not tested.

The reference menu follow-up passed 58 host tests, formatting and analysis. Host tests checked simulated stylus hover, contact and cancellation, swiping color pages and opening the custom picker. Host renders verified the popover layout. All 21 debug integration tests passed again on each simulated tablet. The checks exercised the slider on all 18 slots, the ring during movement and after lift, the eyedropper without a new stroke, persistence and Hebrew portrait menus. Hardware hover remains unverified.

The custom color picker now shares the palette popover. Drag the hue strip and saturation/brightness field or enter a six-digit RGB hex value. A checkmark confirms the swatch and the back arrow returns to the palette. Whole strokes disappear on contact and partial gaps appear as the eraser moves. Lifting commits the sweep as one edit.

The follow-up passed all 60 host Flutter tests, formatting and analysis. Tests covered both color controls, invalid and pasted hex, painting before lift, cancelling a multi-stroke erase, and recovery after a failed write. A host render checked the reference color `#1724CB`. All 21 debug integration tests passed on the Android 15 tablet emulator and iPad Air 11-inch (M4) simulator running iPadOS 27.0, including Hebrew picker navigation and confirmation, whole and partial removal before lift, Undo, Redo and reopening. Physical stylus latency was not measured.

The square lasso icon and integrated mode menu passed 64 host tests and all 21 debug integration tests on each simulated tablet. A dark-mode host render checked the dashed glyphs and selection outline. Tablet tests covered switching modes in Hebrew portrait, moving a box selection and transforming freehand selections. Physical tablets were not tested.

All tool options now open inside the toolbar. Each color strip shows three swatches and scrolls horizontally. All 65 host tests passed, including adding 40 colors and scrolling without moving the other controls. A host render checked the dark pen palette. All 21 debug integration tests passed on the Android 15 tablet emulator and iPad Air 11-inch (M4) simulator running iPadOS 27.0, including scrolling to and deleting a saved color in Hebrew. Physical tablets were not tested.

The color editing fix passed all 65 host tests, including replacing a swatch at capacity and adding a custom color with **+**. All 21 tests passed on each tablet emulator or simulator, including sampling into an existing slot and verifying the full palette after restart.

#### RN-212 eraser performance

Android 15 ARM64 tablet emulator (RustNoteRN201Tablet), Flutter 3.50.2 profile mode, 1200 × 800 test view at device pixel ratio 1. The [eraser benchmark](../CONTRIBUTING.md#required-emulator-and-simulator-checks) used 200 strokes with 64 samples each and 345 controller events per mode. The baseline used the preview from `2979cee` with the same benchmark added. Both runs cancelled the sweeps before committing to keep the fixture identical.

| Mode | Input p95 before → after | Max input before → after | Samples above 8.33 ms before → after | Frame build p95 before → after |
| --- | --- | --- | --- | --- |
| Whole | 7.141 → 0.461 ms | 10.906 → 1.277 ms | 3 → 0 | 1.097 → 0.868 ms |
| Partial | 9.324 → 0.711 ms | 16.058 → 1.604 ms | 57 → 0 | 0.856 → 1.067 ms |

The controller now tests nearby centerlines and appends partial masks without intersecting or subtracting complex Flutter paths. It retains 12 bytes of packed geometry per rendered sample in addition to the paint path. Only touched groups repaint during movement. Frame build p95 increased slightly in partial mode. The integration runner reported 1 µs raster times, which are uninformative. This measures controller work separately from rendering and saving. Physical frame pacing, pen latency and refresh rates remain unverified.

All 63 host tests passed, including repaint isolation, pixel-level partial erasing, cancellation, fragment gaps and long canvas strokes. Flutter analysis and formatting passed. All 21 integration cases passed on Android 15 in debug and profile mode and on the iPad Air 11-inch (M4) simulator running iPadOS 27.0 in debug mode. The synthetic backup restored in both directions.

The hover ring now clears when the stylus leaves detection range. All 63 host tests and 21 debug integration tests on each tablet passed. Host input covered removal and stationary hover. Simulated hover-exit messages on Android and iPad cleared the ring while hovering and preserved it during contact. Physical S Pen range detection remains unverified.

### RN-213 momentum page flicking

On the Android tablet emulator and iPad simulator, a fast flick in a 12-page notebook advanced at least three pages at 100% zoom and again when zoomed out. A reverse flick returned to page one in each case. The same test checked reduced motion. Host tests covered gentle swipes, chained flicks, both document edges and interruption by touch or simulated stylus in English landscape and Hebrew RTL portrait.

### RN-214 pull to add a page

Merged into main in [PR #3](https://github.com/oshriagronov/rust-note/pull/3). The English landscape and Hebrew portrait pull-to-add integration cases passed in the debug suites on the Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27.

- All 81 Flutter host tests passed on Linux. They covered short and reversed pulls, one page per completed pull, flicks at the end, stylus, second-finger and canceled contacts, a failed save with retry, reduced motion, English landscape, Hebrew portrait, a one-page notebook, and an unchanged infinite canvas. Flutter analysis and formatting passed.
- The new integration cases passed in Flutter's host test shell with the Rust library in English landscape and Hebrew portrait. The added page reopened, survived backup and restore, exported to PDF and could be deleted.

### RN-266 moving folders

Long-press a sidebar folder and choose **Move folder**. Select a destination or **Top level**. Rust changes the parent ID in one validated workspace write. The picker hides the source subtree and expands the current path. The sidebar reveals the new parent after a successful move.

Host formatting, Clippy, Flutter analysis and both host suites passed. Focused Rust checks covered reopening with nested notebooks, favorites and emoji, failed moves leaving the workspace byte-for-byte intact, and the 32-level boundary for empty and populated folders. Widget tests covered the English landscape and Hebrew RTL portrait menus and destination picker.

The Android tablet emulator and iPad Air simulator moved a selected folder containing two notebooks to the top level and back. Tests checked the old and new branch controls, selection, notebook visibility, cancellation and reopening. Both initial runs hit five RN-246 assertions comparing color lists by identity. After switching those assertions to compare list contents, the full isolated Android suite passed (56 tests). The iPad simulator passed the seven affected gesture and library cases on rerun.

### RN-261 child folders in the library

The full Rust and Flutter host suites, formatting, Clippy and Flutter analysis passed. The library widget test in `app/test/notebook_open_test.dart` checks that immediate child badges appear above notebooks, deeper descendants stay hidden until opened, search matches folder names, and users can open an empty folder and return to its parent.

The user approved merging with Android tablet emulator and iPad simulator checks deferred. Device verification remains pending for folder creation, rename, deletion, reopening, sidebar navigation, search and sorting across orientations and Hebrew RTL.

### RN-225 folder navigation

Host widget tests in `app/test/library_sidebar_test.dart` passed in English and Hebrew. They cover directional indentation and control placement, chosen badge color, hidden zero counts, selection, expansion one level at a time, collapse and reopen, and the four long-press actions (Insert folder, Edit, Rename and Delete). Tests also check light and dark menu surfaces, group spacing and color preservation during rename. Host tests in `app/test/folder_dialogs_test.dart` cover switching between color and emoji markers without editing the name, keyboard insets, nested destinations and picker refresh after creation in English landscape and Hebrew portrait. Rust tests cover marker persistence and invalid writes. Popup tests check fixed bounds during the fade and immediate opening with reduced motion. All 60 active Rust tests and 92 Flutter host tests passed, along with formatting, Clippy and Flutter analysis. The optional full-volume test was skipped.

All 36 debug integration tests passed on both the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27. Both initially failed to reopen the same folder menu after canceling deletion. Opening on long-press release fixed the failure with the original tests unchanged. The suites covered folder creation, nested navigation, moving notebooks, updated counts after moves and deletion, saved color and membership after restart, landscape and Hebrew portrait. Physical devices and signing were untested.

### RN-215 library deletion

The folder menu confirms deletion by name. It can move immediate notebooks and subfolders to the parent or Unfiled, or remove the subtree and retain its notebooks in Settings under Recently deleted. Recovery returns those notebooks to the nearest surviving parent or Unfiled.

- Rust tests cover promoting folder contents, moving retained notebook metadata, preserving favorites and recent access, rejecting deletion while a notebook is open, and restarting on both sides of the folder deletion commit. All 59 active Rust tests and Clippy passed. The optional full-volume test was skipped. Flutter analysis and all 81 host tests passed.
- All 36 debug integration tests passed on the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27. The deletion cases covered named confirmation and cancel, moving notebooks and subfolders to the parent and to Unfiled, recursive deletion, updated counts, search, Recent and Favorites, and deleting an empty folder from the portrait drawer in Hebrew. After restarting the app widget, a retained notebook stayed out of the library and an unaffected legacy notebook reopened with its ink. The existing notebook recovery and permanent removal flows also passed. Physical tablets and signing were untested.

### RN-216 Settings and notebook recovery

Settings pairs a mirrored subject menu with Appearance, Note editor, About and Recently deleted. About links to the project repository on GitHub. Changes save automatically, with rollback and retry on failure. Handwriting & drawing includes separate line and shape detection switches, Smart Highlighter and canvas haptics. Appearance adds theme matching for live note content, screen wake and system bar visibility in the editor. The notebook menu now supports confirmed deletion. [RN-215 covers folder deletion and broader library checks](#rn-215-library-deletion).

- All 22 debug integration tests passed on both the isolated Android 15 tablet emulator and iPad Air 11-inch (M4) simulator running iOS 27. The suites covered switching subjects in English landscape and Hebrew portrait, cancelling deletion, reopening the library, recovering a notebook, cancelling and confirming permanent removal, and restoring dark appearance, library view, sorting, hold-to-shape correction and finger drawing after an app widget restart. Both suites opened all five editor sections, verified saved font size, bold and double-tap preferences, and created a notebook with its suggested title and ruled paper.
- All 71 Flutter host tests passed, including opening the About link through the system launcher, handling launch failure, and saving the drawing and appearance switches, line and shape detection independently, highlight snapping on a rendered text band, applying and releasing note view settings, autosave rollback and retry, removal of Writing hand in English and Hebrew while preserving the saved side, rapid Hebrew edits during a slow write, gesture choices and rejecting pinch movement. Host tablet previews covered light and dark settings and mirrored Hebrew navigation. Rust workspace tests passed (49 passed, one optional full-volume test ignored), including legacy ink recovery, favorite retention, conflicting IDs, damaged journals, interrupted purge cleanup, and a formatted Hebrew and English note with tinted landscape pages and identical PDF output after backup and restore. Formatting, Flutter analysis and Clippy passed. Physical tablets and signing were not tested.

### RN-218 Page thumbnail grid

Pages opens in a centered dialog like Templates, with Templates above Pages on the editor rail. Tap a thumbnail to open its page. Press and hold a thumbnail to drag the page itself. The grid animates into the proposed order as the thumbnail moves. Use **Select pages** to drag or delete multiple pages. A selected group follows the pointer as a stack and previews its pages together in their existing order. Releasing outside the grid restores the original layout without saving a move. The per-page menu keeps Add, Duplicate, Move, Set template, Clear and Delete. At least one page must remain.

- All 23 debug integration tests passed on the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27. The grid tests covered the dialog and toolbar layout, portrait and landscape view sizes, actual thumbnails during single and group drags, live rearrangement before release, canceled drops, mirrored Hebrew drop placement, confirmed deletion, the last-page safeguard and page order and content after reopening and export. Physical tablets and signing were not tested.
- All 71 Flutter host tests passed, including the intermediate animation position, unchanged saved order before release, and dragging a page across multiple rows with automatic scrolling. Flutter analysis and formatting passed.
- The initial storage implementation passed 50 Rust workspace tests and workspace Clippy, with the optional full-volume test skipped. The batch regression covered rejected selections, retained paper, page order, ink and history after reopen, PDF export and Note backup restore.

### RN-219 PDF handwriting quality

Core Graphics rendered the old uncolored pencil pattern nearly gray even for a saturated magenta stroke. Android's PDF renderer produced lighter, coarser grain in the baseline comparison. PDF export now stores the tint in colored patterns and filters coverage through shared alpha masks. It retains the editor's five vector outlines, opacity, seeded texture, and page-relative placement.

- The native comparison imports a three-page PDF and places a 0.7-point pen, pressure-sensitive pen, fountain pen, colored pencil, highlighter, and dotted pen over the source artwork. It compares the exported PDF with the editor's ink painter at equivalent scales of approximately 1.56 and 6.25 pixels per point. The check measures per-channel ink coverage and pixel differences to catch changes in color, stroke width, placement, and edge or grain rendering.
- The single-page export, nonconsecutive selection, and full export render the annotated page identically, with the original source artwork and page order intact. At enlarged zoom the colored pencil's strongest channel had 100.4% of the editor's ink coverage on the Android 15 tablet emulator and 100.5% on the iPad Air 11-inch (M4) simulator running iPadOS 27.
- The Rust regression checks tinted pattern cells and shared alpha masks, vector ink commands, grain alignment on a non-default page height, and identical export after reopening. It fails against the old exporter. All 26 debug integration tests passed on each tablet target using Android PdfRenderer and iPad Core Graphics. All 71 Flutter host tests, 51 Rust workspace tests, formatting, Flutter analysis, and Clippy passed. The optional full-volume test was skipped. Physical devices, third-party PDF viewer apps, and signing were outside this verification.

**Mac zoom follow-up.** Colored pencil tiles now carry interpolated image alpha directly. Constant-radius paths use round vector strokes, while pressure changes and dots retain their vector outlines. In macOS Core Graphics, 27 redraws per case of a 96-stroke synthetic page at 1.1–4.25 pixels per point reduced median draw time from 460 to 317 ms for pressure-sensitive pencil and from 508 to 64 ms for fixed-width pencil. These measurements cover rendering into a 1,200 × 900 viewport.

- The matched-scale comparison now covers fixed, pressure-sensitive, and dotted pencil in three colors alongside the existing annotations and export scopes. At enlarged zoom, the strongest color channel for each pencil style was within 2% of the editor's ink coverage on both tablet targets. The normal-zoom pixel tolerance for dotted pencil accounts for subpixel grain sampling observed with both exporters. Channel coverage and enlarged-zoom checks use the existing limits.
- The 26 Android integration cases passed. On iPad, the 25 other integration cases passed in the full run, and the expanded PDF comparison passed in a focused rerun after calibrating the normal-zoom dotted-pencil check. The 71 Flutter host tests, 51 Rust workspace tests, Flutter analysis, and Clippy passed.

**Fixed-width pen rendering.** PDF exports use the committed pen centerline with round caps and joins at its original diameter. A regression checks the centerline, transformed width, color, alpha and fallback for pressure changes. All 52 active Rust tests, Clippy, formatting and the focused native PDF comparison on the Android tablet emulator and iPad simulator passed.

On a five-page sample converted from an existing export, macOS Core Graphics rendered a 1.6-point pen crop at 1.64 pixels per point with normalized RMS error of 0.0101 versus 0.0131 before, relative to a downsampled 4× render of the original. Over 27 alternating draws per file across nine zoom levels, median redraw time fell from 1,705 to 35 ms in a 1,200 × 900 viewport. Tablet builds ran concurrently during part of this comparison. Viewer antialiasing and display density still affect individual pixels.

### RN-220 tool settings

Tool settings now follow the user across notebooks. Ink tools remember width slot, color and line style. Eraser remembers width and erase mode, laser remembers width, color and tail mode, and lasso remembers its selection mode. Customized presets stay in the workspace and preset edits save with their resulting selection.

- All 24 debug integration tests passed on the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27. The regression verifies independent settings when switching tools, reopening a notebook, and changing settings in a second notebook. It checks restored width, color and line pattern on new strokes and preserves customized presets. The existing import and Hebrew toolbar cases also cover changes in stacked notebook editors and reopening the saved width control in RTL.
- Separate process relaunch checks passed on both platforms. A fresh app process opened a different notebook and read the saved pen width, color and line style, customized swatch, and eraser width and mode from the workspace. Physical tablets and signing were not tested.
- All 71 Flutter host tests passed. Flutter analysis and Dart and Rust formatting checks passed.
- All 50 Rust workspace tests and Clippy passed. One optional full-volume test was skipped. The workspace regression covers a preset-only file, saving and reopening selections alongside existing presets, and preserving the last good file when a selection is invalid.

### RN-221 imported page selection

Imported source pages stay outside tap, freehand lasso and box selection. Ink, shapes and inserted photos on the page can still be selected and transformed. Existing imported notebooks use the same protection without a format conversion.

- The corrected RN-221 regression passed on the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27. The test imports two PDF pages, checks tap and both lasso modes, and verifies that ink, an inserted photo and a held shape resize and rotate together. After reopening, it checks the saved overlays and compares the original source rasters. It also rasterizes the exported PDF and checks the two source colors in page order. The other 24 debug integration tests passed on both platforms during the full-suite runs. Physical tablets and signed installs were untested.
- The Rust regression reopens an imported page, verifies that lasso selects its added photo, rejects direct selection commands for the source image and checks that clearing annotations reproduces the original PDF. All 51 Rust workspace tests, 71 Flutter host tests, Clippy, Flutter analysis and formatting checks passed. The optional full-volume test was skipped.

### RN-222 notebook-wide history

Undo and redo follow the notebook’s edit order across pages. The editor refreshes the affected page and its thumbnail while keeping the current viewport. Imported PDF source images stay visible, including when old undo records hid them. Legacy journals retain their per-page stack order, with ties resolved by stable page ID.

- All 30 debug integration tests passed on the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27. The history regression used the toolbar from a third page and checked chronological undo and redo, global button availability, refreshed thumbnails, both template scopes, and redo availability after a new edit and reopen.
- The PDF regression imported two pages, undid annotations from another sheet and checked that both originals survived. After reopening, it exhausted the overlay history, confirmed the source images still appeared, redid the overlay edits and checked the exported PDF. The final Android rerun covered both history cases and restored the iPad’s backup. The iPad also restored the Android backup.
- All 57 Rust workspace tests and 74 Flutter host tests passed. The separate full-volume regression passed on a 32 MiB HFS+ test image. Rust tests covered legacy journals, page reordering and deletion, selected-page and full backups, and recovery from failed edits. Clippy, Flutter analysis and formatting passed. Physical tablets and signed iPad installs were untested.

### RN-223 grid previews and PDF page sizes

All 29 debug integration tests passed on both the isolated Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27.

- Both grids returned all 200 saved marks in order. Portrait and landscape pixel checks covered tinted paper, outlined text, a transformed image and dense ink after an edit and grid remount.
- A three-page PDF kept its 300 × 450, cropped 600.5 × 900.25 and rotated 360 × 240 point sheets after annotation, reopening, backup, restore and export. Both native renderers measured the original 60-point square within three points on each axis. Imported source protection, PDF handwriting, page reordering and legacy notebook migration passed.
- All 73 Flutter host tests and 53 Rust tests passed, including a full-page photo over a fixed source, invalid dimensions and a notebook template set on a later page. Formatting, Flutter analysis and Clippy passed. The optional disk-full test, physical tablets and signing were untested.

#### RN-223 scrolling regression

The opt-in grid benchmark scrolls down and back through 32 notebooks and a 32-page document. Each preview combines a 1,200 × 1,600 scan with 175 variable-width strokes. Compared with commit `8034029`, the grids now defer work during fast flings, decode images at tile resolution and cache finished previews. The editor and grids retain all visible marks.

| Debug target | Grid | 95th-percentile frame span before | After |
| --- | --- | ---: | ---: |
| Android 15 tablet emulator | Library | 436.7 ms | 126.4 ms |
| Android 15 tablet emulator | Pages | 269.8 ms | 25.0 ms |
| iPad Air 11-inch (M4), iPadOS 27 simulator | Library | 81.9 ms | 22.0 ms |
| iPad Air 11-inch (M4), iPadOS 27 simulator | Pages | 58.4 ms | 25.3 ms |

These are individual debug runs on simulated devices. The Android library still showed long frames with dense covers. On the same Android emulator with Apple M2 host graphics, the optimized profile build measured 7.6 ms for the library and 10.9 ms for pages at the 95th percentile. All 29 debug integration tests passed on each tablet target. The host suites passed 54 Rust tests and 73 Flutter tests, including image fidelity, template undo and redo, and rejecting a damaged image when opening a notebook.

#### RN-223 Pages opening

The Android 15 tablet emulator and iPad Air simulator both showed all six page rasters on the first grid frame before the transition settled. The grid test then rotated to landscape and exercised selection, reordering and deletion. A host test delayed preview delivery, verified the first visible tile contained its image, reopened Pages without a second request and confirmed that editing invalidated the cached preview.

### RN-224 last viewed page

All 31 debug integration tests passed on the Android 15 tablet emulator and on the iPad Air 11-inch (M4) running the iPadOS 27 simulator. The RN-224 test used the page grid and scrolling to save different pages in two notebooks, checked the workspace record while an editor was backgrounded, and remounted the app to reload the workspace from disk. It verified that the saved page follows its ID after reordering and that deleting it opens the first remaining page. Coverage includes portrait and landscape, notebooks with no saved location, single-page notebooks and infinite canvases. The page grid, history, backup, document import and library settings regressions passed.

Flutter analysis, 74 Flutter host tests, and 57 Rust workspace tests passed. The optional disk-full check was skipped. Tablet verification used debug builds.

### RN-231 pen-only lasso

Flutter analysis and all 40 editor widget tests passed on the Mac. The isolated Android 15 tablet emulator and iPad Air 11-inch (M4) simulator running iPadOS 27 each passed 32 debug integration cases in the suite run and both focused lasso cases after correcting the landscape test's scroll distance. The focused tests used simulated stylus and touch events in portrait with finger drawing disabled and landscape with it enabled. They exercised both outline modes, tap dismissal, two-finger zoom and one-finger page scrolling. The existing regressions covered moving a selection by touch, resize and rotation, Copy, Cut, Paste, Delete, media taps, undo and redo, reopening, and fixed PDF pages. Physical stylus behavior and signed installs were untested.

### RN-232 cross-page lasso move

Trace a Free or Box selection with the pen, then drag inside the selection and release on another page. Hold near the top or bottom of the canvas to scroll while dragging. The selection follows the pointer and fits as a group when dropped near an edge. A canceled drag leaves the artwork on its source page. Undo or Redo applies the move to both pages.

The full pre-merge debug suites passed all 37 integration tests on the Android 15 tablet emulator and the iPad Air 11-inch (M4) simulator running iPadOS 27. The cross-page test exercised edge scrolling, cancellation, placement of mixed artwork on different-sized PDF-backed sheets, fixed PDF sources, single-step history, reopening, backup restore and PDF export. Flutter analysis, 97 Flutter host tests, Rust Clippy and 62 Rust workspace tests passed. The optional disk-full test, physical tablets and signed installations were untested.

### RN-226 external PDF opening

On Android, force-stop Rust Note, then open a sample PDF from another app. Use `adb shell dumpsys activity activities` to check that MainActivity is the root of its own task. Return through the launcher and Recents and verify the editor resumes on the imported notebook. Open a second PDF while the first notebook is open, then repeat the open and check that `adb shell dumpsys activity recents` still lists one Rust Note task. Use Back to return to the earlier editor and then to the library. Add ink to an imported page and reopen the notebook to verify that the source page and ink persist.

On iPad, use **Files → Open With → Rust Note** with Rust Note stopped and again with an imported notebook open. Switch back to Rust Note and verify the imported notebook is still open. Use the editor Back button to return to the earlier notebook.

The Android 15 tablet emulator used the same Rust Note task for a cold VIEW, a warm SEND and a repeated VIEW with both new-document and multiple-task flags. The sender stayed in its own task. Launcher and Recents resumed the annotated PDF. Back returned through the imported notebooks. The original page and ink persisted after force-stop and reopening.

On the iPad Air 11-inch (M4) simulator running iPadOS 27.0, a separate sender app used the system Open In menu to import one PDF into a stopped Rust Note and a second while the first was open. Both imports and app switching used the same Rust Note process. Back returned to the first imported editor.

All 30 isolated Android integration tests and all 30 iPad simulator integration tests passed. The Flutter analyzer and all 74 host tests passed.

### RN-229 release packages

The annotated-tag workflow builds the signed ARM64 APK and unsigned iPad IPA from the same commit. GitHub publication waits for both verified packages and matching uploaded digests. [Release setup and installation](../CONTRIBUTING.md#release-packages)

Host checks built two Android release APKs with the same disposable key, validated the package ID and `0.12.0+15` metadata, and rejected a mismatched certificate fingerprint. The local Android device packaging script also built and zip-tested its profile APK. Missing Android signing settings blocked the APK build. Local Git and mocked GitHub API fixtures verified rejection of lightweight, mismatched, off-main and documentation-only tags, recovery after an interrupted draft upload, and preservation of existing release assets.

Xcode 27.3 built and packaged `rust-note-ipados-unsigned.ipa` for `org.rustnote.rustNote` at `0.12.0+15`. The IPA passed ZIP validation. Its extracted app contained an ARM64 executable, and the host verified the absence of a code signature and embedded provisioning profile. The publication fixture verified the unsigned IPA filename and reuse of matching uploaded assets.

The final pre-merge run passed all 30 integration tests on each tablet target. Android used the API 35 tablet emulator and `scripts/test-android-device.sh` with the isolated package. iPad used the 11-inch iPad Air (M4) simulator on iPadOS 27.0. A separate host checkout built and ZIP-tested both `0.12.1+16` release candidates. The APK matched Rust Note's release certificate and the unsigned IPA was named `rust-note-v0.12.1.ipa`. Local fixtures verified the package-only app tag, rejection of a docs-only tag, and reuse of matching release assets on a retry.

The [first live release](https://github.com/oshriagronov/rust-note/releases/tag/v0.12.1) was built from merge commit `f45979e`. The [GitHub Actions run](https://github.com/oshriagronov/rust-note/actions/runs/50801538267) verified the APK fingerprint and built the IPA without Apple credentials. The first publish job stopped while the new draft was absent from the API listing. A rerun reused the successful builds and published both packages for the original tag. The publisher now retries draft discovery during the same job. A local fixture reproduced the delayed listing and verified publication and safe reruns.

Both downloaded release assets matched their GitHub SHA-256 digests. The ARM64 APK reported `0.12.1+16` and verified against the same release certificate as the local candidate. The ARM64 IPA reported `0.12.1+16` and contained neither a code signature nor a provisioning profile. Physical installation was outside this verification.

Release publication follow-up: concurrent tag builds queue their publication jobs, and published stable versions are ordered numerically rather than by publication time. Local regression fixtures ran the actual publisher and SideStore source generator with mocked GitHub and Git commands. Nine tests passed, covering initial publication, delayed older draft publication, numeric ordering, exclusion of other drafts and prereleases, idempotent reruns, preservation of existing assets, and failing the check when Latest points to the wrong tag or lacks a required asset. The GitHub Actions publication itself was not rerun; no new app version or release is needed for this maintenance change.

### RN-230 SideStore source

The [public SideStore source](https://github.com/oshriagronov/rust-note/releases/latest/download/sidestore.json) resolved to the published `v0.12.1` release during host verification. The host checked the JSON against SideStore's source fields, loaded its icon and downloaded the IPA. The IPA's bundle ID `org.rustnote.rustNote`, version `0.12.1+16`, minimum iPadOS `15.0`, camera and photo library descriptions, file size of 13,259,464 bytes and SHA-256 matched the listing. A fixture exercised generating a subsequent release source from an IPA and reusing its asset on a publication retry.

The project owner reported a successful SideStore test on a physical iPad and confirmed RN-230 acceptance. The [Rust Note iPad guide](install-ipad.md) covers adding the source and installing the app. It links to the official SideStore guide for setup.

### RN-236 laser trail duration

All 40 tests in `app/test/editor_test.dart` passed on a Windows host with Flutter 3.50.2 after incorporating `main` at `bbef798`. The laser tests covered holding the dot, fading two marks together after the last release, and canceling laser input with a second finger.

All 33 debug integration tests passed on both the [Android 15 tablet emulator](https://github.com/oshriagronov/rust-note/actions/runs/51142677094/job/157942263517) (2560 × 1600, 240 dpi) and the [iPad Air 11-inch (M4) simulator](https://github.com/oshriagronov/rust-note/actions/runs/51146156096/job/157954289920) (iPadOS 26.5) at `e77de6e`. The integration test checked that both marks appeared and cleared without changing ink, history or PDF output. The widget test used a controlled clock to verify the two-second lifetime after the last stroke.

The isolated Android ARM64 test APK built from `5869503` passed package and signature checks, and the contributor approved the test build.

### RN-243 dense handwriting scrolling

The Mac widget regression scrolls a 200-mark page by 40 and 30 logical pixels and reverses by 70. The original painter redrew ink on the first scroll. Both retained layers now move the requested distance without additional stroke draws. All 47 editor widget tests and focused Dart analysis passed. The first change still stuttered at page crossings in user testing.

The follow-up reuses a prepared ink image while crossing from a blank sheet to a 200-stroke sheet and back. A widget test verifies reuse across active-page changes, return to vectors at rest and invalidation on edit. All 54 focused Mac editor, canvas and page image tests and focused Dart analysis passed. User testing found smooth scrolling within a page and one or two remaining stutters across three pages.

The three-sheet regression initially observed only page 2 loading from page 1. After the fix, both remaining sheets load before scrolling. The test crosses three sheets with 200 marks each and reverses with the same images and no repeat loads. A separate check verifies prefetch triggers no editor-wide notification before activation. All 55 focused Mac tests and targeted Dart analysis passed. The reported case was a three-page stretch inside a longer notebook.

#### RN-243 long notebook verification

At page 128 of 256, the old window loaded only pages 127 and 129. It now prepares 126 and 130 as well, with immediate neighbors first. A regression crosses pages 128–130 and reverses without reloading those sheets. Mixed-height viewport tests check the visible sheets and bounded window at all 256 positions. All 57 focused Mac editor, viewport and page image checks passed, along with targeted Dart analysis.

The [scroll benchmark](../CONTRIBUTING.md) compares `e357a92` with the rolling five-sheet window. It sends 288 scroll updates, going from page 128 to 134 and back. Each 768 × 1,024 grid sheet has zero or 400 synthetic pen strokes of 32 points each. The editor constructs paths from in-memory snapshots. Frame timings can omit work between frames. The last column counts frames with build or raster time above 16.67 ms out of 288. It does not measure actual display drops.

| Tablet and build | Strokes | Build p95 ms, before → after | Raster p95 ms, before → after | Over budget, before → after |
| --- | ---: | ---: | ---: | ---: |
| Android 15 emulator, 2560 × 1600, Apple M2 host GPU, profile | 0 | 1.85 → 1.08 | 10.92 → 2.36 | 8 → 0 |
| Android 15 emulator, same configuration | 400 | 1.46 → 1.03 | 11.72 → 2.85 | 8 → 1 |
| iPad Air 11-inch M4 simulator, iPadOS 27.0, debug | 0 | 8.97 → 5.96 | 1.15 → 1.10 | 2 → 2 |
| iPad Air 11-inch M4 simulator, same configuration | 400 | 5.34 → 5.78 | 1.13 → 1.15 | 3 → 3 |

With the Android emulators stopped, a second iPad run reported 4 over-budget frames on blank sheets and 1 with handwriting (dense build/raster p95 4.66/1.24 ms). Blank-page timings also varied with host load. These individual runs cannot isolate the speedup from the cache change. On a separate Android 15 SwiftShader software renderer, 287 of 288 blank frames exceeded budget in both runs and dense frames went from 276 to 274. Physical tablet behavior, peak memory, real notebook I/O and visual acceptance during zoom and editing remain unverified.

#### RN-243 thumbnail work during page crossings

The follow-up recording showed 67–83 ms frame intervals near 0.86, 1.66, 2.96 and 3.51 seconds, about 400 ms after the corresponding page divider crossed the viewport center. That timing matches the Pages warmup delay. The previous benchmark omitted the thumbnail loader. A Mac regression reproduced a second request for the same pending thumbnail after scrolling away and back. Page activation now preserves thumbnail requests. Background preparation defers during navigation and a committed stylus stroke still refreshes the preview. All 60 focused editor, viewport, page image and thumbnail grid tests and targeted Dart analysis passed. The recording establishes timing correlation. Confirmation on a tablet with the original notebook is pending.

#### RN-243 merge verification

Flutter 3.50.2 formatting, analysis and all 97 host tests passed. Rust 1.99.1 formatting, Clippy, 60 active tests and both benchmarks passed. The disposable full-volume test remained ignored. The Android 15 tablet emulator (2560 × 1600, host GPU) passed the isolated debug and profile suites. The iPad Air 11-inch M4 simulator (iPadOS 27.0) passed the debug suite. All three runs completed the 36 integration cases, including dense scrolling in both orientations, pinch and pan alignment, momentum, page reordering, cross-page history and preview updates. Both receivers restored the other platform’s synthetic backup. Physical-device smoothness and peak memory on the original notebook remain unmeasured.

### RN-244 notebook reopening

A brief library lock reproduced the reported error on the host without an open editor. The editor waits up to 10 seconds for pending workspace saves and separately up to 10 seconds for lock contention. Three Flutter host tests verified immediate animated paper without a progress bar, replacement by the editor on the same route, error recovery, reduced motion and disposal of a late session after Back. The Rust library tests now cover transient library and writer locks, preserved ink, distinct persistent library contention and rejection of a second writer. All 100 Flutter host tests, 64 active Rust tests and both Rust benchmarks passed. One Rust test was ignored. The Android tablet emulator and iPad simulator each passed 37 integration tests. The expanded PDF test passed on iPad and in a focused Android rerun. It verified page and ink retention after cancellation and PDF export with a mocked share channel and simulated app switching. Physical app switching was not tested. The trigger on the reporting device is unconfirmed.

### RN-246 editor gestures

The full local pre-merge checks passed on the host, isolated Android 15 tablet emulator and iPad Air 11-inch simulator running iPadOS 27.0. An Android document-opening test reported an active semantics handle on the first run and passed on the full rerun.

Both tablet suites reopened saved preferences and exercised undo and redo by tap, double tap and horizontal swipe, disabled history, four-finger focus on and off, cancellation, finger drawing on and off, stylus drawing and pinch navigation. The cases used portrait and landscape layouts in English and Hebrew RTL. Simulated Android barrel and iPad squeeze events covered eraser, previous tool, undo, options and None. Simulated double taps exercised tool switching, options and None. Host tests covered repeated contact-only presses, cancellation and double-tap timing. Physical pen delivery and system interception of multi-finger gestures were not tested.

After a physical S Pen report that only the eraser worked, the full host, isolated Android tablet and iPad simulator suites passed again. Android tests simulated repeated hover masks and barrel presses after tip down. Host tests combined hover, native press and contact reports, checked one action per press and verified that Undo during movement cancels the current stroke without deleting earlier ink. The fix still needs confirmation on a physical S Pen.

Show tool options now opens the panel on one press and closes it on the next. Repeated signals during a hold and button release leave the panel in place. Host, isolated Android tablet and iPad simulator suites passed with simulated press, squeeze and double-tap coverage. A Hebrew text-size test on Android reported an active semantics handle at teardown and passed on the full rerun. The user confirmed the earlier S Pen fix on hardware. The toggle was tested with simulated input.

### RN-237 highlighter opacity

Tap the selected button again or long-press a button to edit it. Each slot retains its identity even when values match. Existing strokes keep the opacity captured at pen-down.

Slider follow-up checks passed on Windows with `scripts/check.sh` for Rust formatting, Clippy, Dart formatting, Flutter analysis and `test/editor_test.dart`. The tests exercised second taps, long presses, duplicate percentages and restoration after width and color changes. The [Linux persistence check](https://github.com/oshriagronov/rust-note/actions/runs/51789523102/job/160107379898) verified workspace validation and reopening. For slider commit `5f27265`, the full local Windows Flutter suite passed with one worker after a pending timer in a scrolling test during the parallel run. The [full Rust suite on Linux](https://github.com/oshriagronov/rust-note/actions/runs/51794025427/job/160121761230) passed after Windows denied directory access. The [Android 15 tablet emulator](https://github.com/oshriagronov/rust-note/actions/runs/51794025427/job/160121760894) (2560 × 1600, 240 dpi) passed the isolated integration suite, including custom opacity, restart and PDF export. The contributor approved a one-time GitHub Actions Android run and waived iPad acceptance for this update. The physical Samsung run was stopped before completion.

Previous release verification follows.

At `5a70480`, [Linux host checks](https://github.com/oshriagronov/rust-note/actions/runs/51606829531/job/159508933749) passed all 17 Rust library tests and 57 Flutter editor and popup tests. Flutter analysis and Rust formatting passed. Two focused Windows widget tests also passed, covering the three levels, live previews, saved stroke inputs, tool changes and corrected lines. The [Android 15 tablet suite](https://github.com/oshriagronov/rust-note/actions/runs/51613907953/job/159532728421) passed all 41 tests at `00774c9`, including restart and PDF opacity checks. The iPad opacity test also passed. See [RN-238](#rn-238-highlighter-layering) for the approved exception to full iPad acceptance.

### RN-239 named text sizes

On Windows with Flutter 3.50.2, all 56 editor and popup tests passed. The new tests checked English and Hebrew menu labels, insertion at 16, 24, 36 and 48, and mapping older preferences to the nearest preset for new text. Dart analysis passed for the changed files. The full Windows suite passed all 106 tests and Flutter analysis passed. All 39 tests passed on the [Android 15 tablet emulator](https://github.com/oshriagronov/rust-note/actions/runs/51582925617/job/159429189554) at `1ff7cbf`, including default persistence and reopening text at its original dimensions. The [iPad Air 11-inch (M4) simulator](https://github.com/oshriagronov/rust-note/actions/runs/51582925617/job/159429189905) on iPadOS 26.5 passed the English and Hebrew size checks before the job timed out. The contributor approved merging with the [full iPad regression retry](https://github.com/oshriagronov/rust-note/actions/runs/51595008526/job/159469467406) still in progress.

### RN-238 highlighter layering

[Linux host verification](https://github.com/oshriagronov/rust-note/actions/runs/51609403250/job/159517632211) at `b24d7ab` combined RN-238 with RN-237. All 53 selected Rust tests and 63 Flutter tests passed, along with Flutter analysis and Rust formatting. PNG pixel tests preserved pen color at 30%, 45% and 60% in both drawing orders. PDF checks confirmed highlight placement before and after reopening. At `00774c9`, [host regressions](https://github.com/oshriagronov/rust-note/actions/runs/51613907953/job/159532728528) passed 65 Rust and 109 Flutter tests. The [Android 15 tablet emulator](https://github.com/oshriagronov/rust-note/actions/runs/51613907953/job/159532728421) (2560 × 1600, 240 dpi) passed all 41 tests, including both drawing orders after restart. The [iPad Air 11-inch (M4) simulator](https://github.com/oshriagronov/rust-note/actions/runs/51613907953/job/159532727982) on iPadOS 26.5 passed both highlighter tests but failed the RN-219 magnified fixed-pen PDF comparison (pixel error 0.298 versus a limit of 0.085). The retry was cancelled. The contributor approved using the existing GitHub Android pass for both features without a local rerun or a passing full iPad suite. The PDF discrepancy remains unresolved.

</details>
