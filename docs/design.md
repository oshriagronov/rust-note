# Rust Note design guide

Use this guide for the Android tablet and iPad app. Start with the shared rules, then read the section for the surface you are changing. Follow the linked component for details such as exact padding, placement and interaction states. Measurements are in logical pixels unless stated otherwise.

- [Shared visual language](#shared-visual-language)
- [Menus and dialogs](#menus-and-dialogs)
- [Library and folders](#library-and-folders)
- [Settings and defaults](#settings-and-defaults)
- [Editor toolbars](#editor-toolbars)
- [Presets and tool panels](#presets-and-tool-panels)
- [Writing and navigation](#writing-and-navigation)
- [Selection and text](#selection-and-text)
- [Pages, templates and sharing](#pages-templates-and-sharing)
- [Reviewing a change](#reviewing-a-change)

This guide describes shipped behavior. The [roadmap](roadmap.md) tracks proposed changes and historical acceptance checks. The [architecture](architecture.md) explains implementation decisions. Whenever you change an existing design or introduce a new convention, update or add the relevant section in the same change and link the reference component or test. Keep exceptions scoped to the control that needs them.

## Shared visual language

Keep the interface quiet and compact. Give the page, handwriting and notebook previews the most visual weight. Use the same Material theme in the library, Settings previews and editor. Respect System, Light and Dark appearance. Read colors from [appColors and appTheme](../app/lib/popup_menu.dart) through the current theme.

| Role | Light | Dark |
| --- | --- | --- |
| App surface and on-primary | White | `#202020` |
| Primary | `#191919` | White |
| Shared popup surface | White | `#151515` |
| Popup label | `#151515` | `#FAFAFA` |
| Popup frame / divider | `#737373` / `#939393` | Same |

- Keep chrome monochrome and surface tint transparent. Use theme foreground for rings and selection indicators so white, black and custom swatches remain identifiable. Preserve deliberate color in artwork, folder markers and tool details. Keep normal text contrast at least 4.5 to 1.
- Keep appearance independent of document colors. Respect the content-matching preference when displaying paper and ink. Preserve original photos and imported page images. Auto Ink chooses contrast against the displayed paper, including colored paper.
- Use the existing text theme and local hierarchy. Use bold collection titles, smaller secondary counts and regular action labels. Keep rounded search fields, pills, gallery tiles and settings groups distinct from square popup frames. Reuse the nearest component's spacing and corners.
- Support portrait, landscape, narrow windows, larger text and both English and Hebrew. Mirror leading and trailing alignment, navigation and directional controls. Keep page coordinates, drawing angles, saved physical control sides and artwork independent of reading direction. Preserve bidirectional text.
- Localize labels, tooltips, confirmation text and accessibility descriptions together. Expose selected, disabled and mutually exclusive states and slider values to assistive technology. Keep the full touch target around small glyphs. Pair color cues with outlines, marks, labels or shape.
- Keep movement tied to the interaction. Follow the pointer during direct manipulation. Respect reduced motion for transitions and loading states. Keep the final layout and feedback available with animation disabled.

Use [InlineChoice](../app/lib/inline_choice.dart) for **Grid / List** and **Side / Top**. Show both labels on a rounded track at the trailing edge. The track has 3 padding and each segment has a minimum target of 54 × 40. A raised contrasting pill marks the selection. Apply a tap immediately and announce the selection. Keep switches for on/off settings and menus for actions or longer lists.

## Menus and dialogs

Use [popup_menu.dart](../app/lib/popup_menu.dart) for the theme, anchoring, layout and transitions.

| Interaction | Shared control |
| --- | --- |
| Button menu or anchored long press | `AppMenuButton` or `showAppMenu` |
| Settings choice | `PopupChoice` where applicable, with the current selection visible |
| Library rename and deletion, non-tool editor dialogs including Pages, Templates, page actions and Share | `showAppDialog` |
| Custom panel | `showFadingPopup` and `PopupSurface` for the shared frame |
| Drawing tool color, width and line-style panels | Dedicated visual controls and surfaces with the shared fade |

- Fade the entire panel at its final size in **160 ms**. Use `popupDuration` for zero duration with reduced motion. Avoid unfolding, scaling and staggered rows. Keep the menu on screen and mirror alignment in Hebrew.
- Shared menus and dialogs have square corners, a thin neutral outline, elevation 3 and no tint. Inherit these from the theme without local overrides. Menu padding is 8 vertically. Disabled menu labels use 38% opacity.
- Use `popupAction` for text-only actions with regular 16 labels, minimum row height 52 and 24 horizontal padding. Preserve check marks and visual tool samples where relevant. Use `popupDivider` between groups, with a 1-pixel rule inset 8 on each side in a 16-high gap.
- Follow the [folder long-press menu](../app/lib/features/library/library_sidebar.dart). Put **Insert folder** first, then a divider, **Edit**, **Rename** and **Move folder**, then a second divider and **Delete** alone. Retain the named deletion confirmation. Keep destructive actions last in related menus.

## Library and folders

Use [LibraryScreen](../app/lib/features/library/library_screen.dart), [LibrarySidebar](../app/lib/features/library/library_sidebar.dart) and [NotebookGallery](../app/lib/features/library/notebook_gallery.dart) as the layout references.

- Show **Rust Note** as plain text in the sidebar without a logo or accent dot. In landscape at width 620 or greater, start with the 256-wide sidebar open. Keep its toggle reachable when collapsed. Portrait and narrower windows use a leading drawer. Preserve the landscape choice through rotation.
- Place the wide rounded search field with magnifier and **Search notebooks, folders, and PDFs** at the leading edge. Align the sort field, direction arrow and Grid / List control at the trailing edge. Wrap when space or text scale requires it. Below, show the current collection or folder in large bold type with a smaller inline result count, including zero.
- Keep view and sort choices in the header and persist them. Preserve search across view changes. Restore the folder or filter, search and scroll position on return from the editor. Search in All notebooks includes folder names throughout the library. Inside a folder, show matching immediate child folders before notebooks in both views.
- Indent the folder tree one level at a time. Collapsing a branch closes its descendants. Keep expansion separate from opening a folder. Use [FolderBadge](../app/lib/features/library/folder_badge.dart) consistently. A folder can have one color, one emoji or no marker. Choosing an emoji replaces the color.
- Keep the dedicated [folder editor and destination picker](../app/lib/features/library/folder_dialogs.dart) distinct. Create and Edit offer name and marker controls. Move presents the destination hierarchy and excludes invalid destinations such as the folder itself and its descendants. Confirm folder deletion by name and distinguish keeping contents in the parent or Unfiled from deleting the subtree. Offer notebook recovery and permanent removal in Recently deleted.
- Anchor the [creation button](../app/lib/features/library/notebook_creation.dart) at bottom right in both languages. Use a 64 circle with a 28 plus. Stack **Import**, **Infinite canvas**, **Create Note** above it from top to bottom, separated by 10. Use pill buttons at least 58 high. Emphasize Create Note nearest the plus. Open new documents directly with saved defaults. Continuous pages are the standard choice.
- Open the editor route immediately with [page-shaped loading feedback](../app/lib/features/editor/loading_page.dart). Keep it still with reduced motion. Replace it in place when ready. Wait for pending saves on reopen with a bounded timeout, allow Back and return to the library with feedback on failure.

## Settings and defaults

Follow [LibrarySettings](../app/lib/features/library/library_settings.dart) and [EditorSettings](../app/lib/features/library/editor_settings.dart). Keep the selected subject visible alongside its content. Use a leading subject list, rounded groups and a content width up to 760. Subject labels are 16, regular when inactive and semibold when selected.

- Keep Appearance, Note editor, About, Backup and restore, and Recently deleted in order. Preserve the saved page-control side when changing appearance or placement. Keep the writing-hand selector out of Settings.
- Group Template and Note title under Document defaults. Group Typing, Handwriting & drawing and Gestures under More options. Autosave settings, show the previous saved state on failure and offer retry.
- Preview paper and typing changes. Use the saved title and date/time positions, falling back to **Note** for an empty title. Apply pattern and background to both notebook types, size and orientation only to paged notebooks. Preserve imported and restored layouts.
- Reuse the [custom color picker](../app/lib/features/custom_color_picker.dart). Persist Template and Typing custom palettes independently. Long-press a custom swatch to delete it. Keep built-ins available and restore the default when the selected custom color is removed.

## Editor toolbars

See [EditorToolbar](../app/lib/features/editor/editor_toolbar.dart), [tool artwork](../app/lib/features/editor/tool_icons.dart) and [EditorScreen](../app/lib/features/editor/editor_screen.dart). The [README editor image](../.github/readme/editor.webp) gives visual context. Use the live widgets for current states and dimensions.

- Keep the floating writing palette centered where space permits. Reserve nine 48-wide targets in order for Pen, Fountain pen, Pencil, Highlighter, Eraser, Laser pointer, Lasso, Text and Add photo. The editor plus is for photos. File import belongs in the library.
- Use the custom outlines. Tint selected tool details with current ink while preserving the silhouette. Keep the blue eraser, outlined lasso and text symbols, and orange Add while its menu is open. Use a subtle selected tint and rounded underline. Keep pale and dark inks legible in either theme.
- Place notebook actions in a side rail or along the top according to the saved preference. The rail defaults to the right. With top actions, shift writing tools toward the leading edge before wrapping them below the actions. Allow 6 between groups or rows. Let each toolbar scroll horizontally when narrow. In canvas mode remove Pages and Add page and close the gap.
- Keep control colors steady through drawing, erasing and background saves. Guard unavailable operations without flashing disabled styles. Keep genuinely unavailable Undo and Redo visibly disabled.
- Tap a tool to select it. Tap the active configurable tool again to toggle its fixed-width options row below the divider. Keep unrelated controls stable while switching options.

## Presets and tool panels

Follow [preset panels](../app/lib/features/editor/preset_popover.dart) and the toolbar's swatch strip. Remember each tool's settings independently across notebooks. Capture the active style at pen-down.

- **Colors.** Only **+** adds a preset. Tap a swatch to select it and tap the selected swatch to edit in place, even at the 64-color limit. Choosing another slot's color swaps the two. Long-press for **Delete color**. Keep at least one ordinary color. Keep Auto Ink pinned on supported tools and out of recents.
- **Scrolling.** Show three scrolling swatch slots, two for Laser. Bring a new or selected swatch into view. Keep Auto Ink, add, width and mode controls stationary. Offer session recents, palettes, RGB mixing and an eyedropper that samples the visible page without menus or toolbars.
- **Widths.** Show Fine, Medium and Wide samples. Tap the selected width again or hold a slot for the dotted adjustment slider with a live value in tenths.
- **Line styles.** Show rounded visual samples in two columns for Variable, Fixed, Dashed and Dotted where supported. Below highlighter styles show one accessible 1–100% opacity slider. Retain the saved percentage.
- **Eraser and Laser.** Offer Whole and Partial erasing with a zoom-scaled tip ring and no residual trail. Laser uses a glowing colored dot with Tail or No Tail. Fade the temporary trail after release over its two-second lifetime. Exclude laser marks from saved content, history and exports.

## Writing and navigation

See [WritingCanvas](../app/lib/features/editor/writing_canvas.dart), [document navigation](../app/lib/features/editor/document_view.dart) and [gesture handling](../app/lib/features/editor/history_gestures.dart).

- Show ink immediately and keep the preview visible through the handoff to committed ink. Preserve width, pressure, shape and color. Keep ordinary handwriting legible over highlights while retaining marker visibility on dense pen fills and wide strokes. Match page, thumbnail and exported artwork.
- Keep sheets in one vertical document with gaps. Open on the last viewed page. On open or jump, leave 10 screen pixels below the collapsed toolbar, including wrapped layouts. Allow scrolling behind floating controls. Show a temporary **3 of 12** style counter during scrolling and fade it away afterward.
- Let a finger pan or flick and pinch around the touch midpoint. Keep the transform fixed during stylus writing. With finger drawing enabled, cancel unfinished finger ink when a second contact begins navigation. A deliberate pull beyond the last sheet stretches the view and shows the add cue. Release past the threshold to append one sheet. Short pulls, flicks, stylus input, pinches and cancellations never append.
- Center a blank infinite canvas below the toolbar at 100%. Reopen framed around the drawing at up to 100%. Keep the drawing reachable while panning and preserve focus across rotation. Allow 50–800% zoom, extending below 50% to fit large drawings. Keep the 100% stop and haptic cue subtle.
- Respect configured tap, double-tap, swipe or disabled history gestures. Two-finger taps undo and three-finger taps redo in tap modes. Keep three-finger swipes separate from navigation. Wait for final lift and reject cancelled gestures. Four-finger focus works independently. Preserve active presets through temporary stylus shortcuts.
- Respect separate correction and scribble settings. For [Pen correction](../app/lib/features/editor/shape_correction.dart), hold within 3 screen pixels for 500 ms. Preserve painted thickness and allow adjustment until lift. Snap lines within 7° of horizontal or vertical and 5° of diagonals, inclusive in either direction. Align compatible nearby lines to paper guides. Keep small handwriting intact. Scribble-to-erase applies to Pen, Fountain pen and Pencil.

## Selection and text

- Only a stylus draws a new Free or Box lasso. Allow mode switching in the options row. A finger drag outside the selection navigates. A finger tap selects the topmost editable image or text box without depositing ink. Tap empty space to dismiss. Keep imported document backgrounds fixed.
- Use the [selection overlay](../app/lib/features/editor/selection_overlay.dart) with consistent screen-sized circular handles and live move, proportional resize and rotation previews. Double-tap for selection actions. Drag selected objects directly across pages. Keep the writing tool active.
- Tapping a recognized shape with a finger clears lasso selection and shows only its [control points](../app/lib/features/editor/shape_controls.dart). Cover lines, triangles, rectangles, ellipses, arrows, stars, hearts and square roots, including ink-backed symbols. Preview point edits during drag and commit on release.
- Edit [text on the page](../app/lib/features/editor/page_text_entry.dart) with formatting above the keyboard. Apply color, alignment, size, bold, italic and underline to the whole box. Use [Small, Medium, Large and Extra Large](../app/lib/features/text_size.dart) in both Typing and the editor. Reflow text when resizing the frame. Preserve type size, transform and bidirectional layout. Cancel discards the draft. Keep it available after a failed save.

## Pages, templates and sharing

- Center [Pages](../app/lib/features/editor/page_browser.dart) in a responsive dialog up to 1040 wide at 78% of available height. Prepare visible previews after 400 ms idle, fade them in together when ready and load later rows on demand. Reuse unchanged previews. Dismissing the dialog preserves the writing viewport.
- Tap a thumbnail to jump. Use the selection control for multiple pages. Hold and drag a thumbnail or selected stack to reorder. Preview the destination and preserve group order. Commit only on drop. Confirm deletion and keep the current page when possible.
- Stage [template](../app/lib/features/editor/template_dialog.dart) changes until Save. Distinguish notebook-wide changes from Set template on a page. Show the effective paper in previews. Preserve artwork and support undo.
- Open [Share](../app/lib/features/editor/share_sheet.dart) with PDF and all pages selected. Keep the thumbnail selection across PDF, Note, JPG and PNG. Block empty exports and preserve document order. Use Note for editable notebook exchange and Settings for library backups.

## Reviewing a change

Compare the affected surface in light and dark appearance, English and Hebrew, portrait and landscape. Include narrow layouts, reduced motion, long labels and the relevant selected, disabled, loading, empty and failure states. Check that rotation and reopening preserve the intended choices.

Use the [popup](../app/test/popup_menu_test.dart), [inline choice](../app/test/inline_choice_test.dart), [library header](../app/test/library_header_test.dart), [folder](../app/test/folder_dialogs_test.dart), [editor](../app/test/editor_test.dart) and [thumbnail](../app/test/thumbnail_grids_test.dart) tests as examples. Follow [AGENTS.md](../AGENTS.md) for verification timing and optional platform runs. Record device-dependent observations only on hardware where they were measured.
