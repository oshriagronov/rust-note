# Rust Note design guide

Keep the interface quiet. Give handwriting, diagrams and documents the most space and contrast. Use the same visual language on Android tablets and iPad. All dimensions are logical pixels.

**Studio** is the default appearance. All themes share typography, icons and layouts. Preserve saved palette choices, interactions and accessibility when restyling a control.

- [Words and labels](#words-and-labels)
- [Color](#color)
- [Type and icons](#type-and-icons)
- [Layout and motion](#layout-and-motion)
- [Shared controls](#shared-controls)
- [Menus and dialogs](#menus-and-dialogs)
- [Library and folders](#library-and-folders)
- [Settings and defaults](#settings-and-defaults)
- [Editor toolbars](#editor-toolbars)
- [Presets and tool panels](#presets-and-tool-panels)
- [Writing and navigation](#writing-and-navigation)
- [Selection and text](#selection-and-text)
- [Pages, templates and sharing](#pages-templates-and-sharing)
- [Reviewing a change](#reviewing-a-change)

The [roadmap](roadmap.md) tracks proposed changes and historical acceptance checks. The [architecture](architecture.md) explains implementation decisions. Whenever you change an existing design or introduce a new convention, update or add the relevant section in the same change and link the reference component or test. Keep exceptions scoped to the control that needs them.

## Words and labels

Use the shortest wording that makes the result clear. Use sentence case in headings, navigation, settings and buttons. Skip promotional copy, exclamation marks and instructions that repeat the control.

| Context | Visible copy | Accessible name |
| --- | --- | --- |
| Library + | **+** | Add or import |
| New paged notebook | **Notebook** | Create notebook |
| New infinite canvas | **Canvas** | Create infinite canvas |
| Existing file | **Import** | Import file |

The plus already signals creation. Use nouns for the two choices and a verb for the distinct import action. In Hebrew use **מחברת**, **קנבס** and **ייבוא**. Keep explicit verbs when the consequence matters, especially **Delete permanently**. Name the affected item in confirmations. On failure, say what failed and offer a useful action such as **Retry**.

Use **Notebook** for the document, **Folder** for a collection and **Page** for a sheet. Use **All notebooks**, **Pages** and **Recently deleted** consistently. Keep labels short in both languages. Give icon buttons localized tooltips and accessible names that make sense without the surrounding layout.

## Color

Use the roles in [Studio](../app/lib/studio_theme.dart) through the [selected palette](../app/lib/app_palette.dart) and [shared theme](../app/lib/popup_menu.dart). Use the same theme in the library, Settings previews and editor. Respect System, Light and Dark. Keep most controls neutral. Reserve Rust Ember for an occasional brand detail or active indicator. Let the actual ink color identify a drawing tool.

Each pair lists the fill first and its foreground second.

| Role | Light | Dark |
| --- | --- | --- |
| Primary | `#030304 / #FFFFFF` | `#C8C6C8 / #303032` |
| Primary container | `#1D1D1F / #F1F0F6` | `#1D1D1F / #E3E2E7` |
| Secondary · Rust Ember | `#AA361E / #FFFFFF` | `#FFB4A4 / #640D00` |
| Secondary container | `#FFEDE9 / #640D00` | `#891E07 / #FFDAD3` |
| Tertiary | `#040302 / #FFFFFF` | `#CEC4C2 / #352F2E` |
| Error | `#BA1A1A / #FFFFFF` | `#FFB4AB / #690005` |
| Error container | `#FFDAD6 / #93000A` | `#93000A / #FFDAD6` |
| Background and surface | `#FAF8FE / #1A1B1F` | `#121317 / #E3E2E7` |
| Surface variant | `#E4E2E6 / #46464A` | `#46464A / #C7C6CA` |
| Inverse surface | `#2F3034 / #F1F0F6` | `#E3E2E7 / #2F3034` |

| Role | Light | Dark |
| --- | --- | --- |
| Surface dim / bright | `#DAD9DF / #FAF8FE` | `#121317 / #38393D` |
| Container lowest / low | `#FFFFFF / #F4F3F8` | `#0D0E12 / #1A1B1F` |
| Container | `#EFEDF3` | `#1E1F24` |
| Container high / highest | `#E9E7ED / #E3E2E7` | `#292A2E / #343439` |
| Outline / subtle outline | `#77767B / #C7C6CA` | `#919095 / #46464A` |
| Inverse primary | `#C8C6C8` | `#5F5E60` |

Use teal `#0E7490`, berry `#9D174D`, forest `#15803D` and amber `#B45309` for folder accents. Preserve saved colors. Use foreground rings and check marks so selection stays visible on any swatch. Keep normal text contrast at least 4.5 to 1.

Keep appearance independent of document colors. Respect content matching for paper and ink. Preserve photos and imported page images. Auto Ink chooses contrast against the displayed paper.

## Type and icons

| UI role | Family | Size / line height | Weight | Tracking |
| --- | --- | --- | --- | --- |
| Display | Red Hat Text | 32 / 40 | 600 | −0.5 |
| Collection heading | Red Hat Text | 28 / 34 | 600 | −0.35 |
| Section heading | Red Hat Text | 22 / 28 | 600 | −0.2 |
| Navigation title | Red Hat Text | 18 / 24 | 600 | −0.1 |
| Control title | Instrument Sans | 15 / 20 | 600 | 0 |
| Body | Instrument Sans | 15 / 22 or 14 / 20 | 400 | 0 |
| Label | Instrument Sans | 14 / 20 or 12 / 16 | 500 | 0 or 0.1 |
| Metadata | Source Code Pro | 12 / 16 | 500 | 0.2 |

Use tabular numerals for counts, dates and zoom. Localize dates. Support text scaling. Use the bundled Noto Sans Hebrew fallback for Hebrew. Keep document type and export metrics independent of UI fonts.

Use lightweight outline icons with a 1.5 stroke, round caps and joins, and the control's foreground color. Use [AppIcons](../app/lib/app_icons.dart) for Lucide controls and [MenuActionIcon](../app/lib/menu_action_icon.dart) for custom action rows. Mirror directional navigation in Hebrew. Keep literal text alignment and rotation icons fixed. Preserve the editor's custom silhouettes and selected details. Keep small glyphs inside full touch targets.

## Layout and motion

- Use a fluid 12-column grid for Library and Settings. At 1024 × 768 and 1280 × 800, allow 260 for an open navigation rail and 28 outer margins. Let the editor fill the viewport. Adapt to portrait, split screens and large text.
- Space elements in steps of 4. Use 8 between related controls, 16 within groups, 24 or 32 between groups and 48 between sections. Component-specific dimensions below take precedence.
- Use radii of 6 for small details, 10 by default, 12 for cards and sidebar rows, 16 for settings groups and 24 for large rounded panels. Round search fields, floating toolbars and folder badges fully. Use 22 for library, Settings and notebook management popups. Drawing tools retain their own surfaces.
- Separate the background, groups and cards with surface, low and lowest container tones and subtle 1-pixel outlines. Reserve a soft shadow for floating toolbars and the library plus, with a vertical offset of 4, blur 20 and 6% black. Menus, dialogs and segmented controls retain their own elevation.
- Mirror navigation, alignment and directional icons in Hebrew. Preserve physical control sides, page coordinates, drawing angles and artwork. Support bidirectional text.

| Interaction | Duration | Curve |
| --- | --- | --- |
| Control state | 100 ms | Ease out |
| Toolbar or drawer enters | 220 ms | `cubic-bezier(0.2, 0, 0, 1)` |
| Toolbar or drawer exits | 150 ms | `cubic-bezier(0.3, 0, 1, 1)` |
| Menu, dialog or tool panel | 160 ms | Shared fade |

Start immediately. Follow the pointer during direct manipulation. Never delay ink. With reduced motion, show final states directly and keep loading feedback still.

## Shared controls

Use one prominent action per group. Keep secondary buttons tonal. Give interactive cards a clear pressed state. Keep search wide and rounded with a leading magnifier. Use tabs for peer views, switches for on/off settings and menus for action lists. Expose selected, disabled and mutually exclusive states and slider values to assistive technology.

Use [InlineChoice](../app/lib/inline_choice.dart) for **Grid / List** and **Side / Top**. Show both labels on a rounded track at the trailing edge. The track has 3 padding and each segment has a minimum target of 54 × 40. A raised contrasting pill marks the selection. Apply a tap immediately and announce the selection.

## Menus and dialogs

Use [popup_menu.dart](../app/lib/popup_menu.dart) for the theme, anchoring, layout and transitions.

| Interaction | Shared control |
| --- | --- |
| Button menu or anchored long press | `AppMenuButton` or `showAppMenu` |
| Single-choice dropdown | `PopupChoice` for a value field, or `choiceItems` for an icon trigger such as Sort by |
| Library and Settings dialogs including rename, deletion, folder editing, destinations and custom colors | `showAppDialog` |
| Non-tool editor dialogs including Pages, Templates, page actions and Share | `showAppDialog` |
| Custom panel | `showFadingPopup` and `PopupSurface` for the shared frame |
| Drawing tool color, width and line-style panels | Dedicated visual controls and surfaces with the shared fade |

- Fade the entire panel at its final size in **160 ms**. Use `popupDuration` for zero duration with reduced motion. Avoid unfolding, scaling and staggered rows. Keep the menu on screen and mirror alignment in Hebrew.
- **Shared panels.** Use `roundedPopupTheme` for a 22 radius, a 0.8 outline at 12% foreground, elevation 8 and a soft shadow. Follow the selected palette. Use 9 vertical menu padding. Preserve check marks in sort and settings choices.
- **Choice lists.** Show the value and a small down chevron on a rounded tonal field with a 48-pixel minimum tap target. Use the same list for notebook date and time, template size and orientation, line spacing, text size in Settings and on the page, and library sorting. Highlight only the selected row with a rounded tint, semibold label and trailing check. Mirror the check in Hebrew. Let long options wrap.
- **Action rows.** Use `menuAction` with [22-pixel outline icons](../app/lib/menu_action_icon.dart), a 15 gap, regular 18 labels, 24 horizontal padding and at least 52 height. Cap notebook, page and photo menus at 340 and folder menus at 420. Mirror the trailing chevron for a destination picker. Use `actionDivider` before destructive actions and the error color for both icon and label. Show only working actions and shortcuts.
- **Notebook menu.** Order **Rename**, **Move to folder**, **Add to favorites** or **Remove from favorites**, then **Move to trash** below the divider. Keep the confirmation and recovery through Recently deleted.
- **Folder long press.** Group **Create folder**, then **Edit**, **Rename** and **Move folder**, then **Delete** alone. Keep both dividers and the named confirmation.
- **Notebook dialogs.** Use the shared rounded frame for Share, page range, Pages, Templates, page destinations and confirmations. Keep the content layouts and tablet grids. In page menus, group Clear page and Delete below the divider. Keep disabled actions visible at 38% opacity.
- **Editor plus.** Offer **Files**, **Photos** and **Take a photo** with outline icons. Files selects an image. Document import stays in the library.
- **Drawing controls.** Keep dedicated tool surfaces, including the text color picker (`rounded: false`). Use `popupAction` and `popupDivider` for plain tool menus.

## Library and folders

Use [LibraryScreen](../app/lib/features/library/library_screen.dart), [LibrarySidebar](../app/lib/features/library/library_sidebar.dart) and [NotebookGallery](../app/lib/features/library/notebook_gallery.dart) as the layout references.

- Show **Rust Note** as plain text in the sidebar without a logo or accent dot. In landscape at width 620 or greater, start with the 260-wide sidebar open. Keep its toggle reachable when collapsed. Portrait and narrower windows use a leading drawer. Preserve the landscape choice through rotation. In Hebrew, reserve space beside Settings for the fixed bottom-right plus.
- Place the wide rounded search field with magnifier and **Search** at the leading edge. Align the sort field, direction arrow and Grid / List control at the trailing edge. Wrap when space or text scale requires it. Below, show the current collection or folder in large bold type with a smaller inline result count, including zero.
- Keep view and sort choices in the header and persist them. Preserve search across view changes. Restore the folder or filter, search and scroll position on return from the editor. Search in All notebooks includes folder names throughout the library. Inside a folder, show matching immediate child folders before notebooks in both views.
- Indent the folder tree one level at a time. Collapsing a branch closes its descendants. Keep expansion separate from opening a folder. Keep [FolderBadge](../app/lib/features/library/folder_badge.dart) for sidebar rows and notebook metadata. A folder can have one color, one emoji or no marker. Choosing an emoji replaces the color.
- In both grid and list views, show child folders as tabbed folder icons tinted with their marker color. Inset the name 12 pixels from the bottom left in LTR and bottom right in RTL. Keep emoji above the name. Ellipsize long names and expose the full name to tooltips and screen readers.
- Keep the dedicated [folder editor and destination picker](../app/lib/features/library/folder_dialogs.dart) distinct. Create and Edit offer name and marker controls. Move presents the destination hierarchy and excludes invalid destinations such as the folder itself and its descendants. Confirm folder deletion by name and distinguish keeping contents in the parent or Unfiled from deleting the subtree. Offer notebook recovery and permanent removal in Recently deleted.
- Anchor the [creation button](../app/lib/features/library/notebook_creation.dart) at bottom right in both languages. Use a 64 circle with a 28 plus. Anchor one 252-wide action menu 10 above it. Order **Import**, **Canvas**, **Notebook** from top to bottom. For Canvas and Notebook, prefill the [creation dialog](../app/lib/features/library/notebook_dialog.dart) with the suggested title. Offer color and optional cover choices. Open the document on **Create**. Continuous pages are the standard choice.
- Open the editor route immediately with [page-shaped loading feedback](../app/lib/features/editor/loading_page.dart). Keep it still with reduced motion. Replace it in place when ready. Wait for pending saves on reopen with a bounded timeout, allow Back and return to the library with feedback on failure.

## Settings and defaults

Follow [LibrarySettings](../app/lib/features/library/library_settings.dart) and [EditorSettings](../app/lib/features/library/editor_settings.dart). Keep the selected subject visible alongside its content. Use a leading subject list, [rounded groups](../app/lib/features/library/settings_group.dart) with inset dividers and a content width up to 760. Group the title field with its date and time choices. Show the live example below. Use 15 for subject labels, regular when inactive and semibold when selected.

- Keep Appearance, Notebook editor, About, Backup and restore, and Recently deleted in order. Preserve the saved page-control side when changing appearance or placement. Keep the writing-hand selector out of Settings.
- Group Template and Notebook title under Document defaults. Group Typing, Handwriting & drawing and Gestures under More options. Autosave settings, show the previous saved state on failure and offer retry.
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
- **Widths.** Show Fine, Medium and Wide samples. Tap the selected width again or hold a slot for the dotted adjustment slider with a live value in tenths. All width sliders run linearly from 0.3 to 12. Highlighter defaults to 6, 9 and 12. Eraser defaults to 4, 8 and 12.
- **Line styles.** Show rounded visual samples in two columns for Variable, Fixed, Dashed and Dotted where supported. Below highlighter styles show one accessible 1–100% opacity slider. Retain the saved percentage.
- **Eraser and Laser.** Offer Whole and Partial erasing with a zoom-scaled tip ring and no residual trail. Laser uses a glowing colored dot with Tail or No Tail. Fade the temporary trail after release over its two-second lifetime. Exclude laser marks from saved content, history and exports.

## Writing and navigation

See [WritingCanvas](../app/lib/features/editor/writing_canvas.dart), [document navigation](../app/lib/features/editor/document_view.dart) and [gesture handling](../app/lib/features/editor/history_gestures.dart).

- Show ink immediately and keep the preview visible through the handoff to committed ink. Preserve width, pressure, shape and color. Keep ordinary handwriting legible over highlights while retaining marker visibility on dense pen fills and wide strokes. Match page, thumbnail and exported artwork.
- Keep sheets in one vertical document with gaps. Open on the last viewed page. On open or jump, leave 10 screen pixels below the collapsed toolbar, including wrapped layouts. Allow scrolling behind floating controls. Show a temporary **3 of 12** style counter during scrolling and fade it away afterward.
- Let a finger pan or flick and pinch around the touch midpoint. Keep handwriting sharp during movement. Use vector ink above 100% zoom and whenever a scrolling image would need enlargement. Keep the transform fixed during stylus writing. With finger drawing enabled, cancel unfinished finger ink when a second contact begins navigation. A deliberate pull beyond the last sheet stretches the view and shows the add cue. Release past the threshold to append one sheet. Short pulls, flicks, stylus input, pinches and cancellations never append.
- Center a blank infinite canvas below the toolbar at 100%. Reopen framed around the drawing at up to 100%. Keep the drawing reachable while panning and preserve focus across rotation. Allow 50–800% zoom, extending below 50% to fit large drawings. Keep the 100% stop and haptic cue subtle.
- Respect configured tap, double-tap, swipe or disabled history gestures. Two-finger taps undo and three-finger taps redo in tap modes. Keep three-finger swipes separate from navigation. Wait for final lift and reject cancelled gestures. Four-finger focus works independently. Preserve active presets through temporary stylus shortcuts.
- Respect separate correction and scribble settings. For [Pen correction](../app/lib/features/editor/shape_correction.dart), hold within 3 screen pixels for 500 ms. Preserve painted thickness and allow adjustment until lift. Snap lines within 7° of horizontal or vertical and 5° of diagonals, inclusive in either direction. Align compatible nearby lines to paper guides. Keep small handwriting intact. Scribble-to-erase applies to Pen, Fountain pen and Pencil.

## Selection and text

- Only a stylus draws a new Free or Box lasso. Allow mode switching in the options row. A finger drag outside the selection navigates. A finger tap selects the topmost editable image or text box without depositing ink. Tap empty space to dismiss. Keep imported document backgrounds fixed.
- Use the [selection overlay](../app/lib/features/editor/selection_overlay.dart) with consistent screen-sized circular handles and live move, proportional resize and rotation previews. Tap inside a selection once with a finger or stylus for a compact horizontal popup with icons above Copy, Cut and Delete. Use the error color for Delete. With copied or cut content, tap open paper once with one finger in any tool for a matching single Paste button. Place it above the second tap when possible, otherwise below. Use the shared 22-radius rounded theme for both menus. Selection actions take precedence over shape points inside the frame. Drag selected objects directly across pages. Keep the writing tool active.
- Tapping an unselected recognized shape with a finger clears lasso selection and shows only its [control points](../app/lib/features/editor/shape_controls.dart). Cover lines, triangles, rectangles, ellipses, arrows, stars, hearts and square roots, including ink-backed symbols. Preview point edits during drag and commit on release.
- Edit [text on the page](../app/lib/features/editor/page_text_entry.dart) with formatting above the keyboard. Apply color, alignment, size, bold, italic and underline to the whole box. Use [Small, Medium, Large and Extra Large](../app/lib/features/text_size.dart) in both Typing and the editor. Reflow text when resizing the frame. Preserve type size, transform and bidirectional layout. Cancel discards the draft. Keep it available after a failed save.

## Pages, templates and sharing

- Center [Pages](../app/lib/features/editor/page_browser.dart) in a responsive dialog up to 1040 wide at 78% of available height. Prepare visible previews after 400 ms idle, fade them in together when ready and load later rows on demand. Reuse unchanged previews. Dismissing the dialog preserves the writing viewport.
- Tap a thumbnail to jump. Use the selection control for multiple pages. Hold and drag a thumbnail or selected stack to reorder. Preview the destination and preserve group order. Commit only on drop. Confirm deletion and keep the current page when possible.
- Stage [template](../app/lib/features/editor/template_dialog.dart) changes until Save. Distinguish notebook-wide changes from Set template on a page. Show the effective paper in previews. Preserve artwork and support undo.
- Open [Share](../app/lib/features/editor/share_sheet.dart) with PDF and all pages selected. Keep the thumbnail selection across PDF, Note, JPG and PNG. Block empty exports and preserve document order. Use Note for editable notebook exchange and Settings for library backups.

## Reviewing a change

Compare the affected surface in light and dark appearance, English and Hebrew, portrait and landscape. Include narrow layouts, reduced motion, long labels and the relevant selected, disabled, loading, empty and failure states. Check that rotation and reopening preserve the intended choices.

Use the [popup](../app/test/popup_menu_test.dart), [inline choice](../app/test/inline_choice_test.dart), [library header](../app/test/library_header_test.dart), [folder](../app/test/folder_dialogs_test.dart), [editor](../app/test/editor_test.dart) and [thumbnail](../app/test/thumbnail_grids_test.dart) tests as examples. Follow [AGENTS.md](../AGENTS.md) for verification timing and optional platform runs. Record device-dependent observations only on hardware where they were measured.
